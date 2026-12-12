-- Reversión de 20270720000100_turnos_plazo_24h.sql: vuelve al plazo fijo de 2 horas, quita el turno
-- atrasado y «Corregir» vuelve a ser solo del administrador. Los turnos ya creados como atrasados quedan.
create or replace function public.turno_rechaza_eventos(t public.turnos_planta, p_anular boolean default false)
returns text language plpgsql stable
set search_path = public as $$
declare
  v_fin timestamptz;
  v_limite timestamptz;
begin
  if t.estado = 'aprobado' then
    return case when p_anular then 'El turno ya está aprobado: no se anulan eventos.'
                else 'El turno ya está aprobado: no admite más registros.' end;
  end if;
  -- T2a: reabierto para corregir (sigue cerrado).
  if t.estado = 'cerrado' and t.correccion_hasta > now() then
    return null;
  end if;
  if t.estado = 'cerrado' and t.cerrado_en <= now() - interval '2 hours' then
    return 'Pasaron más de 2 horas desde el cierre: pida al administrador o a gerencia que lo reabra para corregir.';
  end if;
  -- Hasta 2 horas después de la hora de fin (o de una reapertura anterior a T2a).
  v_fin := public.fin_turno_planta(t);
  v_limite := greatest(v_fin + interval '2 hours', t.reabierto_en + interval '2 hours');
  if v_fin is null or now() <= v_limite then
    return null;
  end if;
  if t.estado = 'cerrado' then
    return format('Este turno terminó a las %s: ya no admite registros. Si falta algo, pida al administrador o a gerencia que lo reabra para corregir.',
                  to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
  end if;
  return format('Este turno terminó a las %s. Ciérrelo para abrir el siguiente.',
                to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI'));
end $$;

drop function if exists public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text);
create function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb,
                                   p_recibe boolean default false)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  v_pin jsonb;
  v_id uuid;
  v_anterior uuid;
  pl public.turnos_plantilla;
  v_inicio timestamptz;
  v_fin timestamptz;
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
  if v_fecha > hoy or v_fecha < hoy - 1 then
    raise exception 'El turno es de hoy o de ayer (turno de noche).';
  end if;
  -- Solo el turno de la hora actual, con 2 horas de margen antes del inicio y después del fin.
  v_inicio := (v_fecha + pl.hora_inicio) at time zone 'America/La_Paz';
  v_fin := ((v_fecha + case when pl.hora_fin <= pl.hora_inicio then 1 else 0 end) + pl.hora_fin) at time zone 'America/La_Paz';
  if now() < v_inicio - interval '2 hours' or now() > v_fin + interval '2 hours' then
    raise exception 'El turno % del % va de % a %: no corresponde a esta hora. Elija el turno actual.',
      lower(pl.nombre), to_char(v_fecha, 'DD/MM'), to_char(pl.hora_inicio, 'HH24:MI'), to_char(pl.hora_fin, 'HH24:MI');
  end if;
  if exists (select 1 from public.partes_diarios where fecha = v_fecha and estado = 'aprobado') then
    raise exception 'El parte del % ya está aprobado: pida al administrador que lo reabra antes de abrir otro turno.', to_char(v_fecha, 'DD/MM');
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and estado = 'abierto') then
    raise exception 'Esta línea ya tiene un turno abierto. Ciérrelo antes de abrir otro.';
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then
    raise exception 'Ese turno ya se registró en esta línea y fecha.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno.';
  end if;
  -- T2a: quien abre recibe la línea del turno anterior.
  v_anterior := public.turno_por_recibir(p_linea);
  if v_anterior is not null and not coalesce(p_recibe, false) then
    raise exception 'Marque «Leí las novedades y recibo la línea» para abrir el turno.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id)
  values (p_linea, v_fecha, p_turno, p_jefe)
  returning id into v_id;
  if v_anterior is not null then
    update public.turnos_planta set recibido_por = p_jefe, recibido_en = now() where id = v_anterior;
  end if;
  perform public.guardar_lecturas_turno(v_id, p_linea, 'apertura', p_lecturas);
  return jsonb_build_object('estado', 'ok', 'turno_id', v_id, 'recibido', v_anterior);
end $$;
revoke execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean) from public, anon;
grant execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean) to authenticated;

create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador corrige un turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se corrige el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno está abierto: se corrige ahí mismo.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- Sigue cerrado (con su cierre, su firma y su lectura final); solo admite correcciones 2 horas.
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

drop function if exists public.turnos_plazo_registro();
alter table public.turnos_planta drop column if exists registro_tardio;
delete from public.configuracion where clave = 'turnos_plazo_registro_h';
