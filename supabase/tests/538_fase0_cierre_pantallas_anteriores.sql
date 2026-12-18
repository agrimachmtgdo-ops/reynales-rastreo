-- Fase 0 · Cierre de las pantallas anteriores de dinero (20280401000100): Tesorería, Finanzas anterior, Cobranzas
-- anterior y los pagos de estiba de Almacén ya no escriben. Un usuario de finanzas no ejecuta sus funciones ni escribe
-- en sus tablas, pero sigue leyendo (cxc_cuotas). Lo compartido sigue abierto, y en el ERP la estiba se liquida y se
-- aprueba y la cuenta bancaria del proveedor la registra solo el Jefe administrativo financiero.
-- Todo dentro de una transacción que se deshace.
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
-- Llama a cada función de la lista con argumentos nulos y devuelve las que NO respondieron «permiso denegado».
-- Cada nulo va en una subconsulta: un nulo constante haría que el planificador resuelva sin llamar a una función strict.
create function pg_temp.funciones_abiertas(nombres text[]) returns text language plpgsql as $$
declare
  f record;
  v_error text;
  v_abiertas text[] := '{}';
begin
  for f in
    select p.proname, p.oid::regprocedure as firma,
           (select string_agg('(select null::' || format_type(t, null) || ')', ', ' order by o)
              from unnest(p.proargtypes::oid[]) with ordinality as a(t, o)) as args
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = any (nombres)
  loop
    v_error := pg_temp.falla(format('select public.%I(%s)', f.proname, coalesce(f.args, '')));
    if v_error is null or v_error not like 'permission denied for function%' then
      v_abiertas := v_abiertas || (f.firma::text || ' → ' || coalesce(v_error, 'se ejecutó'));
    end if;
  end loop;
  return nullif(array_to_string(v_abiertas, ' | '), '');
end $$;
-- Intenta insertar, cambiar y borrar en cada tabla y devuelve las que NO respondieron «permiso denegado».
create function pg_temp.tablas_abiertas(nombres text[]) returns text language plpgsql as $$
declare
  t text;
  c text;
  s text;
  v_error text;
  v_abiertas text[] := '{}';
begin
  foreach t in array nombres loop
    select a.attname into c from pg_attribute a
     where a.attrelid = format('public.%I', t)::regclass and a.attnum > 0 and not a.attisdropped
       -- Una columna «generated always» (identidad o calculada) da otro error antes de revisar el permiso.
       and a.attidentity <> 'a' and a.attgenerated = ''
     order by a.attnum limit 1;
    foreach s in array array[format('insert into public.%I default values', t),
                             format('update public.%I set %I = %I where false', t, c, c),
                             format('delete from public.%I where false', t)] loop
      v_error := pg_temp.falla(s);
      if v_error is null or v_error not like 'permission denied for table%' then
        v_abiertas := v_abiertas || (s || ' → ' || coalesce(v_error, 'se ejecutó'));
      end if;
    end loop;
  end loop;
  return nullif(array_to_string(v_abiertas, ' | '), '');
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text),
  pg_temp.funciones_abiertas(text[]), pg_temp.tablas_abiertas(text[]) to authenticated, anon;

begin;
-- Las mismas listas de la migración.
select array[
  'cargar_saldo_apertura', 'guardar_centro_costo', 'guardar_concepto', 'guardar_cuenta_dinero', 'guardar_fecha_corte',
  'guardar_tercero', 'guardar_unidad', 'marcar_terceros_distintos', 'revisar_saldo_apertura', 'unir_terceros',
  'anular_operacion_tesoreria', 'aprobar_operacion_tesoreria', 'asignar_cuenta_pago_tesoreria', 'guardar_limites_tesoreria',
  'marcar_llegada_tesoreria', 'rechazar_operacion_tesoreria', 'reclasificar_movimiento_tesoreria',
  'registrar_movimiento_tesoreria', 'registrar_transferencia_tesoreria', 'revisar_operacion_tesoreria',
  'agregar_partida_banco', 'anular_conciliacion', 'cerrar_partida_banco', 'guardar_conciliacion', 'guardar_plazos_tesoreria',
  'registrar_arqueo', 'registrar_partida_libro', 'resolver_arqueo', 'revisar_conciliacion',
  'anular_documento_cxp', 'anular_pago_cxp', 'aprobar_documento_cxp', 'corregir_documento_cxp', 'disputa_documento_cxp',
  'guardar_retencion_cxp', 'observar_documento_cxp', 'pagar_cuotas_cxp', 'prioridad_cuota_cxp', 'registrar_documento_cxp',
  'reprogramar_cuota_cxp',
  'anular_fondo_rendir', 'anular_gasto_caja', 'aprobar_fondo_rendir', 'aprobar_rendicion_caja', 'aprobar_rendicion_fondo',
  'corregir_gasto_caja', 'devolver_rendicion_caja', 'enviar_rendicion_caja', 'enviar_rendicion_fondo',
  'guardar_caja_chica_config', 'guardar_gasto_fondo', 'observar_gasto_caja', 'observar_rendicion_fondo',
  'pagar_reintegro_fondo', 'quitar_gasto_fondo', 'rechazar_fondo_rendir', 'registrar_fondo_rendir', 'registrar_gasto_caja',
  'anular_anticipo_cxp', 'anular_devolucion_anticipo_cxp', 'aplicar_anticipo_cxp', 'aprobar_anticipo_cxp',
  'devolver_anticipo_cxp', 'quitar_aplicacion_anticipo_cxp', 'rechazar_anticipo_cxp', 'registrar_anticipo_cxp',
  'registrar_factura_oc', 'registrar_orden_compra', 'firmar_orden_compra', 'cerrar_orden_compra', 'anular_orden_compra',
  'registrar_recepcion_oc', 'anular_recepcion_oc',
  'fin_propuesta_anular', 'fin_propuesta_crear', 'fin_propuesta_firmar', 'fin_propuesta_pagar', 'fin_tercero_cuenta_guardar',
  'fin_propuesta_anular_firmas',
  'anular_abono', 'aplicar_abono', 'armar_cuotas_con_saldo', 'cargar_saldo_favor_inicial', 'cargar_saldo_inicial',
  'cerrar_mes_cxc', 'confirmar_abono', 'confirmar_abono_banco', 'generar_cuotas_pedido', 'guardar_cuotas_pedido',
  'mover_aplicacion', 'proponer_ajuste_cxc', 'reabrir_mes_cxc', 'rechazar_abono', 'registrar_abono', 'registrar_factura_cuota',
  'resolver_ajuste_cxc', 'unir_saldo_inicial',
  'anular_factura_venta', 'completar_factura_venta', 'registrar_factura_venta', 'registrar_nota_credito', 'resolver_nota_credito',
  'cerrar_gestion_cobranza', 'registrar_gestion_cobranza',
  'registrar_pago_estiba_libro', 'registrar_anticipo_estiba_libro', 'registrar_pago_estiba', 'registrar_anticipo_estiba',
  'aprobar_anticipo_estiba', 'rechazar_anticipo_estiba', 'subir_comprobante_estiba', 'fijar_anticipo_aprobar_desde',
  'anular_anticipo_estiba', 'anular_pago_estiba']::text[] as fns \gset
select array[
  'tesoreria_aprobaciones', 'tesoreria_arqueos', 'tesoreria_bitacora', 'tesoreria_conciliaciones', 'tesoreria_movimientos',
  'tesoreria_operaciones', 'tesoreria_partidas_banco',
  'cxp_anticipo_aplicaciones', 'cxp_anticipo_aprobaciones', 'cxp_anticipo_devoluciones', 'cxp_anticipos', 'cxp_aplicaciones',
  'cxp_aprobaciones', 'cxp_cuotas', 'cxp_documentos', 'cxp_pagos',
  'caja_chica_gastos', 'caja_chica_rendiciones', 'fondos_rendir', 'fondos_rendir_aprobaciones', 'fondos_rendir_gastos',
  'saldos_apertura', 'terceros_cuentas', 'terceros_distintos', 'compensaciones', 'centros_costo', 'conceptos_financieros',
  'cxc_abonos', 'cxc_ajustes', 'cxc_aplicaciones', 'cxc_cuotas', 'cxc_gestiones', 'cxc_meses',
  'ordenes_compra', 'oc_facturado', 'oc_firmas', 'oc_lineas', 'oc_recepciones', 'propuestas_pago', 'propuesta_firmas',
  'propuesta_lineas', 'ventas_documentos', 'ventas_documento_envios',
  'pagos_estiba', 'anticipos_estiba']::text[] as tabs \gset
-- Lo compartido que sigue abierto: crédito del pedido, lecturas, estiba de Almacén (cálculo y cierre) y el ERP.
select array['solicitar_credito_pedido', 'resolver_credito_pedido', 'guardar_limite_credito', 'abonos_parecidos',
  'tipo_cambio_del_dia', 'cerrar_estiba', 'aprobar_estiba', 'reabrir_estiba', 'cerrar_carga_estiba', 'agregar_ajuste_estiba',
  'fijar_tarifa_estiba_desde', 'erp_estiba_liquidar', 'erp_estiba_decidir', 'erp_cuenta_registrar']::text[] as abiertas \gset

-- 0. Permisos en el catálogo.
select pg_temp.verificar((select count(distinct p.proname) = 114 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                           where n.nspname = 'public' and p.proname = any (:'fns'::text[])),
                         'las 114 funciones anteriores siguen existiendo (no se borra nada)');
select pg_temp.verificar(not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                                      where n.nspname = 'public' and p.proname = any (:'fns'::text[])
                                        and (has_function_privilege('authenticated', p.oid, 'execute')
                                             or has_function_privilege('anon', p.oid, 'execute')
                                             or not has_function_privilege('service_role', p.oid, 'execute'))),
                         'ninguna función anterior es ejecutable por anon ni authenticated; service_role sí');
select pg_temp.verificar((select count(*) = 45 from unnest(:'tabs'::text[]) t
                           where to_regclass('public.' || t) is not null
                             and has_table_privilege('authenticated', 'public.' || t, 'select')
                             and not has_table_privilege('authenticated', 'public.' || t, 'insert, update, delete, truncate')
                             and not has_table_privilege('anon', 'public.' || t, 'insert, update, delete, truncate')),
                         'las 45 tablas anteriores: authenticated lee y no escribe; anon no escribe');
select pg_temp.verificar((select count(distinct p.proname) = 14 and bool_and(has_function_privilege('authenticated', p.oid, 'execute'))
                            from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                           where n.nspname = 'public' and p.proname = any (:'abiertas'::text[])),
                         'lo compartido sigue abierto: crédito del pedido, lecturas, estiba de Almacén y funciones del ERP');

-- Usuarios: Jefe administrativo financiero (finanzas), Gerente General, auxiliar administrativo y despacho.
insert into auth.users (email) values ('jef538@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('ger538@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('aux538@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('des538@reynales.test') returning id as des \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'jef', :'aux');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'des';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'jef', 'jefe_adm_financiero'), (:'ger', 'gerente_general'),
  (:'aux', 'auxiliar_adm'), (:'des', 'despacho');

-- 1. El usuario de finanzas no ejecuta ninguna función anterior (cada llamada responde «permiso denegado»).
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.funciones_abiertas(:'fns'::text[]) is null,
                         'finanzas no ejecuta ninguna de las 114 funciones anteriores (permiso denegado en cada una)'
                           || coalesce(' · abiertas: ' || pg_temp.funciones_abiertas(:'fns'::text[]), ''));
-- 2. Ni escribe en sus tablas.
select pg_temp.verificar(pg_temp.tablas_abiertas(:'tabs'::text[]) is null,
                         'finanzas no inserta, cambia ni borra en las 45 tablas anteriores'
                           || coalesce(' · abiertas: ' || pg_temp.tablas_abiertas(:'tabs'::text[]), ''));
reset role;
-- También el Gerente General (gerencia) recibe «permiso denegado» en el pago de estiba y en la cuenta del proveedor.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.funciones_abiertas(array['registrar_pago_estiba_libro', 'registrar_anticipo_estiba_libro',
                           'fin_tercero_cuenta_guardar', 'fin_propuesta_pagar']) is null,
                         'gerencia tampoco paga estiba ni cambia la cuenta del proveedor por las pantallas anteriores');
reset role;

-- 3. Lo ya registrado se sigue leyendo: un cargo por cobrar (saldo inicial) visible para finanzas.
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 538', 'BO', '5380001') returning id as cli \gset
insert into public.cxc_cuotas (cliente_id, numero, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', 1, 'saldo_inicial', 'USD', 1538, 'credito', 'fecha', current_date + 30, '538', current_date - 5) returning id as cuota \gset
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.cxc_cuotas where id = :'cuota' and monto = 1538),
                         'finanzas sigue leyendo cxc_cuotas');
reset role;

-- 4. ERP: la cuenta bancaria del proveedor la registra solo el Jefe administrativo financiero.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_tercero_guardar(null, '{"nombre":"Proveedor 538","documento":"5380002","tipo_documento":"ci","roles":["proveedor"]}') as prv \gset
select public.erp_tercero_guardar(null, '{"nombre":"Transportes 538","documento":"5380004","tipo_documento":"ci","roles":["transportista"]}') as ttr \gset
select public.erp_tercero_guardar(null, '{"nombre":"Cuadrilla 538","documento":"5380003","tipo_documento":"ci","roles":["cuadrilla"]}') as tcu \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cuenta_registrar(%L, %L, %L, %L, %L)', :'prv', 'BNB', '1000538', 'Proveedor 538', 'BOB'))
                         like '%Jefe administrativo financiero%', 'el auxiliar administrativo no registra la cuenta del proveedor en el ERP');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cuenta_registrar(%L, %L, %L, %L, %L)', :'prv', 'BNB', '1000538', 'Proveedor 538', 'BOB'))
                         like '%Jefe administrativo financiero%', 'tampoco el Gerente General');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cuenta_registrar(:'prv', 'BNB', '1000538', 'Proveedor 538', 'BOB') as cta \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from public.erp_cuentas_bancarias
                           where id = :'cta' and tercero_id = :'prv' and vigente and numero = '1000538' and registrada_por = :'jef'),
                         'el Jefe administrativo financiero registra la cuenta bancaria del proveedor en el ERP');

-- 5. ERP: despacho liquida la estiba y el Jefe administrativo financiero la aprueba (el único camino de pago).
insert into public.transportistas (razon_social, nit, tercero_id) values ('Transportes 538', '5380004', :'ttr') returning id as tr \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla 538', 'Jefe 538', :'tcu') returning id as cua \gset
insert into public.conductores (transportista_id, nombre, ci) values (:'tr', 'Chofer 538', '5380005') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '5381AAA') returning id as v1 \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cli', :'fab', :'dst', :'har') returning id as mis \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'mis', :'tr', :'ch', :'v1', 45060, 15000, now() - interval '5 hours', now() - interval '2 hours', :'cua') returning id as a1 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'a1', :'har', 'HI-538', 'saco_50', 600, 30000);
insert into public.tarifas_estiba_vigencia (presentacion, monto_bs, vigente_desde) values ('saco_50', 0.70, current_date - 61);
select pg_temp.como(:'des');
set role authenticated;
select pg_temp.verificar(pg_temp.funciones_abiertas(array['registrar_pago_estiba_libro', 'registrar_anticipo_estiba_libro',
                           'registrar_pago_estiba', 'registrar_anticipo_estiba']) is null,
                         'despacho no paga ni adelanta la estiba por la pantalla anterior de Almacén');
select pg_temp.verificar((select count(*) = 1 and bool_and(monto_bs > 0) from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'),
                         'la carga aparece por liquidar en el ERP');
select public.erp_estiba_liquidar('acumulada', (select jsonb_agg(jsonb_build_object('asignacion_id', asignacion_id, 'cuadrilla_id', cuadrilla_id))
                                                  from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'), 'Liquidación 538') as est \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_estiba_decidir(:'est', true, null);
reset role;
select pg_temp.verificar((select count(*) = 1 from public.erp_estiba where id = :'est' and estado = 'aprobada' and aprobado_por = :'jef'),
                         'despacho liquida la estiba en el ERP y el Jefe administrativo financiero la aprueba');
rollback;
