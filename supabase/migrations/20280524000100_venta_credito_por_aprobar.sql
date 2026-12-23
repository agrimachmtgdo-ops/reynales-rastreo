-- Venta local a crédito: la solicitud se registra y espera a Gerencia (incidente del 23-dic-2026, Yacuiba).
-- Antes, un cliente sin límite de crédito hacía fallar el registro: la nota no quedaba en ninguna pantalla y Gerencia no podía decidir.
-- Ahora sin límite, por encima de lo disponible o con deuda vencida, la nota nace «por_aprobar»: no genera deuda ni se puede cargar.
-- No cambia límites, saldos, notas existentes, permisos ni el momento en que nace la deuda (al autorizarse el crédito).

-- Reintentos: cada formulario lleva una clave; repetir el envío devuelve la misma nota.
alter table public.vl_notas add column clave_registro uuid, add column huella_registro text;
create unique index vl_notas_clave_registro on public.vl_notas (registrado_por, clave_registro) where clave_registro is not null;

-- Situación de crédito de un cliente. La deuda en dólares no se suma a la de bolivianos: solo se mira si está vencida.
create or replace function public.vl__credito(p_tercero uuid, p_monto numeric) returns jsonb
language sql stable security definer set search_path = public as $$
  with c as (select limite, plazo_dias from public.erp_credito where tercero_id = p_tercero and moneda = 'BOB'),
       f as (select f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) < public.erp__hoy() pasada
               from public.erp_facturas f where f.tercero_id = p_tercero and f.estado = 'emitida'),
       d as (select coalesce(sum(saldo) filter (where moneda = 'BOB'), 0) deuda,
                    coalesce(sum(saldo) filter (where moneda = 'BOB' and pasada), 0) vencido,
                    coalesce(sum(saldo) filter (where moneda = 'USD' and pasada), 0) vencido_usd
               from f)
  select jsonb_build_object('limite', (select limite from c), 'plazo_dias', (select plazo_dias from c),
                            'deuda', d.deuda, 'vencido', d.vencido, 'vencido_usd', d.vencido_usd,
                            'libre', (select limite from c) - d.deuda,
                            'ok', coalesce((select limite from c) is not null and d.vencido <= 0.009 and d.vencido_usd <= 0.009
                                           and d.deuda + coalesce(p_monto, 0) <= (select limite from c) + 0.009, false))
    from d
$$;

-- Crédito de los clientes con límite, deuda o solicitudes en espera, para mostrarlo antes de guardar. Quien no aparece no tiene ninguna de las tres.
create function public.vl_credito_clientes()
returns table (tercero_id uuid, limite numeric, plazo_dias integer, deuda numeric, vencido numeric, vencido_usd numeric, libre numeric, en_espera numeric)
language sql stable security definer set search_path = public as $$
  select q.id, (x.c ->> 'limite')::numeric, (x.c ->> 'plazo_dias')::integer, (x.c ->> 'deuda')::numeric, (x.c ->> 'vencido')::numeric,
         (x.c ->> 'vencido_usd')::numeric, (x.c ->> 'libre')::numeric,
         coalesce((select sum(n.total) from public.vl_notas n where n.tercero_id = q.id and n.forma_pago = 'credito' and n.estado = 'por_aprobar'), 0)
    from (select c.tercero_id id from public.erp_credito c where c.moneda = 'BOB'
          union select f.tercero_id from public.erp_facturas f where f.estado = 'emitida'
          union select n.tercero_id from public.vl_notas n where n.forma_pago = 'credito' and n.estado = 'por_aprobar') q
   cross join lateral (select public.vl__credito(q.id, 0) c) x
   where public.vl_vende() or public.vl_ve()
$$;
revoke execute on function public.vl_credito_clientes() from public, anon;
grant execute on function public.vl_credito_clientes() to authenticated;

create or replace function public.vl_nota_registrar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  v_pres text;
  v_clave uuid := nullif(p ->> 'clave', '')::uuid;
  v_huella text := md5((p - 'clave')::text);
  v_previa public.vl_notas;
begin
  if not public.vl_vende() then raise exception 'Las notas de venta las registra el vendedor (Comercial) o administración.'; end if;
  select * into v_planta from public.vl_plantas where unidad_id = v_unidad for update;
  if not found then raise exception 'Elija la planta que vende.'; end if;
  -- Reintento del mismo formulario: devuelve la nota ya registrada, sin crear otra. La planta ya está bloqueada: dos envíos a la vez pasan de a uno.
  if v_clave is not null then
    select * into v_previa from public.vl_notas where registrado_por = auth.uid() and clave_registro = v_clave;
    if found then
      if v_previa.huella_registro is distinct from v_huella then
        raise exception 'Este formulario ya registró la nota %. Ábrala en Ventas locales; para otra venta, empiece una nota nueva.', v_previa.codigo;
      end if;
      return v_previa.id;
    end if;
  end if;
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
                               placa, conductor, forma_pago, plazo_dias, factura_numero, nota, total_lista, total, estado,
                               clave_registro, huella_registro)
  values (v_id, v_unidad, v_planta.siguiente, 'NV-' || v_planta.prefijo || '-' || lpad(v_planta.siguiente::text, 6, '0'), v_hoy,
          v_tercero, v_ocasional, v_modalidad, nullif(btrim(p ->> 'destino'), ''), nullif(p ->> 'fecha_entrega', '')::date,
          nullif(p ->> 'flete_bs', '')::numeric, nullif(upper(btrim(p ->> 'placa')), ''), nullif(btrim(p ->> 'conductor'), ''),
          v_forma, v_plazo, nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), 1, 1, 'por_cobrar',
          v_clave, v_huella);
  update public.vl_plantas set siguiente = siguiente + 1 where unidad_id = v_unidad;

  for v_l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_orden := v_orden + 1;
    select * into v_prod from public.productos where id = nullif(v_l ->> 'producto_id', '')::uuid and activo;
    if not found then raise exception 'Producto % : elija un producto activo.', v_orden; end if;
    v_pres := public.presentacion_codigo(v_prod.presentacion);
    -- Descarte comercializable: a granel, por kilo pesado (la cantidad de la línea son kilos).
    if public.vende_a_granel(v_prod.id) then v_pres := 'granel';
    elsif v_pres is null or v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') or v_prod.nombre ilike 'expeller%' then
      raise exception '% no se vende por saco o big bag.', v_prod.nombre;
    end if;
    v_sacos := nullif(v_l ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los % de %.', case when v_pres = 'granel' then 'kilos' else 'sacos' end, v_prod.nombre; end if;
    v_lista := public.vl__precio(v_unidad, v_prod.id, v_hoy);
    if v_lista is null then raise exception '% no tiene precio de lista en esta planta: pida a gerencia que lo cargue.', v_prod.nombre; end if;
    v_precio := round(coalesce(nullif(v_l ->> 'precio', '')::numeric, v_lista), 2);
    if v_precio <= 0 then raise exception 'El precio de % debe ser mayor a cero.', v_prod.nombre; end if;
    v_desc := case when v_precio < v_lista then round((v_lista - v_precio) / v_lista * 100, 2) else 0 end;
    v_desc_max := greatest(v_desc_max, v_desc);
    insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
    values (v_id, v_orden, v_prod.id, v_pres, case when v_pres = 'granel' then 1 else public.kg_por_unidad(v_pres) end, v_sacos, v_lista, v_precio, v_desc,
            round(v_sacos * v_precio, 2));
    v_total := v_total + round(v_sacos * v_precio, 2);
    v_total_lista := v_total_lista + round(v_sacos * v_lista, 2);
  end loop;

  if v_desc_max > public.erp__param('vl_descuento_max', 5) then v_razones := array_append(v_razones, 'descuento'); end if;
  if v_forma = 'credito' then
    v_credito := public.vl__credito(v_tercero, v_total);
    -- Fuera de lo autorizado la venta no se rechaza: queda como solicitud y espera a gerencia, sin deuda y sin poder cargarse.
    if v_credito ->> 'limite' is null then v_razones := array_append(v_razones, 'credito_sin_limite');
    elsif (v_credito ->> 'deuda')::numeric + v_total > (v_credito ->> 'limite')::numeric + 0.009 then v_razones := array_append(v_razones, 'credito');
    end if;
    if (v_credito ->> 'vencido')::numeric > 0.009 or (v_credito ->> 'vencido_usd')::numeric > 0.009 then
      v_razones := array_append(v_razones, 'credito_vencido');
    end if;
  end if;
  v_estado := case when cardinality(v_razones) > 0 then 'por_aprobar' when v_forma = 'contado' then 'por_cobrar' else 'lista' end;
  update public.vl_notas set total = v_total, total_lista = v_total_lista, descuento_max_pct = v_desc_max, razones = v_razones,
                             estado = v_estado
   where id = v_id;
  if v_estado = 'lista' then perform public.vl__facturar(v_id); end if;
  return v_id;
end $function$;

create or replace function public.vl_por_aprobar()
returns table (clase text, id uuid, codigo text, cliente text, detalle text, monto numeric, registrado_por text, registrado_en timestamptz,
               puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select 'nota', n.id, n.codigo, t.nombre,
         array_to_string(array(select case r when 'descuento' then 'Descuento de ' || n.descuento_max_pct || ' %'
                                             when 'credito_sin_limite' then 'Crédito a ' || n.plazo_dias || ' días: cliente sin límite fijado'
                                             when 'credito' then 'Crédito a ' || n.plazo_dias || ' días: supera lo disponible'
                                             when 'credito_vencido' then 'Cliente con deuda vencida' end from unnest(n.razones) r), ' · '),
         n.total, u.nombre, n.registrado_en, public.vl_aprueba() and n.registrado_por is distinct from auth.uid()
    from public.vl_notas n join public.terceros t on t.id = n.tercero_id left join public.usuarios u on u.id = n.registrado_por
   where n.estado = 'por_aprobar' and public.vl_ve()
  union all
  select 'devolucion', d.id, n.codigo, t.nombre, d.sacos || ' sacos · ' || d.motivo, d.monto, u.nombre, d.registrado_en,
         public.vl_aprueba() and d.registrado_por is distinct from auth.uid()
    from public.vl_devoluciones d join public.vl_notas n on n.id = d.nota_id join public.terceros t on t.id = n.tercero_id
    left join public.usuarios u on u.id = d.registrado_por
   where d.estado = 'propuesta' and public.vl_ve()
  order by registrado_en
$$;
