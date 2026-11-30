-- Reversión de 20270110000100_avisos_despacho.sql (app de choferes A4: avisos de despacho).
-- registrar_posiciones_v2 vuelve a la versión de 20270105000100_salud_telefono.sql.
-- Se pierden los avisos guardados (texto, recibido y entendido).
set search_path = public, extensions;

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

drop trigger if exists misiones_aviso_destino on public.misiones;
drop trigger if exists tramos_aviso_transbordo on public.tramos;
drop function if exists public.trg_aviso_cambio_destino();
drop function if exists public.trg_aviso_cambio_transbordo();
drop function if exists public.enviar_aviso_chofer(uuid, text);
drop function if exists public.marcar_avisos(uuid, uuid[], uuid[]);
drop table if exists public.avisos_chofer;
