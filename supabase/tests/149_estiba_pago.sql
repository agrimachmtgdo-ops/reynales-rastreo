-- Pago a cuadrillas P3: registrar el pago con comprobante, número de recibo y anulación (solo administrador).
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
delete from public.diferencias_estiba;
delete from public.liquidaciones_estiba;
delete from public.historial_liquidacion_estiba;
delete from public.ajustes_estiba;
delete from public.trabajos_camion;
delete from public.tarifas_estiba_vigencia;
update public.asignaciones set fin_carga = fin_carga - interval '400 days' where fin_carga is not null;

insert into auth.users (email) values ('alm148@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log148@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}', nombre = 'Logística 148' where id = :'log';
insert into auth.users (email) values ('ger148@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('adm148@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}', nombre = 'Admin 148' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 148', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 148') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 148') returning id as c1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-148') returning id as m1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1480ABC') returning id as v1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as d1 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'d1', :'har', 'L148-A', 'saco_50', 600, 30000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(:'d1', (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}');
select public.semana_estiba(now()) - 14 as s1 \gset

set role authenticated;
select public.guardar_cuadrilla(null, 'Externa 148', 'Robin Barja', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Otra 148', 'Pedro', null, true, 'externa') as qb \gset
select public.registrar_conteo_sacos(:'d1', 600, 0, null);
select public.asignar_cuadrilla(:'d1', :'qa');
select public.cerrar_carga(:'d1', '[{"numero":"S148-1"}]'::jsonb, 'MT-148-1');
reset role;
update public.asignaciones set fin_carga = ((:'s1'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'d1';

select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'s1');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select public.cerrar_estiba(:'s1', :'qa');
reset role;

-- Comprobantes en el almacenamiento «estiba»
select :'s1' || '/' || :'qa' || '/recibo-1.jpg' as ruta1 \gset
select :'s1' || '/' || :'qb' || '/ajeno.jpg' as ruta_ajena \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$insert into storage.objects (bucket_id, name) values ('estiba', %L)$$, :'s1' || '/' || :'qa' || '/x.jpg')) is not null, 'almacén no sube comprobantes');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$insert into storage.objects (bucket_id, name) values ('estiba', %L)$$, 'cualquier/cosa.jpg')) is not null, 'no se sube fuera de <semana>/<cuadrilla>/');
insert into storage.objects (bucket_id, name) values ('estiba', :'ruta1'), ('estiba', :'ruta_ajena');

-- Registrar: solo semana aprobada y con todos los datos
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%falta aprobarla%', 'cerrada sin aprobar no se paga');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_estiba(:'s1', :'qa');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%Solo administración%', 'almacén no registra pagos');
select pg_temp.verificar((select count(*) = 0 from storage.objects where bucket_id = 'estiba'), 'almacén no ve los comprobantes');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 from storage.objects where bucket_id = 'estiba'), 'logística ve los comprobantes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date + 1, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%futura%', 'fecha futura no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', '%s'::date - 1, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'s1', :'ruta1')) like '%anterior a la semana%', 'fecha antes de la semana no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'cheque', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%medio de pago%', 'medio no válido');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'transferencia', ' ', 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%número de la transferencia%', 'transferencia sin número no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, '', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%quién recibió%', 'sin quién recibió no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '12', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%carnet%', 'sin carnet no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', null, null)$$, :'s1', :'qa')) like '%Suba la foto%', 'sin comprobante no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta_ajena')) like '%Suba la foto%', 'comprobante de otra cuadrilla no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'s1' || '/' || :'qa' || '/no-existe.jpg')) like '%Suba la foto%', 'comprobante que no se subió no');

select public.registrar_pago_estiba(:'s1', :'qa', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, '  Robin Barja ', '6482315 SC', :'ruta1', 'Pagado en caja') as pago1 \gset
select :'pago1'::jsonb ->> 'id' as pago1_id \gset
select pg_temp.verificar((:'pago1'::jsonb ->> 'numero') ~ '^EST-\d{4}-\d{4}$', 'número de recibo EST-AAAA-NNNN');
select pg_temp.verificar(public.estiba_pagada(:'s1', :'qa'), 'queda pagada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_estiba('%s', '%s', (now() at time zone 'America/La_Paz')::date, 'efectivo', null, 'Robin Barja', '6482315 SC', %L, null)$$, :'s1', :'qa', :'ruta1')) like '%ya está pagada%', 'no se paga dos veces');
select public.liquidacion_estiba(:'s1') as liq1 \gset
select pg_temp.verificar((pg_temp.cua(:'liq1', 'Externa 148') ->> 'estado') = 'pagada'
  and (pg_temp.cua(:'liq1', 'Externa 148') -> 'pago' ->> 'numero') = (:'pago1'::jsonb ->> 'numero')
  and (pg_temp.cua(:'liq1', 'Externa 148') -> 'pago' ->> 'recibio') = 'Robin Barja'
  and (pg_temp.cua(:'liq1', 'Externa 148') -> 'pago' ->> 'total')::numeric = 420
  and (pg_temp.cua(:'liq1', 'Externa 148') -> 'pago' ->> 'pagada_por') = 'Logística 148',
  'la liquidación muestra el pago: número, quién recibió, 420 y quién pagó');
select pg_temp.verificar((select count(*) = 1 from public.pagos_estiba where medio = 'efectivo' and nota = 'Pagado en caja' and comprobante = :'ruta1'), 'el pago guarda medio, nota y comprobante');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_estiba('%s', 'error de monto')$$, :'pago1_id')) like '%Solo el administrador%', 'logística no anula');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.liquidacion_estiba(:'s1') as liq_alm \gset
select pg_temp.verificar(not (pg_temp.cua(:'liq_alm', 'Externa 148') ? 'pago'), 'almacén no ve los datos del pago');
reset role;

-- Anular: solo administrador, con motivo; la semana vuelve a «Aprobada»
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_estiba('%s', 'no')$$, :'pago1_id')) like '%motivo%', 'anular exige motivo');
select public.anular_pago_estiba(:'pago1_id', 'Se registró con el carnet equivocado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_estiba('%s', 'otra vez nomás')$$, :'pago1_id')) like '%ya está anulado%', 'no se anula dos veces');
select pg_temp.verificar(not public.estiba_pagada(:'s1', :'qa'), 'anulado deja de contar como pagado');
select public.liquidacion_estiba(:'s1') as liq2 \gset
select pg_temp.verificar((pg_temp.cua(:'liq2', 'Externa 148') ->> 'estado') = 'aprobada'
  and pg_temp.cua(:'liq2', 'Externa 148') -> 'pago' = 'null'::jsonb
  and jsonb_array_length(pg_temp.cua(:'liq2', 'Externa 148') -> 'anulados') = 1
  and (pg_temp.cua(:'liq2', 'Externa 148') -> 'anulados' -> 0 ->> 'anulado_por') = 'Admin 148',
  'vuelve a aprobada y el anulado queda a la vista con quién lo anuló');
select pg_temp.verificar((select count(*) = 1 from public.historial_liquidacion_estiba where accion = 'anulada' and motivo like 'EST-%carnet equivocado'), 'historial con la anulación');

-- Se vuelve a pagar, ahora por transferencia
select public.registrar_pago_estiba(:'s1', :'qa', (now() at time zone 'America/La_Paz')::date, 'transferencia', 'TRX-998877', 'Robin Barja', '6482315 SC', :'ruta1', null) as pago2 \gset
select pg_temp.verificar((:'pago2'::jsonb ->> 'numero') <> (:'pago1'::jsonb ->> 'numero'), 'el pago nuevo lleva otro número');
select pg_temp.verificar((select count(*) = 2 from public.pagos_estiba where semana = :'s1' and cuadrilla_id = :'qa')
  and (select count(*) = 1 from public.pagos_estiba where semana = :'s1' and cuadrilla_id = :'qa' and anulado_en is null), 'dos pagos: uno anulado y uno vigente');
reset role;
select pg_temp.verificar(public.ultimo_dia_pagado_estiba() = :'s1'::date + 6, 'las tarifas siguen protegidas por la semana pagada');

select pg_temp.verificar(pg_temp.error_de('set role anon; select public.registrar_pago_estiba(current_date, gen_random_uuid(), current_date, ''efectivo'', null, ''x'', ''x'', ''x'', null)') is not null, 'anónimo no ejecuta');
reset role;
