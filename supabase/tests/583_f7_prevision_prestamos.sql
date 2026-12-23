-- F7 · Tesorería. Casos del plan: A10 (cobro a dos cuotas), A11 (orden aprobada sin ejecutar), A12 (traspaso con comisión), A13 (dos monedas) y A15 (previsión).
-- Además préstamos, compromisos, fechas probables, versiones, cuadre y permisos. Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select public.erp__hoy() as hoy \gset

insert into auth.users (email) values ('gg583@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('jaf583@prueba.test') returning id as jaf \gset
insert into auth.users (email) values ('con583@prueba.test') returning id as con \gset
insert into auth.users (email) values ('com583@prueba.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'jaf');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.unidades_negocio (nombre, orden) values ('Planta A 583', 583) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Planta B 583', 584) returning id as pb \gset
insert into public.terceros (nombre, documento) values ('Cliente 583', '5830001') returning id as cli \gset
insert into public.terceros (nombre, documento) values ('Proveedor 583', '5830002') returning id as prv \gset
insert into public.terceros (nombre, documento) values ('Banco acreedor 583', '5830003') returning id as acre \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4, unidad_id) values ('Banco 583', 'BOB', 'corriente', 'banco', '0583', :'pa') returning id as ba \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4, unidad_id) values ('Banco dos 583', 'BOB', 'corriente', 'banco', '0583', :'pa') returning id as bb \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4, unidad_id) values ('Banco USD 583', 'USD', 'corriente', 'banco', '0583', :'pa') returning id as bu \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, unidad_id) values ('Caja A 583', 'BOB', 'efectivo', 'caja', :'pa') returning id as ca \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ca', :'hoy'::date - 30, 100, 'aprobado');
create function pg_temp.prev(p_unidad uuid, p_dias int default 91) returns jsonb language sql as $$ select public.tes_prevision(p_unidad, p_dias) $$;
-- Saldo al final de un día, como lo calcula la pantalla: inicial + entradas − salidas de lo que tiene fecha.
create function pg_temp.saldo(p jsonb, m text, hasta date, ampliado boolean default false) returns numeric language sql as $$
  select (p -> 'inicial' ->> m)::numeric + coalesce(sum(case f ->> 'sentido' when 'entrada' then 1 else -1 end * (f ->> 'monto')::numeric), 0)
    from jsonb_array_elements(p -> 'flujo') f where f ->> 'moneda' = m and (f ->> 'fecha')::date <= hasta and (ampliado or f ->> 'clase' <> 'estimacion')
$$;

-- ===== A15 · Bs 100, pagar 150 el lunes y cobrar 200 el viernes =====
insert into public.erp_compras (tercero_id, moneda, forma_pago, plazo_dias, fecha, total, estado) values (:'prv', 'BOB', 'credito', 3, :'hoy', 150, 'recibida') returning id as co \gset
select public.erp__asentar(:'prv', 'BOB', :'hoy'::date, 'deuda', 'Compra 583', 150, 'compra', :'co');
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('F-583-1', :'cli', :'hoy'::date - 1, 'BOB', 1, 200, true, :'hoy'::date + 7) returning id as fa \gset
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('compra', :'co', :'pa', 'Prueba 583'), ('factura', :'fa', :'pa', 'Prueba 583');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 3) = -50 and pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 6) = -50, 'A15: después de pagar 150 el saldo queda en -50');
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 7) = 150, 'A15: al cobrar 200 el saldo cierra en 150');
select pg_temp.verificar(jsonb_array_length(pg_temp.prev(:'pa', 7) -> 'flujo') = 1 and (pg_temp.prev(:'pa', 7) -> 'despues' -> 0 ->> 'monto')::numeric = 200, 'con 7 días, el cobro del octavo queda en «después»');
select pg_temp.verificar(jsonb_array_length(pg_temp.prev(:'pb') -> 'flujo') = 0, 'la otra planta no muestra nada de esta');
reset role;

-- ===== A11 · Orden aprobada y sin ejecutar =====
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":60,"medio":"efectivo","origen_tipo":"compra","origen_id":"%s"}', :'prv', :'co')::jsonb) as pg \gset
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 2) = 100, 'un pago solo registrado no cambia la programación');
select public.erp_pago_urgente(:'pg', 'Prueba 583');
select pg_temp.como(:'gg');
select public.erp_pago_decidir(:'pg', true, null);
reset role;
select pg_temp.verificar((select sum(monto) = 150 from public.erp_libro where tercero_id = :'prv') and public.erp__saldo_cuenta(:'ca', :'hoy') = 100, 'A11: aprobada la orden, la deuda sigue en 150 y la caja en 100');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy') = 40 and pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 3) = -50, 'A11: la programación pasa 60 a hoy y deja 90 en su vencimiento, sin duplicar');
select pg_temp.como(:'jaf');
select public.erp_pago_hacer(:'pg', :'ca', 'T-583');
select pg_temp.verificar((pg_temp.prev(:'pa') -> 'inicial' ->> 'BOB')::numeric = 40 and pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 7) = 150, 'ejecutado el pago, baja la caja y el cierre previsto es el mismo');
reset role;

-- ===== Vencido y sin fecha: fuera del calendario hasta tener una fecha probable =====
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('F-583-0', :'cli', :'hoy'::date - 40, 'BOB', 1, 500, true, :'hoy'::date - 10) returning id as fv \gset
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('factura', :'fv', :'pa', 'Prueba 583');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 60) = 150 and (select count(*) = 1 and sum((x ->> 'monto')::numeric) = 500 from jsonb_array_elements(pg_temp.prev(:'pa') -> 'fuera') x), 'lo vencido se lista aparte y no suma');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_fecha_fijar(%L, %L, %L, null)', 'factura', :'fv', :'hoy'::date + 10)) like '%en qué se basa%', 'la fecha probable exige un motivo');
select public.tes_fecha_fijar('factura', :'fv', :'hoy'::date + 10, 'El cliente confirmó el depósito');
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'BOB', :'hoy'::date + 10) = 650 and jsonb_array_length(pg_temp.prev(:'pa') -> 'fuera') = 0, 'con fecha probable entra al calendario');
reset role;
select pg_temp.verificar(public.erp__vence(:'fv') = :'hoy'::date - 10, 'el vencimiento pactado no cambia');

-- ===== A10 · Bs 12.000 a dos cuotas de 8.000 y 7.000 =====
insert into public.terceros (nombre, documento) values ('Cliente A10 583', '5830010') returning id as c10 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('A10-1', :'c10', :'hoy'::date - 5, 'BOB', 1, 8000, true, :'hoy'::date + 1) returning id as q1 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('A10-2', :'c10', :'hoy'::date - 5, 'BOB', 1, 7000, true, :'hoy'::date + 31) returning id as q2 \gset
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_cobro_registrar(format('{"tipo":"cobro","tercero_id":"%s","moneda":"BOB","recibido":12000,"medio":"transferencia","cuenta_id":"%s","referencia":"A10"}', :'c10', :'ba')::jsonb) as k10 \gset
reset role;
select pg_temp.verificar(public.erp__saldo_factura(:'q1') = 8000, 'un cobro sin confirmar no baja la deuda');
select pg_temp.como(:'gg'); set local role authenticated; select public.erp_cobro_confirmar(:'k10'); reset role;
select pg_temp.verificar(public.erp__saldo_factura(:'q1') = 0 and public.erp__saldo_factura(:'q2') = 3000, 'A10: la primera cuota queda cancelada y la segunda con 3.000 pendientes');

-- ===== A12 · Traspaso de Bs 5.000 con comisión de Bs 10 =====
select public.erp__saldo_cuenta(:'ba', :'hoy') + public.erp__saldo_cuenta(:'bb', :'hoy') as total \gset
select pg_temp.como(:'jaf'); set local role authenticated;
select public.erp_traspaso_registrar(format('{"origen_id":"%s","destino_id":"%s","monto":5000,"comision":10,"referencia":"TR-583"}', :'ba', :'bb')::jsonb) as tr \gset
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'ba', :'hoy') + public.erp__saldo_cuenta(:'bb', :'hoy') = :total - 10 and public.erp__saldo_cuenta(:'bb', :'hoy') = 5000, 'A12: el total baja solo los 10 de comisión');
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar((select entrada = 12000 and salida = 70 from public.tes_realizado(:'pa', :'hoy', :'hoy') where moneda = 'BOB'), 'lo realizado no cuenta el traspaso: entran 12.000 y salen 60 del pago y 10 de comisión');
select pg_temp.verificar((select sum(final) = :total + 40 - 10 and sum(inicial + entradas - salidas - final) = 0 from public.tes_cuadre(:'hoy'::date - 5, :'hoy', :'pa') where moneda = 'BOB'), 'cuadre: inicial + entradas − salidas = final en cada cuenta');
select pg_temp.verificar((select movimientos = 3 and sin_evidencia = 3 from public.tes_cuadre(:'hoy'::date - 5, :'hoy', :'pa') where cuenta_id = :'ba'), 'tres movimientos todavía sin extracto conciliado');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_traspaso_registrar(%L)', format('{"origen_id":"%s","destino_id":"%s","monto":50,"comision":-1}', :'ba', :'bb'))) like '%negativa%', 'la comisión no es negativa');
select public.erp_traspaso_anular(:'tr', 'Se registró dos veces');
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'ba', :'hoy') + public.erp__saldo_cuenta(:'bb', :'hoy') = :total and (select estado = 'anulado' from public.erp_movimientos_banco where traspaso_id = :'tr'), 'al anular el traspaso se anula su comisión');

-- ===== A13 · USD 100 y Bs 300 a 7 =====
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, unidad_id) values ('Caja B 583', 'BOB', 'efectivo', 'caja', :'pb') returning id as cb \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, unidad_id) values ('Caja B USD 583', 'USD', 'efectivo', 'caja', :'pb') returning id as cu \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'cb', :'hoy'::date - 1, 300, 'aprobado'), (:'cu', :'hoy'::date - 1, 100, 'aprobado');
insert into public.tipos_cambio (fecha, bs_por_usd) values (:'hoy', 7) on conflict (fecha) do update set bs_por_usd = 7;
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((p -> 'inicial' ->> 'BOB')::numeric = 300 and (p -> 'inicial' ->> 'USD')::numeric = 100 and (p ->> 'tc')::numeric = 7
  and (p -> 'inicial' ->> 'BOB')::numeric + (p -> 'inicial' ->> 'USD')::numeric * (p ->> 'tc')::numeric = 1000, 'A13: 300 Bs y 100 USD con su tasa a la vista; equivalen a 1.000 Bs') from (select pg_temp.prev(:'pb') p) x;

-- ===== Préstamos =====
select format('{"tercero_id":"%s","unidad_id":"%s","moneda":"USD","capital":10000,"tasa_anual":8,"fecha":"%s","contrato":"PR-583","cuotas":[{"vence":"%s","capital":4000,"interes":200},{"vence":"%s","capital":6000,"interes":120,"cargos":15}]}',
  :'acre', :'pa', :'hoy', :'hoy'::date + 30, :'hoy'::date + 60) as prj \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_registrar(%L)', (:'prj'::jsonb || '{"capital":9000}')::text)) like '%suma 10000%', 'las cuotas deben sumar el capital');
select public.tes_prestamo_registrar(:'prj'::jsonb) as pr \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_registrar(%L)', :'prj')) like '%ya está registrado%', 'el mismo contrato no se registra dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_decidir(%L, true, null)', :'pr')) like '%Gerente General%', 'la contadora no aprueba préstamos');
select pg_temp.como(:'jaf');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_desembolsar(%L, %L, %L, 10000, %L)', :'pr', :'bu', :'hoy', 'D-1')) like '%no está aprobado%', 'sin aprobación no entra dinero');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(pg_temp.prev(:'pa') -> 'flujo') f where f ->> 'origen_tipo' in ('prestamo', 'cuota_prestamo')), 'un préstamo sin aprobar no está en la previsión');
select pg_temp.como(:'gg'); select public.tes_prestamo_decidir(:'pr', true, null);
select pg_temp.como(:'jaf');
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 90) = -10335 and pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 90, true) = -335, 'aprobado: las cuotas son compromiso; el dinero por recibir, estimación');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_desembolsar(%L, %L, %L, 100, %L)', :'pr', :'ba', :'hoy', 'D-1')) like '%monedas distintas%', 'la cuenta debe ser de la misma moneda');
select public.tes_prestamo_desembolsar(:'pr', :'bu', :'hoy', 10000, 'D-1') as de \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_desembolsar(%L, %L, %L, 1, %L)', :'pr', :'bu', :'hoy', 'D-2')) like '%supera el préstamo%', 'no se recibe más que el préstamo');
select id as cu1 from (select (c ->> 'id')::uuid id, c ->> 'numero' n from jsonb_array_elements(public.tes_prestamo_ver(:'pr') -> 'cuotas') c) x where n = '1' \gset
select public.tes_prestamo_pagar(:'cu1', :'bu', :'hoy', 1000, 200, 0, 'P-1') as p1 \gset
reset role;
select pg_temp.verificar(public.tes__capital(:'pr') = 9000 and public.erp__saldo_cuenta(:'bu', :'hoy') = 8800, 'salen 1.200 de caja y el capital baja solo 1.000');
select pg_temp.verificar((select sum(saldo) = 9000 and max(lado) = 'pasivo' and max(rubro) = 'prestamos' from public.fin__partidas(:'hoy') where origen_id = :'pr'), 'el consolidado muestra 9.000 de deuda con el banco');
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, 3001, 0, 0, %L)', :'cu1', :'bu', :'hoy', 'P-2')) like '%3000.00 de capital pendiente%', 'no se paga más capital que el de la cuota');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, 0, 50, 0, %L)', :'cu1', :'bu', :'hoy', 'P-2')) like '%los registra el Gerente General%', 'un interés mayor que el del plan lo registra Gerencia');
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 30) = 5800 and pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 60) = -335, 'la previsión descuenta lo ya pagado');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_mov_anular(%L, %L)', :'de', 'Error')) like '%anule antes los pagos%', 'no se anula un desembolso que ya se devolvió en parte');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_anular(%L, %L)', :'pr', 'Error')) like '%Gerente General%', 'un préstamo aprobado lo anula Gerencia');
select public.tes_prestamo_mov_anular(:'p1', 'Pagado en otra fecha');
select pg_temp.verificar((select saldo = 10000 from public.tes_prestamos_lista() where id = :'pr') and (public.tes_prestamo_ver(:'pr') -> 'movimientos' -> 1 ->> 'motivo') = 'Pagado en otra fecha', 'anular el pago devuelve el capital y conserva el motivo');
-- Un préstamo anterior al sistema reconoce la deuda sin sumar dinero.
select public.tes_prestamo_registrar((:'prj'::jsonb || format('{"contrato":"PR-583-I","inicial":true,"fecha":"%s"}', :'hoy'::date - 5)::jsonb)) as pi \gset
select pg_temp.como(:'gg'); select public.tes_prestamo_decidir(:'pi', true, null);
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_desembolsar(%L, %L, %L, 1, %L)', :'pi', :'bu', :'hoy', 'D-9')) like '%antes de usar el sistema%' and (select saldo = 10000 from public.tes_prestamos_lista() where id = :'pi'), 'un préstamo inicial reconoce la deuda sin tocar la caja');

-- ===== Compromisos, mínimo y versiones =====
select pg_temp.como(:'con');
select public.tes_compromiso_registrar(format('{"sentido":"salida","clase":"compromiso","concepto":"Sueldos 583","unidad_id":"%s","moneda":"BOB","monto":70,"fecha":"%s","veces":3,"cada":"mes"}', :'pb', :'hoy'::date + 1)::jsonb);
select public.tes_compromiso_registrar(format('{"sentido":"entrada","clase":"estimacion","concepto":"Venta esperada 583","unidad_id":"%s","moneda":"BOB","monto":1000,"fecha":"%s"}', :'pb', :'hoy'::date + 2)::jsonb);
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pb'), 'BOB', :'hoy'::date + 80) = 90 and pg_temp.saldo(pg_temp.prev(:'pb'), 'BOB', :'hoy'::date + 80, true) = 1090, 'los sueldos se repiten tres meses; la venta esperada solo está en el escenario ampliado');
select pg_temp.verificar(pg_temp.error_de('select public.tes_minimo_fijar(''BOB'', 100)') like '%lo fija%', 'la contadora no fija el saldo mínimo');
select pg_temp.como(:'jaf'); select public.tes_minimo_fijar('BOB', 200);
select pg_temp.verificar((pg_temp.prev(:'pb') -> 'minimos' ->> 'BOB')::numeric = 200, 'el saldo mínimo queda a la vista');
select public.tes_version_guardar(:'pb', 'Antes del cambio');
select (x ->> 'origen_id')::uuid as k1 from jsonb_array_elements(pg_temp.prev(:'pb') -> 'flujo') x where x ->> 'concepto' = 'Sueldos 583' order by x ->> 'fecha' limit 1 \gset
select pg_temp.verificar(public.tes_compromiso_cerrar(:'k1', false, true, 'Cambió el plan') = 3, 'anular la serie cierra las tres fechas');
select id as ver from public.tes_versiones_lista() where nota = 'Antes del cambio' \gset
select pg_temp.verificar(pg_temp.saldo(public.tes_version_ver(:'ver') -> 'datos', 'BOB', :'hoy'::date + 80) = 90 and pg_temp.saldo(pg_temp.prev(:'pb'), 'BOB', :'hoy'::date + 80) = 300, 'la versión guardada conserva lo previsto aunque después cambie');
reset role;
select pg_temp.verificar(pg_temp.error_de('update public.tes_versiones set nota = ''x''') like '%no se cambia%', 'una versión no se modifica');

-- ===== Accesos =====
select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.tes_prevision(null, 91)') like '42501%' and pg_temp.error_de('select * from public.tes_prestamos_lista()') like '42501%' and pg_temp.error_de('select * from public.tes_cuadre(current_date, current_date)') like '42501%', 'comercial no ve previsión, préstamos ni cuadre');
select pg_temp.verificar(pg_temp.error_de('select * from public.tes_prestamos') like '42501%' and pg_temp.error_de('select * from public.tes__flujo(null)') like '42501%', 'las tablas y las funciones internas están cerradas');
reset role;
insert into public.fin_usuario_unidades (usuario_id, unidad_id) values (:'con', :'pb');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prevision(%L, 91)', :'pa')) like '%acceso a esa planta%' and (select count(*) = 0 from public.tes_prestamos_lista()) and public.tes_prestamo_ver(:'pr') is null, 'quien tiene una planta asignada no ve la otra');
select pg_temp.verificar((pg_temp.prev(null) -> 'inicial' ->> 'BOB')::numeric = 300, 'y su total incluye solo la suya');
rollback;
