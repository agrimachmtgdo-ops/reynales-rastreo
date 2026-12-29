-- Peso real del último bulto de un lote, al envasar, en la carga del camión y en la venta local (decisión 5 de Gerencia). Datos inventados; se deshace al final.
\ir apoyo/666_base.sql
create function pg_temp.saldo(p uuid) returns text language sql as $$ select saldo_unidades || '/' || saldo_kg::float8 from public.lotes_producidos where id = p $$;
create function pg_temp.carga(p_asig uuid, p_lote uuid, n int, p_kg text default null, p_tipo text default 'ticket', p_resp text default 'Ticket 668') returns jsonb language sql as $$
  select public.cargar_lotes_camion(p_asig, jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('lote_id', p_lote, 'cantidad', n, 'kg_ultimo', p_kg, 'respaldo_tipo', p_tipo, 'respaldo', p_resp))), gen_random_uuid()::text) $$;
create function pg_temp.no_carga(p_asig uuid, p_lote uuid, n int, p_kg text, p_tipo text default 'ticket', p_resp text default 'Ticket 668') returns text language sql as $$
  select pg_temp.error_de(format('select pg_temp.carga(%L, %L, %s, %L, %L, %L)', p_asig, p_lote, n, p_kg, p_tipo, p_resp)) $$;
create function pg_temp.saco(p uuid) returns public.lotes_ultimo_saco language sql as $$ select u from public.lotes_ultimo_saco u where lote_id = p and anulado_en is null $$;
create function pg_temp.quitar(p_asig uuid, p_lote uuid) returns void language sql as $$ select public.quitar_lote((select id from public.cargas_lote where asignacion_id = p_asig and lote_producido_id = p_lote)) $$;

select pg_temp.verificar(has_table_privilege('authenticated', 'public.lotes_ultimo_saco', 'select') and not has_table_privilege('authenticated', 'public.lotes_ultimo_saco', 'insert,update,delete')
  and not has_function_privilege('authenticated', 'public.saco__guardar(uuid,integer,numeric,jsonb,text,uuid)', 'execute') and not has_function_privilege('anon', 'public.saco_conciliar(uuid,text)', 'execute'), 'la declaración solo se escribe por sus funciones');
select pg_temp.pedido(:'cli', :'hi', :'dst', 700, 10) as pa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '668AAA') as aa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '668BBB') as ab \gset
select tercero_id as ter from public.clientes where id = :'cli' \gset

-- ═════ Sin declarar nada, todo igual ═════
select pg_temp.lote('HU-668-0', :'hi', 10) as l0 \gset
select pg_temp.como(:'alm');
select pg_temp.carga(:'aa', :'l0', 10) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l0') = '0/0' and (select kg = 500 from public.cargas_lote where lote_producido_id = :'l0') and not exists (select 1 from public.lotes_ultimo_saco), 'sin último bulto declarado se descuenta el nominal, como siempre');
select pg_temp.quitar(:'aa', :'l0');

-- ═════ En la carga del camión ═════
select pg_temp.lote('HU-668-1', :'hi', 20) as l1 \gset
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l1', 20, '0') like '%mayor que cero%' and pg_temp.no_carga(:'aa', :'l1', 20, '-3') like '%mayor que cero%' and pg_temp.no_carga(:'aa', :'l1', 20, 'abc') like '%Revise el peso%', 'el peso tiene que ser un número mayor que cero');
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l1', 20, '50.1') like '%no puede pesar más que su nominal (50 kg)%' and pg_temp.no_carga(:'aa', :'l1', 20, '50') like '%es un bulto completo%', 'no puede pasar del nominal');
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l1', 20, '32.5', 'ticket', '') like '%Indique el respaldo%' and pg_temp.no_carga(:'aa', :'l1', 20, '32.5', 'otro', 'Ticket 1') like '%Indique el respaldo%', 'sin respaldo no se declara');
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l1', 19, '32.5') like '%sale con todo lo que queda del lote HU-668-1: quedan 20%', 'el último bulto sale con todo lo que queda del lote');
select pg_temp.verificar(pg_temp.saldo(:'l1') = '20/1000' and not exists (select 1 from public.lotes_ultimo_saco), 'lo rechazado no deja nada escrito');
select pg_temp.carga(:'aa', :'l1', 20, '32.5') as r \gset
select pg_temp.verificar((select unidades = 20 and kg_unidad = 50 and kg_nominal = 1000 and kg_real = 982.5 and diferencia_kg = 17.5 and peso_bulto_kg = 32.5 and origen = 'carga' and estado = 'pendiente' and registrado_por = :'alm' and respaldo = 'Ticket 668' from pg_temp.saco(:'l1')),
  'quedan aparte las unidades, el nominal, los kg reales, la diferencia, el respaldo y quién');
select pg_temp.verificar((select unidades = 20 and kg = 982.5 from public.cargas_lote where asignacion_id = :'aa') and (select unidades = -20 and kg = -982.5 from public.movimientos_lote where lote_id = :'l1' and tipo = 'carga') and pg_temp.saldo(:'l1') = '0/17.5',
  'el camión y el inventario llevan el peso real; los 17,5 kg quedan a la vista en el lote, sin ajuste');
select pg_temp.verificar((select sacos = 20 and kg_nominal = 982.5 from public.erp__carga_camion(:'aa')), 'lo que se factura por el camión son 20 sacos y 982,5 kg');
select id as s1 from pg_temp.saco(:'l1') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_conciliar(%L, ''Revisado con el ticket'')', :'s1')) like '42501%', 'Almacén no concilia');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_conciliar(%L, ''Revisado con el ticket'')', :'s1')) like '%conserva 17,5 kg%', 'no se concilia mientras el lote conserva kilos que no existen');
select pg_temp.como(:'alm');
select public.saco_pedir_ajuste(:'s1') as sol \gset
select pg_temp.verificar(pg_temp.saldo(:'l1') = '0/17.5' and (select estado = 'pendiente' and kg = -17.5 and unidades is null from public.ajustes_lote_solicitudes where id = :'sol'), 'pedir el ajuste no mueve inventario: queda esperando aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_pedir_ajuste(%L)', :'s1')) like '%esperando aprobación%', 'no se pide dos veces');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_conciliar(%L, ''Revisado con el ticket'')', :'s1')) like '%apruebe o rechace el ajuste%', 'con el ajuste pendiente tampoco se concilia');
select public.aprobar_ajuste_lote(:'sol') as r \gset
select count(*) as n0 from public.movimientos_lote \gset
select public.saco_conciliar(:'s1', 'Revisado con el ticket de balanza');
select pg_temp.verificar(pg_temp.saldo(:'l1') = '0/0' and (select count(*) = :n0 from public.movimientos_lote) and (select estado = 'conciliado' and conciliado_por = :'ger' and ajuste_solicitud_id = :'sol' from pg_temp.saco(:'l1')), 'conciliado: quién, cuándo y con su ajuste enlazado; conciliar no movió inventario');
-- Al quitar la carga vuelve lo mismo que salió, y al cargar de nuevo sale lo mismo.
select pg_temp.como(:'alm');
select pg_temp.quitar(:'aa', :'l1');
select pg_temp.verificar(pg_temp.saldo(:'l1') = '20/982.5' and (select salida_mov_id is null from pg_temp.saco(:'l1')) and (select kg_nominal is null from public.erp__carga_camion(:'aa')), 'quitar la carga devuelve los 982,5 kg y el bulto vuelve al lote');
select pg_temp.carga(:'aa', :'l1', 5) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l1') = '15/732.5' and (select kg = 250 from public.cargas_lote where asignacion_id = :'aa'), 'una carga parcial va con el nominal: el incompleto es el último');
select pg_temp.verificar(pg_temp.no_carga(:'ab', :'l1', 15, '20') like '%ya está declarado en 32,5 kg%', 'no hay un segundo último bulto en el mismo lote');
select pg_temp.carga(:'ab', :'l1', 15) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l1') = '0/0' and (select kg = 732.5 from public.cargas_lote where asignacion_id = :'ab') and (select kg_nominal = 250 from public.erp__carga_camion(:'aa')) and (select kg_nominal = 732.5 from public.erp__carga_camion(:'ab')),
  'el último camión se lo lleva sin volver a declararlo y cada documento cuadra');
-- Quien quiere cargar más kilos de los que hay recibe la salida, no un saldo negativo.
select pg_temp.lote('HU-668-2', :'hi', 10) as l2 \gset
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) values (:'l2', 'ajuste', 'otro', -12, 'Baja con acta 668');
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l2', 10, null) like '%quedan 488,0 kg y se quieren cargar 500,0 kg: declare el peso real%' and pg_temp.no_carga(:'aa', :'l2', 10, '45') like '%quedan 488,0 kg%' and pg_temp.saldo(:'l2') = '10/488', 'nunca queda saldo negativo');
select pg_temp.carga(:'aa', :'l2', 10, '38', 'foto', 'Foto 12 de la carga') as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l2') = '0/0', 'con su peso real el lote queda en cero');
select pg_temp.como(:'ger');
select public.saco_conciliar((select id from pg_temp.saco(:'l2')), 'La baja ya estaba con acta 668');
select pg_temp.verificar((select estado = 'conciliado' and ajuste_solicitud_id is null from pg_temp.saco(:'l2')), 'si no sobra nada, se concilia sin ajuste');
-- Deshacer una declaración equivocada.
select pg_temp.lote('HU-668-3', :'hi', 10) as l3 \gset
select pg_temp.como(:'alm'); select pg_temp.carga(:'aa', :'l3', 10, '10') as r \gset
select pg_temp.como(:'ger');
select id as s3 from pg_temp.saco(:'l3') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_anular(%L, ''Se leyó mal la balanza'')', :'s3')) like '%primero quite esa carga%', 'no se anula con el bulto en el camión');
select pg_temp.como(:'alm'); select pg_temp.quitar(:'aa', :'l3'); select pg_temp.como(:'ger');
select public.saco_anular(:'s3', 'Se leyó mal la balanza');
select pg_temp.como(:'alm'); select pg_temp.carga(:'aa', :'l3', 10) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l3') = '0/0' and (select anulado_motivo = 'Se leyó mal la balanza' and anulado_por = :'ger' from public.lotes_ultimo_saco where id = :'s3'), 'anulada con motivo, el lote vuelve a su nominal y el registro queda');
-- Un ajuste de todo el lote también usa el peso real.
select pg_temp.lote('HU-668-4', :'hi', 2) as l4 \gset
select pg_temp.carga(:'aa', :'l4', 2, '40') as r \gset
select pg_temp.quitar(:'aa', :'l4');
select public.saco_pedir_ajuste((select id from pg_temp.saco(:'l4'))) as sol \gset
select pg_temp.como(:'ger'); select public.aprobar_ajuste_lote(:'sol') as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l4') = '2/90', 'con el bulto en el lote, el ajuste lo deja en su peso real');
select pg_temp.como(:'alm'); select public.ajustar_lote(:'l4', -2, 'rotura', 'Se rompieron los dos, acta 668') as r \gset
select pg_temp.como(:'ger'); select public.aprobar_ajuste_lote(id) from public.ajustes_lote_solicitudes where lote_id = :'l4' and estado = 'pendiente';
select pg_temp.verificar(pg_temp.saldo(:'l4') = '0/0', 'dar de baja todo el lote no lo deja en negativo');

-- ═════ Factura de exportación o nacional por camión ═════
delete from public.erp_cargos; insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general');
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '668CCC') as ac \gset
select pg_temp.lote('HU-668-5', :'hi', 20) as l5 \gset
select pg_temp.como(:'alm'); select pg_temp.carga(:'ac', :'l5', 20, '30') as r \gset
insert into public.erp_ventas (tipo, documento, tercero_id, producto_id, toneladas, moneda, precio_t, forma_pago, plazo_dias, estado) values ('nacional', 'proforma', :'ter', :'hi', 10, 'BOB', 1000, 'credito', 30, 'aprobada') returning id as ven \gset
select pg_temp.como(:'ger');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ven', 'numero', '668', 'camiones', jsonb_build_array(:'ac'))) as fac \gset
select pg_temp.verificar((select sacos = 20 and peso_saco_kg = 50 and kg = 980 and importe = 980 from public.erp_facturas where id = :'fac'), 'la factura sale por 20 sacos y los 980 kg reales');

-- ═════ Venta local ═════
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
create function pg_temp.nota(p_ter uuid, p_yac uuid, p_prod uuid, p_num int, p_sacos int) returns uuid language plpgsql as $$
declare n uuid; l uuid;
begin
  insert into public.vl_notas (codigo, numero, unidad_id, tercero_id, modalidad, forma_pago, estado, fecha, total_lista, total)
  values ('NV-' || p_num, p_num, p_yac, p_ter, 'retiro', 'contado', 'lista', public.erp__hoy(), 1000, 1000) returning id into n;
  insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
  values (n, 1, p_prod, 'saco_50', 50, p_sacos, 50, 50, 0, 1000) returning id into l;
  return l;
end $$;
select pg_temp.lote('HU-668-6', :'hi', 10) as l6 \gset
select pg_temp.nota(:'ter', :'yac', :'hi', 668001, 10) as li \gset
select nota_id as nv from public.vl_lineas where id = :'li' \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'nv', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'l6', 'sacos', 10, 'kg_ultimo', '60', 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 9')))) like '%no puede pesar más%', 'venta local: tampoco pasa del nominal');
savepoint venta;
select public.vl_cargar(:'nv', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'l6', 'sacos', 10, 'kg_ultimo', '22.5', 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 9')));
select pg_temp.verificar((select sacos = 10 and kg = 472.5 from public.vl_cargas where nota_id = :'nv') and pg_temp.saldo(:'l6') = '0/27.5' and (select origen = 'venta_local' and salida_nota_id = :'nv' from pg_temp.saco(:'l6')), 'venta local: salen 10 sacos y 472,5 kg');
select pg_temp.como(:'ger');
savepoint anular; select public.vl_nota_anular(:'nv', 'Compra desistida');
select pg_temp.verificar(pg_temp.saldo(:'l6') = '10/500' and (select salida_mov_id is null from pg_temp.saco(:'l6')), 'anular la nota devuelve lo que salió y el bulto al lote');
select pg_temp.nota(:'ter', :'yac', :'hi', 668002, 10) as li2 \gset
select pg_temp.como(:'alm');
select public.saco_pedir_ajuste((select id from pg_temp.saco(:'l6'))) as sol \gset
select pg_temp.como(:'ger'); select public.aprobar_ajuste_lote(:'sol') as r \gset
select pg_temp.como(:'alm');
select pg_temp.verificar((select cupo = 10 from public.vl_carga_lotes(:'yac') where id = :'l6' and nota_id = (select nota_id from public.vl_lineas where id = :'li2')), 'la pantalla ofrece los 10 sacos, con el incompleto');
rollback to anular;
-- Devolución en dos partes: los primeros sacos vuelven con su nominal y los últimos, con lo que resta.
update public.vl_notas set estado = 'salio', factura_id = :'fac' where id = :'nv';
insert into public.erp_cargos (usuario_id, cargo) values (:'adm', 'auxiliar_adm');
select pg_temp.como(:'adm');
select id as vc from public.vl_cargas where nota_id = :'nv' \gset
select public.vl_devolucion_registrar(:'nv', jsonb_build_object('motivo', 'Sacos húmedos', 'cargas', jsonb_build_array(jsonb_build_object('carga_id', :'vc', 'sacos', 4)))) as d1 \gset
select public.vl_devolucion_registrar(:'nv', jsonb_build_object('motivo', 'Sacos húmedos', 'cargas', jsonb_build_array(jsonb_build_object('carga_id', :'vc', 'sacos', 6)))) as d2 \gset
select pg_temp.verificar((select (detalle -> 0 ->> 'kg')::numeric = 200 from public.vl_devoluciones where id = :'d1') and (select (detalle -> 0 ->> 'kg')::numeric = 272.5 from public.vl_devoluciones where id = :'d2'), 'devolución: 4 sacos de 50 kg y después los 272,5 kg restantes');
select pg_temp.como(:'ger'); select public.vl_devolucion_decidir(:'d1', true, null);
select pg_temp.verificar((select salida_mov_id is not null from pg_temp.saco(:'l6')) and pg_temp.saldo(:'l6') = '4/227.5', 'con una devolución parcial el bulto incompleto sigue afuera');
select public.vl_devolucion_decidir(:'d2', true, null);
select pg_temp.verificar((select salida_mov_id is null from pg_temp.saco(:'l6')) and pg_temp.saldo(:'l6') = '10/500', 'cuando vuelve toda la carga, vuelve el bulto');
rollback to venta;

-- ═════ Al envasar desde un silo ═════
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_ultimo_saco', 'Harina 668', 668, false, :'hi', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-668', 'Harina 668', :'hi', :'lin') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'hi', 'HU-668-G', public.erp__hoy() - 1, 'granel', 'en_produccion', 'produccion', 'terminado', 5000, :'silo') returning id as g \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'g', 'produccion', 5000);
select pg_temp.como(:'adm');
select public.guardar_jefe_turno(null, 'Jefe 668', '668123', true) as jefe \gset
create function pg_temp.envasar(p_silo uuid, p_prod uuid, p_jefe uuid, n int, p_mas jsonb default '{}', p_pres text default 'saco_50') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', p_silo, 'producto_id', p_prod, 'presentacion', p_pres, 'unidades', n, 'jefe_id', p_jefe, 'pin', '668123') || p_mas) $$;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.envasar(%L, %L, %L, 10, ''{"kg_ultimo": "20"}'')', :'silo', :'hi', :'jefe')) like '%Indique el respaldo%'
  and pg_temp.error_de(format('select pg_temp.envasar(%L, %L, %L, 2, ''{"kg_ultimo": "900", "kg_balanza": "2300", "respaldo_tipo": "ticket", "respaldo": "Ticket 1"}'', ''big_bag_1200'')', :'silo', :'hi', :'jefe')) like '%no los dos%'
  and (select saldo_kg = 5000 from public.lotes_producidos where id = :'g'), 'envasado: pide respaldo y no mezcla los dos pesos de balanza');
select pg_temp.envasar(:'silo', :'hi', :'jefe', 10, '{"kg_ultimo": "20", "respaldo_tipo": "ticket", "respaldo": "Ticket 77"}') as v \gset
select (:'v'::jsonb -> 'partes' -> 0 ->> 'lote_id') as ls, :'v'::jsonb ->> 'id' as env \gset
select pg_temp.verificar(pg_temp.saldo(:'ls') = '10/470' and (select saldo_kg = 4530 from public.lotes_producidos where id = :'g') and (select kg = 470 and unidades = 10 from public.envasados_silo where id = :'env'), 'envasado: salen del silo los 470 kg reales, en 10 sacos');
select pg_temp.verificar((select origen = 'envasado' and envasado_silo_id = :'env' and unidades = 10 and kg_nominal = 500 and kg_real = 470 and diferencia_kg = 30 from pg_temp.saco(:'ls')), 'envasado: quedan aparte nominal, real y diferencia');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.envasar(%L, %L, %L, 5, ''{"kg_ultimo": "20", "respaldo_tipo": "ticket", "respaldo": "Ticket 78"}'')', :'silo', :'hi', :'jefe')) like '%solo puede haber uno%', 'envasado: un solo último bulto por lote');
savepoint env; select public.anular_envasado_silo(:'env', 'Envasado repetido');
select pg_temp.verificar((select saldo_kg = 5000 from public.lotes_producidos where id = :'g') and pg_temp.saldo(:'ls') = '0/0' and not exists (select 1 from public.lotes_ultimo_saco where lote_id = :'ls' and anulado_en is null), 'anular el envasado anula también su último bulto');
rollback to env;
update public.lotes_producidos set estado = 'liberado' where id = :'ls';
select pg_temp.como(:'alm');
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '668DDD') as ad \gset
select pg_temp.carga(:'ad', :'ls', 10) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'ls') = '0/0' and (select kg = 470 from public.cargas_lote where asignacion_id = :'ad'), 'lo envasado incompleto se carga con sus 470 kg y el lote queda en cero');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_anular(%L, ''Se leyó mal la balanza'')', (select id from pg_temp.saco(:'ls')))) like '%se anula ese envasado%', 'lo declarado al envasar se corrige anulando el envasado');
select public.saco_conciliar((select id from pg_temp.saco(:'ls')), 'Coincide con el ticket 77');
-- La lista para conciliar.
select pg_temp.verificar(jsonb_array_length(public.saco_lista('pendiente')) >= 2 and exists (select 1 from jsonb_array_elements(public.saco_lista()) x where x ->> 'lote_id' = :'ls' and x ->> 'estado' = 'conciliado' and x ->> 'salida' = 'Camión 668DDD'), 'la lista muestra lo pendiente y lo conciliado');
select pg_temp.como(null); select pg_temp.verificar(public.saco_lista() is null, 'sin permiso no hay lista');

-- ═════ Al envasar en el turno ═════
select pg_temp.como(:'adm');
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h) values ('torta_ultimo_saco', 'Torta 668', 669, false, :'hi', 5000) returning id as lin2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin2', (now() at time zone 'America/La_Paz' - interval '1 hour')::date, (select id from public.turnos_plantilla order by orden limit 1), :'jefe', now(), 'abierto', :'adm', (now() at time zone 'America/La_Paz' - interval '1 hour')::time, (now() at time zone 'America/La_Paz' + interval '7 hours')::time) returning id as t \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'hi', 'presentacion', 'saco_50', 'unidades', 8, 'jefe_id', :'jefe', 'pin', '668123', 'kg_ultimo', '15', 'respaldo_tipo', 'referencia', 'respaldo', 'Planilla 3')) as v \gset
select id as lt from public.lotes_producidos where turno_id = :'t' \gset
select pg_temp.verificar(pg_temp.saldo(:'lt') = '8/365' and (select kg = 365 and unidades = 8 from public.eventos_turno where turno_id = :'t' and tipo = 'envasado') and (select evento_turno_id is not null and diferencia_kg = 35 from pg_temp.saco(:'lt')), 'envasado del turno: 8 sacos y 365 kg reales');
select public.anular_evento_turno((select id from public.eventos_turno where turno_id = :'t' and tipo = 'envasado'), 'Un saco de más', :'jefe', '668123') as r \gset
select pg_temp.verificar(pg_temp.saldo(:'lt') = '0/0' and not exists (select 1 from public.lotes_ultimo_saco where lote_id = :'lt' and anulado_en is null), 'anular el registro del turno anula su último bulto');
rollback;
