-- Turnos: plazo de registro configurable (24 h por defecto), turno atrasado con motivo
-- y «Corregir» para producción dentro del plazo. Pedido de Ronald 2026-12-10.
--  1 · Clave turnos_plazo_registro_h = 24 (horas después del fin del turno).
--  2 · turnos_planta.registro_tardio.
--  3 · turno_rechaza_eventos: un turno abierto acepta registros hasta fin + plazo (antes 2 h).
--  4 · abrir_turno: turno que ya terminó (más de 2 h) = «registro tardío»: exige motivo, se crea
--      cerrado y en corrección hasta fin + plazo, ya recibido (no queda «por recibir»), no bloquea la línea
--      ni pide recibir la línea.
--      Producción dentro del plazo; el administrador hasta 7 días.
--  5 · reabrir_turno: producción corrige un turno cerrado (no aprobado) dentro del plazo;
--      el administrador, siempre.
-- Reversión: supabase/revertir/20270720000100_turnos_plazo_24h.sql

-- 1 · Plazo en configuración.
insert into public.configuracion (clave, valor) values ('turnos_plazo_registro_h', '24'::jsonb)
on conflict (clave) do nothing;

create or replace function public.turnos_plazo_registro()
returns interval
language sql stable security definer set search_path = public
as $$
  select make_interval(hours => greatest(2, least(72, public.config_numero('turnos_plazo_registro_h', 24)))::int)
$$;
revoke execute on function public.turnos_plazo_registro() from public, anon;
grant execute on function public.turnos_plazo_registro() to authenticated;

-- 2 · Marca de turno atrasado.
alter table public.turnos_planta add column if not exists registro_tardio boolean not null default false;

-- 3 · Ventana de registros.
create or replace function public.turno_rechaza_eventos(t public.turnos_planta, p_anular boolean default false)
returns text
language plpgsql
stable
set search_path = public
as $$
declare
  v_fin timestamptz;
  v_limite timestamptz;
  v_plazo interval := public.turnos_plazo_registro();
begin
  if t.estado = 'aprobado' then
    return case when p_anular then 'El turno ya está aprobado: no se anulan eventos.'
                else 'El turno ya está aprobado: no admite más registros.' end;
  end if;
  -- Reabierto para corregir (sigue cerrado).
  if t.estado = 'cerrado' and t.correccion_hasta > now() then
    return null;
  end if;
  if t.estado = 'cerrado' and t.cerrado_en <= now() - interval '2 hours' then
    return 'Pasaron más de 2 horas desde el cierre: use «Corregir» (con motivo) para cambiarlo.';
  end if;
  -- Hasta el plazo (24 h por defecto) después de la hora de fin, o 2 h después de una reapertura antigua.
  v_fin := public.fin_turno_planta(t);
  v_limite := greatest(v_fin + v_plazo, t.reabierto_en + interval '2 hours');
  if v_fin is null or now() <= v_limite then
    return null;
  end if;
  if t.estado = 'cerrado' then
    return format('Este turno terminó a las %s y pasó el plazo de registros. Si falta algo, pida al administrador que lo corrija.',
                  to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
  end if;
  return format('Este turno terminó a las %s y pasó el plazo de registros. Ciérrelo para abrir el siguiente.',
                to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
end $$;

-- 4 · Abrir turno (con turno atrasado).
drop function if exists public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean);
create function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb,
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
  -- Turno atrasado: ya terminó hace más de 2 horas.
  v_tardio := now() > v_fin + interval '2 hours';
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

-- 5 · Corregir: producción dentro del plazo (turno cerrado, sin aprobar); el administrador siempre.
create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  t public.turnos_planta;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_plazo interval := public.turnos_plazo_registro();
begin
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo el administrador corrige un turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se corrige el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno está abierto: se corrige ahí mismo.'; end if;
  if not v_admin then
    if t.estado = 'aprobado' then
      raise exception 'El turno ya está aprobado: solo el administrador lo corrige.' using errcode = '42501';
    end if;
    if now() > public.fin_turno_planta(t) + v_plazo then
      raise exception 'Pasaron más de % horas desde el fin del turno: solo el administrador lo corrige.',
        extract(epoch from v_plazo)::int / 3600 using errcode = '42501';
    end if;
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- Sigue cerrado (con su cierre, su firma y su lectura final); admite correcciones 2 horas.
  update public.turnos_planta
     set estado = 'cerrado', aprobado_en = null, aprobado_por = null,
         motivo_aprobacion = null, aprobado_fuera_tolerancia = false,
         correccion_hasta = now() + interval '2 hours',
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = left(btrim(p_motivo), 300)
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo) values (t.id, 'corregir', left(btrim(p_motivo), 300));
  -- Si el día ya tenía el parte aprobado, el parte pasa a «reabierto» (la copia queda en el historial).
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', aprobado_en, 'aprobado_por', aprobado_por,
                        'novedades', to_jsonb(novedades), 'copia', copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(),
                        'motivo', left('Se reabrió un turno: ' || btrim(p_motivo), 300))
   where fecha = t.fecha and estado = 'aprobado';
end $$;
