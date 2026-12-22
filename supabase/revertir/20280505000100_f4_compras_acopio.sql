-- Revierte 20280505000100_f4_compras_acopio. Se detiene si ya hay partes de lote, referencias o documentos: primero hay que copiarlos.
do $$
begin
  if exists (select 1 from public.erp_lotes_soya where lote_origen_id is not null or revisar_el is not null or ref_precio_t is not null) or exists (select 1 from public.erp_docs_proveedor) then
    raise exception 'F4 ya tiene partes de lotes, precios de referencia o documentos de proveedores: cópielos antes de revertir.';
  end if;
end $$;
-- Mismos cambios de la migración, en sentido inverso.
create function public.erp__cambiar_texto(p_funcion regprocedure, p_antes text, p_despues text, p_veces integer) returns void
language plpgsql set search_path = public set check_function_bodies = off as $$
declare d text := pg_get_functiondef(p_funcion); n integer := (length(d) - length(replace(d, p_antes, ''))) / length(p_antes);
begin
  if n <> p_veces then raise exception '% no es la versión esperada: «%» aparece % veces.', p_funcion, left(p_antes, 60), n; end if;
  execute replace(d, p_antes, p_despues);
end $$;
revoke all on function public.erp__cambiar_texto(regprocedure, text, text, integer) from public, anon, authenticated;
do $$
declare r record;
begin
  for r in select * from (values
    ('erp_pendientes', '(select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 2),
    ('erp_soya_lotes', '(select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('erp_posicion', '(select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('erp__cierre_control', '(select sum(public.erp_kilos_recepcion(lc.recepcion_id)) from public.erp_lote_camiones lc where lc.lote_id = l.id)', 'public.erp__soya_kilos(l.id)', 1),
    ('integridad_base', 'sum(public.erp_kilos_recepcion(r.id))', 'public.erp__soya_kilos(s.id)', 1),
    ('erp_saldos', 'sum(public.erp_kilos_recepcion(c.recepcion_id)) kg, count(distinct s.id) lotes', 'sum(public.erp__soya_kilos(s.id)) kg, count(*) lotes', 1),
    ('erp_saldos', 'from public.erp_lotes_soya s join public.erp_lote_camiones c on c.lote_id = s.id', 'from public.erp_lotes_soya s', 1),
    ('erp_saldos', 's.estado <> ''aprobado''', 's.estado <> ''aprobado'' and public.erp__soya_kilos(s.id) is not null', 1),
    ('erp_soya_proponer_precio', 'if not exists (select 1 from public.erp_lote_camiones where lote_id = p_lote)', 'if l.parte_kg is null and not exists (select 1 from public.erp_lote_camiones where lote_id = p_lote)', 1),
    ('erp_soya_decidir_precio', 'select sum(public.erp_kilos_recepcion(recepcion_id)) into v_kilos from public.erp_lote_camiones where lote_id = p_lote;',
      'v_kilos := public.erp__soya_kilos(p_lote); if coalesce(v_kilos, 0) <= 0 then raise exception ''El lote no tiene kilos por pagar.''; end if; perform public.erp__soya_parte_cabe(l.lote_origen_id);', 1),
    ('fin__unidad', 'when ''pago''    then (select public.fin__ambito(g.origen_tipo, g.origen_id) from', 'when ''soya''    then (select public.fin__ambito(''soya'', s.lote_origen_id) from public.erp_lotes_soya s where s.id = p_id)
    when ''pago''    then (select public.fin__unidad(g.origen_tipo, g.origen_id) from', 1),
    ('fin__unidad', '(select public.fin__ambito(''soya'', j.lote_id) from', '(select public.fin__unidad(''soya'', j.lote_id) from', 1)
  ) x (f, antes, despues, veces) loop
    perform public.erp__cambiar_texto((select oid::regprocedure from pg_proc where pronamespace = 'public'::regnamespace and proname = r.f), r.despues, r.antes, r.veces);
  end loop;
end $$;
drop function public.erp__cambiar_texto(regprocedure, text, text, integer);
drop trigger erp_pagos_cabe_registro on public.erp_pagos;
drop trigger erp_pagos_cabe_pago on public.erp_pagos;
drop trigger erp_soya_historial_parte on public.erp_lotes_soya;
drop trigger erp_soya_historial_cambio on public.erp_lotes_soya;
drop function public.erp__pago_cabe(), public.erp__soya_anotar(), public.erp_doc_proveedor_ver(uuid), public.erp_docs_proveedor_lista(), public.erp_compras_obligacion(text, uuid), public.erp_compras_recorrido(date, date),
  public.erp__compras_recorrido(), public.erp_doc_proveedor_anular(uuid, text), public.erp_doc_proveedor_corregir(uuid, jsonb, text), public.erp_doc_proveedor_distribuir(uuid, jsonb, text),
  public.erp_doc_proveedor_registrar(jsonb, jsonb), public.erp__doc_guardar(jsonb, uuid, uuid), public.erp__doc_repartir(uuid, jsonb, text), public.erp__ve_obligacion(text), public.erp__doc_asignado(uuid), public.erp__obligacion(text, uuid), public.erp__importe(numeric),
  public.erp_soya_referencia(uuid, date, numeric, text, text), public.erp_soya_parte_proponer(uuid, numeric, text, numeric, boolean, text), public.erp__soya_parte_cabe(uuid), public.erp__soya_kilos(uuid);
drop table public.erp_doc_asignaciones, public.erp_docs_proveedor, public.erp_soya_historial;
drop index public.erp_lotes_soya_origen;
alter table public.erp_lotes_soya drop constraint erp_lotes_soya_referencia, drop constraint erp_lotes_soya_parte, drop column ref_fuente, drop column ref_moneda, drop column ref_precio_t,
  drop column revisar_el, drop column parte_kg, drop column lote_origen_id;
