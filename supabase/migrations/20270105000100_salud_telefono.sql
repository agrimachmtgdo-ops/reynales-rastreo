-- =============================================================================
-- App de choferes · Entrega A1: salud del teléfono y versión de la app
-- (plan «Mejoras de la app de choferes» v2, aprobado por Ronald el 2026-11-29)
--
--  * registrar_posiciones_v2(asignación, lote, meta): la app 0.2.0 envía junto a cada
--    lote un campo aparte con su versión, batería, si está cargando, si el GPS está
--    encendido y si tiene el permiso de ubicación. El lote no cambia de formato (un
--    séptimo campo haría descartar los puntos) y la función anterior sigue igual para
--    los teléfonos con la 0.1.9.
--  * El último estado del teléfono queda en el camión (tel_*), para que despacho sepa
--    si un camión «sin señal» se quedó sin batería, apagó el GPS o tiene la app vieja.
--  * La respuesta agrega la versión mínima y si hay una actualización crítica
--    (claves app_chofer_version_minima y app_chofer_actualizacion_critica de
--    configuracion), para que la app se actualice también con datos móviles.
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270105000100_salud_telefono.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.asignaciones
  add column tel_version   text check (tel_version is null or length(tel_version) <= 40),
  add column tel_bateria   smallint check (tel_bateria is null or tel_bateria between 0 and 100),
  add column tel_cargando  boolean,
  add column tel_gps       boolean,
  add column tel_permiso   boolean,
  add column tel_estado_en timestamptz;
comment on column public.asignaciones.tel_version is 'Versión de la app del chofer en el último envío (app 0.2.0 o posterior).';
comment on column public.asignaciones.tel_bateria is 'Batería del teléfono del chofer (%) en el último envío.';
comment on column public.asignaciones.tel_estado_en is 'Cuándo llegó el último estado del teléfono (versión, batería, GPS y permiso).';

insert into public.configuracion (clave, valor) values
  ('app_chofer_version_minima', '"0.1.9"'::jsonb),
  ('app_chofer_actualizacion_critica', 'false'::jsonb)
on conflict (clave) do nothing;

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
    'version_minima', coalesce((select valor #>> '{}' from public.configuracion where clave = 'app_chofer_version_minima'), '0.1.9'),
    'actualizacion_critica', coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'app_chofer_actualizacion_critica'), false)
  );
end $$;

revoke execute on function public.registrar_posiciones_v2(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.registrar_posiciones_v2(uuid, jsonb, jsonb) to authenticated;
