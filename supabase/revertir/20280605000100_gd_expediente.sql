-- Revierte 20280605000100_gd_expediente (GD-02). Va antes de revertir GD-01. Se detiene si ya hay requisitos pedidos, avisos o
-- certificados enlazados con su versión: primero se apaga el módulo y se exportan las tablas.
do $$
begin
  if exists (select 1 from public.gd_requisitos where expediente_id is not null) or exists (select 1 from public.gd_avisos) or exists (select 1 from public.gd_vinculos where version_id is not null)
     or exists (select 1 from public.gd_expedientes where pais is not null or productos <> '{}' or modalidad is not null) or exists (select 1 from public.gd_documentos where vigencia is not null) then
    raise exception 'Gestión documental ya tiene expedientes de GD-02: apague el módulo y expórtelos antes de revertir.';
  end if;
end $$;
drop trigger gd_expedientes_avisos on public.gd_expedientes;
drop trigger gd_observaciones_avisos on public.gd_observaciones;
drop trigger gd_versiones_avisos on public.gd_versiones;
drop trigger gd_facturas_avisos on public.gd_facturas;
drop trigger gd_vinculos_avisos on public.gd_vinculos;
drop trigger gd_expedientes_requisitos on public.gd_expedientes;
drop trigger gd_expedientes_operacion on public.gd_expedientes;
drop trigger gd_documentos_vigencia on public.gd_documentos;
drop trigger gd_expedientes_completo on public.gd_expedientes;
drop trigger gd_expedientes_responsable_ve on public.gd_expedientes;
drop trigger gd_vinculos_version on public.gd_vinculos;
drop table public.gd_avisos, public.gd_requisitos;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace
     and p.proname in ('gd__ve_usuario', 'gd__ve_almacen', 'gd_yo', 'gd__area_mia', 'gd__avisar', 'gd__avisar_contabilidad', 'gd__avisos', 'gd_avisos_vistos', 'gd__requisitos_generar', 'gd__requisitos_de', 'gd__operacion_coherente', 'gd__momento_llega', 'gd__salidas', 'gd__sin_porteria', 'gd__lleva_vigencia', 'gd__documento_vigencia', 'gd_documento_vigencia', 'gd__requisitos', 'gd_requisitos_estado', 'gd_requisito_regla', 'gd_requisitos_simular', 'gd_ve_reglas', 'gd_requisito_agregar', 'gd__productos_leer', 'gd_productos',
                       'gd_requisito_ajustar', 'gd_expediente_abrir', 'gd_expediente_operacion', 'gd__faltantes', 'gd_expediente_faltantes', 'gd__expediente_completo', 'gd__responsable_ve', 'gd__vinculo_version', 'gd_observacion_crear', 'gd_observacion_asignar',
                       'gd_personas', 'gd_enlaces', 'gd_enlazables', 'gd_comercio_exterior', 'gd__buscable', 'gd_bandeja', 'gd_historial', 'gd_panel', 'gd_almacen', 'gd_almacen_observar') loop
    execute format('drop function %s', f);
  end loop;
end $$;
alter table public.gd_vinculos drop column version_id;
alter table public.gd_expedientes drop column pais, drop column productos, drop column modalidad;
alter table public.gd_documentos drop column vigencia, drop column vigencia_motivo, drop column vigencia_por, drop constraint gd_documentos_tipo_check;
alter table public.gd_documentos add constraint gd_documentos_tipo_check check (tipo in ('factura_sin', 'dex', 'certificado_origen', 'fitosanitario', 'certificado_analisis', 'lista_empaque', 'bl', 'crt',
                                               'mic_dta', 'guia', 'orden_compra', 'contrato', 'comprobante', 'reporte_sin', 'caipj', 'referencia_ministerial', 'plantilla', 'otro'));
