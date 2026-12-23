-- Venta local a crédito (20280524000100): sin límite, sobre lo disponible o con deuda vencida la solicitud se registra y espera a gerencia;
-- mientras espera no hay deuda, carga, salida ni cobro. Reintentar un formulario no duplica la nota. Todo dentro de una transacción.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ven597@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('adm597@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger597@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('con597@reynales.test') returning id as con \gset
insert into auth.users (email) values ('alm597@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'adm', :'ger');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora'), (:'adm', 'jefe_adm_financiero');
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select public.erp__hoy() as hoy \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 597', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as hi \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
values (:'hi', 'HI-597-01', current_date, current_date + 180, 'saco_50', 'liberado', 'inventario_inicial', 500, 25000) returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 500, 25000);
insert into public.clientes (razon_social, pais, nit_ruc) values ('Sin límite 597', 'BO', '5970001') returning tercero_id as sinl \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Con límite 597', 'BO', '5970002') returning tercero_id as conl \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Vencido 597', 'BO', '5970003') returning tercero_id as venc \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Vencido en dólares 597', 'BO', '5970004') returning tercero_id as vusd \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 597', 'BOB', '5970', 'cobros') returning id as banco \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, sacos, kg, precio_t, importe, vence_fijo, inicial) values
  ('V-597-1', :'venc', :'hoy'::date - 40, 'BOB', 1, 5, 250, 4000, 1000, :'hoy'::date - 10, true), ('V-597-2', :'vusd', :'hoy'::date - 40, 'USD', 6.96, 5, 250, 400, 100, :'hoy'::date - 10, true);
create function pg_temp.nota(t uuid, sacos integer, forma text default 'credito', precio numeric default null, clave text default null) returns jsonb language sql security definer as $$
  select jsonb_strip_nulls(jsonb_build_object('unidad_id', (select id from public.unidades_negocio where nombre = 'Yacuiba'), 'tercero_id', t, 'forma_pago', forma,
    'plazo_dias', case when forma = 'credito' then 30 end, 'clave', clave,
    'lineas', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('producto_id', (select id from public.productos where nombre = 'Harina 597'), 'sacos', sacos, 'precio', precio)))))
$$;
create function pg_temp.razones(n uuid) returns text language sql security definer as $$ select estado || ' ' || array_to_string(razones, ',') from public.vl_notas where id = n $$;
grant execute on function pg_temp.nota(uuid, integer, text, numeric, text), pg_temp.razones(uuid) to authenticated;
select pg_temp.como(:'ger'); set role authenticated;
select public.vl_precio_fijar(:'yac', :'hi', 230, null);
select public.erp_credito_fijar(:'conl', 'BOB', 10000, 30), public.erp_credito_fijar(:'venc', 'BOB', 50000, 30), public.erp_credito_fijar(:'vusd', 'BOB', 50000, 30);
reset role;
select siguiente as sig from public.vl_plantas where unidad_id = :'yac' \gset

-- 1. Cada situación de crédito, registrada por el vendedor.
select pg_temp.como(:'ven'); set role authenticated;
select public.vl_nota_registrar(pg_temp.nota(:'sinl', 31, clave => 'aaaaaaaa-0000-4000-8000-000000000001')) as n1 \gset
select public.vl_nota_registrar(pg_temp.nota(:'conl', 30)) as n2 \gset
select public.vl_nota_registrar(pg_temp.nota(:'conl', 20)) as n3 \gset
select public.vl_nota_registrar(pg_temp.nota(:'venc', 1)) as n4 \gset
select public.vl_nota_registrar(pg_temp.nota(:'vusd', 1)) as n5 \gset
select public.vl_nota_registrar(pg_temp.nota(:'sinl', 10, precio => 200)) as n6 \gset
select public.vl_nota_registrar(pg_temp.nota(:'sinl', 2, 'contado')) as n7 \gset
select pg_temp.verificar(pg_temp.razones(:'n1') = 'por_aprobar credito_sin_limite' and (select total = 7130 from public.vl_notas where id = :'n1'), 'sin límite: la solicitud de Bs 7.130 queda registrada y espera a gerencia');
select pg_temp.verificar(pg_temp.razones(:'n2') = 'lista ', 'crédito suficiente: sigue directo a almacén');
select pg_temp.verificar(pg_temp.razones(:'n3') = 'por_aprobar credito', 'supera lo disponible: espera a gerencia');
select pg_temp.verificar(pg_temp.razones(:'n4') = 'por_aprobar credito_vencido', 'deuda vencida en Bs, con límite libre: espera a gerencia');
select pg_temp.verificar(pg_temp.razones(:'n5') = 'por_aprobar credito_vencido', 'deuda vencida en USD: espera a gerencia');
select pg_temp.verificar(pg_temp.razones(:'n6') = 'por_aprobar descuento,credito_sin_limite', 'descuento y crédito se informan juntos');
select pg_temp.verificar(pg_temp.razones(:'n7') = 'por_cobrar ', 'al contado no cambia nada');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', pg_temp.nota(:'sinl', 1) || '{"plazo_dias": 45}')) like '%15 o 30%', 'el plazo sigue siendo 15 o 30 días');
reset role;

-- 2. En espera: visible en Ventas locales y Aprobaciones; sin deuda, sin movimiento y sin carga, salida ni cobro.
select pg_temp.verificar((select count(*) from public.erp_facturas where tercero_id in (:'sinl', :'conl', :'venc', :'vusd') and nota_venta_id is not null) = 1
                     and (select count(*) from public.movimientos_lote where lote_id = :'lote') = 1 and not exists (select 1 from public.erp_cobros where tercero_id = :'sinl'),
                         'solo la nota autorizada genera deuda; nada mueve existencias ni caja');
select pg_temp.como(:'ger'); set role authenticated;
select pg_temp.verificar((select detalle = 'Crédito a 30 días: cliente sin límite fijado' and puedo_aprobar and monto = 7130 from public.vl_por_aprobar() where id = :'n1')
                     and (select detalle = 'Descuento de 13.04 % · Crédito a 30 días: cliente sin límite fijado' from public.vl_por_aprobar() where id = :'n6')
                     and (select count(*) = 5 from public.vl_por_aprobar() where id in (:'n1', :'n3', :'n4', :'n5', :'n6')), 'las cinco solicitudes están en Aprobaciones con su motivo');
select pg_temp.verificar((select count(*) = 5 from public.vl_notas_lista(:'yac', null, null, 'por_aprobar') where id in (:'n1', :'n3', :'n4', :'n5', :'n6')), 'y en Ventas locales');
select pg_temp.verificar((select (public.vl_nota_detalle(:'n1') -> 'credito' ->> 'limite') is null and public.vl_nota_detalle(:'n1') ->> 'saldo' is null), 'la ficha no muestra saldo mientras espera');
select pg_temp.verificar(not exists (select 1 from public.erp_facturas_lista(:'sinl')), 'no aparece en Cuentas por cobrar');
reset role;
select id as l1 from public.vl_lineas where nota_id = :'n1' \gset
select pg_temp.como(:'alm'); set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.vl_carga_dia(:'yac') where id = :'n1') and exists (select 1 from public.vl_carga_dia(:'yac') where id = :'n2'), 'almacén no la recibe para cargar; la autorizada sí');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cargar(%L, %L)', :'n1', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'lote_id', :'lote', 'sacos', 31)))) like '%no se carga%', 'almacén no puede cargarla');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_salida(%L, %L, %L)', :'n1', '1234ABC', 'Conductor')) like '%no puede salir%', 'portería no puede dejarla salir');
reset role;
select pg_temp.como(:'con'); set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cobrar(%L, %L)', :'n1', '{"medio":"efectivo"}')) is not null, 'caja no la cobra');
reset role;

-- 3. Reintentos.
select pg_temp.como(:'ven'); set role authenticated;
select pg_temp.verificar(public.vl_nota_registrar(pg_temp.nota(:'sinl', 31, clave => 'aaaaaaaa-0000-4000-8000-000000000001')) = :'n1', 'repetir el envío devuelve la misma nota');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', pg_temp.nota(:'sinl', 32, clave => 'aaaaaaaa-0000-4000-8000-000000000001'))) like '%ya registró la nota NV-%', 'el mismo formulario con otros datos avisa y no duplica');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', pg_temp.nota(:'sinl', 0, clave => 'aaaaaaaa-0000-4000-8000-000000000002'))) like '%Escriba los sacos%', 'un error no registra nada');
reset role;
select pg_temp.verificar((select siguiente - :sig from public.vl_plantas where unidad_id = :'yac') = 7 and (select count(*) = 3 from public.vl_notas where tercero_id = :'sinl'), 'ni los reintentos ni los errores gastan números o dejan registros parciales');
select pg_temp.como(:'adm'); set role authenticated;
select public.vl_nota_registrar(pg_temp.nota(:'sinl', 31, clave => 'aaaaaaaa-0000-4000-8000-000000000001')) as n8 \gset
select pg_temp.verificar(:'n8'::uuid <> :'n1'::uuid, 'la clave es de cada usuario');

-- 4. Quién decide.
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_decidir(%L, true, null)', :'n8')) like '%Nadie aprueba%', 'quien registró la solicitud no la aprueba, aunque sea de gerencia');
reset role;
select pg_temp.como(:'ven'); set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_decidir(%L, true, null)', :'n1')) like '%gerencia%', 'el vendedor no aprueba');
reset role;
select pg_temp.como(:'ger'); set role authenticated;
select public.vl_nota_decidir(:'n1', true, null), public.vl_nota_decidir(:'n3', false, 'Supera el límite');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_decidir(%L, true, null)', :'n1')) like '%no espera%', 'no se aprueba dos veces');
reset role;
select pg_temp.verificar((select n.estado = 'lista' and f.total = 7130 and f.vence_fijo = :'hoy'::date + 30 and public.erp__saldo_factura(f.id) = 7130 from public.vl_notas n join public.erp_facturas f on f.id = n.factura_id where n.id = :'n1')
                     and (select count(*) = 1 from public.erp_facturas where nota_venta_id = :'n1'), 'aprobada: una sola deuda de Bs 7.130 a 30 días');
select pg_temp.verificar((select estado = 'rechazada' and factura_id is null from public.vl_notas where id = :'n3'), 'rechazada: sin deuda');
select pg_temp.verificar(not exists (select 1 from public.erp_credito where tercero_id = :'sinl'), 'aprobar una venta no le fija límite al cliente');

-- 5. Recorrido completo: almacén, portería, cuentas por cobrar y cobro.
select pg_temp.como(:'alm'); set role authenticated;
select public.vl_cargar(:'n1', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'lote_id', :'lote', 'sacos', 31)));
select public.vl_salida(:'n1', '1234ABC', 'Conductor de prueba');
reset role;
select pg_temp.verificar((select saldo_unidades = 469 from public.lotes_producidos where id = :'lote') and (select count(*) = 2 from public.movimientos_lote where lote_id = :'lote'), 'los 31 sacos salen una sola vez');
select pg_temp.como(:'con'); set role authenticated;
select pg_temp.verificar((select count(*) = 1 and sum(saldo) = 7130 from public.erp_facturas_lista(:'sinl')), 'está en Cuentas por cobrar por Bs 7.130');
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'sinl', 'moneda', 'BOB', 'recibido', 7130, 'medio', 'transferencia', 'cuenta_id', :'banco', 'referencia', 'OP-597',
  'aplicaciones', jsonb_build_array(jsonb_build_object('factura_id', (select factura_id from public.vl_notas where id = :'n1'), 'monto', 7130)))) as cobro \gset
reset role;
select pg_temp.como(:'ger'); set role authenticated;
select public.erp_cobro_confirmar(:'cobro');
select pg_temp.verificar((select saldo = 0 from public.vl_notas_lista(:'yac', null, null, null) where id = :'n1'), 'Tesorería confirma el cobro y el saldo queda en cero');
reset role;

-- 6. Crédito visible antes de guardar.
select pg_temp.como(:'ven'); set role authenticated;
select pg_temp.verificar((select limite = 10000 and deuda = 6900 and libre = 3100 and vencido = 0 and en_espera = 0 from public.vl_credito_clientes() where tercero_id = :'conl')
                     and (select vencido = 1000 and en_espera = 230 from public.vl_credito_clientes() where tercero_id = :'venc')
                     and (select vencido = 0 and deuda = 0 and vencido_usd = 100 from public.vl_credito_clientes() where tercero_id = :'vusd')
                     and (select limite is null and libre is null and en_espera = 9130 from public.vl_credito_clientes() where tercero_id = :'sinl'), 'el vendedor ve límite, deuda, vencido, disponible y lo que espera autorización');
reset role;
select pg_temp.como(:'alm'); set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.vl_credito_clientes()), 'almacén no ve el crédito de los clientes');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.vl_credito_clientes()', 'execute') and not has_function_privilege('authenticated', 'public.vl__credito(uuid,numeric)', 'execute'), 'permisos de las funciones');
rollback;
