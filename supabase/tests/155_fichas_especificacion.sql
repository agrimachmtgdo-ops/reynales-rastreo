-- Ficha técnica propia de Reynales: especificaciones con versiones y la proforma guarda la suya al emitirse.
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

insert into auth.users (email) values ('ger155@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('com155@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('log155@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais, comercial_id, direccion) values ('Cliente 155', 'PE', :'com', 'Jr. Lima 1, Puno') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina de soya 155', 'Bolsa 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

\set datos '{"codigo": "ft-har-01", "descripcion": "Harina", "norma": "NB 1", "parametros": [{"grupo": "Fisicoquímicas", "parametro": "Humedad", "unidad": "%", "tipo": "rango", "minimo": "9", "maximo": "13", "metodo": "Medidor"}, {"grupo": "Sanidad", "parametro": "Insectos", "tipo": "texto", "texto": "Ausencia", "minimo": "5"}], "textos": [{"titulo": "Envase", "texto": "Bolsas de 50 kg"}, {"titulo": "Vacío", "texto": ""}]}'

set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod', :'datos')) like '%gerencia%',
  'el comercial no cambia fichas');
select pg_temp.verificar((select count(*) from public.fichas_especificacion where producto_id = :'prod') = 0, 'nada guardado');

select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod',
  '{"codigo": "FT-1", "parametros": [{"grupo": "Fis", "parametro": "Humedad", "tipo": "rango", "minimo": 14, "maximo": 13}]}')) like '%mínimo es mayor%',
  'el rango exige mínimo ≤ máximo');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod',
  '{"codigo": "FT-1", "parametros": [{"grupo": "Fis", "parametro": "Proteína", "tipo": "minimo"}]}')) like '%mínimo de%',
  'el tipo mínimo exige valor');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod',
  '{"codigo": "FT-1", "parametros": [{"grupo": "Fis", "parametro": "Proteína", "tipo": "minimo", "minimo": "abc"}]}')) like '%números%',
  'los valores deben ser números');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod', '{"codigo": "FT-1", "parametros": []}')) like '%al menos un parámetro%',
  'al menos un parámetro');
select pg_temp.verificar(public.guardar_ficha_especificacion(:'prod', :'datos') = 1, 'gerencia guarda la versión 1');
select pg_temp.verificar((select codigo = 'FT-HAR-01' and jsonb_array_length(textos) = 1 and parametros -> 1 ->> 'minimo' is null
  and (parametros -> 0 ->> 'minimo')::numeric = 9 from public.fichas_especificacion where producto_id = :'prod' and vigente),
  'código en mayúsculas, texto vacío fuera, sin mínimo en un parámetro de texto, números guardados como número');

-- La proforma guarda la ficha vigente al emitirse; una versión nueva no la cambia.
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 30, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 420, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', :'cli', :'prod', :'dst', :'hoy'::date + 40)::jsonb, '[]') as c1 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'se emite sin precio de referencia');
select pg_temp.verificar((select f.version from public.cotizaciones c join public.fichas_especificacion f on f.id = c.ficha_id where c.id = :'c1') = 1,
  'la proforma guarda la ficha versión 1');
select pg_temp.como(:'ger');
select pg_temp.verificar(public.guardar_ficha_especificacion(:'prod', :'datos') = 2, 'guardar otra vez crea la versión 2');
select pg_temp.verificar((select count(*) from public.fichas_especificacion where producto_id = :'prod') = 2
  and (select version from public.fichas_especificacion where producto_id = :'prod' and vigente) = 2, 'dos versiones, vigente la 2');
select pg_temp.verificar((select f.version from public.cotizaciones c join public.fichas_especificacion f on f.id = c.ficha_id where c.id = :'c1') = 1,
  'la proforma emitida conserva la versión 1');

-- Visibilidad: el personal lee las fichas; anon no.
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.fichas_especificacion where producto_id = :'prod') = 2, 'logística ve las fichas (no tienen precios)');
select pg_temp.verificar(pg_temp.error_de('insert into public.fichas_especificacion (producto_id, version, codigo, parametros) values (gen_random_uuid(), 9, ''X1'', ''[]'')') is not null,
  'nadie escribe la tabla directamente');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.fichas_especificacion') is not null, 'anon no lee fichas');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_ficha_especificacion(%L, %L)', :'prod', :'datos')) is not null, 'anon no guarda fichas');
reset role;
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_emision_cotizacion(%L)', :'c1')) is not null, 'fijar_emision_cotizacion sigue sin exponerse');
reset role;

delete from public.cotizacion_descuentos;
delete from public.cotizaciones;
delete from public.proforma_numeros;
delete from public.fichas_especificacion where producto_id = :'prod';
