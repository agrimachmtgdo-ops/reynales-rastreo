-- Reversión de 20280502000100_accesos_f0e.sql: vuelven las reglas y funciones anteriores. No toca documentos ni aperturas.
-- A los visitantes solo se les devuelve la lectura que tenían (sin efecto: ninguna regla les entrega filas).
drop policy if exists documentos_archivo_leer on storage.objects;
create policy documentos_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'documentos'
         and ((public.es_personal() and (not public.solo_clientes_propios() or public.mision_propia(public.mision_de_ruta(name))))
              or (public.operador_tramo_de(public.mision_de_ruta(name)) is not null
                  and (owner_id = auth.uid()::text or public.archivo_visible_operador(name)))));
drop policy if exists vl_plantas_leer on public.vl_plantas;
create policy vl_plantas_leer on public.vl_plantas for select to authenticated using (auth.uid() is not null);

CREATE OR REPLACE FUNCTION public.abrir_documento(p_documento uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  d public.documentos;
  o public.operadores_transbordo;
begin
  select * into d from public.documentos where id = p_documento;
  if d.id is null then
    raise exception 'El documento no existe.' using errcode = 'P0002';
  end if;
  if not public.es_personal() then
    select * into o from public.operador_actual();
    if o.id is null or public.operador_tramo_de(d.mision_id) is null or public.documento_oculto_operador(d.tipo) then
      raise exception 'No tiene permiso para ver este documento.' using errcode = '42501';
    end if;
  end if;
  insert into public.descargas_documentos (documento_id, usuario_id, operador_id)
  values (d.id, auth.uid(), o.id);
  return jsonb_build_object('ruta', d.ruta_archivo, 'tipo_mime', d.tipo_mime, 'nombre', d.nombre_original);
end $function$;

CREATE OR REPLACE FUNCTION public.erp_roles_tercero(p_tercero uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(distinct r order by r), '{}') from (
    select rol as r from public.erp_tercero_roles where tercero_id = p_tercero
    union all select 'cliente' from public.clientes where tercero_id = p_tercero
    union all select 'proveedor' from public.proveedores where tercero_id = p_tercero
    union all select 'transportista' from public.transportistas where tercero_id = p_tercero
    union all select 'cuadrilla' from public.cuadrillas where tercero_id = p_tercero
  ) x
$function$;

CREATE OR REPLACE FUNCTION public.fin_tercero_roles(p_tercero uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select array_remove(array[
    case when exists (select 1 from public.clientes where tercero_id = p_tercero) then 'cliente' end,
    case when exists (select 1 from public.proveedores where tercero_id = p_tercero)
           or exists (select 1 from public.cxp_documentos where tercero_id = p_tercero) then 'proveedor' end,
    case when exists (select 1 from public.transportistas where tercero_id = p_tercero) then 'transportista' end,
    case when exists (select 1 from public.cuadrillas where tercero_id = p_tercero) then 'cuadrilla' end,
    case when exists (select 1 from public.terceros where id = p_tercero and sistema = 'sin') then 'impuestos' end
  ], null)
$function$;

CREATE OR REPLACE FUNCTION public.horas_hombre_turno(p_turno uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select round(coalesce(sum(horas), 0), 2) from public.turno_personal where turno_id = p_turno
$function$;

CREATE OR REPLACE FUNCTION public.oc_linea_facturado(p_linea uuid, p_excluir uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(sum(f.cantidad), 0)
    from public.oc_facturado f join public.cxp_documentos d on d.id = f.documento_id
   where f.linea_id = p_linea and d.estado <> 'anulado' and d.id is distinct from p_excluir
$function$;

CREATE OR REPLACE FUNCTION public.oc_linea_recibido(p_linea uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(sum(cantidad), 0) from public.oc_recepciones where linea_id = p_linea and estado = 'vigente'
$function$;

CREATE OR REPLACE FUNCTION public.tipo_cuadrilla_en(p_cuadrilla uuid, p_fecha date)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(
    (select h.tipo from public.cuadrillas_tipo_historial h
      where h.cuadrilla_id = p_cuadrilla and h.vigente_desde <= coalesce(p_fecha, public.fecha_estiba(now()))
      order by h.vigente_desde desc limit 1),
    (select c.tipo from public.cuadrillas c where c.id = p_cuadrilla))
$function$;

-- Los importes de compras y bancos vuelven a leerse con cualquier cargo del ERP.
do $$
declare f text; d text; r record;
begin
  -- Lecturas de compras, proveedores, pagos, bancos y caja: solo cambia quién puede leer, no el cálculo.
  foreach f in array array['erp_compras_lista', 'erp_compra_detalle', 'erp_soya_lotes', 'erp_soya_lote_camiones', 'erp_soya_lote_ajustes',
    'erp_soya_sincronizar', 'erp_soya_sin_tercero', 'erp_saldos', 'erp_libro_tercero', 'erp_pagos_lista',
    'erp_pagos_fase3', 'erp_propuestas_lista', 'erp_cuentas_propias', 'erp_movimientos_cuenta', 'erp_traspasos_lista',
    'erp_conciliaciones_lista', 'erp_conciliacion_ver', 'erp_conciliacion_pendientes_lista', 'erp_arqueos_lista', 'erp_cc_estado',
    'erp_cc_gastos_lista', 'erp_cc_rendiciones_lista', 'erp_cheques_cartera', 'erp_dif_cambio', 'erp_pendientes_caja',
    'erp_pendientes_cierre', 'erp_duplicado', 'erp_posibles_duplicados', 'fin_apertura_por_pagar', 'erp_facturacion',
    'erp_facturacion_versiones', 'erp_facturacion_periodos'] loop
    select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = f;
    if strpos(d, 'public.erp_registra()') > 0 then execute replace(d, 'public.erp_registra()', 'public.erp_acceso()');
    elsif strpos(d, 'public.erp_acceso()') = 0 then raise exception '% no es la versión esperada.', f; end if;
  end loop;
  -- Aprobaciones: Despacho sigue solo las de fletes y estiba. Terceros: la cuenta bancaria, solo para Finanzas.
  for r in select * from (values
    ('erp_pendientes', E'  where (public.erp_registra() or (x.clase in (''flete'', ''estiba'') and public.erp_liquida_fletes()))\n', E'  where public.erp_acceso()\n'),
    ('erp_terceros', E'where c.tercero_id = t.id and c.vigente and public.erp_registra())', E'where c.tercero_id = t.id and c.vigente)')) v (f, antes, despues) loop
    select pg_get_functiondef(p.oid) into strict d from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = r.f;
    if strpos(d, r.antes) > 0 then execute replace(d, r.antes, r.despues);
    elsif strpos(d, r.despues) = 0 then raise exception '% no es la versión esperada.', r.f; end if;
  end loop;
  -- Las mismas tablas, si se consultan directo.
  foreach f in array array['erp_cuentas_bancarias', 'erp_libro', 'erp_compras', 'erp_compra_lineas', 'erp_lotes_soya',
    'erp_lote_camiones', 'erp_lote_ajustes', 'erp_pagos', 'erp_saldos_iniciales', 'erp_traspasos',
    'erp_movimientos_banco', 'erp_propuestas_pago', 'erp_cc_rendiciones', 'erp_cc_gastos', 'erp_arqueos',
    'erp_conciliaciones', 'erp_conciliacion_marcas', 'erp_conciliacion_pendientes', 'erp_conciliacion_devoluciones', 'erp_meses',
    'erp_ajustes_cierre'] loop
    execute format('alter policy %I on public.%I using (public.erp_acceso())', f || '_leer', f);
  end loop;
  alter policy erp_fletes_leer on public.erp_fletes using (public.erp_acceso());
  alter policy erp_flete_viajes_leer on public.erp_flete_viajes using (public.erp_acceso());
  -- Facturas de proveedores y extractos bancarios. Producción conserva las facturas que recibe.
  alter policy erp_archivo_leer on storage.objects
    using (bucket_id = 'erp' and (public.erp_acceso() or (split_part(name, '/', 1) = 'recepciones' and public.erp_recibe_compras())));
end $$;

drop function if exists public.archivo_factura_reservada(text);
drop function if exists public.puede_abrir_factura(uuid);
drop function if exists public.es_usuario_o_sistema();
delete from public.configuracion where clave = 'facturas_ve_logistica';

do $$
declare t text;
begin
  foreach t in array array['telefonos_respaldo', 'avisos_chofer', 'metas_produccion_historial', 'metas_produccion',
    'conciliacion_turnos', 'cxc_limites_credito', 'cxc_credito_aprobaciones', 'controles_produccion', 'controles_produccion_historial',
    'resumenes_recorrido', 'configuracion', 'tramos', 'cambios_prioridad', 'operadores_transbordo', 'planes_produccion',
    'plan_produccion_dias', 'plan_cambios', 'productos_plan_historial', 'cxc_gestiones'] loop
    if to_regclass('public.' || t) is not null then execute format('grant select on public.%I to anon', t); end if;
  end loop;
end $$;
