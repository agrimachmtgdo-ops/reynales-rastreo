-- Control de producción · Fase 2c: envasado y transferencias.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('pro168@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab168@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com168@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as leche from public.lineas_planta where codigo = 'leche' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as tarde from public.turnos_plantilla where nombre = 'Tarde' \gset
select pg_temp.verificar((select count(*) = 4 from public.productos where tipo_material = 'subproducto' and codigo like 'SP-%'), 'se crean los 4 subproductos');
select id as partido from public.productos where codigo = 'SP-PAR' \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica) values ('Grano 168', 'terminado', 'GX', true) returning id as base \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, vida_util_dias) values ('Grano 168 C-1', 'terminado', 'GX', :'base', 180) returning id as c1 \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id) values ('Grano 168 C-2', 'terminado', 'GX', :'base') returning id as c2 \gset
update public.lineas_planta set producto_id = :'base' where id = :'leche';
insert into public.silos (codigo, nombre, tipo) values ('SUB-168', 'Subproducto 168', 'silo') returning id as silo \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 168', '4821', true) as jefe \gset
reset role;

-- La tableta abre el turno de leche y envasa
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'leche', :'manana', null, :'jefe', '4821', '[]') ->> 'turno_id' as t1 \gset
select public.opciones_envasado(:'t1') as op \gset
select pg_temp.verificar((select jsonb_array_length(:'op'::jsonb -> 'productos') = 2), 'en leche se envasan las variantes (C-1, C-2), no el producto base');
select pg_temp.verificar((select jsonb_array_length(:'op'::jsonb -> 'subproductos') >= 4), 'la tableta ve los subproductos');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(:'op'::jsonb -> 'silos') s where s ->> 'codigo' = 'SUB-168'), 'la tableta ve los silos');

select gen_random_uuid() as u1 \gset
select pg_temp.verificar((select public.envasar_turno(:'t1', jsonb_build_object('uid', :'u1', 'producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 120, 'jefe_id', :'jefe', 'pin', '0000')) ->> 'estado') = 'pin_incorrecto', 'sin el PIN correcto no se envasa');
select public.envasar_turno(:'t1', jsonb_build_object('uid', :'u1', 'producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 120, 'jefe_id', :'jefe', 'pin', '4821')) as r1 \gset
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and :'r1'::jsonb ->> 'codigo' like 'GX-%-01', 'el envasado crea el lote con el código de siempre');
select :'r1'::jsonb ->> 'lote_id' as lote1 \gset
select pg_temp.verificar((select public.envasar_turno(:'t1', jsonb_build_object('uid', :'u1', 'producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 120, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'estado') = 'repetido', 'un envío repetido no se registra dos veces');
select gen_random_uuid() as u2 \gset
select public.envasar_turno(:'t1', jsonb_build_object('uid', :'u2', 'producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 80, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'lote_id' as lote1b \gset
select pg_temp.verificar(:'lote1b' = :'lote1', 'el segundo envasado del mismo producto y presentación se suma al lote del turno');
select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'c1', 'presentacion', 'big_bag_1200', 'unidades', 2, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'lote_id' as lote_bb \gset
select pg_temp.verificar(:'lote_bb' <> :'lote1', 'otra presentación es otro lote');
select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'c2', 'presentacion', 'granel', 'kg', 3500.5, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'codigo' as cod_c2 \gset
select pg_temp.verificar(:'cod_c2' like 'GX-%-03', 'el código no se repite entre productos del mismo prefijo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.envasar_turno('%s', '{"uid":"%s","producto_id":"%s","presentacion":"saco_50","unidades":5,"jefe_id":"%s","pin":"4821"}')$$, :'t1', gen_random_uuid(), :'base', :'jefe')) like 'Elija un producto que salga%', 'el producto base no se envasa si tiene variantes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.envasar_turno('%s', '{"uid":"%s","producto_id":"%s","presentacion":"saco_50","jefe_id":"%s","pin":"4821"}')$$, :'t1', gen_random_uuid(), :'c1', :'jefe')) like 'Escriba cuántos sacos%', 'pide los sacos');
reset role;
select pg_temp.verificar((select estado = 'en_analisis' and clase = 'terminado' and turno_id = :'t1' and unidades_producidas = 200 and kg_producidos = 10000
                                 and saldo_unidades = 200 and saldo_kg = 10000 and vence = fecha_produccion + 180
                            from public.lotes_producidos where id = :'lote1'), 'lote en análisis con 200 sacos y 10.000 kg, con su turno y vencimiento');
select pg_temp.verificar((select count(*) = 2 from public.movimientos_lote where lote_id = :'lote1' and tipo = 'produccion' and evento_turno_id is not null), 'cada envasado es un movimiento de producción con su evento');
select pg_temp.verificar((select jefe_id = :'jefe' and unidades = 120 and kg = 6000 and detalle -> 0 ->> 'producto' = 'Grano 168 C-1' and detalle -> 0 ->> 'codigo' like 'GX-%' from public.eventos_turno where uid = :'u1'), 'el evento guarda el jefe que firmó, el lote y el producto');

-- Liberado: el siguiente envasado abre otro lote
update public.lotes_producidos set estado = 'liberado' where id = :'lote_bb';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'c1', 'presentacion', 'big_bag_1200', 'unidades', 1, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'lote_id') <> :'lote_bb', 'un lote ya liberado no recibe más sacos');

-- Transferencia de subproducto
select gen_random_uuid() as u3 \gset
select public.transferir_subproducto(:'t1', jsonb_build_object('uid', :'u3', 'producto_id', :'partido', 'silo_id', :'silo', 'kg', 1850)) as r3 \gset
select pg_temp.verificar(:'r3'::jsonb ->> 'codigo' like 'SP-%', 'la transferencia crea un lote SP');
select :'r3'::jsonb ->> 'lote_id' as lote_sp \gset
select public.transferir_subproducto(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'partido', 'silo_id', :'silo', 'kg', 150)) ->> 'lote_id' as lote_sp2 \gset
select pg_temp.verificar(:'lote_sp2' = :'lote_sp', 'otra transferencia al mismo silo y subproducto se suma');
select pg_temp.verificar(pg_temp.error_de(format($$select public.transferir_subproducto('%s', '{"uid":"%s","producto_id":"%s","silo_id":"%s","kg":10}')$$, :'t1', gen_random_uuid(), :'c1', :'silo')) like 'Elija el subproducto%', 'solo se transfieren subproductos');
select pg_temp.verificar((select (s -> 'lotes' -> 0 ->> 'saldo_kg')::numeric = 2000 from jsonb_array_elements(public.silos_para_consumo()) s where s ->> 'codigo' = 'SUB-168'), 'el subproducto aparece para consumir en su silo');
reset role;
select pg_temp.verificar((select estado = 'liberado' and clase = 'subproducto' and presentacion = 'granel' and silo_id = :'silo' and saldo_kg = 2000
                            from public.lotes_producidos where id = :'lote_sp'), 'lote de subproducto liberado, a granel, en el silo');

-- La línea de harina lo consume
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'harina', :'manana', null, :'jefe', '4821', '[]') ->> 'turno_id' as t2 \gset
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'subproducto', 'kg', 1000)) ->> 'evento_id' as e_cons \gset

-- Anular
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_evento_turno('%s', 'error de kg')$$,
  (select id from public.eventos_turno where uid = :'u3'))) like '%ya no tiene lo que entró%', 'no se anula una transferencia ya consumida');
select public.anular_evento_turno(:'e_cons', 'era de otro silo') \g /dev/null
select public.anular_evento_turno((select id from public.eventos_turno where uid = :'u3'), 'error de kg') \g /dev/null
select public.anular_evento_turno((select id from public.eventos_turno where uid = :'u2'), 'contaron dos veces') \g /dev/null
reset role;
select pg_temp.verificar((select saldo_kg = 150 from public.lotes_producidos where id = :'lote_sp'), 'anular la transferencia resta del lote');
select pg_temp.verificar((select saldo_unidades = 120 and saldo_kg = 6000 and unidades_producidas = 120 and kg_producidos = 6000 from public.lotes_producidos where id = :'lote1'), 'anular un envasado resta sacos y kg del lote');
select pg_temp.verificar((select count(*) = 1 from public.movimientos_lote where lote_id = :'lote1' and tipo = 'anulacion_envasado'), 'queda el movimiento de anulación');
-- Un lote cargado no se anula
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, unidades, kg, motivo) values (:'lote1', 'ajuste', 'muestra', -10, -500, 'muestra 168');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_evento_turno('%s', 'otro error')$$,
  (select id from public.eventos_turno where uid = :'u1'))) like '%ya no tiene%', 'no se anula un envasado que ya salió del lote');
reset role;

-- Permisos
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.envasar_turno('%s', '{"uid":"%s"}')$$, :'t1', gen_random_uuid())) like 'Solo la tableta%', 'comercial no envasa');
select pg_temp.verificar(pg_temp.error_de(format($$select public.transferir_subproducto('%s', '{"uid":"%s"}')$$, :'t1', gen_random_uuid())) like 'Solo la tableta%', 'comercial no transfiere');
select pg_temp.verificar(pg_temp.error_de($$select public.codigo_lote_planta(gen_random_uuid(), current_date)$$) is not null, 'las funciones internas no se llaman desde afuera');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.opciones_envasado('%s')$$, :'t1')) is not null, 'un visitante no ve opciones de envasado');
reset role;

-- Limpieza para la ida y vuelta de la reversión
delete from public.movimientos_lote where evento_turno_id is not null or motivo = 'muestra 168';
delete from public.movimientos_lote where lote_id in (select id from public.lotes_producidos where turno_id is not null);
delete from public.eventos_turno;
delete from public.lotes_producidos where turno_id is not null;
delete from public.lecturas_energia_turno;
delete from public.turnos_planta;
delete from public.jefes_turno;
delete from public.silos where codigo = 'SUB-168';
update public.lineas_planta set producto_id = null where id = :'leche';
delete from public.productos where id in (:'c1', :'c2', :'base');
update public.usuarios set perfiles = '{gerencia}' where id = :'tab';
