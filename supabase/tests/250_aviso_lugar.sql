-- Corrección 3 · aviso de lugar: guardar lo pedido, «Mantener» con quién y cuándo, herencia en versión nueva.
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

insert into auth.users (email, raw_user_meta_data) values ('com250@reynales.test', '{"nombre": "Comercial 250"}') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 250', 'PE', :'com') returning id as cli \gset

select id as cot from public.cotizaciones where numero is not null order by creado_en limit 1 \gset
update public.cotizacion_lineas set pedido_id = null where cotizacion_id = :'cot';
update public.cotizaciones set cliente_id = :'cli', comercial_id = :'com', estado = 'borrador', incoterm = 'FCA', pedido_id = null
 where id = :'cot';

select pg_temp.como(:'com');
set role authenticated;
select public.cotizacion_lugar(:'cot', '  Perú  ', false);
reset role;
select pg_temp.verificar((select lugar_pedido = 'Perú' and lugar_mantenido_para is null from public.cotizaciones where id = :'cot'),
                         'guarda lo que pidió el cliente, sin decisión');

set role authenticated;
select public.cotizacion_lugar(:'cot', null, true);
reset role;
select pg_temp.verificar((select lugar_pedido = 'Perú' and lugar_mantenido_para = 'FCA|' || coalesce(lugar_id::text, '')
                                 and lugar_mantenido_por = :'com'::uuid and lugar_mantenido_en > now() - interval '1 minute'
                            from public.cotizaciones where id = :'cot'),
                         '«Mantener» guarda Incoterm y lugar, quién y cuándo (lo pedido no se borra)');

-- Versión nueva: hereda lo pedido y la decisión.
insert into public.cotizaciones (anio, numero, version, anterior_id, cliente_id, contacto, comercial_id, producto_id, presentacion, toneladas,
                                 tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base, moneda, terminos_pago,
                                 anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias)
select anio, numero, 99, id, cliente_id, contacto, comercial_id, producto_id, presentacion, toneladas, tolerancia_pct, incoterm, lugar_id,
       despacho_desde, despacho_hasta, precio_base, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
       recargo_pct_semana, recargo_tope_pct, validez_dias
  from public.cotizaciones where id = :'cot'
returning id as v2 \gset
select pg_temp.verificar((select lugar_pedido = 'Perú' and lugar_mantenido_por = :'com'::uuid from public.cotizaciones where id = :'v2'),
                         'la versión nueva hereda lo pedido y la decisión');

-- Quitar la decisión («Cambiar»).
set role authenticated;
select public.cotizacion_lugar(:'cot', null, false);
reset role;
select pg_temp.verificar((select lugar_mantenido_para is null and lugar_mantenido_por is null and lugar_pedido = 'Perú' from public.cotizaciones where id = :'cot'),
                         'sin «Mantener», la decisión se quita');

-- Emitida: ya no se cambia.
update public.cotizaciones set estado = 'enviada' where id = :'cot';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_lugar(%L, 'Puno', true)$$, :'cot')) like 'El lugar ya quedó fijo%',
                         'emitida: el lugar queda fijo');
reset role;

-- Otro usuario sin el cliente: no puede.
insert into auth.users (email, raw_user_meta_data) values ('otro250@reynales.test', '{"nombre": "Otro 250"}') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otro';
update public.cotizaciones set estado = 'borrador' where id = :'cot';
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_lugar(%L, 'Puno', true)$$, :'cot')) like 'No puede cambiar%',
                         'un comercial de otro cliente no puede');
reset role;

set role anon;
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_lugar(uuid, text, boolean)', 'execute'), 'anon sin acceso');
reset role;
