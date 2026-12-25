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
select pg_temp.verificar((p -> 'inicial' ->> 'BOB')::numeric = 300 and (p -> 'inicial' ->> 'USD')::numeric = 100 and (p -> 'tc' ->> 'valor')::numeric = 7 and (p -> 'tc' ->> 'fecha')::date = :'hoy'::date
  and (p -> 'inicial' ->> 'BOB')::numeric + (p -> 'inicial' ->> 'USD')::numeric * (p -> 'tc' ->> 'valor')::numeric = 1000, 'A13: 300 Bs y 100 USD con su tasa a la vista; equivalen a 1.000 Bs') from (select pg_temp.prev(:'pb') p) x;

-- ===== Préstamos =====
select format('{"tercero_id":"%s","unidad_id":"%s","moneda":"USD","capital":10000,"tasa_anual":8,"fecha":"%s","contrato":"PR-583","cuotas":[{"vence":"%s","capital":4000,"interes":200},{"vence":"%s","capital":6000,"interes":120,"seguro":9,"comision":4,"otros":2}]}',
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
select public.tes_prestamo_pagar(:'cu1', :'bu', :'hoy', '{"capital":1000,"interes":200}', 'P-1') as p1 \gset
reset role;
select pg_temp.verificar(public.tes__capital(:'pr') = 9000 and public.erp__saldo_cuenta(:'bu', :'hoy') = 8800, 'salen 1.200 de caja y el capital baja solo 1.000');
select pg_temp.verificar((select sum(saldo) = 9000 and max(lado) = 'pasivo' and max(rubro) = 'prestamos' from public.fin__partidas(:'hoy') where origen_id = :'pr'), 'el consolidado muestra 9.000 de deuda con el banco');
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, %L, %L)', :'cu1', :'bu', :'hoy', '{"capital":3001}', 'P-2')) like '%3000.00 de capital pendiente%', 'no se paga más capital que el de la cuota');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, %L, %L)', :'cu1', :'bu', :'hoy', '{"interes":50}', 'P-2')) like '%los registra el Gerente General%', 'un interés mayor que el del plan lo registra Gerencia');
select pg_temp.verificar(pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 30) = 5800 and pg_temp.saldo(pg_temp.prev(:'pa'), 'USD', :'hoy'::date + 60) = -335, 'la previsión descuenta lo ya pagado');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_mov_anular(%L, %L)', :'de', 'Error')) like '%anule antes los pagos%', 'no se anula un desembolso que ya se devolvió en parte');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_anular(%L, %L)', :'pr', 'Error')) like '%Gerente General%', 'un préstamo aprobado lo anula Gerencia');
select public.tes_prestamo_mov_anular(:'p1', 'Pagado en otra fecha');
select pg_temp.verificar((select saldo = 10000 from public.tes_prestamos_lista() where id = :'pr') and (public.tes_prestamo_ver(:'pr') -> 'movimientos' -> 1 ->> 'motivo') = 'Pagado en otra fecha', 'anular el pago devuelve el capital y conserva el motivo');
-- Un préstamo anterior al sistema reconoce lo que falta devolver a la fecha de corte, sin sumar dinero.
select (:'prj'::jsonb || format('{"contrato":"PR-583-I","inicial":true,"fecha":"%s","desembolsado_en":"%s","corte":"%s","capital_original":25000}', :'hoy'::date - 400, :'hoy'::date - 395, :'hoy'::date - 1)::jsonb)::text as pij \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_registrar(%L)', (:'pij'::jsonb || '{"capital_original":9000}')::text)) like '%capital original%'
  and pg_temp.error_de(format('select public.tes_prestamo_registrar(%L)', (:'pij'::jsonb - 'corte')::text)) like '%a qué fecha corresponde%', 'un préstamo inicial exige el capital original y la fecha de corte');
reset role;
select public.erp__saldo_cuenta(:'bu', :'hoy') as antes_usd, (select coalesce(sum(monto), 0) from public.erp__movimientos()) as antes_mov \gset
select pg_temp.como(:'jaf'); set local role authenticated;
select public.tes_prestamo_registrar(:'pij'::jsonb) as pi \gset
select pg_temp.como(:'gg'); select public.tes_prestamo_decidir(:'pi', true, null);
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_desembolsar(%L, %L, %L, 1, %L)', :'pi', :'bu', :'hoy', 'D-9')) like '%antes de usar el sistema%'
  and (select saldo = 10000 and capital_original = 25000 and desembolsado_en = :'hoy'::date - 395 from public.tes_prestamos_lista() where id = :'pi'), 'un préstamo inicial reconoce 10.000 pendientes de 25.000');
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'bu', :'hoy') = :antes_usd and (select coalesce(sum(monto), 0) from public.erp__movimientos()) = :antes_mov, 'ni la cuenta ni el libro de caja cambian con la apertura');
select pg_temp.verificar((select sum(saldo) = 10000 from public.fin__partidas(:'hoy') where origen_id = :'pi') and not exists (select 1 from public.fin__partidas(:'hoy'::date - 2) where origen_id = :'pi'), 'la deuda aparece desde la fecha de corte');
select id as ci1 from public.tes_prestamo_cuotas where prestamo_id = :'pi' and numero = 1 \gset
select id as ci2 from public.tes_prestamo_cuotas where prestamo_id = :'pi' and numero = 2 \gset
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, %L, %L)', :'ci1', :'bu', :'hoy'::date - 1, '{"capital":1}', 'P-9')) like '%ya están descontados%', 'no se registra otra vez un pago anterior al corte');
select public.tes_prestamo_pagar(:'ci2', :'bu', :'hoy', '{"interes":100,"seguro":9,"comision":4,"otros":2}', 'P-10') as pc \gset
select pg_temp.verificar((select saldo = 10000 from public.tes_prestamos_lista() where id = :'pi') and (public.tes_prestamo_ver(:'pi') -> 'cuotas' -> 1 -> 'falta') = '{"capital":6000,"interes":20,"seguro":0,"comision":0,"otros":0}'::jsonb, 'interés, seguro, comisión y otros cargos salen de caja sin bajar el capital');

-- ===== Reprogramación =====
select format('{"prestamo_id":"%s","motivo":"Adenda 1 del banco","cuotas":[{"vence":"%s","capital":10000,"interes":500}]}', :'pi', :'hoy'::date + 80) as plj \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_plan_proponer(%L)', jsonb_set(:'plj'::jsonb, '{cuotas,0,capital}', '9000')::text)) like '%debe sumar 10000%', 'el plan nuevo suma el capital que falta programar');
select public.tes_plan_proponer(:'plj'::jsonb) as pl2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_plan_decidir(%L, true, null)', :'pl2')) like '%Gerente General%' and jsonb_array_length(public.tes_prestamo_ver(:'pi') -> 'cuotas') = 2, 'propuesto no cambia nada y lo aprueba Gerencia');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, %L, %L)', :'ci1', :'bu', :'hoy', '{"capital":1}', 'P-9')) like '%en trámite%', 'con un cambio en trámite no se paga capital');
select pg_temp.como(:'gg'); select public.tes_plan_decidir(:'pl2', true, null);
select pg_temp.verificar((select saldo = 10000 and proximo_vence = :'hoy'::date + 80 and proximo_monto = 10500 from public.tes_prestamos_lista() where id = :'pi') and jsonb_array_length(public.tes_prestamo_ver(:'pi') -> 'planes') = 2, 'reprogramado: misma deuda, plan nuevo y el anterior guardado');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_prestamo_pagar(%L, %L, %L, %L, %L)', :'ci1', :'bu', :'hoy', '{"capital":1}', 'P-9')) like '%ya no está vigente%', 'no se paga una cuota del plan reemplazado');

-- ===== Pago anticipado de capital =====
select pg_temp.como(:'jaf');
select public.tes_plan_proponer(format('{"prestamo_id":"%s","motivo":"Pago anticipado con carta del banco","anticipo_capital":4000,"anticipo_interes":30,"anticipo_cargos":5,"anticipo_fecha":"%s","cuotas":[{"vence":"%s","capital":6000,"interes":250}]}', :'pi', :'hoy'::date + 5, :'hoy'::date + 80)::jsonb) as pl3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_plan_pagar(%L, %L, %L, %L)', :'pl3', :'bu', :'hoy', 'A-1')) like '%todavía no está aprobado%', 'el anticipo espera a Gerencia');
select pg_temp.como(:'gg'); select public.tes_plan_decidir(:'pl3', true, null);
select pg_temp.verificar((select count(*) = 2 and sum((f ->> 'monto')::numeric) = 10285 and sum((f ->> 'capital')::numeric) = 10000 from jsonb_array_elements(pg_temp.prev(:'pa') -> 'flujo') f where f ->> 'concepto' like 'Préstamo ' || (select numero from public.tes_prestamos_lista() where id = :'pi') || '%'), 'la previsión pasa al anticipo y al plan nuevo, sin sumar el anterior');
select pg_temp.como(:'jaf');
select public.tes_plan_pagar(:'pl3', :'bu', :'hoy', 'A-1') as an \gset
select pg_temp.verificar((select saldo = 6000 and proximo_monto = 6250 from public.tes_prestamos_lista() where id = :'pi'), 'al pagarlo el capital baja 4.000 y rige el plan nuevo');
select pg_temp.verificar(pg_temp.error_de(format('select public.tes_plan_pagar(%L, %L, %L, %L)', :'pl3', :'bu', :'hoy', 'A-1')) like '%ya se hizo%', 'el anticipo no se paga dos veces');
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'bu', :'hoy') = :antes_usd - 115 - 4035, 'de la cuenta salen 4.035');
select pg_temp.como(:'jaf'); set local role authenticated;
select public.tes_prestamo_mov_anular(:'an', 'El banco lo devolvió');
select pg_temp.verificar((select saldo = 10000 and proximo_monto = 10500 from public.tes_prestamos_lista() where id = :'pi'), 'al anular el anticipo vuelven el capital y el plan anterior');
select pg_temp.como(:'gg'); select public.tes_plan_retirar(:'pl3', 'Ya no se pagará');
select pg_temp.verificar((select sum((f ->> 'capital')::numeric) = 10000 and count(*) = 1 from jsonb_array_elements(pg_temp.prev(:'pa') -> 'flujo') f where f ->> 'concepto' like 'Préstamo ' || (select numero from public.tes_prestamos_lista() where id = :'pi') || '%'), 'retirado el cambio, la previsión vuelve al plan vigente');

-- ===== Escenarios =====
select pg_temp.verificar((e -> 'base' ->> 'cobros_pct')::numeric = 100 and (e -> 'conservador' ->> 'cobros_pct')::numeric = 100 and (e -> 'optimista' ->> 'cobros_atraso')::int = 0 and e -> 'conservador' ->> 'ajustado_en' is null, 'los porcentajes y días nacen neutros: los define Gerencia') from (select pg_temp.prev(:'pa') -> 'escenarios' e) x;
select pg_temp.verificar(pg_temp.error_de('select public.tes_escenario_fijar(''base'', ''{}'')') like '%no se ajusta%', 'el escenario base no se ajusta');
select public.tes_escenario_fijar('conservador', '{"cobros_pct":80,"cobros_atraso":15,"estimaciones":"salidas","vencido_pagar":true,"vencido_cobrar_pct":0,"vencido_cobrar_dias":0}');
select pg_temp.verificar((pg_temp.prev(:'pa') -> 'escenarios' -> 'conservador' ->> 'cobros_pct')::numeric = 80, 'Gerencia ajusta el conservador');
select pg_temp.como(:'jaf');
select pg_temp.verificar(pg_temp.error_de('select public.tes_escenario_fijar(''optimista'', ''{}'')') like '%Gerente General%', 'los supuestos los fija el Gerente General');

-- ===== Compromisos, mínimo y versiones =====
select pg_temp.como(:'con');
select public.tes_compromiso_registrar(format('{"sentido":"salida","clase":"compromiso","rubro":"sueldos","concepto":"Sueldos 583","unidad_id":"%s","moneda":"BOB","monto":70,"fecha":"%s","veces":3,"cada":"mes"}', :'pb', :'hoy'::date + 1)::jsonb);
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
