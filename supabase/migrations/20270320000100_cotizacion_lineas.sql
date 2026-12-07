-- =============================================================================
-- Cotización con varios productos (decisión de Ronald 2026-12-04: opción A, un pedido por producto)
--  * cotizacion_lineas: producto, envase, toneladas, tolerancia, precio base, piso y ficha por producto.
--  * Los descuentos pasan a ser de cada línea (linea_id).
--  * Las columnas de producto de cotizaciones quedan como espejo de la línea 1 (toneladas = total),
--    para que las pantallas y reportes anteriores sigan funcionando.
--  * Emitir revisa el piso de cada línea; generar crea un pedido por línea, con su precio neto.
--  * Corrige: el pedido generado queda enlazado al producto del catálogo (antes el texto con el envase no enlazaba).
-- Copia las cotizaciones existentes como una línea cada una. Reversión:
-- supabase/revertir/20270320000100_cotizacion_lineas.sql (solo si ninguna cotización tiene más de una línea).
-- =============================================================================
set search_path = public, extensions;

create table public.cotizacion_lineas (
  id             uuid primary key default gen_random_uuid(),
  cotizacion_id  uuid not null references public.cotizaciones (id) on delete cascade,
  orden          smallint not null check (orden between 1 and 20),
  producto_id    uuid not null references public.productos (id) on delete restrict,
  presentacion   text check (presentacion is null or length(presentacion) <= 60),
  toneladas      numeric(10, 2) not null check (toneladas > 0),
  tolerancia_pct numeric(4, 2) check (tolerancia_pct is null or tolerancia_pct between 0 and 20),
  precio_base    numeric(12, 2) not null check (precio_base > 0),
  -- Al emitir
  precio_piso    numeric(12, 2),
  ficha_id       uuid references public.fichas_especificacion (id) on delete set null,
  -- Al generar el pedido
  pedido_id      uuid references public.pedidos (id) on delete set null,
  unique (cotizacion_id, orden)
);
comment on table public.cotizacion_lineas is 'Productos de la cotización. Cada línea genera su propio pedido.';
create index cotizacion_lineas_producto on public.cotizacion_lineas (producto_id);
create unique index cotizacion_lineas_pedido on public.cotizacion_lineas (pedido_id) where pedido_id is not null;
alter table public.cotizacion_lineas enable row level security;
create policy cotizacion_lineas_leer on public.cotizacion_lineas for select to authenticated
  using (exists (select 1 from public.cotizaciones c where c.id = cotizacion_id and public.puede_ver_precio(c.cliente_id)));
revoke all on public.cotizacion_lineas from anon;
revoke insert, update, delete on public.cotizacion_lineas from authenticated;

alter table public.cotizacion_descuentos add column linea_id uuid references public.cotizacion_lineas (id) on delete cascade;
create index cotizacion_descuentos_linea on public.cotizacion_descuentos (linea_id, orden);

-- Una línea por cotización existente, con lo que ya se fijó al emitir y al generar el pedido.
insert into public.cotizacion_lineas (cotizacion_id, orden, producto_id, presentacion, toneladas, tolerancia_pct, precio_base,
                                      precio_piso, ficha_id, pedido_id)
select id, 1, producto_id, presentacion, toneladas, tolerancia_pct, precio_base, precio_piso, ficha_id, pedido_id
  from public.cotizaciones;
update public.cotizacion_descuentos d set linea_id = l.id
  from public.cotizacion_lineas l where l.cotizacion_id = d.cotizacion_id and l.orden = 1;

-- ---------------------------------------------------------------------------
-- Precios
-- ---------------------------------------------------------------------------
create or replace function public.precio_neto_linea(p_linea uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(l.precio_base
               - coalesce((select sum(valor) from public.cotizacion_descuentos where linea_id = l.id and tipo = 'monto_t'), 0)
               - l.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos where linea_id = l.id and tipo = 'pct'), 0) / 100, 2)
    from public.cotizacion_lineas l join public.cotizaciones c on c.id = l.cotizacion_id
   where l.id = p_linea and public.puede_ver_precio(c.cliente_id)
$$;

-- Se conserva por compatibilidad: precio neto de la línea 1.
create or replace function public.precio_neto_cotizacion(p_id uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select public.precio_neto_linea(l.id) from public.cotizacion_lineas l where l.cotizacion_id = p_id order by l.orden limit 1
$$;

create or replace function public.total_cotizacion(p_id uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(sum(public.precio_neto_linea(l.id) * l.toneladas), 2) from public.cotizacion_lineas l where l.cotizacion_id = p_id
$$;

-- Copia la línea 1 (y el total de toneladas) en las columnas antiguas de la cotización.
create or replace function public.espejar_lineas_cotizacion(p_id uuid)
returns void language sql security definer
set search_path = public as $$
  update public.cotizaciones c set
    producto_id = l.producto_id, presentacion = l.presentacion, tolerancia_pct = l.tolerancia_pct, precio_base = l.precio_base,
    precio_piso = l.precio_piso, ficha_id = l.ficha_id,
    toneladas = (select sum(toneladas) from public.cotizacion_lineas where cotizacion_id = p_id)
    from public.cotizacion_lineas l
   where c.id = p_id and l.cotizacion_id = p_id and l.orden = 1
$$;

-- ---------------------------------------------------------------------------
-- Guardar: p_lineas = [{producto_id, presentacion?, toneladas, tolerancia_pct?, precio_base, descuentos: [{concepto, tipo, valor}]}]
-- Sin p_lineas (pantalla anterior) arma una sola línea con los datos y descuentos de siempre.
-- ---------------------------------------------------------------------------
drop function public.guardar_cotizacion(uuid, jsonb, jsonb);
create function public.guardar_cotizacion(p_id uuid, p_datos jsonb, p_descuentos jsonb, p_lineas jsonb default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_actual public.cotizaciones;
  v_cliente uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_terminos text := nullif(p_datos ->> 'terminos_pago', '');
  v_anticipo numeric := nullif(p_datos ->> 'anticipo_pct', '')::numeric;
  v_saldo integer := nullif(p_datos ->> 'saldo_dias', '')::integer;
  v_recargo jsonb := public.config_comercial('recargo_recojo');
  v_lineas jsonb := p_lineas;
  l jsonb;
  d jsonb;
  v_linea uuid;
  v_prod uuid;
  n integer := 0;
  k integer;
begin
  if v_lineas is null then
    v_lineas := jsonb_build_array(jsonb_build_object(
      'producto_id', p_datos ->> 'producto_id', 'presentacion', p_datos ->> 'presentacion', 'toneladas', p_datos ->> 'toneladas',
      'tolerancia_pct', p_datos ->> 'tolerancia_pct', 'precio_base', p_datos ->> 'precio_base',
      'descuentos', coalesce(p_descuentos, '[]'::jsonb)));
  end if;
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then raise exception 'Elija el cliente.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente cotizan a este cliente.';
  end if;
  if jsonb_typeof(v_lineas) <> 'array' or jsonb_array_length(v_lineas) = 0 then raise exception 'Agregue al menos un producto.'; end if;
  if jsonb_array_length(v_lineas) > 20 then raise exception 'Una cotización admite hasta 20 productos.'; end if;
  for l in select * from jsonb_array_elements(v_lineas) loop
    n := n + 1;
    v_prod := nullif(l ->> 'producto_id', '')::uuid;
    if v_prod is null or not exists (select 1 from public.productos where id = v_prod) then raise exception 'Producto %: elija el producto.', n; end if;
    if coalesce(nullif(l ->> 'toneladas', '')::numeric, 0) <= 0 then raise exception 'Producto %: anote las toneladas.', n; end if;
    if coalesce(nullif(l ->> 'precio_base', '')::numeric, 0) <= 0 then raise exception 'Producto %: anote el precio base por tonelada.', n; end if;
    if jsonb_typeof(coalesce(l -> 'descuentos', '[]'::jsonb)) <> 'array' then raise exception 'Producto %: los descuentos no son válidos.', n; end if;
  end loop;
  if not exists (select 1 from public.ubicaciones where id = nullif(p_datos ->> 'lugar_id', '')::uuid) then raise exception 'Elija el lugar de entrega.'; end if;
  if nullif(p_datos ->> 'despacho_hasta', '') is null then raise exception 'Anote hasta qué fecha se despacha.'; end if;
  if v_terminos is null then raise exception 'Elija los términos de pago.'; end if;
  if nullif(p_datos ->> 'medio_pago', '') is null then raise exception 'Elija el medio de pago.'; end if;
  if v_terminos = 'anticipado' then v_anticipo := 100; v_saldo := null;
  elsif v_terminos = 'anticipo_y_saldo' then
    if v_anticipo is null or v_anticipo <= 0 or v_anticipo >= 100 then raise exception 'Con anticipo y saldo, el anticipo va entre 1 %% y 99 %%.'; end if;
    if v_saldo is null then raise exception 'Anote en cuántos días se paga el saldo (0 = antes de cada embarque).'; end if;
  elsif v_terminos = 'credito' then
    v_anticipo := null;
    if v_saldo is null or v_saldo <= 0 then raise exception 'Con crédito, anote el plazo en días.'; end if;
  else v_anticipo := null; v_saldo := null;
  end if;

  if v_id is not null then
    select * into v_actual from public.cotizaciones where id = v_id for update;
    if v_actual.id is null then raise exception 'La cotización no existe.'; end if;
    if v_actual.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
    if v_actual.numero is not null and v_actual.cliente_id <> v_cliente then
      raise exception 'Una nueva versión mantiene el cliente de la cotización original.';
    end if;
  end if;

  l := v_lineas -> 0;
  if v_id is null then
    insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago,
                                     comercial_id)
    values (v_cliente, (l ->> 'producto_id')::uuid, (l ->> 'toneladas')::numeric, upper(p_datos ->> 'incoterm'),
            (p_datos ->> 'lugar_id')::uuid, (p_datos ->> 'despacho_hasta')::date, (l ->> 'precio_base')::numeric, v_terminos,
            p_datos ->> 'medio_pago',
            coalesce((select comercial_id from public.clientes where id = v_cliente), case when public.es_comercial() then auth.uid() end))
    returning id into v_id;
  end if;

  update public.cotizaciones set
    cliente_id = v_cliente,
    contacto = nullif(btrim(coalesce(p_datos ->> 'contacto', '')), ''),
    incoterm = upper(p_datos ->> 'incoterm'),
    lugar_id = (p_datos ->> 'lugar_id')::uuid,
    despacho_desde = nullif(p_datos ->> 'despacho_desde', '')::date,
    despacho_hasta = (p_datos ->> 'despacho_hasta')::date,
    moneda = coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'),
    terminos_pago = v_terminos,
    anticipo_pct = v_anticipo,
    saldo_dias = v_saldo,
    medio_pago = p_datos ->> 'medio_pago',
    seguro = coalesce(nullif(p_datos ->> 'seguro', ''), 'comprador'),
    recargo_pct_semana = coalesce(nullif(p_datos ->> 'recargo_pct_semana', '')::numeric, (v_recargo ->> 'pct_semana')::numeric),
    recargo_tope_pct = coalesce(nullif(p_datos ->> 'recargo_tope_pct', '')::numeric, (v_recargo ->> 'tope_pct')::numeric),
    validez_dias = coalesce(nullif(p_datos ->> 'validez_dias', '')::integer, (public.config_comercial('cotizacion_validez_dias_habiles') #>> '{}')::integer, 2),
    proximo_seguimiento = nullif(p_datos ->> 'proximo_seguimiento', '')::timestamptz,
    nota_interna = nullif(btrim(coalesce(p_datos ->> 'nota_interna', '')), '')
  where id = v_id;

  delete from public.cotizacion_descuentos where cotizacion_id = v_id;
  delete from public.cotizacion_lineas where cotizacion_id = v_id;
  n := 0;
  for l in select * from jsonb_array_elements(v_lineas) loop
    n := n + 1;
    insert into public.cotizacion_lineas (cotizacion_id, orden, producto_id, presentacion, toneladas, tolerancia_pct, precio_base)
    values (v_id, n, (l ->> 'producto_id')::uuid,
            coalesce(nullif(btrim(coalesce(l ->> 'presentacion', '')), ''), (select presentacion from public.productos where id = (l ->> 'producto_id')::uuid)),
            (l ->> 'toneladas')::numeric, nullif(l ->> 'tolerancia_pct', '')::numeric, (l ->> 'precio_base')::numeric)
    returning id into v_linea;
    k := 0;
    for d in select * from jsonb_array_elements(coalesce(l -> 'descuentos', '[]'::jsonb)) loop
      k := k + 1;
      if length(btrim(coalesce(d ->> 'concepto', ''))) < 2 then raise exception 'Producto %, descuento %: escriba el concepto.', n, k; end if;
      if coalesce(nullif(d ->> 'valor', '')::numeric, 0) <= 0 then raise exception 'Producto %, descuento %: anote el valor.', n, k; end if;
      insert into public.cotizacion_descuentos (cotizacion_id, linea_id, orden, concepto, tipo, valor)
      values (v_id, v_linea, k, btrim(d ->> 'concepto'), coalesce(nullif(d ->> 'tipo', ''), 'monto_t'), (d ->> 'valor')::numeric);
    end loop;
    if public.precio_neto_linea(v_linea) <= 0 then raise exception 'Producto %: los descuentos dejan el precio en cero o menos.', n; end if;
  end loop;
  perform public.espejar_lineas_cotizacion(v_id);
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Emitir: ficha vigente por línea; piso por línea (alcanza con que una quede bajo el piso)
-- ---------------------------------------------------------------------------
create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.despacho_desde is not null and c.despacho_desde < v_hoy then
    raise exception 'El despacho empieza el %, antes de la emisión (%). Cambie «Despacho desde» al % o después.',
      to_char(c.despacho_desde, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
  if c.despacho_hasta < v_hoy then
    raise exception 'El despacho termina el %, antes de la emisión (%). Corrija las fechas de despacho.',
      to_char(c.despacho_hasta, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizacion_lineas l
     set ficha_id = (select id from public.fichas_especificacion f where f.producto_id = l.producto_id and f.vigente)
   where l.cotizacion_id = p_id;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    -- La oferta no vale más allá del último día de despacho.
    vence_el = least(public.sumar_dias_habiles(v_hoy, c.validez_dias), c.despacho_hasta),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador')
  where id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;

create or replace function public.emitir_cotizacion(p_id uuid, p_motivo text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_bajo text := '';
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  update public.cotizacion_lineas l
     set precio_piso = (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, v_hoy))
   where l.cotizacion_id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  if c.moneda = 'USD' then
    for r in select p.nombre, public.precio_neto_linea(l.id) as neto, l.precio_piso as piso
               from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
              where l.cotizacion_id = p_id and l.precio_piso is not null and public.precio_neto_linea(l.id) < l.precio_piso
              order by l.orden loop
      v_bajo := v_bajo || case when v_bajo = '' then '' else '; ' end
                || r.nombre || ' USD ' || to_char(r.neto, 'FM999G990D00') || ' (piso USD ' || to_char(r.piso, 'FM999G990D00') || ')';
    end loop;
  end if;
  if v_bajo <> '' then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
      return 'pendiente_aprobacion';
    end if;
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: bajo el piso: %. Anote el motivo para emitir bajo el piso.', v_bajo;
    end if;
    if length(v_motivo) > 300 then raise exception 'El motivo admite hasta 300 caracteres.'; end if;
    perform public.fijar_emision_cotizacion(p_id);
    update public.cotizaciones set autorizada_en = now(), autorizada_por = auth.uid(), autorizacion_origen = 'emision',
           nota_autorizacion = v_motivo
     where id = p_id;
    return 'enviada';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

-- ---------------------------------------------------------------------------
-- Nueva versión: copia también las líneas y sus descuentos
-- ---------------------------------------------------------------------------
create or replace function public.nueva_version_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_id uuid;
  v_linea uuid;
  r record;
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.numero is null or c.estado not in ('enviada', 'perdida') then
    raise exception 'Solo una cotización emitida (enviada, vencida o perdida) tiene nueva versión.';
  end if;
  if exists (select 1 from public.cotizaciones where anterior_id = p_id) then raise exception 'Esta versión ya tiene una versión siguiente.'; end if;
  insert into public.cotizaciones (anio, numero, version, anterior_id, cliente_id, contacto, comercial_id, producto_id, presentacion, toneladas,
                                   tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base, moneda, terminos_pago,
                                   anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
                                   proximo_seguimiento, nota_interna)
  select anio, numero, (select max(version) + 1 from public.cotizaciones where anio = c.anio and numero = c.numero), id, cliente_id, contacto,
         comercial_id, producto_id, presentacion, toneladas, tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base,
         moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
         proximo_seguimiento, nota_interna
    from public.cotizaciones where id = p_id
  returning id into v_id;
  for r in select * from public.cotizacion_lineas where cotizacion_id = p_id order by orden loop
    insert into public.cotizacion_lineas (cotizacion_id, orden, producto_id, presentacion, toneladas, tolerancia_pct, precio_base)
    values (v_id, r.orden, r.producto_id, r.presentacion, r.toneladas, r.tolerancia_pct, r.precio_base)
    returning id into v_linea;
    insert into public.cotizacion_descuentos (cotizacion_id, linea_id, orden, concepto, tipo, valor)
    select v_id, v_linea, orden, concepto, tipo, valor from public.cotizacion_descuentos where linea_id = r.id;
  end loop;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Generar pedidos: uno por línea, con su precio neto y tolerancia
-- ---------------------------------------------------------------------------
create or replace function public.generar_pedido_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_primero uuid;
  v_codigo text;
  v_req jsonb;
  v_pend jsonb;
  v_varias boolean;
  v_pedidos jsonb := '[]'::jsonb;
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  if c.pedido_id is not null or exists (select 1 from public.cotizacion_lineas where cotizacion_id = p_id and pedido_id is not null) then
    raise exception 'Esta cotización ya generó sus pedidos.';
  end if;
  v_req := public.cotizacion_requisitos_pedido(p_id);
  v_pend := coalesce(v_req -> 'pendientes', '[]'::jsonb);
  if v_req ->> 'modo' = 'bloqueo' and jsonb_array_length(v_pend) > 0 then
    raise exception 'Falta %: suba % en Documentos antes de generar el pedido.',
      case when v_pend ? 'contrato' and v_pend ? 'anticipo' then 'el contrato firmado y el comprobante del anticipo'
           when v_pend ? 'contrato' then 'el contrato firmado' else 'el comprobante del anticipo' end,
      case when jsonb_array_length(v_pend) > 1 then 'ambos' else 'el documento' end;
  end if;
  v_codigo := public.codigo_cotizacion(c.anio, c.numero);
  v_varias := (select count(*) from public.cotizacion_lineas where cotizacion_id = p_id) > 1;
  for r in select l.*, p.nombre from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
            where l.cotizacion_id = p_id order by l.orden loop
    v_pedido := public.guardar_pedido(null, jsonb_build_object(
      'cliente_id', c.cliente_id,
      -- La orden de compra no se repite por cliente: con varios productos lleva el número de línea.
      'orden_compra', 'Prof. ' || v_codigo || case when v_varias then '-' || r.orden else '' end,
      'producto', r.nombre, 'toneladas', r.toneladas,
      'entrega_desde', c.despacho_desde, 'entrega_hasta', c.despacho_hasta, 'destino_id', c.lugar_id, 'incoterm', c.incoterm,
      'origen', 'cotizacion',
      'notas', 'Generado desde la proforma ' || v_codigo || case when c.version > 1 then ' v' || c.version else '' end
               || case when v_varias then ', producto ' || r.orden else '' end
               || coalesce(' · ' || r.presentacion, '') || '.'));
    update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id where id = v_pedido;
    insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                           tolerancia_pct, nota, actualizado_por)
    values (v_pedido, public.precio_neto_linea(r.id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
            c.seguro, r.tolerancia_pct, 'Precio neto de la proforma ' || v_codigo || '.', auth.uid());
    update public.cotizacion_lineas set pedido_id = v_pedido where id = r.id;
    v_pedidos := v_pedidos || to_jsonb(v_pedido);
    if v_primero is null then v_primero := v_pedido; end if;
  end loop;
  -- Los documentos de la cotización quedan con el primer pedido (los demás pedidos los ven por la cotización).
  update public.documentos_comerciales set pedido_id = v_primero where cotizacion_id = p_id;
  update public.cotizaciones set pedido_id = v_primero where id = p_id;
  insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo, con_pendientes, detalle)
  values (p_id, v_primero, 'pedido_generado', jsonb_array_length(v_pend) > 0,
          jsonb_build_object('pendientes', v_pend, 'modo', v_req ->> 'modo', 'pedidos', v_pedidos));
  return v_primero;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.precio_neto_linea(uuid), public.total_cotizacion(uuid), public.espejar_lineas_cotizacion(uuid),
  public.guardar_cotizacion(uuid, jsonb, jsonb, jsonb) from public, anon;
grant execute on function public.precio_neto_linea(uuid), public.total_cotizacion(uuid), public.guardar_cotizacion(uuid, jsonb, jsonb, jsonb)
  to authenticated;
revoke execute on function public.espejar_lineas_cotizacion(uuid), public.fijar_emision_cotizacion(uuid) from authenticated;
