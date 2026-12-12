-- E6 · Requisitos del pedido: bloqueo solo en exportación; anticipo con monto y fecha comparado con el % del total.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('adm315@reynales.test', '{"nombre": "Admin 315"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log315@reynales.test', '{"nombre": "Log 315"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- Una cotización aprobada de un cliente de Perú, 30 % de anticipo, con contrato firmado (documento).
insert into public.clientes (razon_social, pais) values ('Cliente 315 Perú', 'PE') returning id as cli \gset
select c.id as cot from public.cotizaciones c where c.emitida_en is not null and c.numero is not null
   and exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = c.id)
 order by c.creado_en desc limit 1 \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), cliente_id = :'cli', terminos_pago = 'anticipo_y_saldo', anticipo_pct = 30, saldo_dias = 30
 where id = :'cot';
update public.documentos_comerciales set anulado_en = now(), motivo_anulacion = 'prueba 315' where cotizacion_id = :'cot' and anulado_en is null;
insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime)
values (:'cot', 'contrato', 'cotizaciones/' || :'cot' || '/contrato-315.pdf', repeat('a', 64), 1000, 'application/pdf');
insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime)
values (:'cot', 'anticipo', 'cotizaciones/' || :'cot' || '/anticipo-315a.pdf', repeat('b', 64), 1000, 'application/pdf') returning id as d1 \gset
update public.configuracion set valor = 'true' where clave = 'exigir_contrato_anticipo';

select pg_temp.como(:'adm');
set role authenticated;
-- El precio neto solo lo ve quien ve precios.
select round(sum(public.precio_neto_linea(l.id) * l.toneladas) * 0.30, 2) as req from public.cotizacion_lineas l where l.cotizacion_id = :'cot' \gset
select public.cotizacion_requisitos_pedido(:'cot') as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'exportacion')::boolean and :'r1'::jsonb ->> 'modo' = 'bloqueo'
                         and (:'r1'::jsonb ->> 'anticipo_requerido')::numeric = :req and (:'r1'::jsonb ->> 'anticipo_sin_monto')::int = 1,
                         'exportación con el interruptor encendido: bloqueo; anticipo pedido = 30 % del total');
select pg_temp.verificar(not (:'r1'::jsonb ->> 'hay_anticipo')::boolean and :'r1'::jsonb -> 'pendientes' = '["anticipo"]'::jsonb,
                         'un comprobante sin monto no cumple el anticipo');

-- Monto y fecha.
select pg_temp.verificar(pg_temp.error_de(format('select public.anticipo_registrar(%L, 0, current_date)', :'d1')) like '%monto%', 'pide el monto');
select pg_temp.verificar(pg_temp.error_de(format('select public.anticipo_registrar(%L, 10, current_date + 5)', :'d1')) like '%futura%', 'la fecha no puede ser futura');
select public.anticipo_registrar(:'d1', round(:req / 2, 2), current_date - 1) \g /dev/null
select pg_temp.verificar(not (public.cotizacion_requisitos_pedido(:'cot') ->> 'hay_anticipo')::boolean
                         and (public.cotizacion_requisitos_pedido(:'cot') ->> 'anticipo_recibido')::numeric = round(:req / 2, 2),
                         'la mitad del anticipo no alcanza');
reset role;
insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime)
values (:'cot', 'anticipo', 'cotizaciones/' || :'cot' || '/anticipo-315b.pdf', repeat('c', 64), 1000, 'application/pdf') returning id as d2 \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.anticipo_registrar(:'d2', :req - round(:req / 2, 2), current_date) \g /dev/null
select pg_temp.verificar((public.cotizacion_requisitos_pedido(:'cot') ->> 'hay_anticipo')::boolean
                         and public.cotizacion_requisitos_pedido(:'cot') -> 'pendientes' = '[]'::jsonb, 'dos anticipos que suman el 30 %: cumple');
reset role;
select pg_temp.verificar((select anticipo_fecha = current_date and anticipo_monto > 0 from public.documentos_comerciales where id = :'d2'), 'se guardan monto y fecha');
select pg_temp.verificar(pg_temp.error_de(format('update public.documentos_comerciales set anticipo_monto = 5, anticipo_fecha = current_date where tipo = %L and id = (select id from public.documentos_comerciales where tipo = %L limit 1)', 'contrato', 'contrato')) like '%anticipo_datos%',
                         'solo los comprobantes de anticipo llevan monto');

-- Logística no registra anticipos.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anticipo_registrar(%L, 10, current_date)', :'d1')) like '%comercial del cliente%', 'logística no registra el anticipo');
reset role;

-- Cliente de Bolivia: el interruptor solo avisa.
update public.clientes set pais = 'BO' where id = :'cli';
update public.documentos_comerciales set anulado_en = now() where id in (:'d1', :'d2');
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.cotizacion_requisitos_pedido(:'cot') ->> 'modo' = 'aviso' and not (public.cotizacion_requisitos_pedido(:'cot') ->> 'exportacion')::boolean,
                         'pedido nacional: solo aviso aunque falte el anticipo');
reset role;

-- «Anticipado»: se pide el 100 %.
update public.cotizaciones set terminos_pago = 'anticipado', anticipo_pct = null, saldo_dias = null where id = :'cot';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((public.cotizacion_requisitos_pedido(:'cot') ->> 'anticipo_pct')::numeric = 100
                         and (public.cotizacion_requisitos_pedido(:'cot') ->> 'anticipo_requerido')::numeric = round(:req / 0.30, 2),
                         'anticipado: el anticipo pedido es el 100 % del total');
reset role;
update public.configuracion set valor = 'false' where clave = 'exigir_contrato_anticipo';
select pg_temp.verificar(not has_function_privilege('anon', 'public.anticipo_registrar(uuid, numeric, date)', 'execute'), 'anónimo sin acceso');
