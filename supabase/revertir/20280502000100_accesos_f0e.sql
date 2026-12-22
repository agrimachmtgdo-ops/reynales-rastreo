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
