-- Revierte CAIPJ-03. Se detiene si hay precios, criterios o existencias cargados. Deja las funciones de CAIPJ-01 y CAIPJ-02 como estaban.
begin;
do $$ begin
  if exists (select 1 from public.caipj_precios) or exists (select 1 from public.caipj_criterios) or exists (select 1 from public.caipj_existencias) then raise exception 'Hay precios, criterios o existencias cargados: la reversión los perdería.'; end if;
end $$;
drop function public.caipj_clasificacion(integer, integer, integer, uuid), public.caipj__ventas(date, date, uuid), public.caipj__precio(text, date, text), public.caipj__criterio(text, date), public.caipj__inicial(text, uuid, integer),
  public.caipj_existencia_conciliar(uuid, jsonb, boolean, text), public.caipj_existencia_contar(jsonb), public.caipj_existencia_declarar(jsonb), public.caipj_criterio_proponer(jsonb), public.caipj_precio_paso(uuid, text, text, uuid, date);
drop table public.caipj_existencias, public.caipj_criterios;
drop function public.caipj__existencia_fija(), public.caipj__criterio_fijo();
drop trigger caipj_precios_fijo on public.caipj_precios; drop function public.caipj__precio_fijo();
create trigger caipj_precios_fijo before update on public.caipj_precios for each row execute function public.caipj__fijo();
alter table public.caipj_precios drop constraint caipj_precios_estado_check, drop constraint caipj_precios_respaldado, drop constraint caipj_precios_con_fuente, drop column fuente, drop column respaldado_por, drop column respaldado_en, drop column validado_por, drop column validado_en,
  alter column respaldo set not null, alter column estado set default 'propuesto';
alter table public.caipj_precios add constraint caipj_precios_estado_check check (estado in ('propuesto', 'aprobado', 'rechazado', 'retirado'));
create or replace function public.caipj_precio_proponer(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare v uuid; v_desde date := (p ->> 'desde')::date;
begin
  perform public.gd__exigir_activo(); if not public.gd_participa() then raise exception 'No tiene permiso.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p ->> 'respaldo', ''))) < 5 then raise exception 'Escriba qué disposición o comunicación del Ministerio fija ese precio.'; end if;
  insert into public.caipj_precios (codigo, gestion, desde, hasta, moneda, unidad, operacion, valor, respaldo, documento_id)
  values (p ->> 'codigo', extract(year from v_desde), v_desde, (p ->> 'hasta')::date, p ->> 'moneda', coalesce(nullif(p ->> 'unidad', ''), 'TM'), coalesce(nullif(p ->> 'operacion', ''), 'venta_nacional'), (p ->> 'valor')::numeric, btrim(p ->> 'respaldo'), nullif(p ->> 'documento_id', '')::uuid) returning id into v;
  return v;
exception when check_violation or not_null_violation or foreign_key_violation then raise exception 'Revise el producto, la moneda, el precio y las fechas: la vigencia empieza y termina en la misma gestión.';
end $$;
create or replace function public.caipj_decidir(p_que text, p_id uuid, p_estado text, p_motivo text default null, p_hasta date default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_antes text; x public.caipj_precios;
begin
  perform public.gd__exigir_activo(); if not public.gd__aprueba() then raise exception 'Lo aprueba la Gerencia.' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtext('caipj_catalogo'));
  if p_que = 'precio' then select * into x from public.caipj_precios where id = p_id for update; v_antes := x.estado; elsif p_que = 'correspondencia' then select estado into v_antes from public.caipj_correspondencias where id = p_id for update; end if;
  if v_antes is null or not ((v_antes = 'propuesto' and p_estado in ('aprobado', 'rechazado')) or (v_antes = 'aprobado' and p_estado = 'retirado')) then raise exception 'Eso ya se decidió: vuelva a abrir la página.'; end if;
  if p_estado <> 'aprobado' and length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo.'; end if;
  if p_que = 'precio' then
    if p_estado = 'aprobado' and exists (select 1 from public.caipj_precios o where o.estado = 'aprobado' and o.codigo = x.codigo and o.operacion = x.operacion and daterange(o.desde, o.hasta, '[]') && daterange(x.desde, x.hasta, '[]')) then raise exception 'Ya hay un precio aprobado para ese producto en esas fechas: retírelo primero.'; end if;
    update public.caipj_precios set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), ''), hasta = case when p_estado = 'retirado' then coalesce(p_hasta, hasta) else hasta end, rigio = p_estado <> 'retirado' or p_hasta is not null where id = p_id;
  else update public.caipj_correspondencias set estado = p_estado, decidido_por = auth.uid(), decidido_en = now(), motivo = nullif(btrim(p_motivo), '') where id = p_id; end if;
exception when unique_violation then raise exception 'Ya hay una correspondencia aprobada para eso: retírela primero.';
end $$;

create function public.caipj__precio(p_codigo text, p_fecha date, p_operacion text default 'venta_nacional') returns table (precio_id uuid, valor_tm numeric, moneda text, respaldo text)
language sql stable security definer set search_path = public as $$
  select x.id, x.valor * case x.unidad when 'KG' then 1000 else 1 end, x.moneda, x.respaldo from public.caipj_precios x
   where x.codigo = p_codigo and x.operacion = p_operacion and p_fecha between x.desde and x.hasta and (x.estado = 'aprobado' or (x.estado = 'retirado' and x.rigio)) order by x.estado, x.decidido_en desc limit 1
$$;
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
revoke all on function public.caipj__precio(text, date, text) from public, anon, authenticated;
commit;
