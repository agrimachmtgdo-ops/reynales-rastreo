-- CAIPJ-02. Clasificación de lo facturado para el informe quincenal: ventas nacionales de los tres productos, exportaciones aparte para uso y balance, lo que
-- falta validar y lo que queda fuera con su motivo. Solo lee: no crea tablas, no guarda nada y no toca facturas, Finanzas ni inventario.
begin;
create function public.caipj__ventas(p_desde date, p_hasta date, p_unidad uuid) returns table (factura_id uuid, expediente_id uuid, codigo_expediente text, renglon smallint, lista text, codigo text, por text, fecha date, quincena smallint, numero text, cuf text, comprador_nit text, comprador text, descripcion text, cantidad numeric,
  unidad text, tm numeric, moneda text, precio_fiscal numeric, precio_fiscal_tm numeric, importe_fiscal numeric, precio_id uuid, precio_referencia numeric, moneda_referencia text, respaldo_referencia text, importe_referencia numeric, documento_id uuid, corregido boolean, confirmada boolean, falta text[])
language sql stable security definer set search_path = public as $$
  with j as materialized (select v.id, v.mercado, v.confirmada, v.motivos, false as anulada from public.gd__ventas_juicio(p_desde, p_hasta, p_unidad) v where v.fecha is not null
    union all select g.id, 'por_definir', false, '{}', true from public.gd_facturas g join public.gd_expedientes e on e.id = g.expediente_id where g.estado_sin = 'anulada' and g.etapa <> 'descartada' and g.fecha_emision between p_desde and p_hasta and (p_unidad is null or e.unidad_id = p_unidad) and public.gd_ve_expediente(e.id)),
  r as materialized (select j.*, f.expediente_id, e.codigo as exp, f.fecha_emision, f.numero, f.cuf, f.comprador_nit, f.comprador, f.moneda, f.documento_id, x.renglon, x.descripcion, x.cantidad, x.unidad, x.precio, x.importe, x.kg / 1000 as tm, x.kg_por = 'correccion' as corregido, i.situacion, i.codigo, i.por,
      case when j.anulada or i.situacion = 'excluido' then 'excluida' when i.situacion = 'por_validar' or j.mercado not in ('nacional', 'exportacion') then 'por_validar' else j.mercado end as lista
    from j join public.gd_facturas f on f.id = j.id join public.gd_expedientes e on e.id = f.expediente_id cross join lateral public.gd__renglon(j.id) x cross join lateral public.caipj__identificar(x.descripcion, x.producto_id, x.clase) i)
  select r.id, r.expediente_id, r.exp, r.renglon, r.lista, case when r.situacion = 'incluido' then r.codigo end, case when r.anulada then 'Factura anulada' when r.situacion = 'por_validar' then coalesce(r.por, 'El nombre no alcanza para saber si es uno de los tres productos') when r.lista = 'por_validar' then 'Falta saber si es nacional o exportación' else coalesce(r.por, 'No es un producto del informe') end,
    r.fecha_emision, case when extract(day from r.fecha_emision) <= 15 then 1 else 2 end::smallint, r.numero, r.cuf, r.comprador_nit, r.comprador, r.descripcion, r.cantidad, r.unidad, r.tm, r.moneda, r.precio, round(r.importe / nullif(r.tm, 0), 2), r.importe, p.precio_id, p.valor_tm, p.moneda, p.respaldo, round(r.tm * p.valor_tm, 2), r.documento_id, coalesce(r.corregido, false), r.confirmada,
    case when r.lista = 'excluida' then '{}' else array_remove(array[case when r.lista = 'por_validar' then 'Decidir si va en el informe' end, case when r.tm is null then 'Cantidad en toneladas' end, case when r.importe is null then 'Importe de la factura' end, case when r.lista = 'nacional' and p.precio_id is null then 'Precio de referencia autorizado' end,
      case when r.lista = 'nacional' and r.comprador_nit is null then 'Identificación del comprador' end, case when r.lista = 'nacional' and r.comprador is null then 'Razón social' end, case when r.cuf is null then 'CUF' end, case when not r.confirmada then 'Confirmar la factura ante el SIN' end], null) || r.motivos end
  from r left join lateral public.caipj__precio(r.codigo, r.fecha_emision) p on r.lista = 'nacional'
$$;

-- p_quincena vacío: el mes entero. Los tres productos salen siempre; en cero, su formulario va «sin movimiento».
create function public.caipj_clasificacion(p_gestion integer, p_mes integer, p_quincena integer default null, p_unidad uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_desde date; v_hasta date; v jsonb;
begin
  if not (public.gd_activo() and public.gd__ve_todo()) then raise exception 'La clasificación la ven Gerencia y Contabilidad.' using errcode = '42501'; end if;
  if p_gestion not between 2020 and 2100 or p_mes not between 1 and 12 or p_quincena not in (1, 2) or p_gestion is null or p_mes is null then raise exception 'Elija la gestión, el mes y la quincena.'; end if;
  v_desde := make_date(p_gestion, p_mes, case when p_quincena = 2 then 16 else 1 end); v_hasta := case when p_quincena = 1 then make_date(p_gestion, p_mes, 15) else (make_date(p_gestion, p_mes, 1) + interval '1 month - 1 day')::date end;
  with x as materialized (select * from public.caipj__ventas(v_desde, v_hasta, p_unidad)), sueltas as (select s.* from public.gd__ventas_juicio(v_desde, v_hasta, p_unidad) s where s.fecha is null or not exists (select 1 from x where x.factura_id = s.id))
  select jsonb_build_object('desde', v_desde, 'hasta', v_hasta,
    'productos', (select jsonb_agg(jsonb_build_object('codigo', p.codigo, 'nombre', p.nombre, 'sigla', p.sigla, 'anexo', p.anexo,
        'nacional', (select jsonb_build_object('tm', coalesce(sum(x.tm), 0), 'tm_confirmadas', coalesce(sum(x.tm) filter (where x.confirmada), 0), 'facturas', count(distinct x.factura_id), 'pendientes', count(*) filter (where cardinality(x.falta) > 0),
          'fiscal', coalesce((select jsonb_object_agg(z.moneda, z.s) from (select y.moneda, sum(y.importe_fiscal) as s from x y where y.lista = 'nacional' and y.codigo = p.codigo and y.moneda is not null group by 1) z), '{}'),
          'referencia', case when count(*) > 0 and bool_and(x.importe_referencia is not null) then (select jsonb_object_agg(z.moneda, z.s) from (select y.moneda_referencia as moneda, sum(y.importe_referencia) as s from x y where y.lista = 'nacional' and y.codigo = p.codigo group by 1) z) end) from x where x.lista = 'nacional' and x.codigo = p.codigo),
        'exportacion', (select jsonb_build_object('tm', coalesce(sum(x.tm), 0), 'tm_confirmadas', coalesce(sum(x.tm) filter (where x.confirmada), 0), 'facturas', count(distinct x.factura_id), 'pendientes', count(*) filter (where cardinality(x.falta) > 0)) from x where x.lista = 'exportacion' and x.codigo = p.codigo)) order by p.orden) from public.caipj_productos p),
    'ventas', coalesce((select jsonb_agg(to_jsonb(x) order by x.fecha, x.numero, x.renglon) from x), '[]'),
    'sin_detalle', coalesce((select jsonb_agg(jsonb_build_object('factura_id', s.id, 'expediente_id', s.expediente_id, 'codigo', s.codigo, 'numero', s.numero, 'fecha', s.fecha, 'motivos', s.motivos)) from sueltas s), '[]'),
    'completa', not exists (select 1 from x where cardinality(x.falta) > 0) and not exists (select 1 from sueltas)) into v; return v;
end $$;
revoke all on function public.caipj__ventas(date, date, uuid), public.caipj_clasificacion(integer, integer, integer, uuid) from public, anon, authenticated;
grant execute on function public.caipj_clasificacion(integer, integer, integer, uuid) to authenticated;
commit;
