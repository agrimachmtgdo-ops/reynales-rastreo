-- E12: emitir_contrato compara el contenido con la cotización antes de congelarlo.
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
select usuario_id as adm from public.firmantes_empresa where rol = 'titular' and activo \gset
select c.id as c1 from public.cotizaciones c where c.emitida_en is not null and c.numero is not null
   and exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = c.id) order by c.creado_en limit 1 \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
-- E5 · Cliente con datos completos para que el contrato se pueda generar (dirección con ciudad, NIT y quien firma).
update public.clientes set direccion = coalesce(nullif(btrim(direccion), ''), 'Av. Prueba 320') || ', La Paz', nit_ruc = coalesce(nullif(btrim(nit_ruc), ''), '320320')
 where id = (select cliente_id from public.cotizaciones where id = :'c1');
delete from public.clientes_contactos where telefono = '59170000320';
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, puede_aprobar, puede_firmar)
select cliente_id, 'Firmante 320', 'Gerente', '59170000320', true, true from public.cotizaciones where id = :'c1';
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 320' where cotizacion_id = :'c1' and anulado_en is null;

-- El bloque «datos» tal como lo arma el panel (calculado como administrador, que ve los precios).
select pg_temp.como(:'adm');
set role authenticated;
select jsonb_build_object(
  'moneda', c.moneda, 'incoterm', c.incoterm, 'lugar_id', c.lugar_id,
  'toneladas', (select sum(toneladas) from public.cotizacion_lineas where cotizacion_id = c.id),
  'total', (select round(sum(public.precio_neto_linea(l.id) * l.toneladas), 2) from public.cotizacion_lineas l where l.cotizacion_id = c.id),
  'lineas', (select jsonb_agg(jsonb_build_object('id', l.id, 'toneladas', l.toneladas, 'precio', public.precio_neto_linea(l.id)) order by l.orden)
               from public.cotizacion_lineas l where l.cotizacion_id = c.id)) as datos
  from public.cotizaciones c where c.id = :'c1' \gset
reset role;
select pg_temp.verificar((:'datos'::jsonb ->> 'total') is not null and jsonb_array_length(:'datos'::jsonb -> 'lineas') > 0, 'hay datos de prueba con precio');
\set base '{"titulo": "CONTRATO 320", "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'

create function pg_temp.con(datos jsonb) returns jsonb language sql as $$
  select '{"titulo": "CONTRATO 320", "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}'::jsonb || jsonb_build_object('datos', datos)
$$;
grant execute on function pg_temp.con(jsonb) to authenticated;

set role authenticated;
select pg_temp.como(:'adm');
-- 1 · Sin el bloque «datos»: no se genera.
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1', :'base'))
  like 'El contrato no coincide con la cotización (faltan los datos de la cotización)%', 'sin datos de la cotización no se genera');
-- 2 · Precio de una línea distinto.
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(jsonb_set(:'datos'::jsonb, '{lineas,0,precio}', to_jsonb(((:'datos'::jsonb -> 'lineas' -> 0 ->> 'precio')::numeric + 1))))))
  like '%precio del producto%', 'un precio por línea distinto se detecta');
-- 3 · Toneladas de una línea y totales distintas.
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(jsonb_set(:'datos'::jsonb, '{lineas,0,toneladas}', to_jsonb(((:'datos'::jsonb -> 'lineas' -> 0 ->> 'toneladas')::numeric + 5))))))
  like '%toneladas del producto%', 'toneladas de la línea distintas se detectan');
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(jsonb_set(:'datos'::jsonb, '{total}', to_jsonb(((:'datos'::jsonb ->> 'total')::numeric + 10))))))
  like '%valor total%', 'un total distinto se detecta');
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(jsonb_set(:'datos'::jsonb, '{toneladas}', to_jsonb(((:'datos'::jsonb ->> 'toneladas')::numeric + 1))))))
  like '%toneladas totales%', 'toneladas totales distintas se detectan');
-- 4 · Incoterm y lugar distintos.
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(:'datos'::jsonb || '{"incoterm": "DDP", "lugar_id": null}'::jsonb)))
  like '%Incoterm, lugar%', 'Incoterm y lugar distintos se detectan');
-- 5 · Una línea de más.
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_contrato(%L, %L)', :'c1',
  pg_temp.con(jsonb_set(:'datos'::jsonb, '{lineas}', (:'datos'::jsonb -> 'lineas') || '[{"id": "00000000-0000-0000-0000-000000000000", "toneladas": 1, "precio": 1}]'::jsonb))))
  like '%cantidad de productos%', 'una línea que no está en la cotización se detecta');
select pg_temp.verificar(not exists (select 1 from public.contratos where cotizacion_id = :'c1' and anulado_en is null), 'ningún intento creó contrato');
-- 6 · Todo coincide: se genera y el bloque queda en el contenido (y en la huella).
select public.emitir_contrato(:'c1', pg_temp.con(:'datos'::jsonb)) as r \gset
reset role;
select pg_temp.verificar((select contenido -> 'datos' = :'datos'::jsonb from public.contratos where id = (:'r'::jsonb ->> 'id')::uuid),
  'con los datos correctos se genera el contrato');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.contrato_diferencias_cotizacion(uuid, jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.contrato_diferencias_cotizacion(uuid, jsonb)', 'execute'), 'la comparación es interna');
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 320' where id = (:'r'::jsonb ->> 'id')::uuid;
