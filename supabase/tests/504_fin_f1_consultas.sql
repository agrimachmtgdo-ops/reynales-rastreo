-- Finanzas · F1 (20280221000200): saldos por tercero, estado de cuenta con saldo corrido, antigüedad y quién ve qué.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

begin;
delete from public.tipos_cambio where fecha >= current_date - 200;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 200, 6.96);
insert into auth.users (email) values ('ger504@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('tes504@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('log504@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social) values ('Cliente 504') returning id as cli, tercero_id as tcli \gset
insert into public.cuadrillas (nombre, jefe) values ('Cuadrilla 504', 'Jefe 504') returning id as cua, tercero_id as tcua \gset
-- Cliente: 1.000 vencido hace 45 días, 500 por vencer; cobro de 300 hace 10 días.
insert into public.cxc_cuotas (cliente_id, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', 'saldo_inicial', 'BOB', 1000, 'credito', 'fecha', current_date - 45, 'F-504-1', current_date - 75) returning id as q1 \gset
insert into public.cxc_cuotas (cliente_id, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', 'saldo_inicial', 'BOB', 500, 'credito', 'fecha', current_date + 15, 'F-504-2', current_date - 5) returning id as q2 \gset
insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, origen)
values (:'cli', current_date - 10, 'BOB', 300, 6.96, 'efectivo', 'confirmado', 'manual') returning id as ab \gset
insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (:'ab', :'q1', 300);
-- Cuadrilla: semana aprobada de 800 (dinero de estiba).
insert into public.liquidaciones_estiba (cuadrilla_id, semana, estado, total_bs, aprobada_en)
values (:'cua', date_trunc('week', current_date)::date - 7, 'aprobada', 800, now());

-- 1. Gerencia ve todo.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select nos_deben = 1200 and les_debemos = 0 and neto = 1200 and vencido_cobrar = 700 and 'cliente' = any (roles)
                            from public.fin_terceros_saldos() where tercero_id = :'tcli'), 'saldos del cliente: nos debe 1.200, vencido 700');
select pg_temp.verificar((select les_debemos = 800 from public.fin_terceros_saldos('cuadrilla') where tercero_id = :'tcua'),
                         'gerencia ve lo que se debe a la cuadrilla');
select pg_temp.verificar((select count(*) = 0 from public.fin_terceros_saldos('proveedor') where tercero_id = :'tcli'), 'filtro por papel');
select pg_temp.verificar((select string_agg(tipo || ':' || debe || '/' || haber || '=' || saldo, ' | ' order by fecha, tipo)
                            from public.fin_estado_cuenta(:'tcli', current_date - 60, current_date))
                         = 'Saldo anterior:0/0=1000.00 | Cobro:0/300.00=700.00 | Por cobrar:500.00/0=1200.00',
                         'estado de cuenta: saldo anterior 1.000, cobro 300, venta 500, saldo corrido 1.200');
select pg_temp.verificar((select saldo from public.fin_antiguedad('cobrar') where moneda = 'BOB' and tramo = '31_60') >= 700
                     and (select saldo from public.fin_antiguedad('cobrar') where moneda = 'BOB' and tramo = 'por_vencer') >= 500,
                         'antigüedad: 700 en 31-60 días y 500 por vencer');
reset role;

-- 2. Tesorería ve el libro pero no el dinero de estiba.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select nos_deben from public.fin_terceros_saldos() where tercero_id = :'tcli') = 1200, 'tesorería ve el saldo del cliente');
select pg_temp.verificar((select count(*) = 0 from public.fin_terceros_saldos() where tercero_id = :'tcua'), 'tesorería no ve el dinero de estiba');
reset role;

-- 3. Logística no ve montos.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.fin_terceros_saldos()) and (select count(*) = 0 from public.partidas),
                         'logística no ve montos');
reset role;
rollback;
