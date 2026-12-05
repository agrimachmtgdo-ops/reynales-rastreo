-- Cotización con varios productos: líneas, descuentos por línea, piso por línea, nueva versión y un pedido por producto.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm191@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('com191@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 191', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 191', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Soya 191', 'Sacos de 50 kg') returning id as p2 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

-- Las cotizaciones anteriores quedaron con una línea cada una.
select pg_temp.verificar(not exists (select 1 from public.cotizaciones c where not exists
  (select 1 from public.cotizacion_lineas l where l.cotizacion_id = c.id and l.orden = 1)), 'cada cotización anterior tiene su línea 1');
select pg_temp.verificar(not exists (select 1 from public.cotizacion_descuentos where linea_id is null), 'los descuentos anteriores quedaron en su línea');

set role authenticated;
select pg_temp.como(:'adm');
select public.fijar_precio_referencia(:'p1', 'FCA', 520, 505, :'hoy'::date - 5, null, null);

\set datos '{"cliente_id": "%s", "incoterm": "FCA", "lugar_id": "%s", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "credito", "saldo_dias": 30, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 58, "tolerancia_pct": 5, "precio_base": 520, "descuentos": [{"concepto": "Humedad", "tipo": "monto_t", "valor": 5}]}, {"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 1, "precio_base": %s, "descuentos": []}]'

-- Guardar con dos productos.
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', :'p2', 430)::jsonb) as c1 \gset
select pg_temp.verificar((select count(*) = 2 from public.cotizacion_lineas where cotizacion_id = :'c1'), 'dos líneas');
select pg_temp.verificar((select presentacion = 'Sacos de 50 kg' from public.cotizacion_lineas where cotizacion_id = :'c1' and orden = 2),
  'el envase sale del producto si no se indica');
select pg_temp.verificar((select count(*) = 1 from public.cotizacion_descuentos d join public.cotizacion_lineas l on l.id = d.linea_id
  where l.cotizacion_id = :'c1' and l.orden = 1), 'el descuento quedó en la línea 1');
select pg_temp.verificar((select public.precio_neto_linea(id) = 515 from public.cotizacion_lineas where cotizacion_id = :'c1' and orden = 1), 'neto de la línea 1');
select pg_temp.verificar(public.total_cotizacion(:'c1') = 42340, 'total = 58 × 515 + 29 × 430');
select pg_temp.verificar((select producto_id = :'p1' and toneladas = 87 and precio_base = 520 from public.cotizaciones where id = :'c1'),
  'las columnas antiguas reflejan la línea 1 y el total de toneladas');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cotizacion(%L, %L::jsonb, '[]', '[]'::jsonb)$q$, :'c1',
  format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20))) like '%al menos un producto%', 'sin productos no se guarda');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cotizacion(%L, %L::jsonb, '[]', %L::jsonb)$q$, :'c1',
  format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20), format(:'lineas', :'p1', :'p2', 0))) like 'Producto 2:%precio base%',
  'el error dice qué producto falla');

-- La pantalla anterior (sin líneas) sigue guardando una línea.
select public.guardar_cotizacion(null, (format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20)::jsonb
  || jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'precio_base', 400)), '[{"concepto": "Calidad", "tipo": "pct", "valor": 10}]') as c0 \gset
select pg_temp.verificar((select count(*) = 1 from public.cotizacion_lineas where cotizacion_id = :'c0'), 'sin líneas arma una sola');
select pg_temp.verificar(public.precio_neto_cotizacion(:'c0') = 360, 'con su descuento');

-- Piso por línea: la soya no tiene precio de lista; la harina queda sobre el piso.
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'sobre el piso se emite');
select pg_temp.verificar((select precio_piso = 505 from public.cotizacion_lineas where cotizacion_id = :'c1' and orden = 1)
  and (select precio_piso is null from public.cotizacion_lineas where cotizacion_id = :'c1' and orden = 2), 'piso fijado por línea');

-- Una línea bajo el piso exige motivo (administrador) o va a gerencia (comercial).
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format('[{"producto_id": "%s", "toneladas": 29, "precio_base": 400}, {"producto_id": "%s", "toneladas": 29, "precio_base": 500}]', :'p2', :'p1')::jsonb) as c2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c2')) like 'BAJO_PISO:%Harina 191 USD 500%piso USD 505%',
  'el aviso nombra el producto bajo el piso');
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'dst', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format('[{"producto_id": "%s", "toneladas": 29, "precio_base": 400}, {"producto_id": "%s", "toneladas": 29, "precio_base": 500}]', :'p2', :'p1')::jsonb) as c3 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c3') = 'pendiente_aprobacion', 'el comercial con una línea bajo el piso va a gerencia');

-- Nueva versión copia las líneas y sus descuentos.
select pg_temp.como(:'adm');
select public.nueva_version_cotizacion(:'c1') as v2 \gset
select pg_temp.verificar((select count(*) = 2 from public.cotizacion_lineas where cotizacion_id = :'v2'), 'la versión 2 tiene las dos líneas');
select pg_temp.verificar(public.total_cotizacion(:'v2') = 42340, 'con los mismos descuentos');
select pg_temp.verificar((select bool_and(precio_piso is null and pedido_id is null) from public.cotizacion_lineas where cotizacion_id = :'v2'),
  'sin piso ni pedido hasta emitirla');

-- Aprobar y generar: un pedido por producto, con su precio neto y tolerancia.
select public.aprobar_cotizacion(:'c1', 'telefono', 'Juana por teléfono');
select public.generar_pedido_cotizacion(:'c1') as ped \gset
select pg_temp.verificar((select count(*) = 2 from public.pedidos where cotizacion_id = :'c1'), 'dos pedidos');
select pg_temp.verificar((select bool_and(pedido_id is not null) from public.cotizacion_lineas where cotizacion_id = :'c1'), 'cada línea con su pedido');
select pg_temp.verificar((select p.producto_id = :'p1' and p.toneladas = 58 and p.orden_compra like 'Prof. %-1' and k.precio_t = 515 and k.tolerancia_pct = 5
  from public.cotizacion_lineas l join public.pedidos p on p.id = l.pedido_id join public.condiciones_pedido k on k.pedido_id = p.id
  where l.cotizacion_id = :'c1' and l.orden = 1), 'pedido 1: harina 58 t a 515, enlazado al producto');
select pg_temp.verificar((select p.producto_id = :'p2' and p.toneladas = 29 and p.orden_compra like 'Prof. %-2' and k.precio_t = 430 and k.tolerancia_pct = 1
  from public.cotizacion_lineas l join public.pedidos p on p.id = l.pedido_id join public.condiciones_pedido k on k.pedido_id = p.id
  where l.cotizacion_id = :'c1' and l.orden = 2), 'pedido 2: soya 29 t a 430');
select pg_temp.verificar((select pedido_id = :'ped' from public.cotizaciones where id = :'c1'), 'la cotización apunta al primer pedido');
select pg_temp.verificar((select jsonb_array_length(detalle -> 'pedidos') = 2 from public.cotizacion_eventos where cotizacion_id = :'c1'),
  'el evento lista los dos pedidos');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'c1')) like '%ya generó%', 'no se genera dos veces');

-- Nadie escribe las líneas directo.
select pg_temp.verificar(pg_temp.error_de(format('delete from public.cotizacion_lineas where cotizacion_id = %L', :'c1')) like '%permission%',
  'sin escritura directa');
reset role;
select 'ok - 191_cotizacion_lineas';
