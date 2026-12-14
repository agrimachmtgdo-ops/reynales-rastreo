-- Finanzas · F1 (20280225000100): tercero obligatorio y libro único de partidas.
-- Cada origen crea exactamente una partida; anular el origen anula la partida; un pago parcial deja «parcial»;
-- el saldo de un tercero es la suma de sus partidas abiertas; la diferencia de cambio va en su propia línea.
-- Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.partida(p_tabla text, p_id uuid) returns public.partidas language sql as $$
  select * from public.partidas where origen_tabla = p_tabla and origen_id = p_id
$$;

begin;
delete from public.tipos_cambio where fecha >= current_date - 90;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 90, 6.96), (current_date - 1, 7.10);
select count(*) as errores_antes from public.fin_sinc_errores \gset

-- 1. Estructura, permisos y tercero obligatorio.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.partidas'::regclass,
                           'public.compensaciones'::regclass, 'public.compensacion_lineas'::regclass, 'public.fin_sinc_errores'::regclass)),
                         'RLS en las tablas del libro');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.partidas', 'insert')
                     and not has_function_privilege('authenticated', 'public.fin_sinc(text,uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.fin_resincronizar()', 'execute')
                     and has_function_privilege('authenticated', 'public.fin_resincronizar()', 'execute'), 'permisos del libro');
select pg_temp.verificar((select bool_and(attnotnull) from pg_attribute
                           where attname = 'tercero_id' and attrelid in ('public.clientes'::regclass, 'public.proveedores'::regclass,
                                 'public.transportistas'::regclass, 'public.cuadrillas'::regclass)), 'tercero obligatorio en los cuatro');
select pg_temp.verificar((select count(*) = 1 from public.terceros where sistema = 'sin'), 'el SIN existe una sola vez');

insert into public.clientes (razon_social) values ('X') returning id as cli_corto \gset
select pg_temp.verificar((select tercero_id is not null from public.clientes where id = :'cli_corto'), 'nombre corto también recibe tercero');

insert into public.clientes (razon_social) values ('Cliente F1 503') returning id as cli, tercero_id as tcli \gset
insert into public.proveedores (codigo, nombre) values ('P503', 'Productor F1 503') returning id as prov, tercero_id as tprov \gset
insert into public.cuadrillas (nombre, jefe) values ('Cuadrilla 503', 'Jefe 503') returning id as cua, tercero_id as tcua \gset
insert into public.terceros (nombre, documento) values ('Sacos F1 503', '5030001') returning id as tsac \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco 503', 'BOB', '5030') returning id as cta \gset
select id as kon from public.conceptos_financieros where tipo = 'egreso' order by codigo limit 1 \gset

-- 2. Cobranzas: cuota en USD → partida por cobrar; cobro parcial con otro tipo de cambio → parcial y diferencia aparte.
insert into public.cxc_cuotas (cliente_id, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', 'saldo_inicial', 'USD', 1000, 'credito', 'fecha', current_date + 10, 'F-503', current_date - 30) returning id as q1 \gset
select pg_temp.verificar((select count(*) = 1 from public.partidas where origen_tabla = 'cxc_cuotas' and origen_id = :'q1'), 'una cuota, una partida');
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).lado = 'cobrar' and (pg_temp.partida('cxc_cuotas', :'q1')).tercero_id = :'tcli'
                     and (pg_temp.partida('cxc_cuotas', :'q1')).tc = 6.96 and (pg_temp.partida('cxc_cuotas', :'q1')).monto_bs = 6960,
                         'partida por cobrar del cliente, con el tipo de cambio de su fecha');
insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, origen)
values (:'cli', current_date, 'USD', 400, 7.10, 'efectivo', 'confirmado', 'manual') returning id as ab1 \gset
insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (:'ab1', :'q1', 400);
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).saldo = 600 and (pg_temp.partida('cxc_cuotas', :'q1')).estado = 'parcial',
                         'cobro parcial: saldo 600 y estado parcial');
select pg_temp.verificar((select monto_bs from public.compensacion_lineas l join public.compensaciones c on c.id = l.compensacion_id
                           where c.origen_tabla = 'cxc_abonos' and c.origen_id = :'ab1' and l.tipo = 'diferencia_cambio') = 56,
                         'diferencia de cambio en su propia línea: 400 × (7,10 − 6,96) = 56 Bs');
update public.cxc_abonos set estado = 'anulado', anulado_motivo = 'prueba 503' where id = :'ab1';
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).saldo = 1000 and (pg_temp.partida('cxc_cuotas', :'q1')).estado = 'abierta',
                         'anular el cobro devuelve el saldo');
update public.cxc_cuotas set anulada = true, anulada_motivo = 'prueba 503' where id = :'q1';
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).estado = 'anulada', 'anular la cuota anula la partida');

-- 3. Por pagar: documento con retención → partida al proveedor y partida al SIN; pago total → compensada.
insert into public.cxp_documentos (tipo, numero, numero_proveedor, tercero_id, fecha, moneda, monto, concepto_id, equivalente_bs, estado,
                                   retencion_tipo, retencion_tasa, retencion_monto)
values ('factura', 'CXP-503', 'F-503', :'tsac', current_date, 'BOB', 1000, :'kon', 1000, 'aprobado', 'bienes', 7.5, 75) returning id as doc \gset
insert into public.cxp_cuotas (documento_id, numero, destino, monto, vence_contractual, vence_el)
values (:'doc', 1, 'proveedor', 925, current_date + 30, current_date + 30) returning id as cq1 \gset
insert into public.cxp_cuotas (documento_id, numero, destino, monto, vence_contractual, vence_el)
values (:'doc', 2, 'retencion', 75, current_date + 15, current_date + 15) returning id as cq2 \gset
select pg_temp.verificar((pg_temp.partida('cxp_cuotas', :'cq1')).tercero_id = :'tsac' and (pg_temp.partida('cxp_cuotas', :'cq1')).lado = 'pagar'
                     and (pg_temp.partida('cxp_cuotas', :'cq1')).clase = 'factura_proveedor', 'cuota del proveedor: por pagar');
select pg_temp.verificar((pg_temp.partida('cxp_cuotas', :'cq2')).tercero_id = public.tercero_sin()
                     and (pg_temp.partida('cxp_cuotas', :'cq2')).clase = 'retencion', 'retención: por pagar al SIN');
insert into public.cxp_pagos (numero, lote, tercero_id, destino, cuenta_id, medio, fecha, moneda, monto)
values ('PAG-503', 'lote-503-a', :'tsac', 'proveedor', :'cta', 'transferencia', current_date, 'BOB', 925) returning id as pg1 \gset
insert into public.cxp_aplicaciones (pago_id, cuota_id, monto) values (:'pg1', :'cq1', 925);
select pg_temp.verificar((pg_temp.partida('cxp_cuotas', :'cq1')).estado = 'compensada', 'pago total: compensada');
update public.cxp_pagos set estado = 'anulado', motivo_anulacion = 'prueba 503' where id = :'pg1';
select pg_temp.verificar((pg_temp.partida('cxp_cuotas', :'cq1')).estado = 'abierta', 'anular el pago reabre la partida');
update public.cxp_documentos set estado = 'anulado', motivo_anulacion = 'prueba 503' where id = :'doc';
select pg_temp.verificar((pg_temp.partida('cxp_cuotas', :'cq1')).estado = 'anulada' and (pg_temp.partida('cxp_cuotas', :'cq2')).estado = 'anulada',
                         'anular el documento anula sus partidas');

-- 4. Estiba: semana aprobada (por pagar), anticipo (por cobrar) que se cruza con la semana, pago del resto.
insert into public.anticipos_estiba (numero, semana, cuadrilla_id, fecha, monto_bs, medio, recibio, recibio_ci)
values ('AE-503', date_trunc('week', current_date)::date, :'cua', current_date, 300, 'efectivo', 'Jefe 503', '503') returning id as ae \gset
select pg_temp.verificar((pg_temp.partida('anticipos_estiba', :'ae')).lado = 'cobrar' and (pg_temp.partida('anticipos_estiba', :'ae')).saldo = 300,
                         'anticipo de estiba: por cobrar a la cuadrilla');
insert into public.liquidaciones_estiba (cuadrilla_id, semana, estado, total_bs) values (:'cua', date_trunc('week', current_date)::date, 'cerrada', 1000)
returning id as le \gset
select pg_temp.verificar((pg_temp.partida('liquidaciones_estiba', :'le')).id is null, 'semana cerrada sin aprobar: todavía no es deuda');
update public.liquidaciones_estiba set estado = 'aprobada', aprobada_en = now() where id = :'le';
select pg_temp.verificar((pg_temp.partida('liquidaciones_estiba', :'le')).saldo = 700 and (pg_temp.partida('anticipos_estiba', :'ae')).estado = 'compensada',
                         'semana aprobada: 1.000 − anticipo 300 = 700 por pagar');
insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle) values (date_trunc('week', current_date)::date, :'cua', 700, '{}') returning id as pe \gset
select pg_temp.verificar((pg_temp.partida('liquidaciones_estiba', :'le')).estado = 'compensada', 'pago de la semana: compensada');

-- 5. Saldo del tercero = suma de sus partidas abiertas.
insert into public.cxp_documentos (tipo, numero, numero_proveedor, tercero_id, fecha, moneda, monto, concepto_id, equivalente_bs, estado,
                                   retencion_tipo, retencion_tasa, retencion_monto)
values ('factura', 'CXP-503B', 'F-503B', :'tsac', current_date, 'BOB', 500, :'kon', 500, 'aprobado', 'ninguna', 0, 0) returning id as doc2 \gset
insert into public.cxp_cuotas (documento_id, numero, destino, monto, vence_contractual, vence_el)
values (:'doc2', 1, 'proveedor', 200, current_date, current_date), (:'doc2', 2, 'proveedor', 300, current_date + 30, current_date + 30);
select pg_temp.verificar((select sum(saldo) from public.partidas where tercero_id = :'tsac' and estado in ('abierta', 'parcial') and lado = 'pagar') = 500,
                         'saldo por pagar del tercero = suma de sus partidas abiertas (500)');

-- 6. Volver a armar no duplica ni cambia saldos.
select string_agg(id::text || saldo::text || estado, ',' order by id) as antes from public.partidas \gset
select public.fin_resincronizar();
select pg_temp.verificar((select string_agg(id::text || saldo::text || estado, ',' order by id) from public.partidas) = :'antes',
                         'volver a armar el libro es repetible');
select pg_temp.verificar((select count(*) from public.fin_sinc_errores) = :errores_antes, 'sin errores de sincronización');

-- 7. Unir terceros mueve las partidas.
insert into public.terceros (nombre) values ('Sacos F1 503 duplicado') returning id as tdup \gset
update public.partidas set tercero_id = :'tdup' where origen_tabla = 'cxp_cuotas' and origen_id in (select id from public.cxp_cuotas where documento_id = :'doc2');
insert into auth.users (email) values ('ger503@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, true);
select public.unir_terceros(:'tsac', :'tdup', 'Es el mismo proveedor de sacos');
select pg_temp.verificar((select count(*) from public.partidas where tercero_id = :'tdup') = 0, 'unir terceros mueve las partidas');
rollback;
