-- Alertas de conexión del chofer · Entrega E1 (plan aprobado 2026-12-03, caso MSN-P3698QVE).
-- Para que despacho distinga «zona sin cobertura» de «teléfono apagado o app cerrada»:
--  * Cada envío guarda cuántos puntos llegaron atrasados y desde qué hora (el teléfono
--    estuvo sin señal pero siguió registrando). No requiere cambios en la app.
--  * Desde la app E2 también llegan: puntos que quedaron en cola, ahorro de batería
--    activo y si el teléfono tenía datos móviles.
--  * A las 4 h sin contacto (ajustable) se registra una incidencia «sin_contacto» en el
--    historial del camión; una sola vez por cada silencio.
-- Reversión: supabase/revertir/20270212000100_conexion_chofer.sql
set search_path = public, extensions;

alter table public.asignaciones
  add column if not exists tel_lote_puntos integer check (tel_lote_puntos is null or tel_lote_puntos >= 0),
  add column if not exists tel_lote_desde  timestamptz,
  add column if not exists tel_pendientes  integer check (tel_pendientes is null or tel_pendientes >= 0),
  add column if not exists tel_ahorro      boolean,
  add column if not exists tel_datos       boolean;
comment on column public.asignaciones.tel_lote_puntos is 'Puntos que llegaron en el último envío (sumados si el teléfono mandó varios lotes seguidos).';
comment on column public.asignaciones.tel_lote_desde is 'Hora del punto más antiguo del último envío: si es mucho anterior a tel_estado_en, el teléfono estuvo sin señal registrando.';
comment on column public.asignaciones.tel_pendientes is 'Puntos que el teléfono todavía tenía sin enviar (app E2 o posterior).';
comment on column public.asignaciones.tel_ahorro is 'true = el ahorro de batería de Android estaba activo para la app (puede cerrarla).';
comment on column public.asignaciones.tel_datos is 'false = el teléfono no tenía conexión a internet al revisar.';

insert into public.configuracion (clave, valor) values
  ('sin_contacto_aviso_min', '120'::jsonb),
  ('sin_contacto_alerta_min', '240'::jsonb)
on conflict (clave) do nothing;

create or replace function public.registrar_posiciones_v2(p_asignacion uuid, p_lote jsonb, p_meta jsonb default null)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  respuesta jsonb;
  version text;
  bateria numeric;
  pendientes numeric;
  v_puntos integer;
  v_desde timestamptz;
begin
  -- Mismas reglas de acceso, privacidad y validación que la función original.
  respuesta := public.registrar_posiciones(p_asignacion, p_lote);

  -- Estado del teléfono: solo del teléfono vigente del viaje y mientras el viaje sigue abierto.
  if (respuesta ->> 'rastrear')::boolean and (public.invitacion_de_sesion(p_asignacion)).id is not null then
    -- Puntos del lote (mismo formato que registrar_posiciones: [t en segundos, lat, lon, kmh, prec, simulada]).
    select count(*), min(to_timestamp(floor((e ->> 0)::numeric)::bigint))
      into v_puntos, v_desde
      from jsonb_array_elements(case when jsonb_typeof(p_lote) = 'array' then p_lote else '[]'::jsonb end) e
     where jsonb_typeof(e) = 'array' and jsonb_typeof(e -> 0) = 'number' and abs((e ->> 0)::numeric) < 1e11;

    if jsonb_typeof(p_meta) = 'object' then
      version := left(nullif(btrim(p_meta ->> 'v'), ''), 40);
      bateria := case when jsonb_typeof(p_meta -> 'bat') = 'number' then (p_meta ->> 'bat')::numeric end;
      pendientes := case when jsonb_typeof(p_meta -> 'cola') = 'number' then (p_meta ->> 'cola')::numeric end;
      update public.asignaciones
         set tel_version = coalesce(version, tel_version),
             tel_bateria = case when bateria between 0 and 100 then round(bateria)::smallint else tel_bateria end,
             tel_cargando = case when jsonb_typeof(p_meta -> 'carga') = 'boolean' then (p_meta ->> 'carga')::boolean else tel_cargando end,
             tel_gps = case when jsonb_typeof(p_meta -> 'gps') = 'boolean' then (p_meta ->> 'gps')::boolean else tel_gps end,
             tel_permiso = case when jsonb_typeof(p_meta -> 'perm') = 'boolean' then (p_meta ->> 'perm')::boolean else tel_permiso end,
             tel_pendientes = case when pendientes between 0 and 1e6 then round(pendientes)::integer else tel_pendientes end,
             tel_ahorro = case when jsonb_typeof(p_meta -> 'ahorro') = 'boolean' then (p_meta ->> 'ahorro')::boolean else tel_ahorro end,
             tel_datos = case when jsonb_typeof(p_meta -> 'red') = 'boolean' then (p_meta ->> 'red')::boolean else tel_datos end,
             tel_estado_en = now()
       where id = p_asignacion;
    end if;

    -- Lote con puntos: se guarda cuántos y desde cuándo. Los lotes del mismo envío
    -- (llegan seguidos, en menos de 2 minutos) se suman.
    if v_puntos > 0 then
      update public.asignaciones
         set tel_lote_puntos = v_puntos + case when tel_estado_en > now() - interval '2 minutes' and tel_lote_puntos is not null
                                                 and tel_lote_desde is not null then tel_lote_puntos else 0 end,
             tel_lote_desde = case when tel_estado_en > now() - interval '2 minutes' and tel_lote_desde is not null
                                   then least(tel_lote_desde, v_desde) else v_desde end,
             tel_estado_en = now()
       where id = p_asignacion;
    end if;
  end if;

  return respuesta || jsonb_build_object(
    -- A4: avisos de despacho que el teléfono todavía no confirmó (se repiten hasta que confirme).
    'avisos', case when (public.invitacion_de_sesion(p_asignacion)).id is not null then
      (select coalesce(jsonb_agg(jsonb_build_object('id', av.id, 'texto', av.texto, 'creado_en', av.creado_en) order by av.creado_en), '[]'::jsonb)
         from public.avisos_chofer av
        where av.asignacion_id = p_asignacion and av.recibido_en is null and av.creado_en > now() - interval '3 days')
      else '[]'::jsonb end,
    'version_minima', coalesce((select valor #>> '{}' from public.configuracion where clave = 'app_chofer_version_minima'), '0.1.9'),
    'actualizacion_critica', coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'app_chofer_actualizacion_critica'), false)
  );
end $$;

revoke execute on function public.registrar_posiciones_v2(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.registrar_posiciones_v2(uuid, jsonb, jsonb) to authenticated;

-- Incidencia «sin_contacto»: camiones en viaje sin contacto del teléfono hace más de
-- sin_contacto_alerta_min. El último contacto es el más reciente entre el último punto GPS
-- y el último envío del teléfono. Una sola incidencia por silencio (se identifica por su «desde»).
create or replace function public.revisar_sin_contacto()
returns integer language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_min integer := public.config_entero('sin_contacto_alerta_min', 240);
  n integer;
begin
  with candidatos as (
    select a.id, greatest(a.ultima_senal, a.tel_estado_en) as contacto
      from public.asignaciones a
     where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
       and greatest(a.ultima_senal, a.tel_estado_en) is not null
       and greatest(a.ultima_senal, a.tel_estado_en) < now() - make_interval(mins => v_min)
  ), nuevos as (
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    select c.id, 'incidencia', 'sistema', now(),
           jsonb_build_object('motivo', 'sin_contacto', 'desde', c.contacto,
                              'minutos', round(extract(epoch from now() - c.contacto) / 60))
      from candidatos c
     where not exists (select 1 from public.eventos e
                        where e.asignacion_id = c.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'sin_contacto' and e.ocurrido_en >= c.contacto)
    returning 1
  )
  select count(*) into n from nuevos;
  return n;
end $$;
revoke all on function public.revisar_sin_contacto() from public, anon, authenticated;

-- Fijar los minutos de aviso (amarillo) y alerta (rojo, con incidencia). Solo administrador.
create or replace function public.fijar_minutos_sin_contacto(p_aviso integer, p_alerta integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia estos tiempos';
  end if;
  if p_aviso is null or p_alerta is null or p_aviso < 30 or p_alerta <= p_aviso or p_alerta > 2880 then
    raise exception 'El aviso debe ser de 30 minutos o más y la alerta mayor que el aviso (máximo 48 h)';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('sin_contacto_aviso_min', to_jsonb(p_aviso), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  insert into public.configuracion (clave, valor, actualizado_en) values ('sin_contacto_alerta_min', to_jsonb(p_alerta), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;
revoke all on function public.fijar_minutos_sin_contacto(integer, integer) from public, anon;
grant execute on function public.fijar_minutos_sin_contacto(integer, integer) to authenticated;

-- Cada 15 minutos (solo donde existe pg_cron: Supabase).
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'sin-contacto-15-min';
    perform cron.schedule('sin-contacto-15-min', '*/15 * * * *', 'select public.revisar_sin_contacto()');
  end if;
end
$cron$;
