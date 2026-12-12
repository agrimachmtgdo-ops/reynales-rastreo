-- Reversión de 20270815000100_turnos_por_linea.sql (turnos propios por línea).
-- Vuelve a turnos únicos para toda la planta. Se detiene, sin cambiar nada, si:
--  · algún turno de Catálogos → Planta → Turnos tiene línea (páselo a «Todas las líneas» o desactívelo y bórrelo);
--  · dos turnos tienen el mismo nombre (renombre uno);
--  · algún turno registrado tiene un horario distinto del de su plantilla (revertir le cambiaría el horario hacia atrás).

do $$
declare
  v text;
begin
  select string_agg(nombre, ', ' order by nombre) into v from public.turnos_plantilla where linea_id is not null;
  if v is not null then
    raise exception 'No se revierte: estos turnos tienen línea (%). Páselos a «Todas las líneas» antes de revertir.', v;
  end if;
  select string_agg(nombre, ', ') into v from (
    select nombre from public.turnos_plantilla group by nombre having count(*) > 1) d;
  if v is not null then
    raise exception 'No se revierte: hay turnos con el mismo nombre (%). Renombre uno antes de revertir.', v;
  end if;
  select count(*)::text into v from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id
   where (t.hora_inicio, t.hora_fin) is distinct from (p.hora_inicio, p.hora_fin);
  if v <> '0' then
    raise exception 'No se revierte: % turno(s) registrado(s) tienen un horario distinto del de su plantilla; revertir les cambiaría el horario.', v;
  end if;
end $$;

-- Funciones como estaban (abrir_turno de 20270724000100, fin_turno_planta de 20270417000100, balance_oficial de 20270429000100).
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
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador abren turnos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea and activo) then
    raise exception 'Elija una línea activa.';
  end if;
  select * into pl from public.turnos_plantilla where id = p_turno and activo;
  if pl.id is null then
    raise exception 'Elija el turno (mañana, tarde o noche).';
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
                                      recibido_por, recibido_en)
    values (p_linea, v_fecha, p_turno, p_jefe, v_inicio, 'cerrado', v_fin, p_jefe,
            now(), auth.uid(), left('Registro tardío: ' || v_motivo, 300), greatest(v_fin + v_plazo, now() + interval '2 hours'), true,
            p_jefe, now())
    returning id into v_id;
    insert into public.turnos_historial (turno_id, accion, motivo) values (v_id, 'corregir', left('Registro tardío: ' || v_motivo, 300));
  else
    insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id)
    values (p_linea, v_fecha, p_turno, p_jefe)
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

-- ---------------------------------------------------------------------------
create or replace function public.fin_turno_planta(t public.turnos_planta)
returns timestamptz language sql stable
set search_path = public as $$
  select ((t.fecha + case when p.hora_fin <= p.hora_inicio then 1 else 0 end) + p.hora_fin) at time zone 'America/La_Paz'
    from public.turnos_plantilla p where p.id = t.turno_id
$$;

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
               'id', t.id, 'nombre', tp.nombre, 'hora_inicio', tp.hora_inicio, 'hora_fin', tp.hora_fin, 'estado', t.estado,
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


drop trigger turnos_planta_horario on public.turnos_planta;
drop function public.turno_planta_horario();
alter table public.turnos_planta drop column hora_inicio, drop column hora_fin;

drop function public.turnos_de_linea(uuid);
drop trigger turnos_plantilla_validar on public.turnos_plantilla;
drop function public.validar_turno_plantilla();
drop function public.turno_minutos(time, time);

drop index public.turnos_plantilla_nombre_linea;
alter table public.turnos_plantilla add constraint turnos_plantilla_nombre_key unique (nombre);
drop index public.turnos_plantilla_linea;
alter table public.turnos_plantilla drop column linea_id;
