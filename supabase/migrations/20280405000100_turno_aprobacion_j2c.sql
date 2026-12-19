-- J2c (jefe de turno, 19-dic-2026): el supervisor aprueba o devuelve.
--  · devolver_turno: producción (o gerencia/administrador) devuelve un turno cerrado al jefe con una observación
--    (mín. 10 letras); el jefe tiene 12 h para corregir (devolver_turno_h) y lo entrega con «Terminar corrección».
--  · Turno registrado por el supervisor (en reemplazo del jefe): lo aprueba gerencia o el administrador, no producción.
--    Rige para turnos desde la fecha de esta migración (configuracion.jefe_turno_j2c_desde).
--  · Alarmas: turno cerrado sin aprobar a las 24 h (turno_sin_aprobar) y devuelto sin corregir en plazo
--    (turno_devuelto_vencido).
-- Requiere 20280404000100 (turnos_alarmas_fuentes). Reversión: supabase/revertir/20280405000100_turno_aprobacion_j2c.sql

alter table public.turnos_planta
  add column if not exists devuelto_en timestamptz,
  add column if not exists devuelto_por uuid references public.usuarios (id) on delete set null,
  add column if not exists observacion_devolucion text
    check (observacion_devolucion is null or length(btrim(observacion_devolucion)) between 10 and 500);
comment on column public.turnos_planta.devuelto_en is 'J2c: el supervisor devolvió el turno al jefe para corregir (última vez).';

alter table public.turnos_historial drop constraint turnos_historial_accion_check;
alter table public.turnos_historial add constraint turnos_historial_accion_check
  check (accion in ('aprobado', 'aprobado_con_motivo', 'corregir', 'terminar_correccion', 'devuelto'));

insert into public.configuracion (clave, valor) values
  ('jefe_turno_j2c_desde', to_jsonb(to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD')))
on conflict (clave) do nothing;

-- ¿Lo registró el supervisor? Lo abrió una cuenta de producción sin perfil planta, o firmó un trabajador «supervisor».
create or replace function public.turno_por_supervisor(p_turno uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.turnos_planta t
     where t.id = p_turno
       and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j2c_desde'), date '2999-01-01')
       and (exists (select 1 from public.usuarios u where u.id = t.abierto_por
                     and 'produccion' = any (u.perfiles) and not ('planta' = any (u.perfiles)))
            or exists (select 1 from public.trabajadores w where w.jefe_turno_id = t.jefe_apertura_id and w.categoria = 'supervisor'))
  )
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Devolver al jefe con observación: queda «en corrección» 12 h (el jefe corrige y pulsa «Terminar corrección»).
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.devolver_turno(p_turno uuid, p_observacion text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_obs text := btrim(coalesce(p_observacion, ''));
  v_hasta timestamptz := now() + make_interval(hours => public.config_entero('devolver_turno_h', 12));
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción, gerencia o el administrador devuelven turnos.' using errcode = '42501';
  end if;
  if length(v_obs) < 10 then raise exception 'Escriba la observación para el jefe (al menos 10 letras).'; end if;
  if length(v_obs) > 500 then raise exception 'La observación va hasta 500 letras.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: el jefe lo corrige ahí mismo.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado: solo el administrador lo corrige (Corregir).'; end if;
  if coalesce(t.correccion_hasta > now(), false) then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  update public.turnos_planta
     set correccion_hasta = v_hasta, devuelto_en = now(), devuelto_por = auth.uid(), observacion_devolucion = left(v_obs, 500)
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo) values (t.id, 'devuelto', left(v_obs, 300));
  return jsonb_build_object('estado', 'ok', 'hasta', v_hasta);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- aprobar_turno: igual que en producción (20280217000100 y siguientes) + gerencia aprueba lo del supervisor.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  d jsonb;
  r jsonb;
  v_fuera boolean;
  v_rend boolean;
  a jsonb;
  v_alerta boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_propio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_gerencia boolean := public.tiene_perfil('gerencia');
  v_super boolean;
  v_rojas jsonb;
  v_bloquea text;
begin
  if not (v_admin or public.tiene_perfil('produccion') or v_gerencia) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- J2c: lo que registró el supervisor en reemplazo del jefe lo aprueba gerencia (o el administrador).
  v_super := public.turno_por_supervisor(t.id);
  if v_super and not (v_admin or v_gerencia) then
    raise exception 'Este turno lo registró el supervisor: lo aprueba gerencia.' using errcode = '42501';
  end if;
  if not v_super and not v_admin and not public.tiene_perfil('produccion') then
    raise exception 'Gerencia aprueba solo los turnos que registró el supervisor; este lo aprueba producción.' using errcode = '42501';
  end if;
  -- Turnos · E1: en una línea con cierre del día, los turnos se aprueban juntos con el cierre.
  if public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Este turno se aprueba junto con el Cierre del día del %.', to_char(t.fecha, 'DD/MM');
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- Encargo B: alertas rojas con su bloqueo encendido. No aprueba nadie, tampoco el administrador ni con motivo.
  v_rojas := public.alertas_rojas_turno_interna(t.id);
  select string_agg(x ->> 'texto', '; ') into v_bloquea from jsonb_array_elements(v_rojas) x where (x ->> 'bloquea')::boolean;
  if v_bloquea is not null then
    raise exception 'No se puede aprobar: %. Corrija el turno (Corregir) y vuelva a revisarlo.', v_bloquea;
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  -- Turnos · E0: el ADMINISTRADOR sí puede aprobar lo que registró, con motivo (queda en el historial).
  v_propio := public.registro_turno(t.id);
  if v_propio and not v_admin then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: con el control encendido, ni el administrador aprueba lo que registró.
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este turno: lo aprueba otra persona.' using errcode = '42501';
  end if;
  -- Encargo B: la aprobación propia, solo sin alertas rojas (interruptor aprobacion_propia_sin_rojas).
  if v_propio and jsonb_array_length(v_rojas) > 0 and public.control_activo('aprobacion_propia_sin_rojas') then
    raise exception 'Usted registró este turno y tiene alertas rojas: corríjalo o pida que lo apruebe otra persona.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este turno: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  r := public.rendimiento_turno(t.id);
  v_rend := coalesce((r ->> 'pide_motivo')::boolean, false);
  if v_rend and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', r ->> 'aviso';
  end if;
  -- Fase 2 y encargo B: alertas con su control encendido y alertas rojas que no bloquean piden motivo.
  a := public.alertas_turno(t.id);
  v_alerta := coalesce((a ->> 'pide_motivo')::boolean, false);
  if v_alerta and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', a ->> 'texto';
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera or v_rend or v_alerta,
         motivo_aprobacion = case when v_fuera or v_rend or v_alerta or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_rend or v_alerta or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_rend or v_alerta or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end
            || case when v_alerta then 'Alertas: ' || (a ->> 'texto') || '. ' else '' end
            || case when v_rend then 'Rendimiento ' || coalesce(public.pct_texto((r ->> 'rendimiento_pct')::numeric), 'sin dato') || ': ' else '' end
            || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Alarmas de turnos: J2b (envasado sin registro) + J2c (sin aprobar a las 24 h, devuelto sin corregir).
-- ---------------------------------------------------------------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('turno_sin_aprobar', 'Turno sin aprobar a las 24 h', 'decidir', 'produccion', '{produccion,gerencia}', 'origen', null, true, 41),
  ('turno_devuelto_vencido', 'Turno devuelto sin corregir', 'decidir', 'produccion', '{produccion}', 'origen', null, true, 42)
on conflict (tipo) do nothing;

create or replace function public.turnos_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path = public, pg_temp as $$
  select 'envasado_sin_registro', t.id::text || ':' || floor(extract(epoch from x.ultimo))::bigint::text,
         'Sin registrar envasado · ' || l.nombre,
         coalesce(p.nombre, 'Turno') || ' · último registro ' || to_char(x.ultimo at time zone 'America/La_Paz', 'HH24:MI')
           || coalesce(' · jefe ' || j.nombre, '') || '. ¿La línea está parada? Registre la parada o el envasado.',
         null::text, '/planta/' || t.id, x.ultimo + make_interval(mins => public.config_entero('envasado_sin_registro_min', 150)),
         jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
    left join public.jefes_turno j on j.id = t.jefe_apertura_id
   cross join lateral (
     select greatest(coalesce(t.marcha_desde, t.abierto_en),
                     coalesce((select max(coalesce(e.ocurrido_en, e.registrado_en)) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null), t.abierto_en),
                     coalesce((select max(e.parada_fin) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null), t.abierto_en)) as ultimo
   ) x
   where t.estado = 'abierto' and coalesce(l.registro_produccion, 'pesado') <> 'estimado'
     and t.abierto_en > now() - interval '24 hours'
     and x.ultimo < now() - make_interval(mins => public.config_entero('envasado_sin_registro_min', 150))
     and not exists (select 1 from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'parada'
                        and e.anulado_en is null and e.parada_fin is null)
     and not exists (select 1 from public.iot_paradas ip join public.equipos_planta q on q.id = ip.equipo_id
                      where q.linea_id = t.linea_id and ip.fin is null)
  union all
  -- J2c: cerrado y sin aprobar 24 h después del cierre (fuera de corrección; las líneas con cierre del día se aprueban ahí).
  select 'turno_sin_aprobar', t.id::text,
         'Turno sin aprobar · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Cerró ' || to_char(t.cerrado_en at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || case when public.turno_por_supervisor(t.id) then ' · lo registró el supervisor: lo aprueba gerencia' else '' end
           || case when t.cierre_tardio then ' · cierre tardío' else '' end,
         null::text, '/produccion/turnos/' || t.id, t.cerrado_en + interval '24 hours', jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.cerrado_en < now() - interval '24 hours' and t.cerrado_en > now() - interval '15 days'
     and not coalesce(t.correccion_hasta > now(), false)
     and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j2c_desde'), date '2999-01-01')
     and not public.linea_cierre_dia(t.linea_id, t.fecha)
  union all
  -- J2c: devuelto al jefe y venció el plazo sin «Terminar corrección».
  select 'turno_devuelto_vencido', t.id::text || ':' || floor(extract(epoch from t.devuelto_en))::bigint::text,
         'Turno devuelto sin corregir · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Devuelto ' || to_char(t.devuelto_en at time zone 'America/La_Paz', 'DD/MM HH24:MI') || ': «' || t.observacion_devolucion || '»',
         null::text, '/produccion/turnos/' || t.id, t.correccion_hasta, jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.devuelto_en is not null and t.correccion_hasta <= now()
     and t.devuelto_en > now() - interval '15 days'
     and not exists (select 1 from public.turnos_historial h where h.turno_id = t.id and h.accion = 'terminar_correccion'
                       and h.creado_en >= t.devuelto_en)
$$;

revoke all on function public.turnos_alarmas_fuentes(boolean) from public, anon, authenticated;
revoke execute on function public.turno_por_supervisor(uuid) from public, anon;
grant execute on function public.turno_por_supervisor(uuid) to authenticated;
revoke execute on function public.devolver_turno(uuid, text), public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.devolver_turno(uuid, text), public.aprobar_turno(uuid, text) to authenticated;
