-- Ficha técnica de la soya · Fase 3 (entrega 2): el cliente ve el COA de los lotes liberados de su camión, con PIN.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm159@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.configuracion set valor = valor || '{"cuenta": "CTA-SECRETA-159", "calidad_nombre": "Ing. Calidad 159"}'::jsonb where clave = 'exportador';
insert into public.clientes (razon_social, pais) values ('Cliente 159', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
select id as par from public.parametros_analisis where producto_id = :'har' and momento = 'laboratorio' and activo order by orden limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 159') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 159') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1590ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cli', :'fab', :'dst', :'har') returning id as m \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg)
  values (:'har', 'L159-LIB', current_date, 'saco_50', 400, 20000, 400, 20000) returning id as lib \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, unidades_producidas, kg_producidos, saldo_unidades, saldo_kg)
  values (:'har', 'L159-RET', current_date, 'saco_50', 100, 5000, 100, 5000) returning id as ret \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, valores, archivos)
  values (:'lib', 'laboratorio', 'Lab 159', 'INF-159', jsonb_build_object(:'par', 1), '{calidad/x/lab.pdf}');
select public.cambiar_estado_lote(:'lib', 'liberado', 'Cliente acepta 159', false);
select public.cambiar_estado_lote(:'ret', 'retenido', 'Prueba', false);
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, fin_carga)
  values (:'m', :'t1', :'c1', :'v1', now()) returning id as a1 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, lote_producido_id, presentacion, unidades, kg)
  values (:'a1', :'har', 'L159-LIB', :'lib', 'saco_50', 400, 20000), (:'a1', :'har', 'L159-RET', :'ret', 'saco_50', 100, 5000);

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'m') as token \gset
select public.generar_pin_enlace(:'m') as pin \gset
reset role;

set role anon;
select public.seguimiento_documentos_publico(:'token', :'pin') as ok \gset
reset role;
select pg_temp.verificar(:'ok'::jsonb ->> 'estado' = 'ok' and jsonb_array_length(:'ok'::jsonb -> 'coas') = 1, 'solo el lote liberado del camión tiene COA');
select pg_temp.verificar((:'ok'::jsonb -> 'coas' -> 0 ->> 'numero') ~ '^COA-20[0-9]{2}-[0-9]{4}$'
  and (:'ok'::jsonb -> 'coas' -> 0 -> 'lote' ->> 'codigo') = 'L159-LIB', 'número y lote');
select pg_temp.verificar(jsonb_array_length(:'ok'::jsonb -> 'coas' -> 0 -> 'analisis') = 1
  and jsonb_array_length(:'ok'::jsonb -> 'coas' -> 0 -> 'parametros') > 0, 'trae análisis y parámetros de la plantilla');
select pg_temp.verificar((:'ok'::jsonb -> 'coas' -> 0 -> 'liberacion' ->> 'motivo') = 'Cliente acepta 159'
  and (:'ok'::jsonb -> 'coas' -> 0 -> 'exportador' ->> 'calidad_nombre') = 'Ing. Calidad 159', 'motivo de la liberación y responsable de calidad');
select pg_temp.verificar(position('CTA-SECRETA' in :'ok') = 0 and position('calidad/x/lab.pdf' in :'ok') = 0, 'sin datos bancarios ni rutas de archivos');
select pg_temp.verificar(jsonb_array_length(:'ok'::jsonb -> 'empaques') = 1, 'la lista de empaque sigue igual');

set role anon;
select public.seguimiento_documentos_publico(:'token', case when :'pin' = '111111' then '222222' else '111111' end) as malo \gset
reset role;
select pg_temp.verificar(:'malo'::jsonb -> 'coas' is null, 'con PIN incorrecto no hay COA');
