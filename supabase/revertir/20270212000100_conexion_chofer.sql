-- Reversión de 20270212000100_conexion_chofer.sql (alertas de conexión del chofer, E1).
-- Vuelve registrar_posiciones_v2 como en A4 (20270110000100_avisos_despacho) y quita columnas, funciones, tarea y configuración.
-- Las incidencias «sin_contacto» ya registradas quedan en el historial.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'sin-contacto-15-min';
  end if;
end
$cron$;
drop function if exists public.revisar_sin_contacto();
drop function if exists public.fijar_minutos_sin_contacto(integer, integer);
delete from public.configuracion where clave in ('sin_contacto_aviso_min', 'sin_contacto_alerta_min');

create or replace function public.registrar_posiciones_v2(p_asignacion uuid, p_lote jsonb, p_meta jsonb default null)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  respuesta jsonb;
  version text;
  bateria numeric;
begin
  -- Mismas reglas de acceso, privacidad y validación que la función original.
  respuesta := public.registrar_posiciones(p_asignacion, p_lote);

  -- Estado del teléfono: solo del teléfono vigente del viaje y mientras el viaje sigue abierto.
  if jsonb_typeof(p_meta) = 'object' and (respuesta ->> 'rastrear')::boolean
     and (public.invitacion_de_sesion(p_asignacion)).id is not null then
    version := left(nullif(btrim(p_meta ->> 'v'), ''), 40);
    bateria := case when jsonb_typeof(p_meta -> 'bat') = 'number' then (p_meta ->> 'bat')::numeric end;
    update public.asignaciones
       set tel_version = coalesce(version, tel_version),
           tel_bateria = case when bateria between 0 and 100 then round(bateria)::smallint else tel_bateria end,
           tel_cargando = case when jsonb_typeof(p_meta -> 'carga') = 'boolean' then (p_meta ->> 'carga')::boolean else tel_cargando end,
           tel_gps = case when jsonb_typeof(p_meta -> 'gps') = 'boolean' then (p_meta ->> 'gps')::boolean else tel_gps end,
           tel_permiso = case when jsonb_typeof(p_meta -> 'perm') = 'boolean' then (p_meta ->> 'perm')::boolean else tel_permiso end,
           tel_estado_en = now()
     where id = p_asignacion;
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

alter table public.asignaciones
  drop column if exists tel_lote_puntos,
  drop column if exists tel_lote_desde,
  drop column if exists tel_pendientes,
  drop column if exists tel_ahorro,
  drop column if exists tel_datos;
