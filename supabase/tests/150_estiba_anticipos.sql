-- Pago a cuadrillas P4: anticipos con tope del 80 %, descuentos por tipo y saldo en contra que pasa a la semana siguiente.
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
create function pg_temp.cua(liq jsonb, nombre text) returns jsonb language sql as $$
  select c from jsonb_array_elements(liq -> 'cuadrillas') c where c ->> 'nombre' = nombre
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.cua(jsonb, text) to authenticated, anon;


-- Aísla esta prueba de los datos que dejaron las anteriores en la misma base local.
delete from public.pagos_estiba;
delete from public.anticipos_estiba;
update public.liquidaciones_estiba set saldo_llevado_a = null;
delete from public.diferencias_estiba;
delete from public.liquidaciones_estiba;
delete from public.historial_liquidacion_estiba;
delete from public.ajustes_estiba;
delete from public.trabajos_camion;
delete from public.tarifas_estiba_vigencia;
update public.asignaciones set fin_carga = fin_carga - interval '400 days' where fin_carga is not null;

insert into auth.users (email) values ('alm150@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log150@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}', nombre = 'Logística 150' where id = :'log';
insert into auth.users (email) values ('ger150@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('adm150@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}', nombre = 'Admin 150' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 150', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 150') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 150') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1500ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1501ABC') returning id as v2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-150') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-150b') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as d1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as d2 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'d1', :'har', 'L150-A', 'saco_50', 600, 30000), (:'d2', :'har', 'L150-B', 'saco_50', 400, 20000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(:'d1', (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}');
select public.registrar_inspeccion(:'d2', (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}');
select public.semana_estiba(now()) - 14 as s1 \gset
select public.semana_estiba(now()) - 7 as s2 \gset

set role authenticated;
select public.guardar_cuadrilla(null, 'Externa 150', 'Robin Barja', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Otra 150', 'Pedro', null, true, 'externa') as qb \gset
select public.guardar_cuadrilla(null, 'Planta 150', 'Juan', null, true, 'planta') as qp \gset
select public.registrar_conteo_sacos(:'d1', 600, 0, null);
select public.asignar_cuadrilla(:'d1', :'qa');
select public.cerrar_carga(:'d1', '[{"numero":"S150-1"}]'::jsonb, 'MT-150-1');
select public.registrar_conteo_sacos(:'d2', 400, 0, null);
select public.asignar_cuadrilla(:'d2', :'qa');
select public.cerrar_carga(:'d2', '[{"numero":"S150-2"}]'::jsonb, 'MT-150-2');
reset role;
update public.asignaciones set fin_carga = ((:'s1'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'d1';
update public.asignaciones set fin_carga = ((:'s2'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'d2';

select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'s1');
reset role;

-- Comprobantes
select :'s1' || '/' || :'qa' || '/ant-1.jpg' as r1 \gset
select :'s1' || '/' || :'qb' || '/ant-b.jpg' as rb \gset
select :'s1' || '/' || :'qp' || '/ant-p.jpg' as rp \gset
select :'s2' || '/' || :'qa' || '/ant-2.jpg' as r2 \gset
insert into storage.objects (bucket_id, name) values ('estiba', :'r1'), ('estiba', :'rb'), ('estiba', :'rp'), ('estiba', :'r2');
select :'s1'::date + 2 as f1 \gset

-- Permisos y validaciones del anticipo
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'f1', :'r1')) like '%Solo administración%', 'almacén no registra anticipos');
select pg_temp.verificar((select count(*) = 0 from public.anticipos_estiba), 'almacén no ve anticipos');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'efectivo', null, 'Juan', '6482315 SC', %L, null)$$, :'qp', :'f1', :'rp')) like '%planta%', 'la cuadrilla de planta no recibe anticipos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', (now() at time zone 'America/La_Paz')::date + 1, 100, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'r1')) like '%futura%', 'fecha futura no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 0, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'f1', :'r1')) like '%monto%', 'monto 0 no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'qr', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'f1', :'r1')) like '%número de la transferencia%', 'QR sin número no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'efectivo', null, 'Robin Barja', '6482315 SC', null, null)$$, :'qa', :'f1')) like '%Suba la foto%', 'sin comprobante no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'f1', :'r2')) like '%Suba la foto%', 'comprobante de otra semana no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 50, 'efectivo', null, 'Pedro', '6482315 SC', %L, null)$$, :'qb', :'f1', :'rb')) like 'TOPE:%', 'sin carga en la semana, cualquier anticipo pasa el tope');

-- Tope del 80 %: cargado 600 × 0,70 = 420 → tope 336
select public.registrar_anticipo_estiba(:'qa', :'f1', 300, 'efectivo', null, ' Robin Barja ', '6482315 SC', :'r1', 'Para pasajes') as a1 \gset
select pg_temp.verificar((:'a1'::jsonb ->> 'numero') ~ '^ANT-\d{4}-\d{4}$' and (:'a1'::jsonb ->> 'semana')::date = :'s1'::date
  and not (:'a1'::jsonb ->> 'supera_tope')::boolean, 'anticipo dentro del tope: número ANT-AAAA-NNNN y semana del día');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 150, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'qa', :'f1', :'r1')) like 'TOPE:%450%420%', 'pasar el tope pide confirmar con los montos');
select public.registrar_anticipo_estiba(:'qa', :'f1', 150, 'transferencia', 'TRX-150', 'Robin Barja', '6482315 SC', :'r1', null, true) as a2 \gset
select pg_temp.verificar((:'a2'::jsonb ->> 'supera_tope')::boolean, 'confirmado: queda marcado sobre el tope');
select public.registrar_anticipo_estiba(:'qa', :'f1', 20, 'efectivo', null, 'Robin Barja', '6482315 SC', :'r1', null, true) as a3 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_anticipo_estiba('%s', 'se duplicó')$$, :'a3'::jsonb ->> 'id')) like '%Solo el administrador%', 'logística no anula anticipos');

-- Descuentos con tipo: siempre restan; el extra siempre suma
select public.agregar_ajuste_estiba(:'s1', :'qa', 50, 'Dos sacos rotos en la carga', 'multa') as aj1 \gset
select pg_temp.verificar((select monto_bs = -50 and tipo = 'multa' from public.ajustes_estiba where id = :'aj1'), 'multa con monto positivo se guarda como descuento');
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, 'xxx', 'propina')$$, :'s1', :'qa')) like '%Tipo de ajuste%', 'tipo no válido');
select public.agregar_ajuste_estiba(:'s1', :'qa', -15, 'Trabajo extra del sábado', 'extra') as aj2 \gset
select pg_temp.verificar((select monto_bs = 15 from public.ajustes_estiba where id = :'aj2'), 'extra con monto negativo se guarda como suma');
select public.quitar_ajuste_estiba(:'aj2');
select public.agregar_ajuste_estiba(:'s1', :'qa', -5, 'Ajuste sin tipo') as aj3 \gset
select pg_temp.verificar((select tipo = 'otro' from public.ajustes_estiba where id = :'aj3'), 'sin tipo: negativo queda como «otro»');
select public.quitar_ajuste_estiba(:'aj3');
reset role;

-- Anular: solo administrador y con la semana abierta
select pg_temp.como(:'adm');
set role authenticated;
select :'a3'::jsonb ->> 'id' as a3_id \gset
select public.anular_anticipo_estiba(:'a3_id', 'Se registró dos veces');
reset role;
select pg_temp.verificar(public.anticipos_semana_estiba(:'s1', :'qa') = 450, 'el anulado no se descuenta');

-- Semana abierta: 420 − 50 − 450 = −80 → a pagar 0 y saldo en contra −80
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'s1') as liq1 \gset
select pg_temp.verificar((pg_temp.cua(:'liq1', 'Externa 150') ->> 'total')::numeric = 0
  and (pg_temp.cua(:'liq1', 'Externa 150') ->> 'saldo')::numeric = -80
  and (pg_temp.cua(:'liq1', 'Externa 150') ->> 'anticipos_bs')::numeric = 450
  and jsonb_array_length(pg_temp.cua(:'liq1', 'Externa 150') -> 'anticipos') = 3
  and (pg_temp.cua(:'liq1', 'Externa 150') -> 'ajustes' -> 0 ->> 'tipo') = 'multa',
  'liquidación abierta: total 0, saldo −80, 450 en anticipos, 3 anticipos a la vista (uno anulado) y el tipo del ajuste');
select pg_temp.verificar(pg_temp.cua(:'liq1', 'Otra 150') is null, 'una cuadrilla sin nada no aparece');
select public.cerrar_estiba(:'s1', :'qa') as liq_s1 \gset
select pg_temp.verificar((select total_bs = 0 and saldo_bs = -80 and anticipos_bs = 450 from public.liquidaciones_estiba where id = :'liq_s1'), 'cerrada: paga 0 y guarda saldo −80');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 10, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null, true)$$, :'qa', :'f1', :'r1')) like '%ya está cerrada%', 'con la semana cerrada no entran anticipos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_anticipo_estiba('%s', 'ya no corresponde')$$, :'a1'::jsonb ->> 'id')) like '%reábrala%', 'con la semana cerrada no se anulan anticipos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_estiba(:'s1', :'qa');
reset role;
-- Pago en 0: sin comprobante
select pg_temp.como(:'log');
set role authenticated;
select public.registrar_pago_estiba(:'s1', :'qa', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', null, 'Cubierto con anticipos') as p1 \gset
select pg_temp.verificar((:'p1'::jsonb ->> 'numero') like 'EST-%', 'semana en 0 se liquida sin comprobante');

-- Semana siguiente: 400 × 0,70 = 280 − 80 de saldo = 200
select public.liquidacion_estiba(:'s2') as liq2 \gset
select pg_temp.verificar((pg_temp.cua(:'liq2', 'Externa 150') ->> 'saldo_anterior')::numeric = -80
  and (pg_temp.cua(:'liq2', 'Externa 150') ->> 'total')::numeric = 200, 'la semana siguiente descuenta el saldo en contra');
select public.cerrar_estiba(:'s2', :'qa') as liq_s2 \gset
select pg_temp.verificar((select total_bs = 200 and saldo_anterior_bs = -80 and saldo_bs = 0 from public.liquidaciones_estiba where id = :'liq_s2')
  and (select saldo_llevado_a = :'liq_s2' from public.liquidaciones_estiba where id = :'liq_s1'), 'cerrada: 200 y el saldo anterior queda marcado como llevado');
select public.liquidacion_estiba(:'s2') as liq2b \gset
select pg_temp.verificar((pg_temp.cua(:'liq2b', 'Externa 150') ->> 'total')::numeric = 200
  and (pg_temp.cua(:'liq2b', 'Externa 150') ->> 'saldo_anterior')::numeric = -80, 'la semana cerrada muestra el saldo anterior');
select public.reabrir_estiba(:'s2', :'qa', 'Revisar el conteo');
select pg_temp.verificar((select saldo_llevado_a is null from public.liquidaciones_estiba where id = :'liq_s1'), 'reabrir la semana siguiente libera el saldo');
select public.cerrar_estiba(:'s2', :'qa') as liq_s2 \gset
reset role;
select pg_temp.verificar(pg_temp.error_de(format($$delete from public.liquidaciones_estiba where id = '%s'$$, :'liq_s1')) like '%ya entró en la semana%', 'no se borra una semana cuyo saldo ya pasó a otra');

select pg_temp.verificar(pg_temp.error_de('set role anon; select public.registrar_anticipo_estiba(gen_random_uuid(), current_date, 1, ''efectivo'', null, ''x'', ''x'', ''x'', null)') is not null, 'anónimo no ejecuta');
reset role;
select pg_temp.verificar(pg_temp.error_de('set role authenticated; select public.saldo_pendiente_estiba(gen_random_uuid(), current_date)') is not null, 'los ayudantes no se llaman desde fuera');
reset role;
