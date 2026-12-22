-- Reversión de 20280425000100_seguimiento_camiones.sql. Se detiene si ya hay contactos registrados: son historia de la
-- operación. Para revertir igual, copie antes las tres tablas seguimiento_* a un esquema de respaldo y vacíelas.
do $$
declare
  v_def text := pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure);
begin
  if to_regclass('public.seguimiento_contactos') is not null then
    if exists (select 1 from public.seguimiento_contactos) or exists (select 1 from public.seguimiento_historial) then
      raise exception 'Hay seguimiento registrado: respalde y vacíe seguimiento_contactos, seguimiento_historial, seguimiento_excepciones y seguimiento_camion antes de revertir.';
    end if;
  end if;
  v_def := replace(v_def, ' and not (f.tipo in (''sin_contacto'', ''sin_contacto_aviso'') and public.seguimiento_exceptuado(f.ref_id))', '');
  v_def := replace(v_def, ' union all select sg.* from public.seguimiento_alarmas_fuentes(p_todas) sg', '');
  execute v_def;
  v_def := pg_get_functiondef('public.porteria_camiones(text)'::regprocedure);
  v_def := replace(v_def, '((a.fin_carga is not null or a.liberado_en is not null) and public.seguimiento_app_lista(a.id)) as lista', '(a.fin_carga is not null or a.liberado_en is not null) as lista');
  v_def := replace(v_def, ', case when not public.seguimiento_app_lista(a.id) then ''Aplicación del chofer sin verificar'' end', '');
  execute v_def;
  v_def := pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure);
  v_def := replace(v_def, ' perform public.seguimiento_salida_sin_app(a.id, p_motivo);', '');
  execute v_def;
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

delete from public.alarma_eventos e using public.alarmas a
 where a.id = e.alarma_id and a.tipo in ('camion_por_salir_sin_app', 'excepcion_por_autorizar', 'camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.alarmas where tipo in ('camion_por_salir_sin_app', 'excepcion_por_autorizar', 'camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.alarma_tipos where tipo in ('camion_por_salir_sin_app', 'excepcion_por_autorizar', 'camion_sin_app', 'camion_sin_gps', 'seguimiento_por_verificar', 'seguimiento_escalado');
delete from public.configuracion where clave in ('seguimiento_app_antes', 'seguimiento_sin_app_min', 'seguimiento_sin_gps_min', 'seguimiento_verificar_h', 'seguimiento_escalar_h');

drop function if exists public.seguimiento_alarmas_fuentes(boolean);
drop function if exists public.seguimiento_exceptuado(text);
drop function if exists public.seguimiento_salida_sin_app(uuid, text);
drop function if exists public.seguimiento_app_lista(uuid);
drop function if exists public.seguimiento_excepciones_mision(uuid);
drop function if exists public.seguimiento_excepcion_resolver(uuid, text, text);
drop function if exists public.seguimiento_excepcion_pedir(uuid, text, text, integer);
drop function if exists public.seguimiento_autoriza();
drop function if exists public.fijar_plazos_seguimiento(boolean, integer, integer, integer, integer);
drop function if exists public.seguimiento_asignar(uuid, uuid, timestamptz);
drop function if exists public.seguimiento_anular_contacto(uuid, text);
drop function if exists public.seguimiento_registrar_contacto(uuid, timestamptz, text, text, text, text, text, timestamptz);
drop function if exists public.seguimiento_exigir(uuid);
drop function if exists public.seguimiento_responsables();
drop function if exists public.seguimiento_contactos_mision(uuid);
drop function if exists public.seguimiento_camiones(uuid);
drop function if exists public.seguimiento_base();
drop table if exists public.seguimiento_excepciones;
drop table if exists public.seguimiento_historial;
drop table if exists public.seguimiento_contactos;
drop table if exists public.seguimiento_camion;
