-- Finanzas 07 · A19 (revertir un cobro después del corte), notas de crédito posteriores al corte, mes cerrado y A20 (un bloqueo y dos avisos).
-- Todo dentro de una transacción que se deshace. Datos inventados.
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
insert into auth.users (email) values ('gg654@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('jaf654@prueba.test') returning id as jaf \gset
insert into auth.users (email) values ('con654@prueba.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'jaf', :'con');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.terceros (nombre, documento) values ('Cliente uno 654', '6540001') returning id as c1 \gset
insert into public.terceros (nombre, documento) values ('Cliente dos 654', '6540002') returning id as c2 \gset
insert into public.terceros (nombre, documento) values ('Cliente tres 654', '6540003') returning id as c3 \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 654', 'BOB', 'corriente', 'banco', '0654') returning id as ba \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ba', :'hoy'::date - 90, 1000, 'aprobado');
select :'hoy'::date - 5 as corte \gset
create function pg_temp.factura(p_numero text, p_tercero uuid, p_fecha date, p_total numeric) returns uuid language sql as $$
  insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values (p_numero, p_tercero, p_fecha, 'BOB', 1, p_total, true, p_fecha + 30) returning id
$$;
-- Un cobro que entró y se confirmó hace días.
create function pg_temp.cobro(p_tercero uuid, p_cuenta uuid, p_dias int, p_monto numeric, p_por uuid, p_medio text default 'transferencia') returns uuid language sql as $$
  insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, cheque_numero, cheque_fecha, estado, registrado_por, confirmado_en)
  values ('cobro', p_tercero, public.erp__hoy() - p_dias, 'BOB', 1, p_monto, p_medio, p_cuenta, case p_medio when 'cheque' then '654' end, case p_medio when 'cheque' then public.erp__hoy() - p_dias end,
          'confirmado', p_por, now() - make_interval(days => p_dias)) returning id
$$;
create function pg_temp.v(p_rubro text, p_titular uuid, p_corte date) returns numeric language sql as $$
  select coalesce(sum(saldo), 0) from public.fin__partidas(p_corte) where rubro = p_rubro and titular_id = p_titular
$$;

-- ===== A19 · El cobro se revierte después del corte =====
select pg_temp.factura('654-1', :'c1', :'hoy'::date - 20, 100) as f1 \gset
select pg_temp.cobro(:'c1', :'ba', 10, 130, :'jaf') as k1 \gset
select public.erp__aplicar_cobros(:'c1', 'BOB');
select pg_temp.verificar(pg_temp.v('bancos', :'ba', :'corte') = 1130 and pg_temp.v('por_cobrar', :'c1', :'corte') = 0 and pg_temp.v('anticipos_clientes', :'c1', :'corte') = 30, 'antes: 1.130 en el banco, factura pagada y 30 a favor');
create temp table antes as select rubro, titular_id, documento, importe, saldo from public.fin__partidas(:'corte');
-- La contadora concilió ese ingreso.
insert into public.erp_conciliaciones (cuenta_id, mes, estado) values (:'ba', date_trunc('month', :'hoy'::date)::date, 'abierta') returning id as kc \gset
insert into public.erp_conciliacion_marcas (conciliacion_id, cuenta_id, origen_tipo, origen_id, marcado_por) values (:'kc', :'ba', 'cobro', :'k1', :'con');
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_rechazar(:'k1', 'El banco lo devolvió');
reset role;
select pg_temp.verificar(not exists (select * from antes except select rubro, titular_id, documento, importe, saldo from public.fin__partidas(:'corte'))
  and not exists (select rubro, titular_id, documento, importe, saldo from public.fin__partidas(:'corte') except select * from antes), 'A19: revertido hoy, el corte de hace cinco días queda idéntico');
select pg_temp.verificar(pg_temp.v('bancos', :'ba', :'hoy') = 1000 and pg_temp.v('por_cobrar', :'c1', :'hoy') = 100 and pg_temp.v('anticipos_clientes', :'c1', :'hoy') = 0, 'A19: hoy el banco vuelve a 1.000 y la factura a 100 por cobrar');
select pg_temp.verificar((select array_agg(origen_tipo || ' ' || monto order by fecha) from public.erp__movimientos() where origen_id = :'k1') = array['cobro 130.00', 'cobro_revertido -130.00'], 'la cuenta muestra el ingreso en su día y la salida en el de la reversión');
select pg_temp.verificar(public.erp__conciliado_hasta(:'kc') = 130, 'lo ya conciliado no cambia');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select saldo from public.fin_tercero_estado(:'c1', 'cobrar', 'BOB', null, :'corte') order by n desc limit 1) = -30
  and (select saldo from public.fin_tercero_estado(:'c1', 'cobrar', 'BOB') order by n desc limit 1) = 100, 'el estado de cuenta del cliente: −30 al corte y 100 hoy');
select pg_temp.verificar((select inicial = 1130 and salidas = 130 and final = 1000 from public.tes_cuadre(:'hoy', :'hoy') where cuenta_id = :'ba'), 'el cuadre de hoy parte de 1.130, sale 130 y termina en 1.000');
reset role;

-- Confirmado y rechazado el mismo día: fue un error de registro, no deja movimiento.
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, registrado_por) values ('cobro', :'c1', :'hoy'::date - 8, 'BOB', 1, 40, 'transferencia', :'ba', 'registrado', :'jaf') returning id as k2 \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_confirmar(:'k2'); select public.erp_cobro_rechazar(:'k2', 'Era de otro cliente');
reset role;
select pg_temp.verificar(not exists (select 1 from public.erp__movimientos() where origen_id = :'k2') and pg_temp.v('por_cobrar', :'c1', :'corte') = 0 and pg_temp.v('por_cobrar', :'c1', :'hoy') = 100, 'confirmado y rechazado el mismo día: no deja movimiento ni cambia el corte');

-- Un cobro rechazado antes de esta corrección no tiene fecha: sigue como estaba (no aparece) y la factura no queda pagada por él.
update public.erp_cobros set rechazado_en = null where id = :'k1';
select pg_temp.verificar(pg_temp.v('bancos', :'ba', :'corte') = 1000 and pg_temp.v('por_cobrar', :'c1', :'corte') = 100, 'rechazo antiguo sin fecha: banco y factura coinciden y no se inventa una fecha');
update public.erp_cobros set rechazado_en = now() where id = :'k1';

-- Un cheque acreditado que después rebota, y otro que se rechaza estando en cartera.
select pg_temp.factura('654-3', :'c3', :'hoy'::date - 20, 300) as f3 \gset
select pg_temp.cobro(:'c3', :'ba', 10, 200, :'jaf', 'cheque') as q1 \gset
select public.erp__aplicar_cobros(:'c3', 'BOB');
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, cheque_numero, cheque_fecha, estado, registrado_por) values ('cobro', :'c3', :'hoy'::date - 9, 'BOB', 1, 50, 'cheque', :'ba', '655', :'hoy', 'en_cartera', :'jaf') returning id as q2 \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_rechazar(:'q1', 'Sin fondos'); select public.erp_cobro_rechazar(:'q2', 'Firma distinta');
reset role;
select pg_temp.verificar(pg_temp.v('bancos', :'ba', :'corte') = 1330 and pg_temp.v('por_cobrar', :'c3', :'corte') = 100 and pg_temp.v('cheques', :'c3', :'corte') = 50, 'cheques: al corte uno acreditado y otro en cartera');
select pg_temp.verificar(pg_temp.v('bancos', :'ba', :'hoy') = 1000 and pg_temp.v('por_cobrar', :'c3', :'hoy') = 300 and pg_temp.v('cheques', :'c3', :'hoy') = 0, 'cheques: hoy los dos rebotaron y la deuda volvió');

-- Otro cobro libre cubre la factura cuando se revierte el primero: al corte sigue contando el primero, una sola vez.
select pg_temp.factura('654-2', :'c2', :'hoy'::date - 20, 100) as f2 \gset
select pg_temp.cobro(:'c2', :'ba', 12, 100, :'jaf') as k3 \gset
select pg_temp.cobro(:'c2', :'ba', 11, 70, :'jaf') as k4 \gset
select public.erp__aplicar_cobros(:'c2', 'BOB');
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_rechazar(:'k3', 'El banco lo devolvió');
reset role;
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c2', :'corte') = 0 and pg_temp.v('anticipos_clientes', :'c2', :'corte') = 70, 'el reemplazo no cuenta en el corte: factura en cero y 70 a favor');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c2', :'hoy') = 30 and pg_temp.v('anticipos_clientes', :'c2', :'hoy') = 0, 'hoy el segundo cobro cubre 70 y faltan 30');
-- Nota de crédito posterior al corte sobre una factura pagada.
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_nc_registrar(:'f2', 'otro', 50, 'Descuento por calidad', null);
reset role;
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c2', :'corte') = 0 and pg_temp.v('anticipos_clientes', :'c2', :'corte') = 70, 'una nota de crédito posterior no deja la factura en negativo al corte');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c2', :'hoy') = 0 and pg_temp.v('anticipos_clientes', :'c2', :'hoy') = 20, 'hoy la nota de 50 y 50 del cobro cubren la factura; quedan 20 a favor');
select pg_temp.verificar(not exists (select 1 from generate_series(0, 25) d, public.fin__partidas(:'hoy'::date - d) x where x.rubro in ('por_cobrar', 'anticipos_clientes') and x.titular_id in (:'c1', :'c2', :'c3') and x.saldo < 0), 'ningún día queda con saldo negativo');

-- ===== A20 · Un bloqueo y dos avisos de soya, por separado =====
select date_trunc('month', :'hoy'::date - interval '1 month')::date as mp \gset
update public.cuentas_bancarias set activa = false where id <> :'ba';
update public.cuentas_bancarias set creado_en = now() - interval '100 days' where id = :'ba';
delete from public.erp_conciliacion_marcas where conciliacion_id = :'kc'; delete from public.erp_conciliaciones where id = :'kc';
select id as soya from public.productos order by nombre limit 1 \gset
insert into public.erp_lotes_soya (tercero_id, producto_id, abierto_en) values (:'c1', :'soya', :'mp'::date + interval '10 days'), (:'c2', :'soya', :'mp'::date + interval '12 days');
create temp table ctl as select * from public.erp__cierre_control(:'mp');
select pg_temp.verificar((select count(*) = 1 and max(clave) = 'bancos' and sum(cantidad) = 1 from ctl where bloquea and cantidad > 0), 'A20: bloquea solo la cuenta sin conciliar, una');
select pg_temp.verificar((select count(*) = 1 and max(clave) = 'soya' and sum(cantidad) = 2 from ctl where not bloquea and cantidad > 0), 'A20: los dos lotes de soya sin precio quedan como aviso, aparte');
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar((public.erp_cierre_ver(:'mp') ->> 'bloqueos')::int = 1, 'A20: la pantalla del cierre cuenta un bloqueo');
reset role;
-- Los meses anteriores se dan por cerrados para llegar al del ensayo.
insert into public.erp_meses (mes, estado) select g::date, 'cerrado' from generate_series(public.erp__primer_mes(), :'mp'::date - interval '1 month', interval '1 month') g on conflict (mes) do nothing;
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mp')) like '%tiene 1 pendiente%', 'A20: no se firma con un bloqueo');
reset role;
insert into public.erp_conciliaciones (cuenta_id, mes, estado, saldo_extracto, diferencia) values (:'ba', :'mp', 'cerrada', 0, 0);
select pg_temp.como(:'jaf'); set local role authenticated;
select public.erp_cierre_firmar_jefe(:'mp', null);
reset role;
select pg_temp.verificar((select estado = 'firmado_jefe' from public.erp_meses where mes = :'mp') and (select cantidad = 2 from public.erp__cierre_control(:'mp') where clave = 'soya'), 'A20: resuelto el bloqueo se firma, con los dos avisos a la vista');

-- ===== Paquete del mes y mes cerrado =====
select pg_temp.factura('654-9', :'c3', :'mp'::date + 2, 500) as f9 \gset
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, registrado_por, confirmado_en) values ('cobro', :'c3', :'mp'::date + 3, 'BOB', 1, 500, 'transferencia', :'ba', 'confirmado', :'jaf', :'mp'::date + interval '3 days 12 hours') returning id as k9 \gset
select public.erp__aplicar(:'k9', :'f9', 500);
create function pg_temp.debe(p_mes date, p_cliente text) returns numeric language sql as $$
  select coalesce(sum((x ->> 'saldo')::numeric), 0) from jsonb_array_elements(public.erp__cierre_paquete(p_mes) -> 'nos_deben') x where x ->> 'cliente' = p_cliente
$$;
select pg_temp.debe(:'mp', 'Cliente tres 654') as debia \gset
create temp table cta as select x ->> 'fin' fin from jsonb_array_elements(public.erp__cierre_paquete(:'mp') -> 'cuentas') x where x ->> 'nombre' = 'Banco 654 · 0654';
savepoint abierto;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_rechazar(:'k9', 'El banco lo devolvió');
reset role;
select pg_temp.verificar(pg_temp.debe(:'mp', 'Cliente tres 654') = :debia and (select fin from cta) = (select x ->> 'fin' from jsonb_array_elements(public.erp__cierre_paquete(:'mp') -> 'cuentas') x where x ->> 'nombre' = 'Banco 654 · 0654'),
  'el paquete del mes pasado conserva banco y deuda aunque el cobro se revierta este mes');
rollback to abierto;
update public.erp_meses set estado = 'cerrado' where mes = :'mp';
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_rechazar(%L, ''El banco lo devolvió'')', :'k9')) like '%está cerrado%' or to_regproc('public.erp_cobro_revertir') is not null, 'un cobro de un mes cerrado no se rechaza hasta la decisión 7 (prueba 670)');
reset role;
rollback;
