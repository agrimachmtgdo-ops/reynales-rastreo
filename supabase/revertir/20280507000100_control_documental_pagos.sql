-- Reversión del control documental de pagos. Se niega si ya hay regularizaciones, firmas o compras clasificadas: esos datos no se pierden.
do $$
begin
  if exists (select 1 from public.erp_doc_eventos) or exists (select 1 from public.erp_regularizaciones) or exists (select 1 from public.erp_doc_cumplimientos)
     or exists (select 1 from public.erp_compras where categoria is not null or equipo_id is not null or centro_costo_id is not null or orden_mantenimiento is not null or urgente or regulariza_id is not null) then
    raise exception 'Ya hay datos del control documental: vuelva a la versión anterior del panel sin revertir la base.';
  end if;
end $$;
drop trigger erp_pagos_documental on public.erp_pagos;
drop trigger erp_pagos_integro on public.erp_pagos;
drop trigger erp_compras_integra on public.erp_compras;
CREATE OR REPLACE FUNCTION public.erp_compra_registrar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid;
  v_linea jsonb;
  v_total numeric := 0;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar compras.'; end if;
  if not exists (select 1 from public.terceros where id = (p ->> 'tercero_id')::uuid and activo and fusionado_en is null) then
    raise exception 'Elija el proveedor.';
  end if;
  perform public.erp__exigir_documento((p ->> 'tercero_id')::uuid);
  if jsonb_array_length(coalesce(p -> 'lineas', '[]')) = 0 then raise exception 'Agregue al menos un renglón.'; end if;
  if coalesce(nullif(p ->> 'tipo', ''), 'bien') not in ('bien', 'servicio') then raise exception 'Elija si es un bien que entra a planta o un servicio.'; end if;
  if coalesce((p ->> 'con_factura')::boolean, false) is false and nullif(btrim(p ->> 'factura_numero'), '') is not null then
    raise exception 'Marque «con factura» si anota el número de factura.';
  end if;
  for v_linea in select * from jsonb_array_elements(p -> 'lineas') loop
    v_total := v_total + round((v_linea ->> 'cantidad')::numeric * (v_linea ->> 'precio')::numeric, 2);
  end loop;
  insert into public.erp_compras (tercero_id, fecha, area, solicitante, con_oc, moneda, forma_pago, plazo_dias, con_factura,
                                  factura_numero, nota, total, tipo)
  values ((p ->> 'tercero_id')::uuid, coalesce((p ->> 'fecha')::date, current_date), nullif(btrim(p ->> 'area'), ''),
          nullif(btrim(p ->> 'solicitante'), ''), coalesce((p ->> 'con_oc')::boolean, false), p ->> 'moneda',
          p ->> 'forma_pago', nullif(p ->> 'plazo_dias', '')::integer, coalesce((p ->> 'con_factura')::boolean, false),
          nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), v_total,
          coalesce(nullif(p ->> 'tipo', ''), 'bien'))
  returning id into v_id;
  insert into public.erp_compra_lineas (compra_id, descripcion, cantidad, unidad, precio)
  select v_id, btrim(x ->> 'descripcion'), (x ->> 'cantidad')::numeric, nullif(btrim(x ->> 'unidad'), ''), (x ->> 'precio')::numeric
    from jsonb_array_elements(p -> 'lineas') x;
  return v_id;
end $function$;
drop function public.erp_compra_opciones();
drop function public.erp_compra_clasificar(uuid,jsonb);
drop function public.erp__compra_datos(uuid,jsonb);
drop function public.erp_compras_seguidas(integer);
drop function public.erp_anticipos_pendientes(uuid);
drop function public.erp_regularizacion_lista();
drop function public.erp_doc_descumplir(uuid,text,text);
drop function public.erp_doc_cumplir(uuid,text,text);
drop function public.erp_regularizacion_guardar(uuid,text,uuid,boolean);
drop function public.erp_pagos_documental();
drop function public.erp_doc_politica_vigencia(boolean);
drop function public.erp_doc_politica_firmar();
drop function public.erp_doc_requisito_guardar(uuid,text,boolean);
drop function public.erp_doc_politica_guardar(numeric,integer,integer,integer,integer);
drop function public.erp__doc_politica_cambio(text);
drop function public.erp_doc_politica_ver();
drop function public.erp__doc_configura();
drop function public.erp__compra_integra();
drop function public.erp__pago_integro();
drop function public.erp__doc_exigir();
drop function public.erp__doc_limite(uuid);
drop function public.erp__doc_nivel(uuid);
drop function public.erp__doc_evaluar(uuid);
drop function public.erp__anticipo_saldo(uuid);
drop function public.erp__pago_categoria(public.erp_pagos);
drop function public.erp__doc_hechos(text,uuid);
drop function public.erp__compra_categoria(public.erp_compras);
drop function public.erp__compra_menor(uuid);
drop function public.erp__doc_anotar(text,uuid,text,text);
alter table public.erp_compras drop constraint erp_compras_urgente, drop column categoria, drop column equipo_id, drop column centro_costo_id, drop column orden_mantenimiento, drop column urgente, drop column urgente_motivo, drop column regulariza_id;
drop table public.erp_doc_eventos, public.erp_doc_cumplimientos, public.erp_regularizaciones, public.erp_doc_requisitos, public.erp_doc_categorias, public.erp_doc_politica;
drop function public.erp__doc_evento_fijo();
