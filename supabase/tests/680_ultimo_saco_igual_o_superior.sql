-- Último saco con peso inferior, igual o superior al nominal: existencias, traza, conciliación en los dos sentidos y límite de cordura. Datos inventados; se deshace al final.
\ir apoyo/666_base.sql
create function pg_temp.saldo(p uuid) returns text language sql as $$ select saldo_unidades || '/' || saldo_kg::float8 from public.lotes_producidos where id = p $$;
create function pg_temp.d(p_kg text, p_ok boolean default null) returns jsonb language sql as $$ select jsonb_strip_nulls(jsonb_build_object('kg_ultimo', p_kg, 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 680', 'kg_ultimo_confirmado', p_ok)) $$;
create function pg_temp.carga(p_asig uuid, p_lote uuid, n int, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.cargar_lotes_camion(p_asig, jsonb_build_array(jsonb_build_object('lote_id', p_lote, 'cantidad', n) || p_mas), gen_random_uuid()::text) $$;
create function pg_temp.no_carga(p_asig uuid, p_lote uuid, n int, p_mas jsonb default '{}') returns text language sql as $$ select pg_temp.error_de(format('select pg_temp.carga(%L, %L, %s, %L)', p_asig, p_lote, n, p_mas)) $$;
create function pg_temp.saco(p uuid) returns public.lotes_ultimo_saco language sql as $$ select u from public.lotes_ultimo_saco u where lote_id = p and anulado_en is null $$;
create function pg_temp.quitar(p_asig uuid, p_lote uuid) returns void language sql as $$ select public.quitar_lote((select id from public.cargas_lote where asignacion_id = p_asig and lote_producido_id = p_lote)) $$;
select pg_temp.pedido(:'cli', :'hi', :'dst', 700, 10) as pa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '680AAA') as aa \gset
select tercero_id as ter from public.clientes where id = :'cli' \gset
select pg_temp.verificar(has_function_privilege('authenticated', 'public.saco_declarar(uuid,jsonb)', 'execute') and not has_function_privilege('anon', 'public.saco_declarar(uuid,jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.saco__guardar(uuid,integer,numeric,jsonb,text,uuid)', 'execute'), 'permisos: se declara por su función');

-- ═════ Inferior e igual ═════
select pg_temp.lote('HU-680-1', :'hi', 10) as l1 \gset
select pg_temp.lote('HU-680-2', :'hi', 10) as l2 \gset
select pg_temp.como(:'alm');
select pg_temp.carga(:'aa', :'l1', 10, pg_temp.d('32.5')) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l1') = '0/17.5' and (select diferencia_kg = 17.5 and estado = 'pendiente' from pg_temp.saco(:'l1')), 'inferior: como antes, sobran 17,5 kg por conciliar');
select pg_temp.carga(:'aa', :'l2', 10, pg_temp.d('50')) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l2') = '0/0' and (select diferencia_kg = 0 and kg_real = 500 and estado = 'conciliado' and conciliado_por is null and registrado_por = :'alm' and respaldo = 'Ticket 680' from pg_temp.saco(:'l2')), 'igual: queda registrado con su respaldo y sin nada que conciliar');

-- ═════ Superior ═════
select pg_temp.lote('HU-680-3', :'hi', 10) as l3 \gset
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l3', 10, pg_temp.d('54')) like '%necesita 4,0 kg más de los que tiene%Declare ese peso%' and pg_temp.saldo(:'l3') = '10/500' and not exists (select 1 from public.lotes_ultimo_saco where lote_id = :'l3'), 'superior sin existencia: no sale más de lo que hay y no queda nada escrito');
select count(*) as n0 from public.movimientos_lote \gset
select public.saco_declarar(:'l3', pg_temp.d('54')) as s3 \gset
select pg_temp.verificar(pg_temp.saldo(:'l3') = '10/500' and (select count(*) = :n0 from public.movimientos_lote) and (select origen = 'lote' and diferencia_kg = -4 and kg_real = 504 and estado = 'pendiente' from pg_temp.saco(:'l3')), 'declararlo en el lote no crea existencia: la diferencia queda pendiente');
select pg_temp.verificar(public.saco_declarar(:'l3', pg_temp.d('54')) = :'s3' and pg_temp.error_de(format('select public.saco_declarar(%L, %L)', :'l3', pg_temp.d('53'))) like '%solo puede haber uno%', 'repetir el envío devuelve el mismo registro; otro peso no lo reemplaza');
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l3', 10) like '%Pida el ajuste en Lotes › Ajustes%' and pg_temp.no_carga(:'aa', :'l3', 10, pg_temp.d('54')) like '%Pida el ajuste%', 'declarado y sin ajuste aprobado tampoco sale');
select pg_temp.carga(:'aa', :'l3', 4) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l3') = '6/300', 'una carga parcial va con el nominal');
select pg_temp.quitar(:'aa', :'l3');
select pg_temp.verificar((select (x ->> 'sobrante_kg')::numeric = -4 from jsonb_array_elements(public.saco_lista('pendiente')) x where x ->> 'id' = :'s3'), 'la lista dice que al lote le faltan 4 kg');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_conciliar(%L, ''Revisado con el ticket'')', :'s3')) like '%le faltan 4,0 kg%', 'no se concilia mientras al lote le faltan kilos');
select pg_temp.como(:'alm');
select public.saco_pedir_ajuste(:'s3') as sol \gset
select pg_temp.verificar(pg_temp.saldo(:'l3') = '10/500' and (select kg = 4 and unidades is null and estado = 'pendiente' from public.ajustes_lote_solicitudes where id = :'sol'), 'el ajuste pedido suma 4 kg y espera aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'sol')) like '42501%', 'Almacén no aprueba su ajuste');
select pg_temp.como(:'ger'); select public.aprobar_ajuste_lote(:'sol') as r \gset
select pg_temp.como(:'alm'); select pg_temp.carga(:'aa', :'l3', 10) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l3') = '0/0' and (select kg = 504 from public.cargas_lote where asignacion_id = :'aa' and lote_producido_id = :'l3') and exists (select 1 from public.movimientos_lote where lote_id = :'l3' and tipo = 'carga' and kg = -504 and unidades = -10), 'con el ajuste aprobado salen 10 sacos y 504 kg');
select pg_temp.como(:'ger'); select public.saco_conciliar(:'s3', 'Coincide con el ticket 680');
select pg_temp.verificar((select estado = 'conciliado' and conciliado_por = :'ger' and ajuste_solicitud_id = :'sol' from pg_temp.saco(:'l3')), 'conciliado con su ajuste enlazado');
select pg_temp.como(:'alm'); select pg_temp.quitar(:'aa', :'l3');
select pg_temp.verificar(pg_temp.saldo(:'l3') = '10/504' and (select salida_mov_id is null from pg_temp.saco(:'l3')), 'quitar la carga devuelve los 504 kg');
select pg_temp.carga(:'aa', :'l3', 10) as r \gset
-- Un lote que ya tiene los kilos de más los entrega sin otro ajuste.
select pg_temp.lote('HU-680-4', :'hi', 10) as l4 \gset
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) values (:'l4', 'ajuste', 'conteo', 6, 'Conteo con acta 680');
select pg_temp.carga(:'aa', :'l4', 10, pg_temp.d('55')) as r \gset
select pg_temp.verificar(pg_temp.saldo(:'l4') = '0/1' and (select diferencia_kg = -5 and origen = 'carga' and estado = 'pendiente' from pg_temp.saco(:'l4')) and (select kg_nominal = 482.5 + 500 + 504 + 505 from public.erp__carga_camion(:'aa')), 'con existencia sale en el acto, la diferencia queda por conciliar y el camión suma el peso real');
select pg_temp.como(:'ger');
select public.saco_conciliar((select id from pg_temp.saco(:'l4')), 'Coincide con el ticket 680');
select pg_temp.verificar(pg_temp.saldo(:'l4') = '0/1', 'conciliar no movió inventario');

-- ═════ Errores de tecleo ═════
select pg_temp.como(:'alm');
select pg_temp.lote('HU-680-5', :'hi', 10) as l5 \gset
select pg_temp.verificar(pg_temp.no_carga(:'aa', :'l5', 10, pg_temp.d('3.2')) like '%pesaría 3,2 kg y su nominal es 50 kg%confirme%' and pg_temp.error_de(format('select public.saco_declarar(%L, %L)', :'l5', pg_temp.d('56'))) like '%confirme%', 'muy lejos del nominal, pide confirmación expresa');
select pg_temp.verificar(pg_temp.error_de(format('select public.saco_declarar(%L, %L)', :'l5', pg_temp.d('325', true))) like '%más del doble%' and pg_temp.error_de(format('select public.saco_declarar(%L, %L)', :'l5', pg_temp.d('0', true))) like '%mayor que cero%' and pg_temp.error_de(format('select public.saco_declarar(%L, %L)', :'l5', pg_temp.d('NaN', true))) <> '', 'ni confirmando pasa un peso imposible');
select pg_temp.carga(:'aa', :'l5', 10, pg_temp.d('3.2', true)) as r \gset
select pg_temp.verificar((select peso_confirmado and diferencia_kg = 46.8 from pg_temp.saco(:'l5')) and (select not peso_confirmado from pg_temp.saco(:'l1')), 'confirmado, se registra igual y queda anotado que se confirmó');

-- ═════ Venta local ═════
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.vl_notas (codigo, numero, unidad_id, tercero_id, modalidad, forma_pago, plazo_dias, estado, fecha, total_lista, total) values ('NV-680', 680001, :'yac', :'ter', 'retiro', 'credito', 30, 'lista', public.erp__hoy(), 500, 500) returning id as nv \gset
insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe) values (:'nv', 1, :'hi', 'saco_50', 50, 10, 50, 50, 0, 500) returning id as li \gset
select pg_temp.lote('HU-680-6', :'hi', 10) as l6 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'nv', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'l6', 'sacos', 10) || pg_temp.d('53')))) like '%necesita 3,0 kg más%', 'venta local: tampoco sale más de lo que hay');
select public.saco_declarar(:'l6', pg_temp.d('53')) as s6 \gset
select public.saco_pedir_ajuste(:'s6') as sol \gset
select pg_temp.como(:'ger'); select public.aprobar_ajuste_lote(:'sol') as r \gset
select pg_temp.como(:'alm');
select pg_temp.verificar((select cupo = 10 from public.vl_carga_lotes(:'yac') where id = :'l6'), 'la pantalla ofrece los 10 sacos');
select public.vl_cargar(:'nv', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'l6', 'sacos', 10)));
select pg_temp.verificar((select sacos = 10 and kg = 503 from public.vl_cargas where nota_id = :'nv') and pg_temp.saldo(:'l6') = '0/0', 'venta local: salen 10 sacos y 503 kg');
select id as vc from public.vl_cargas where nota_id = :'nv' \gset
select pg_temp.verificar(public.saco__kg_devuelto(:'vc', 4, 0) = 200 and public.saco__kg_devuelto(:'vc', 6, 4) = 303, 'devolución en partes: 4 sacos de 50 kg y después los 303 kg restantes');
select pg_temp.como(:'ger'); select public.vl_nota_anular(:'nv', 'Compra desistida');
select pg_temp.verificar(pg_temp.saldo(:'l6') = '10/503' and (select salida_mov_id is null from pg_temp.saco(:'l6')), 'anular la nota devuelve los 503 kg y el bulto');

-- ═════ Al envasar ═════
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_igual_superior', 'Harina 680', 680, false, :'hi', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-680', 'Harina 680', :'hi', :'lin') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'hi', 'HU-680-G', public.erp__hoy() - 1, 'granel', 'en_produccion', 'produccion', 'terminado', 5000, :'silo') returning id as g \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'g', 'produccion', 5000);
select pg_temp.como(:'adm');
select public.guardar_jefe_turno(null, 'Jefe 680', '668123', true) as jefe \gset
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'silo', 'producto_id', :'hi', 'presentacion', 'saco_50', 'unidades', 10, 'jefe_id', :'jefe', 'pin', '668123') || pg_temp.d('54')) as v \gset
select (:'v'::jsonb -> 'partes' -> 0 ->> 'lote_id') as ls \gset
select pg_temp.verificar(pg_temp.saldo(:'ls') = '10/504' and (select saldo_kg = 4496 from public.lotes_producidos where id = :'g') and (select public.saco__sobrante(id) = 0 from pg_temp.saco(:'ls')), 'envasado: los 504 kg salen del silo, no de la nada, y no hace falta ajuste');
rollback;
