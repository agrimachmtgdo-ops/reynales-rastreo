-- Turno atrasado sin la casilla «recibo la línea» (pedido de Ronald, 10/12/2026).
--
-- Caso real: a las 19:47 el formulario «Registrar turno atrasado» de la Tarde 10/12 (terminó 19:00) respondía
-- «Marque “Leí las novedades y recibo la línea”», casilla que ese formulario no muestra: la base solo tomaba
-- como atrasado un turno terminado hace más de 2 horas y lo trataba como apertura normal.
-- Ahora: si llega el motivo y el turno ya terminó, es registro tardío (no recibe la línea, queda en corrección).
-- Sin motivo, todo sigue igual. Solo cambia abrir_turno; reversión en supabase/revertir.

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
