-- Reversión de 20280425000100_seguimiento_camiones.sql. Se detiene si ya hay contactos registrados: son historia de la
-- operación. Para revertir igual, copie antes las tres tablas seguimiento_* a un esquema de respaldo y vacíelas.
do $$
declare
  v_def text := pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure);
begin
  if to_regclass('public.seguimiento_contactos') is not null then
    if exists (select 1 from public.seguimiento_contactos) or exists (select 1 from public.seguimiento_historial) then
      raise exception 'Hay seguimiento registrado: respalde y vacíe seguimiento_contactos, seguimiento_historial y seguimiento_camion antes de revertir.';
    end if;
  end if;
  v_def := replace(v_def, ' and not (f.tipo in (''sin_contacto'', ''sin_contacto_aviso'') and public.seguimiento_es_manual(f.ref_id))', '');
  v_def := replace(v_def, ' union all select sg.* from public.seguimiento_alarmas_fuentes(p_todas) sg', '');
  execute v_def;
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

delete from public.alarma_eventos e using public.alarmas a
 where a.id = e.alarma_id and a.tipo in ('camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.alarmas where tipo in ('camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.alarma_tipos where tipo in ('camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.configuracion where clave in ('seguimiento_sin_app_min', 'seguimiento_sin_gps_min', 'seguimiento_verificar_h', 'seguimiento_escalar_h');

drop function if exists public.seguimiento_alarmas_fuentes(boolean);
drop function if exists public.seguimiento_es_manual(text);
drop function if exists public.fijar_plazos_seguimiento(integer, integer, integer, integer);
drop function if exists public.seguimiento_manual(uuid, boolean, text, timestamptz);
drop function if exists public.seguimiento_asignar(uuid, uuid, timestamptz);
drop function if exists public.seguimiento_anular_contacto(uuid, text);
drop function if exists public.seguimiento_registrar_contacto(uuid, timestamptz, text, text, text, text, text, timestamptz);
drop function if exists public.seguimiento_exigir(uuid);
drop function if exists public.seguimiento_responsables();
drop function if exists public.seguimiento_contactos_mision(uuid);
drop function if exists public.seguimiento_camiones(uuid);
drop function if exists public.seguimiento_base();
drop table if exists public.seguimiento_historial;
drop table if exists public.seguimiento_contactos;
drop table if exists public.seguimiento_camion;
