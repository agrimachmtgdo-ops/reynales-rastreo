-- Cotizaciones · Mes de las cerradas (decisión 9): la vencida, por su validez; la perdida, por el día en que se marcó. La última
-- modificación es solo auditoría. Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.como(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true) $$;
insert into auth.users (email) values ('adm672@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 672', 'PE') returning id as cli \gset
insert into public.clientes_contactos (cliente_id, nombre) values (:'cli', 'Contacto 672') returning id as con \gset
insert into public.productos (nombre, presentacion) values ('Harina 672', 'Sacos de 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset

-- Dos enviadas que vencieron hace meses, una perdida anterior a la columna y una enviada vigente.
create function pg_temp.nueva(p_estado text, p_vence date, p_numero int, p_cli uuid, p_prod uuid, p_dst uuid, p_com uuid, p_con uuid) returns uuid language sql as $$
  insert into public.cotizaciones (anio, numero, estado, cliente_id, contacto_id, comercial_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago, vence_el, emitida_en)
  values (2026, p_numero, p_estado, p_cli, p_con, p_com, p_prod, 10, 'FCA', p_dst, '2027-12-31', 100, 'anticipado', 'transferencia', p_vence, now()) returning id $$;
set local session_replication_role = replica;
select pg_temp.nueva('enviada', '2026-10-31', 967201, :'cli', :'prod', :'dst', :'adm', :'con') as venc \gset
select pg_temp.nueva('enviada', '2026-10-31', 967202, :'cli', :'prod', :'dst', :'adm', :'con') as sin_resp \gset
select pg_temp.nueva('perdida', '2026-09-30', 967203, :'cli', :'prod', :'dst', :'adm', :'con') as vieja \gset
update public.cotizaciones set actualizado_en = '2026-09-15 15:00-04' where id = :'vieja';
update public.cotizaciones set actualizado_en = '2026-10-20 15:00-04' where id in (:'venc', :'sin_resp');
set local session_replication_role = origin;
select pg_temp.verificar((select perdida_en is null from public.cotizaciones where id = :'vieja'), 'una perdida anterior no tiene fecha propia: la migración no la inventa');

-- Marcar perdida guarda el momento; no se puede escribir a mano.
select pg_temp.como(:'adm');
set local role authenticated;
select public.perder_cotizacion(:'sin_resp', 'vencida', null);
reset role;
select pg_temp.verificar((select estado = 'perdida' and perdida_en = now() and vence_el = '2026-10-31' from public.cotizaciones where id = :'sin_resp'),
  'al marcarla perdida queda el momento y conserva su validez');
update public.cotizaciones set perdida_en = '2020-01-01' where id = :'sin_resp';
select pg_temp.verificar((select perdida_en = now() from public.cotizaciones where id = :'sin_resp'), 'esa fecha no se cambia después');

-- Quitar el contacto en la ficha del cliente modifica las cotizaciones, sin que nadie las toque: ninguna cambia de mes.
set local role authenticated;
select public.cliente_contacto_quitar(:'con');
reset role;
select pg_temp.verificar((select bool_and(contacto_id is null and actualizado_en = now()) from public.cotizaciones where id in (:'venc', :'vieja')),
  'quitar el contacto cambia la fecha de modificación de la vencida y de la perdida');
select pg_temp.verificar((select perdida_en = '2026-09-15 15:00-04' from public.cotizaciones where id = :'vieja'),
  'la perdida anterior queda fija en la fecha que tenía antes de ese cambio');
select pg_temp.verificar((select vence_el = '2026-10-31' and perdida_en is null and estado = 'enviada' from public.cotizaciones where id = :'venc'),
  'la vencida conserva su validez, que es la que cuenta');

-- Una nueva versión o una reemplazada no arrastran la fecha.
set local role authenticated;
select public.nueva_version_cotizacion(:'vieja') as v2 \gset
reset role;
select pg_temp.verificar((select estado = 'borrador' and perdida_en is null from public.cotizaciones where id = :'v2'), 'la versión nueva nace sin fecha de pérdida');
rollback;
