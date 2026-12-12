-- I4 · Decisión «Mantener» una regla marítima con carga en el interior.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com307@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 307', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 307', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
\set datos '{"cliente_id": "%s", "incoterm": "CFR", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c1 \gset
select public.cotizacion_entrega(:'c1', jsonb_build_object('lugar_carga_id', :'planta', 'puerto_embarque_id', :'pe'));

-- 1 · «Mantener» guarda la regla y el lugar de carga, con quién y cuándo.
select public.cotizacion_regla_mantener(:'c1', true);
select pg_temp.verificar((select regla_mantenida_para = 'CFR|' || :'planta' and regla_mantenida_por = :'com'::uuid and regla_mantenida_en is not null
                            from public.cotizaciones where id = :'c1'), '«Mantener» queda guardado para CFR y la planta');
-- 2 · Repetir «Mantener» conserva quién y cuándo.
select regla_mantenida_en as en1 from public.cotizaciones where id = :'c1' \gset
select public.cotizacion_regla_mantener(:'c1', true);
select pg_temp.verificar((select regla_mantenida_en = :'en1'::timestamptz from public.cotizaciones where id = :'c1'), 'repetir «Mantener» no cambia la fecha');
-- 3 · La regla no cambia por su cuenta.
select pg_temp.verificar((select incoterm = 'CFR' from public.cotizaciones where id = :'c1'), 'la regla sigue siendo CFR');
-- 4 · Emitida y versión nueva: hereda la decisión; emitida no se cambia.
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c1') as c2 \gset
select pg_temp.verificar((select regla_mantenida_para = 'CFR|' || :'planta' from public.cotizaciones where id = :'c2'), 'la versión nueva hereda la decisión');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_regla_mantener(%L, false)', :'c1')) like 'Solo un borrador se cambia%',
  'emitida: no se cambia');
-- 5 · Quitar la decisión.
select public.cotizacion_regla_mantener(:'c2', false);
select pg_temp.verificar((select regla_mantenida_para is null and regla_mantenida_por is null from public.cotizaciones where id = :'c2'), 'la decisión se quita');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_regla_mantener(uuid,boolean)', 'execute'), 'anon no decide');

delete from public.cotizaciones where cliente_id = :'cli';
