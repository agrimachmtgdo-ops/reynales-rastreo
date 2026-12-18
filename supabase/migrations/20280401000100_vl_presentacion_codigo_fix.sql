-- Venta local · corrección de la presentación (pedido de Ronald 2026-12-17).
-- YA APLICADA en la base de Yacuiba (senprobwnznwtmhqcnry) a mano: este archivo la refleja en el repositorio.
-- productos.presentacion es texto libre («Sacos de 50 kg»): las funciones de venta local la traducen con
-- public.presentacion_codigo() (saco_50, saco_40, big_bag_1200) y dejan fuera el expeller.
--  1) vl_precios_lista: filtra por presentacion_codigo(pr.presentacion) y excluye nombre ilike 'expeller%'.
--  2) vl_nota_registrar: valida con presentacion_codigo() y rechaza el expeller; vl_lineas guarda el código y sus kg.
-- El resto de cada función queda igual (definición vigente tomada con pg_get_functiondef).

create or replace function public.vl_precios_lista(p_unidad uuid, p_fecha date default null)
returns table (producto_id uuid, producto text, presentacion text, precio_saco numeric, vigente_desde date, proximo numeric, proximo_desde date)
language sql stable security definer set search_path = public as $$
  select pr.id, pr.nombre, pr.presentacion,
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1)
    from public.productos pr
   where pr.activo and public.presentacion_codigo(pr.presentacion) in ('saco_50', 'saco_40', 'big_bag_1200') and pr.nombre not ilike 'expeller%' and public.vl_ve()
   order by pr.nombre
$$;

create or replace function public.vl_nota_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_tercero uuid := nullif(p ->> 'tercero_id', '')::uuid;
  v_ocasional boolean := false;
  v_forma text := coalesce(nullif(p ->> 'forma_pago', ''), 'contado');
  v_plazo integer := coalesce(nullif(p ->> 'plazo_dias', '')::integer, 0);
  v_modalidad text := coalesce(nullif(p ->> 'modalidad', ''), 'retiro');
  v_hoy date := public.erp__hoy();
  v_planta public.vl_plantas;
  v_doc text;
  v_l jsonb;
  v_prod public.productos;
  v_lista numeric;
  v_precio numeric;
  v_sacos integer;
  v_total numeric := 0;
  v_total_lista numeric := 0;
  v_desc numeric;
  v_desc_max numeric := 0;
  v_razones text[] := '{}';
  v_credito jsonb;
  v_id uuid := gen_random_uuid();
  v_orden integer := 0;
  v_estado text;
begin
  if not public.vl_vende() then raise exception 'Las notas de venta las registra el vendedor (Comercial) o administración.'; end if;
  select * into v_planta from public.vl_plantas where unidad_id = v_unidad for update;
  if not found then raise exception 'Elija la planta que vende.'; end if;
  if not v_planta.activa then raise exception 'La planta no está habilitada para venta local.'; end if;
  if v_modalidad not in ('retiro', 'entrega') then raise exception 'Elija retiro en planta o entrega en destino.'; end if;
  if v_modalidad = 'entrega' and coalesce(length(btrim(p ->> 'destino')), 0) < 3 then raise exception 'Escriba el destino de la entrega.'; end if;
  if v_forma not in ('contado', 'credito') then raise exception 'Elija contado o crédito.'; end if;

  -- Cliente: registrado o, si es ocasional, se registra con nombre y NIT o CI (o se usa el que ya tiene ese documento).
  if p ? 'ocasional' and jsonb_typeof(p -> 'ocasional') = 'object' then
    v_ocasional := true;
    v_doc := nullif(btrim(p -> 'ocasional' ->> 'documento'), '');
    if coalesce(length(btrim(p -> 'ocasional' ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre del cliente.'; end if;
    if v_doc is null then raise exception 'El NIT o CI del cliente es obligatorio.'; end if;
    if public.documento_normalizado(v_doc) is null then raise exception 'El documento «%» no es válido.', v_doc; end if;
    select id into v_tercero from public.terceros
     where documento_norm = public.documento_normalizado(v_doc) and activo and fusionado_en is null limit 1;
    if v_tercero is null then
      insert into public.terceros (nombre, documento, tipo_documento, pais, telefono)
      values (btrim(p -> 'ocasional' ->> 'nombre'), v_doc,
              coalesce(nullif(p -> 'ocasional' ->> 'tipo_documento', ''), 'ci'), 'BO',
              nullif(btrim(p -> 'ocasional' ->> 'telefono'), ''))
      returning id into v_tercero;
    end if;
    insert into public.erp_tercero_roles (tercero_id, rol) values (v_tercero, 'cliente') on conflict do nothing;
    if v_forma = 'credito' then raise exception 'El cliente ocasional paga al contado.'; end if;
  elsif v_tercero is null or not exists (select 1 from public.terceros where id = v_tercero and activo and fusionado_en is null) then
    raise exception 'Elija el cliente (o regístrelo como cliente ocasional).';
  end if;

  if v_forma = 'contado' then
    v_plazo := 0;
  elsif v_plazo not in (15, 30) then
    raise exception 'El crédito es a 15 o 30 días.';
  end if;

  if jsonb_typeof(p -> 'lineas') <> 'array' or jsonb_array_length(p -> 'lineas') = 0 then raise exception 'Agregue al menos un producto.'; end if;
  if jsonb_array_length(p -> 'lineas') > 10 then raise exception 'Una nota lleva hasta 10 productos.'; end if;

  insert into public.vl_notas (id, unidad_id, numero, codigo, fecha, tercero_id, ocasional, modalidad, destino, fecha_entrega, flete_bs,
                               placa, conductor, forma_pago, plazo_dias, factura_numero, nota, total_lista, total, estado)
  values (v_id, v_unidad, v_planta.siguiente, 'NV-' || v_planta.prefijo || '-' || lpad(v_planta.siguiente::text, 6, '0'), v_hoy,
          v_tercero, v_ocasional, v_modalidad, nullif(btrim(p ->> 'destino'), ''), nullif(p ->> 'fecha_entrega', '')::date,
          nullif(p ->> 'flete_bs', '')::numeric, nullif(upper(btrim(p ->> 'placa')), ''), nullif(btrim(p ->> 'conductor'), ''),
          v_forma, v_plazo, nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), 1, 1, 'por_cobrar');
  update public.vl_plantas set siguiente = siguiente + 1 where unidad_id = v_unidad;

  for v_l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_orden := v_orden + 1;
    select * into v_prod from public.productos where id = nullif(v_l ->> 'producto_id', '')::uuid and activo;
    if not found then raise exception 'Producto % : elija un producto activo.', v_orden; end if;
    if public.presentacion_codigo(v_prod.presentacion) is null or public.presentacion_codigo(v_prod.presentacion) not in ('saco_50', 'saco_40', 'big_bag_1200') or v_prod.nombre ilike 'expeller%' then
      raise exception '% no se vende por saco o big bag.', v_prod.nombre;
    end if;
    v_sacos := nullif(v_l ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos de %.', v_prod.nombre; end if;
    v_lista := public.vl__precio(v_unidad, v_prod.id, v_hoy);
    if v_lista is null then raise exception '% no tiene precio de lista en esta planta: pida a gerencia que lo cargue.', v_prod.nombre; end if;
    v_precio := round(coalesce(nullif(v_l ->> 'precio', '')::numeric, v_lista), 2);
    if v_precio <= 0 then raise exception 'El precio de % debe ser mayor a cero.', v_prod.nombre; end if;
    v_desc := case when v_precio < v_lista then round((v_lista - v_precio) / v_lista * 100, 2) else 0 end;
    v_desc_max := greatest(v_desc_max, v_desc);
    insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
    values (v_id, v_orden, v_prod.id, public.presentacion_codigo(v_prod.presentacion), public.kg_por_unidad(public.presentacion_codigo(v_prod.presentacion)), v_sacos, v_lista, v_precio, v_desc,
            round(v_sacos * v_precio, 2));
    v_total := v_total + round(v_sacos * v_precio, 2);
    v_total_lista := v_total_lista + round(v_sacos * v_lista, 2);
  end loop;

  if v_desc_max > public.erp__param('vl_descuento_max', 5) then v_razones := array_append(v_razones, 'descuento'); end if;
  if v_forma = 'credito' then
    v_credito := public.vl__credito(v_tercero, v_total);
    if v_credito ->> 'limite' is null then
      raise exception 'Este cliente no tiene límite de crédito en Bs: la venta es al contado (o pida a gerencia que fije el límite).';
    end if;
    if not (v_credito ->> 'ok')::boolean then v_razones := array_append(v_razones, 'credito'); end if;
  end if;
  v_estado := case when cardinality(v_razones) > 0 then 'por_aprobar' when v_forma = 'contado' then 'por_cobrar' else 'lista' end;
  update public.vl_notas set total = v_total, total_lista = v_total_lista, descuento_max_pct = v_desc_max, razones = v_razones,
                             estado = v_estado
   where id = v_id;
  if v_estado = 'lista' then perform public.vl__facturar(v_id); end if;
  return v_id;
end $$;
