-- ERP · Fase 4 · Posición diaria y cierre mensual (20280311000100). Lista de control, firmas (Jefe adm. financiero y
-- luego Gerente General), mes cerrado sin reapertura, ajustes de cierre con fecha de hoy, posición 7/30 días y aviso de
-- duplicados. Todo dentro de una transacción que se deshace.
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
insert into auth.users (email) values ('ger520@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef520@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('aux520@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('con520@reynales.test') returning id as con \gset
insert into auth.users (email) values ('com520@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'aux', :'con', :'com');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'aux', 'auxiliar_adm'),
                                                        (:'con', 'contadora'), (:'com', 'comercial');
delete from public.tipos_cambio where fecha >= current_date - 70;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 60, 6.96), (current_date, 6.97);
insert into public.terceros (nombre, documento) values ('Bolsas 520', '5200001') returning id as bol \gset
select (date_trunc('month', current_date) - interval '1 month')::date as mp, date_trunc('month', current_date)::date as mh \gset

-- 1. Permisos.
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.erp_meses', 'insert')
                         and not has_table_privilege('authenticated', 'public.erp_ajustes_cierre', 'update')
                         and not has_function_privilege('authenticated', 'public.erp__cierre_paquete(date)', 'execute')
                         and not has_function_privilege('anon', 'public.erp_cierre_firmar_gg(date, text)', 'execute')
                         and has_function_privilege('authenticated', 'public.erp_posicion(integer)', 'execute'),
                         'nadie escribe directo en las tablas del cierre; las internas no se llaman desde la app');

-- 2. Datos del mes pasado: una cuenta de banco con saldo inicial y una comisión; una compra a crédito y su duplicado.
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 520","moneda":"BOB","ultimos4":"5201"}') as bob \gset
reset role;
update public.cuentas_bancarias set creado_en = :'mp'::date where id = :'bob';
set role authenticated;
select public.erp_saldo_inicial_registrar(:'bob', :'mp'::date, 100000);
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_saldo_inicial_decidir(:'bob', true, null);
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_mov_banco_registrar(:'bob', :'mp'::date + 9, 'comision', 50, 'Comisión del mes') as mov \gset
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_compra_registrar(format('{"tercero_id":"%s","fecha":"%s","moneda":"BOB","forma_pago":"credito","plazo_dias":45,"con_factura":true,
  "factura_numero":"F-520","lineas":[{"descripcion":"Bolsas","cantidad":100,"precio":10}]}', :'bol', :'mp'::date + 4)::jsonb) as c1 \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","fecha":"%s","moneda":"BOB","forma_pago":"credito","plazo_dias":45,"con_factura":true,
  "factura_numero":"F-520","lineas":[{"descripcion":"Bolsas","cantidad":100,"precio":10}]}', :'bol', :'mp'::date + 6)::jsonb) as c2 \gset
select pg_temp.verificar(public.erp_duplicado('compra', :'c2') like 'Compra % por 1000.00 BOB', 'aviso de duplicado: mismo proveedor, monto y número de factura');
select pg_temp.verificar((select count(*) = 2 from public.erp_posibles_duplicados() where clase = 'compra'), 'la bandeja marca las dos compras parecidas');
select public.erp_compra_anular(:'c2', 'Registrada dos veces');
select pg_temp.verificar(public.erp_duplicado('compra', :'c1') is null, 'anulada la copia, ya no hay aviso');
reset role;

-- 3. Lista de control: la compra sin aprobar y la conciliación del banco impiden firmar.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_ver(%L)', :'mp')) like '%lo ven el Gerente General%'
                         and (select count(*) = 0 from public.erp_cierre_lista())
                         and pg_temp.falla('select public.erp_posicion(7)') like '%posición la ven%', 'Comercial no ve el cierre ni la posición');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select * from public.erp__cierre_control(%L)', :'mp')) like '%permission denied%',
                         'control interno: no se llama desde la app');
reset role;
select pg_temp.verificar((select cantidad from public.erp__cierre_control(:'mp') where clave = 'compras') = 1
                         and (select cantidad from public.erp__cierre_control(:'mp') where clave = 'bancos') = 1
                         and (select not bloquea from public.erp__cierre_control(:'mp') where clave = 'soya'),
                         'la lista marca la compra sin aprobar y el banco sin conciliar; la soya solo informa');
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and bool_or(en_curso) from public.erp_cierre_lista()), 'la lista de meses va desde el primer movimiento hasta el mes en curso');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mh')) like '%todavía no terminó%', 'el mes en curso no se firma');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mp')) like '%2 pendiente%', 'con pendientes no se firma');
select public.erp_compra_decidir(:'c1', true, null);
select public.erp_compra_recibir(:'c1', null);
reset role;

-- 4. La contadora concilia el banco del mes pasado contra el extracto.
select pg_temp.como(:'con');
set role authenticated;
select public.erp_conciliacion_abrir(:'bob', :'mp') as conc \gset
select public.erp_conciliacion_guardar(:'conc', 99950, array['saldo_inicial|' || :'bob', 'banco|' || :'mov']);
select public.erp_conciliacion_cerrar(:'conc', null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mp')) like '%primero el Jefe%', 'la contadora no firma el cierre');
reset role;

-- 5. Firmas: Jefe, devolución del Gerente General, nueva firma del Jefe y firma del Gerente General.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_gg(%L, null)', :'mp')) like '%Primero firma el Jefe%', 'el Gerente General firma después del Jefe');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar((public.erp_cierre_ver(:'mp') ->> 'puedo_firmar_jefe')::boolean and (public.erp_cierre_ver(:'mp') ->> 'bloqueos')::int = 0,
                         'sin pendientes, el Jefe puede firmar');
select public.erp_cierre_firmar_jefe(:'mp', 'Todo conciliado');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mp')) like '%ya tiene su firma%', 'no firma dos veces');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_devolver(%L, %L)', :'mp', '')) like '%motivo%', 'devolver pide motivo');
select public.erp_cierre_devolver(:'mp', 'Revise la comisión');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(public.erp_cierre_ver(:'mp') ->> 'estado' = 'devuelto' and public.erp_cierre_ver(:'mp') ->> 'devuelto_motivo' = 'Revise la comisión',
                         'el Jefe ve el motivo de la devolución');
select public.erp_cierre_firmar_jefe(:'mp', null);
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cierre_firmar_gg(:'mp', null);
select pg_temp.verificar(public.erp_cierre_ver(:'mp') ->> 'estado' = 'cerrado'
                         and (select fin = 99950 from jsonb_to_recordset(public.erp_cierre_ver(:'mp') -> 'paquete' -> 'cuentas') x(nombre text, fin numeric)
                               where nombre like 'Banco 520%')
                         and jsonb_array_length(public.erp_cierre_ver(:'mp') -> 'paquete' -> 'compras') = 1,
                         'mes cerrado con su paquete: saldo del banco al último día y compras del mes');
reset role;

-- 6. Mes cerrado: no se registra, cambia ni anula nada con fecha de ese mes; no se reabre.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_mov_banco_registrar(%L, %L, %L, 10, %L)', :'bob', :'mp'::date + 20, 'itf', 'ITF'))
                         like '%está cerrado%', 'no se registra con fecha del mes cerrado');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'c1', 'Error de registro')) like '%está cerrado%',
                         'no se anula una compra del mes cerrado');
select public.erp_mov_banco_registrar(:'bob', current_date, 'itf', 10, 'ITF de hoy');
reset role;
select pg_temp.verificar(pg_temp.falla(format('update public.erp_meses set estado = %L where mes = %L', 'devuelto', :'mp')) like '%no se vuelve a abrir%'
                         and pg_temp.falla(format('delete from public.erp_meses where mes = %L', :'mp')) like '%no se vuelve a abrir%',
                         'un mes cerrado no se reabre ni se borra, tampoco fuera de la app');
select pg_temp.verificar(pg_temp.falla(format('update public.erp_movimientos_banco set monto = 60 where id = %L', :'mov')) like '%está cerrado%',
                         'el candado también vale fuera de las funciones');

-- 7. Ajuste de cierre: con fecha de hoy, cita el original; lo aprueba el Gerente General.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_ajuste_cierre_registrar(%L)',
                           format('{"mes_original":"%s","documento":"Mov 1","clase":"cuenta","cuenta_id":"%s","monto":-5,"motivo":"x y z"}', :'mh', :'bob')))
                         like '%mes ya cerrado%', 'el ajuste de cierre es solo para un mes cerrado');
select public.erp_ajuste_cierre_registrar(format('{"mes_original":"%s","documento":"Comisión del mes","clase":"cuenta","cuenta_id":"%s","monto":-5,
  "motivo":"El banco cobró 55, no 50"}', :'mp', :'bob')::jsonb) as aj1 \gset
select public.erp_ajuste_cierre_registrar(format('{"mes_original":"%s","documento":"Compra %s","clase":"deuda","tercero_id":"%s","moneda":"BOB","monto":20,
  "motivo":"Flete de la compra no anotado"}', :'mp', (select numero from public.erp_compras where id = :'c1'), :'bol')::jsonb) as aj2 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_ajuste_cierre_decidir(%L, true, null)', :'aj1')) like '%Gerente General%',
                         'el Jefe no aprueba el ajuste de cierre');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and bool_and(puedo_aprobar) from public.erp_pendientes_cierre()), 'los ajustes llegan a la bandeja del Gerente General');
select pg_temp.verificar((select cantidad = 2 from jsonb_to_recordset(public.erp_cierre_ver(:'mh') -> 'control') x(clave text, cantidad int) where clave = 'ajustes'),
                         'un ajuste sin aprobar figura en la lista de control del mes en curso');
select public.erp_ajuste_cierre_decidir(:'aj1', true, null);
select public.erp_ajuste_cierre_decidir(:'aj2', true, null);
select pg_temp.verificar((select saldo = 99935 from public.erp_cuentas_propias() where id = :'bob')
                         and (select fecha = current_date from public.erp_movimientos_cuenta(:'bob', null, null) where origen_tipo = 'ajuste_cierre'),
                         'el ajuste a la cuenta cuenta hoy: 100.000 − 50 − 10 − 5');
select pg_temp.verificar((select saldo_bob = 1020 from public.erp_saldos() where tercero_id = :'bol')
                         and exists (select 1 from public.erp_libro where origen_tipo = 'ajuste_cierre' and fecha = current_date),
                         'el ajuste de deuda entra al libro con fecha de hoy');

-- 8. Posición diaria.
select pg_temp.verificar((public.erp_posicion(30) ->> 'dias')::int = 30 and (public.erp_posicion(9) ->> 'dias')::int = 7, 'posición a 7 o 30 días');
select pg_temp.verificar((select saldo = 99935 from jsonb_to_recordset(public.erp_posicion(30) -> 'cuentas') x(nombre text, saldo numeric) where nombre like 'Banco 520%'),
                         'la posición trae el saldo de cada cuenta');
select pg_temp.verificar((select (x ->> 'vencido')::numeric + (x ->> 'periodo')::numeric + (x ->> 'despues')::numeric = 1000 and (x ->> 'sin_fecha')::numeric = 20
                            from (select public.erp_posicion(30) -> 'pagar' -> 'BOB' x) y),
                         'lo que debemos: la compra por su vencimiento y el resto sin fecha');
select pg_temp.verificar((public.erp_posicion(30) -> 'cobrar' -> 'USD' ->> 'vencido')::numeric = 0 and public.erp_posicion(7) -> 'soya' ->> 'lotes' = '0',
                         'lo que nos deben y la soya sin precio, en cero');
reset role;
rollback;
