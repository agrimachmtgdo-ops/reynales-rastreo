-- Cobranzas K3: semáforo para Almacén (sin montos) y alarmas de cobranza en Pendientes.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_alarmas_fuentes()', 'execute')
                     and has_function_privilege('authenticated', 'public.pagos_pedidos_almacen(uuid[])', 'execute')
                     and not has_function_privilege('anon', 'public.pagos_pedidos_almacen(uuid[])', 'execute'), 'permisos de K3');
select pg_temp.verificar((select count(*) = 3 from public.alarma_tipos where tipo like 'cxc\_%' and 'tesoreria' = any (perfiles)), 'tres tipos de alarma para Tesorería');

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('tes486@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('alm486@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('com486@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais) values ('Molicentro 486', 'BO') returning id as cli \gset
select id as dst from public.ubicaciones limit 1 \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 486') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 486') returning id as co \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '486K3Z') returning id as ve \gset

-- Pedido anticipado de 145 t × 500, ya con un camión de 29 t cargado y sin pago.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 486', :'dst', 'CPT', 'en_ejecucion', 145, date :'hoy' + 30, now() - interval '5 days') returning id as ped \gset
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', :'ped', 1, 'pedido', 'USD', 72500, 'anticipado', 'fecha', date :'hoy' + 1, '136/26', date :'hoy' - 3) returning id as qant \gset
-- Cuota sin fecha (contra documentos) del mismo pedido y otra de crédito que vence pasado mañana (otro cliente, sin carga).
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_hecho)
values (:'cli', :'ped', 2, 'pedido', 'USD', 1000, 'contra_documentos', 'hecho', 'al entregar los documentos') returning id as qdoc \gset
insert into public.clientes (razon_social, pais) values ('Cari 486', 'PE') returning id as cli2 \gset
insert into public.cxc_cuotas (cliente_id, numero, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli2', 1, 'saldo_inicial', 'USD', 32220, 'credito', 'fecha', date :'hoy' + 2, '70', date :'hoy' - 3) returning id as qcar \gset
-- Cuota de crédito SIN factura que vence pronto: no es exigible, no avisa.
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el)
values (:'cli', :'ped', 3, 'pedido', 'USD', 500, 'credito', 'fecha', date :'hoy' + 1);

select pg_temp.verificar((select count(*) = 0 from public.cxc_alarmas_fuentes() where tipo = 'cxc_anticipado_sin_pago' and ref_id = :'qant'), 'sin carga despachada no hay alarma de anticipado');

insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado, fecha_carga_planificada, cierre_previsto_en)
values (:'ped', 1, 29, date :'hoy' + 5, date :'hoy' + 5, 'en_curso', date :'hoy', now()) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', :'fab', :'dst', :'env') returning id as mis \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas)
values (:'mis', :'tr', :'co', :'ve', 29);

select pg_temp.verificar((select count(*) = 1 from public.cxc_alarmas_fuentes() where tipo = 'cxc_anticipado_sin_pago' and ref_id = :'qant'
                            and detalle like '%29 t despachadas · debe USD 72.500,00'), 'anticipado despachado sin pago: alarma');
select pg_temp.verificar((select count(*) = 0 from public.cxc_alarmas_fuentes() where tipo = 'cxc_vence_pronto' and ref_id = :'qant'),
                         'el anticipado despachado no se repite como «vence pronto»');
select pg_temp.verificar((select count(*) = 1 from public.cxc_alarmas_fuentes() where tipo = 'cxc_sin_fecha' and ref_id = :'qdoc'), 'cuota sin fecha con carga: alarma');
select pg_temp.verificar((select titulo like 'Vence pasado mañana%' from public.cxc_alarmas_fuentes() where tipo = 'cxc_vence_pronto' and ref_id = :'qcar'),
                         'factura 70 vence pasado mañana: alarma');
select pg_temp.verificar((select count(*) = 1 from public.cxc_alarmas_fuentes() f join public.cxc_cuotas q on q.id::text = f.ref_id where f.tipo = 'cxc_vence_pronto' and q.cliente_id in (:'cli', :'cli2')), 'la cuota sin factura no avisa');
select pg_temp.verificar((select count(*) = 3 from public.alarmas_fuentes(true) where tipo like 'cxc\_%' and ref_id in (:'qant', :'qdoc', :'qcar')), 'las tres llegan al centro de alarmas');

-- Almacén ve el semáforo sin montos y el aviso de anticipado; un cliente externo (anon) no.
select set_config('request.jwt.claims', json_build_object('sub', :'alm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select semaforo = 'pendiente' and anticipado_sin_pago from public.pagos_pedidos_almacen(array[:'ped'::uuid])), 'Almacén: pendiente y anticipado sin pago');
reset role;
-- Tesorería ve las alarmas; el comercial no.
select public.alarmas_sincronizar_cron(true);
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 3 from public.alarmas where ref_id in (:'qant', :'qdoc', :'qcar') and estado <> 'resuelta'), 'Tesorería ve las alarmas de cobranza');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.alarmas where tipo like 'cxc\_%'), 'el comercial no las ve');
reset role;

-- Se confirma el pago del anticipado: la alarma se cierra sola y el semáforo queda al día para esa cuota.
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco 486', 'USD', '4860') returning id as cta \gset
insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, origen, estado)
values (:'cli', :'cta', date :'hoy', 'USD', 72500, 6.96, 'transferencia', 'manual', 'confirmado') returning id as ab \gset
insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (:'ab', :'qant', 72500);
select pg_temp.verificar((select count(*) = 0 from public.cxc_alarmas_fuentes() where tipo = 'cxc_anticipado_sin_pago' and ref_id = :'qant'), 'pagado el anticipado, sin alarma');
select pg_temp.verificar((select not anticipado_sin_pago from public.pagos_pedidos_almacen(array[:'ped'::uuid])), 'Almacén: ya no avisa');
select public.alarmas_sincronizar_cron(true);
select pg_temp.verificar((select estado = 'resuelta' from public.alarmas where tipo = 'cxc_anticipado_sin_pago' and ref_id = :'qant'), 'la alarma se resolvió sola');
