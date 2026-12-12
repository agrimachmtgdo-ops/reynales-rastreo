-- Turnos propios por línea (encargo «turnos por línea», 12/12/2026).
--
-- Hoy los turnos de planta son los mismos para todas las líneas. La soya en grano (Soya para leche) trabaja
-- 3 turnos de 8 horas y la harina integral 2 de 12 horas: cada línea pasa a tener su propio juego de turnos.
--  1 · turnos_plantilla.linea_id (vacío = «turno general»: lo usan las líneas que todavía no tienen turnos propios).
--  2 · Nombre único por línea (dos líneas pueden tener su «Noche»), sin importar mayúsculas ni espacios.
--  3 · Disparador: los turnos activos de una línea (o los generales) no se pisan y no suman más de 24 horas.
--  4 · turnos_de_linea(p_linea): los turnos propios de la línea o, si no tiene, los generales.
--  5 · turnos_planta.hora_inicio / hora_fin: el horario con que se abrió el turno. Se rellenan los turnos
--      existentes con el horario actual de su plantilla (única escritura sobre filas existentes).
--  6 · fin_turno_planta (y con ella la ventana de registros, el turno atrasado y «Corregir») y balance_oficial
--      usan el horario guardado en el turno: corregir una plantilla ya no cambia los turnos pasados.
--  7 · abrir_turno: guarda el horario y rechaza un turno que no es de la línea.
-- No se agrega ninguna restricción entre el turno_id histórico y la línea: un turno registrado sigue válido
-- aunque su plantilla pase después a otra línea.
-- Reversión: supabase/revertir/20270815000100_turnos_por_linea.sql

-- 1 · Línea del turno.
alter table public.turnos_plantilla
  add column linea_id uuid references public.lineas_planta (id) on delete restrict;
comment on column public.turnos_plantilla.linea_id is
  'Línea dueña del turno. Vacío = turno general: lo usan las líneas que no tienen turnos propios.';
create index turnos_plantilla_linea on public.turnos_plantilla (linea_id);

-- 2 · Nombre único por línea (antes, único en toda la planta).
alter table public.turnos_plantilla drop constraint turnos_plantilla_nombre_key;
create unique index turnos_plantilla_nombre_linea
  on public.turnos_plantilla (coalesce(linea_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(nombre)));

-- 3 · Horarios que no se pisan y no pasan de 24 horas, por línea (o entre los generales).
--     Un turno que pasa la medianoche termina al día siguiente (19:00 a 07:00 = 12 h).
create or replace function public.turno_minutos(p_inicio time, p_fin time)
returns integer language sql immutable
set search_path = public as $$
  select (extract(epoch from p_fin - p_inicio)::integer / 60 + case when p_fin <= p_inicio then 1440 else 0 end)
$$;
revoke execute on function public.turno_minutos(time, time) from public, anon;
grant execute on function public.turno_minutos(time, time) to authenticated;

create or replace function public.validar_turno_plantilla()
returns trigger language plpgsql
set search_path = public as $$
declare
  v_donde text;
  v_ini integer;
  v_dur integer;
  v_total integer;
  o record;
begin
  if tg_op = 'UPDATE' and new.activo is not distinct from old.activo and new.linea_id is not distinct from old.linea_id
     and new.hora_inicio = old.hora_inicio and new.hora_fin = old.hora_fin then
    return new;
  end if;
  if not new.activo then
    return new;
  end if;
  -- Dos guardados a la vez sobre la misma línea esperan su turno.
  perform pg_advisory_xact_lock(hashtext('turnos_plantilla:' || coalesce(new.linea_id::text, 'general')));
  v_donde := case when new.linea_id is null then 'los turnos generales'
                  else 'la línea ' || coalesce((select nombre from public.lineas_planta where id = new.linea_id), '') end;
  v_ini := extract(hour from new.hora_inicio)::integer * 60 + extract(minute from new.hora_inicio)::integer;
  v_dur := public.turno_minutos(new.hora_inicio, new.hora_fin);
  select v_dur + coalesce(sum(public.turno_minutos(p.hora_inicio, p.hora_fin)), 0) into v_total
    from public.turnos_plantilla p
   where p.activo and p.id <> new.id and p.linea_id is not distinct from new.linea_id;
  if v_total > 1440 then
    raise exception 'Los turnos activos de % sumarían % horas: no pueden pasar de 24 horas.',
      v_donde, case when v_total % 60 = 0 then (v_total / 60)::text else replace(to_char(v_total / 60.0, 'FM990.0'), '.', ',') end;
  end if;
  for o in
    select p.nombre, p.hora_inicio, p.hora_fin,
           extract(hour from p.hora_inicio)::integer * 60 + extract(minute from p.hora_inicio)::integer as ini,
           public.turno_minutos(p.hora_inicio, p.hora_fin) as dur
      from public.turnos_plantilla p
     where p.activo and p.id <> new.id and p.linea_id is not distinct from new.linea_id
     order by p.orden, p.hora_inicio
  loop
    -- Se pisan si se cruzan en el mismo día, en el anterior o en el siguiente.
    if exists (select 1 from unnest(array[-1440, 0, 1440]) s
                where greatest(v_ini, o.ini + s) < least(v_ini + v_dur, o.ini + s + o.dur)) then
      raise exception 'El turno «%» (% a %) se pisa con «%» (% a %) en %. Corrija el horario o desactive uno de los dos.',
        new.nombre, to_char(new.hora_inicio, 'HH24:MI'), to_char(new.hora_fin, 'HH24:MI'),
        o.nombre, to_char(o.hora_inicio, 'HH24:MI'), to_char(o.hora_fin, 'HH24:MI'), v_donde;
    end if;
  end loop;
  return new;
end $$;

create trigger turnos_plantilla_validar
  before insert or update on public.turnos_plantilla
  for each row execute function public.validar_turno_plantilla();

revoke execute on function public.validar_turno_plantilla() from public, anon, authenticated;

-- 4 · Turnos de una línea: los propios o, si no tiene, los generales.
create or replace function public.turnos_de_linea(p_linea uuid)
returns setof public.turnos_plantilla language sql stable
set search_path = public as $$
  select p.*
    from public.turnos_plantilla p
   where p.activo
     and (p.linea_id = p_linea
          or (p.linea_id is null
              and not exists (select 1 from public.turnos_plantilla x where x.activo and x.linea_id = p_linea)))
   order by p.orden, p.hora_inicio
$$;
revoke execute on function public.turnos_de_linea(uuid) from public, anon;
grant execute on function public.turnos_de_linea(uuid) to authenticated;

-- 5 · Horario guardado en cada turno registrado.
alter table public.turnos_planta add column hora_inicio time, add column hora_fin time;
comment on column public.turnos_planta.hora_inicio is 'Hora de inicio con que se abrió el turno (copia de su plantilla en ese momento).';
comment on column public.turnos_planta.hora_fin is 'Hora de fin con que se abrió el turno (copia de su plantilla en ese momento).';

update public.turnos_planta t
   set hora_inicio = p.hora_inicio, hora_fin = p.hora_fin
  from public.turnos_plantilla p
 where p.id = t.turno_id and t.hora_inicio is null;

-- Un turno insertado sin horario (por ejemplo, desde el editor SQL) toma el de su plantilla.
create or replace function public.turno_planta_horario()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.hora_inicio is null or new.hora_fin is null then
    select coalesce(new.hora_inicio, p.hora_inicio), coalesce(new.hora_fin, p.hora_fin)
      into new.hora_inicio, new.hora_fin
      from public.turnos_plantilla p where p.id = new.turno_id;
  end if;
  return new;
end $$;
create trigger turnos_planta_horario
  before insert on public.turnos_planta
  for each row execute function public.turno_planta_horario();
revoke execute on function public.turno_planta_horario() from public, anon, authenticated;

-- 6 · Fin del turno con el horario guardado (la plantilla solo si viniera vacío).
create or replace function public.fin_turno_planta(t public.turnos_planta)
returns timestamptz language sql stable
set search_path = public as $$
  select ((t.fecha + case when h.fin <= h.ini then 1 else 0 end) + h.fin) at time zone 'America/La_Paz'
    from (select coalesce(t.hora_inicio, p.hora_inicio) as ini, coalesce(t.hora_fin, p.hora_fin) as fin
            from (select 1) x left join public.turnos_plantilla p on p.id = t.turno_id) h
   where h.ini is not null and h.fin is not null
$$;

-- Balance oficial del día: el horario de cada turno es el guardado (resto igual que T2c).
create or replace function public.balance_oficial(p_linea uuid, p_fecha date, p_periodo text default 'dia')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_turnos uuid[];
  v_lunes date;
  v_dia date;
  v_dias jsonb := '[]';
  v_incl uuid[] := '{}';
  v_excl jsonb := '[]';
  b jsonb;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then raise exception 'La línea no existe.'; end if;

  if p_periodo = 'semana' then
    -- Semana de lunes a domingo. Un día que no se puede calcular queda fuera de la cifra de la semana.
    v_lunes := p_fecha - (extract(isodow from p_fecha)::integer - 1);
    for v_dia in select generate_series(v_lunes, v_lunes + 6, interval '1 day')::date loop
      select array_agg(id order by abierto_en) into v_turnos
        from public.turnos_planta where linea_id = p_linea and fecha = v_dia;
      if v_turnos is null then
        v_dias := v_dias || jsonb_build_object('fecha', v_dia, 'turnos', 0);
        continue;
      end if;
      b := public.calcular_balance_planta(p_linea, v_turnos, 'dia');
      v_dias := v_dias || jsonb_build_object(
        'fecha', v_dia, 'turnos', cardinality(v_turnos),
        'por_aprobar', (select count(*) from public.turnos_planta where id = any (v_turnos) and estado <> 'aprobado'),
        'semaforo', b ->> 'semaforo', 'tolerancia_pct', b -> 'tolerancia_pct',
        'kwh_t', (b ->> 'kwh_t')::numeric, 'oee', public.oee_turnos(v_turnos),
        'diferencia_pct', coalesce(b ->> 'diferencia_ms_pct', b ->> 'diferencia_pct')::numeric,
        'aviso', (select a ->> 'texto' from jsonb_array_elements(b -> 'avisos') a
                   where a ->> 'tipo' in ('error_datos', 'sin_consumo', 'sin_humedad', 'sin_humedad_salida') limit 1));
      if b ->> 'semaforo' in ('verde', 'amarillo', 'rojo') then
        v_incl := v_incl || v_turnos;
      else
        v_excl := v_excl || to_jsonb(v_dia);
      end if;
    end loop;
    return jsonb_build_object('periodo', 'semana', 'linea_id', l.id, 'linea', l.nombre, 'desde', v_lunes, 'hasta', v_lunes + 6,
      'dias', v_dias, 'excluidos', v_excl,
      'oee', public.oee_turnos((select array_agg(id) from public.turnos_planta where linea_id = p_linea and fecha between v_lunes and v_lunes + 6)),
      'balance', case when cardinality(v_incl) > 0 then public.calcular_balance_planta(p_linea, v_incl, 'semana') end);
  end if;

  select array_agg(id order by abierto_en) into v_turnos
    from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;
  return jsonb_build_object('periodo', 'dia', 'linea_id', l.id, 'linea', l.nombre, 'fecha', p_fecha,
    'balance', case when v_turnos is not null then public.calcular_balance_planta(p_linea, v_turnos, 'dia') end,
    'oee', case when v_turnos is not null then public.oee_turnos(v_turnos) end,
    'turnos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'nombre', tp.nombre, 'hora_inicio', coalesce(t.hora_inicio, tp.hora_inicio), 'hora_fin', coalesce(t.hora_fin, tp.hora_fin), 'estado', t.estado,
               'registro', ua.nombre, 'aprobo', ub.nombre,
               'entradas_kg', (x.b -> 'entradas' ->> 'total_kg')::numeric,
               'descarte_kg', (x.b -> 'merma_destino' ->> 'descarte_kg')::numeric,
               'recuperado_kg', (x.b -> 'merma_destino' ->> 'recuperado_kg')::numeric,
               'envasado_kg', (x.b ->> 'envasado_kg')::numeric,
               'semaforo', x.b ->> 'semaforo',
               'oee', (public.oee_turnos(array[t.id]) ->> 'oee')::numeric,
               'diferencia_pct', coalesce(x.b ->> 'diferencia_ms_pct', x.b ->> 'diferencia_pct')::numeric)
             order by t.abierto_en)
        from public.turnos_planta t
        join public.turnos_plantilla tp on tp.id = t.turno_id
        left join public.usuarios ua on ua.id = t.abierto_por
        left join public.usuarios ub on ub.id = t.aprobado_por
        cross join lateral (select public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') as b) x
       where t.id = any (v_turnos)), '[]'));
end $$;


-- 7 · Abrir turno: solo los turnos de la línea, y guarda el horario con que se abre.
create or replace function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb,
                                   p_recibe boolean default false, p_motivo_tardio text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  v_pin jsonb;
  v_id uuid;
  v_anterior uuid;
  pl public.turnos_plantilla;
  v_inicio timestamptz;
  v_fin timestamptz;
  v_tardio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_plazo interval := public.turnos_plazo_registro();
  v_motivo text := nullif(btrim(coalesce(p_motivo_tardio, '')), '');
  v_linea text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador abren turnos.' using errcode = '42501';
  end if;
  select nombre into v_linea from public.lineas_planta where id = p_linea and activo;
  if v_linea is null then
    raise exception 'Elija una línea activa.';
  end if;
  select * into pl from public.turnos_plantilla where id = p_turno and activo;
  if pl.id is null then
    raise exception 'Elija uno de los turnos de la línea.';
  end if;
  -- Turnos por línea: solo los turnos propios de la línea o, si no tiene, los generales.
  if not exists (select 1 from public.turnos_de_linea(p_linea) x where x.id = p_turno) then
    raise exception 'Ese turno no es de esta línea. Elija uno de los turnos de %.', v_linea;
  end if;
  if v_fecha > hoy or v_fecha < hoy - 7 then
    raise exception 'La fecha del turno es de hoy o de días anteriores.';
  end if;
  v_inicio := (v_fecha + pl.hora_inicio) at time zone 'America/La_Paz';
  v_fin := ((v_fecha + case when pl.hora_fin <= pl.hora_inicio then 1 else 0 end) + pl.hora_fin) at time zone 'America/La_Paz';
  if now() < v_inicio - interval '2 hours' then
    raise exception 'El turno % del % empieza a las %: todavía no se abre.',
      lower(pl.nombre), to_char(v_fecha, 'DD/MM'), to_char(pl.hora_inicio, 'HH24:MI');
  end if;
  -- Turno atrasado: ya terminó hace más de 2 horas, o ya terminó y el formulario «Registrar turno atrasado»
  -- manda el motivo (ese formulario no muestra «Leí las novedades y recibo la línea»).
  v_tardio := now() > v_fin + interval '2 hours' or (v_motivo is not null and now() > v_fin);
  if v_tardio then
    if not (v_admin or public.tiene_perfil('produccion')) then
      raise exception 'Un turno atrasado lo registra producción o el administrador.' using errcode = '42501';
    end if;
    if not v_admin and now() > v_fin + v_plazo then
      raise exception 'El turno % del % terminó hace más de % horas: solo el administrador lo registra.',
        lower(pl.nombre), to_char(v_fecha, 'DD/MM'), extract(epoch from v_plazo)::int / 3600;
    end if;
    if coalesce(length(v_motivo), 0) < 5 then
      raise exception 'El turno % del % terminó a las %: regístrelo como turno atrasado y escriba el motivo.',
        lower(pl.nombre), to_char(v_fecha, 'DD/MM'), to_char(pl.hora_fin, 'HH24:MI');
    end if;
  end if;
  if exists (select 1 from public.partes_diarios where fecha = v_fecha and estado = 'aprobado') then
    raise exception 'El parte del % ya está aprobado: pida al administrador que lo reabra antes de abrir otro turno.', to_char(v_fecha, 'DD/MM');
  end if;
  if not v_tardio and exists (select 1 from public.turnos_planta where linea_id = p_linea and estado = 'abierto') then
    raise exception 'Esta línea ya tiene un turno abierto. Ciérrelo antes de abrir otro.';
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then
    raise exception 'Ese turno ya se registró en esta línea y fecha.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno.';
  end if;
  -- Quien abre un turno normal recibe la línea del turno anterior.
  if not v_tardio then
    v_anterior := public.turno_por_recibir(p_linea);
    if v_anterior is not null and not coalesce(p_recibe, false) then
      raise exception 'Marque «Leí las novedades y recibo la línea» para abrir el turno.';
    end if;
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  if v_tardio then
    -- Se crea cerrado y en corrección: se cargan los registros y luego «Terminar corrección».
    insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id,
                                      reabierto_en, reabierto_por, motivo_reapertura, correccion_hasta, registro_tardio,
                                      recibido_por, recibido_en, hora_inicio, hora_fin)
    values (p_linea, v_fecha, p_turno, p_jefe, v_inicio, 'cerrado', v_fin, p_jefe,
            now(), auth.uid(), left('Registro tardío: ' || v_motivo, 300), greatest(v_fin + v_plazo, now() + interval '2 hours'), true,
            p_jefe, now(), pl.hora_inicio, pl.hora_fin)
    returning id into v_id;
    insert into public.turnos_historial (turno_id, accion, motivo) values (v_id, 'corregir', left('Registro tardío: ' || v_motivo, 300));
  else
    insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin)
    values (p_linea, v_fecha, p_turno, p_jefe, pl.hora_inicio, pl.hora_fin)
    returning id into v_id;
    if v_anterior is not null then
      update public.turnos_planta set recibido_por = p_jefe, recibido_en = now() where id = v_anterior;
    end if;
  end if;
  perform public.guardar_lecturas_turno(v_id, p_linea, 'apertura', p_lecturas);
  return jsonb_build_object('estado', 'ok', 'turno_id', v_id, 'recibido', v_anterior, 'tardio', v_tardio);
end $$;


revoke execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) from public, anon;
grant execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) to authenticated;
