-- Revierte GD-03 Rev. 8. Se detiene si hay correcciones, parámetros o pesos de lista de empaque guardados.
begin;
do $$ begin
  if exists (select 1 from public.gd_correcciones) or exists (select 1 from public.gd_parametros) or exists (select 1 from public.gd_documentos where kg_neto is not null) then raise exception 'Hay correcciones o parámetros guardados: la reversión los perdería.'; end if;
end $$;
drop function public.gd_factura_alertas(uuid), public.gd_fuentes_comparar(uuid), public.gd_documento_kilos(uuid, numeric), public.gd_ventas_por_clase(date, date, uuid), public.gd_correccion_paso(uuid, integer, text, text, uuid), public.gd_correccion_pedir(jsonb);
-- Las tres funciones de GD-03, como estaban.
create or replace function public.gd__ventas_juicio(p_desde date, p_hasta date, p_unidad uuid) returns table (id uuid, numero text, fecha date, expediente_id uuid, codigo text, pais text, moneda text, total numeric, gastos numeric, mercado text, confirmada boolean, motivos text[])
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'Las ventas facturadas las ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  return query
  select g.id, g.numero, g.fecha_emision, g.expediente_id, e.codigo, e.pais::text, g.moneda, g.total, coalesce(g.flete_nacional, 0) + coalesce(g.flete_internacional, 0) + coalesce(g.otros_gastos, 0), m.mercado, g.etapa = 'validada' and g.estado_sin = 'vigente' and g.respaldo_id is not null,
    array_remove(array[
        case when g.fecha_emision is null then 'No tiene fecha de emisión' end, case when g.etapa = 'provisional' then 'Su CUF no está comprobado' when g.etapa = 'registrada' then 'Falta validarla' end,
        case when exists (select 1 from public.gd_observaciones o where o.factura_id = g.id and o.estado = 'abierta' and o.gravedad in ('critica', 'bloquea') and o.regla not in ('importe_distinto_finanzas', 'identidad_distinta_finanzas')) then 'Tiene una observación que bloquea' end,
        case when g.etapa <> 'provisional' and m.mercado = 'por_definir' then case when g.sector not in (1, 3) then 'Su CUF es de otra clase de factura' when e.mercado = 'pendiente' then 'El expediente no dice si es nacional o exportación' else 'El CUF y el expediente no dicen el mismo mercado' end end,
        case when l.n = 0 then 'Falta el detalle de productos' end, case when l.sin_producto then 'Hay renglones sin relacionar con un producto' end, case when l.sin_kilos then 'Hay renglones sin kilos' end], null)
    from public.gd_facturas g join public.gd_expedientes e on e.id = g.expediente_id cross join lateral (select public.gd__factura_mercado(g.sector, e.mercado) as mercado) m
    cross join lateral (select count(*) as n, coalesce(bool_or(x.clase = 'producto' and x.producto_id is null), false) as sin_producto, coalesce(bool_or(x.clase = 'producto' and x.kg is null), false) as sin_kilos from public.gd_factura_lineas x where x.factura_id = g.id and x.activo) l
   where g.etapa <> 'descartada' and g.estado_sin <> 'anulada' and (g.fecha_emision between p_desde and p_hasta or g.fecha_emision is null) and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id);
end $$;
create or replace function public.gd__ventas_sumas(p_desde date, p_hasta date, p_unidad uuid) returns table (mercado text, producto_id uuid, producto text, pais text, moneda text, confirmada boolean, kg numeric, importe numeric, facturas bigint)
language sql stable security definer set search_path = public as $$
  select j.mercado, l.producto_id, coalesce(p.nombre, 'Producto retirado del catálogo'), case when j.mercado = 'exportacion' then j.pais end, j.moneda, j.confirmada, sum(l.kg), sum(l.importe), count(distinct j.id)
    from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) j join public.gd_factura_lineas l on l.factura_id = j.id and l.activo and l.clase = 'producto' left join public.productos p on p.id = l.producto_id
   where cardinality(j.motivos) = 0 group by 1, 2, 3, 4, 5, 6
$$;
create or replace function public.gd__kg_unidad(p text) returns numeric
language sql immutable set search_path = public as $$
  select case when u in ('KG', 'KGS', 'KILO', 'KILOS', 'KILOGRAMO', 'KILOGRAMOS') then 1 when u in ('T', 'TM', 'TN', 'TON', 'TONELADA', 'TONELADAS', 'TONELADAMETRICA', 'TONELADASMETRICAS') then 1000 end
    from (select regexp_replace(translate(upper(coalesce(p, '')), 'ÁÉÍÓÚ', 'AEIOU'), '[^A-Z]', '', 'g') as u) x
$$;
drop function public.gd__renglon(uuid);
drop table public.gd_correcciones;
drop function public.gd__correccion_fija();
drop function public.gd_parametro_decidir(uuid, text, text, date), public.gd_parametro_proponer(jsonb), public.gd__parametro(text, text, uuid, date, text, text);
drop table public.gd_parametros;
drop function public.gd__parametro_fijo();
alter table public.gd_documentos drop column kg_neto;
drop function public.gd__denominacion(text), public.gd__peso_escrito(text, text, numeric), public.gd__unidad(text), public.gd__llano(text);
commit;
