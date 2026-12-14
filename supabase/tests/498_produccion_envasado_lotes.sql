-- Envasado desde silo con tope (obs. 48), código PT (obs. 49), lote de silo de origen y nave (obs. 57),
-- trazabilidad de los envasados desde silo (obs. 51).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm488@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab488@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

-- 1. Interruptores: el tope nace apagado (2 %, revisión de especialistas), el código PT apagado.
select pg_temp.verificar((select not activo and valor = 2 and unidad = '%' from public.controles_produccion where clave = 'envasado_tope_silo'),
  'el tope del envasado desde silo nace apagado con 2 %');
select pg_temp.verificar((select not activo from public.controles_produccion where clave = 'envasado_codigo_pt'),
  'el código PT nace apagado');
select pg_temp.verificar((select count(*) = 1 from public.controles_produccion_historial where clave = 'envasado_tope_silo' and not activo),
  'el estado inicial del tope queda en el historial');

-- Datos: línea de harina estimada, silo EX con un lote a granel de 1.190 kg (como HIS-261213-01).
select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 488', 'terminado', 'HV', true, 180) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_envasado_prueba', 'Harina 488', 488, false, :'prod', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-488', 'Harina 488', :'prod', :'lin') returning id as x1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HV-488-01', :'ayer', 'granel', 'en_produccion', 'produccion', 'terminado', 1190, :'x1') returning id as lg \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lg', 'produccion', 1190);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 488', '488123', true) as jefe \gset
select public.fijar_control_produccion('envasado_tope_silo', true, 'Prueba 498: encender') as _f \gset
reset role;

-- 2. Tope: 50 sacos (2.500 kg) con 1.190 kg en el silo se rechazan; 24 sacos (1.200 kg, dentro del 2 %) no.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.tope_envasado_silo(:'x1') as tope \gset
select pg_temp.verificar((:'tope'::jsonb ->> 'saldo_kg')::numeric = 1190 and (:'tope'::jsonb ->> 'tope_kg')::numeric = 1213.8
                         and (:'tope'::jsonb ->> 'activo')::boolean, 'el tope del silo es 1.190 kg + 2 % = 1.213,8 kg');
select pg_temp.error_de(format('select public.envasar_desde_silo(%L::jsonb)',
         jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                            'unidades', 50, 'jefe_id', :'jefe', 'pin', '488123'))) as err \gset
select pg_temp.verificar(:'err' like 'El silo EX-488 tiene 1.190 kg en el sistema: con la tolerancia de 2 % se envasan hasta 1.214 kg (24 sacos)%conteo del silo%',
                         '50 sacos con 1.190 kg en el silo se rechazan con el tope y el máximo de sacos');
select pg_temp.verificar((select count(*) = 0 from public.envasados_silo where silo_id = :'x1'), 'el envasado rechazado no deja nada');
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 20, 'jefe_id', :'jefe', 'pin', '488123', 'nave', 'Nave 2')) as v1 \gset
reset role;
select pg_temp.verificar(:'v1'::jsonb ->> 'estado' = 'ok' and (:'v1'::jsonb ->> 'saldo_silo_kg')::numeric = 190
                         and (:'v1'::jsonb ->> 'ajuste_kg')::numeric = 0, '20 sacos (1.000 kg) se envasan y el silo queda con 190 kg');
select (:'v1'::jsonb -> 'partes' -> 0 ->> 'lote_id') as ls1 \gset
select pg_temp.verificar((select lote_origen_id = :'lg'::uuid and nave = 'Nave 2' and codigo not like 'PT-%' and vence = :'ayer'::date + 180
                            from public.lotes_producidos where id = :'ls1'),
                         'el lote de sacos guarda el lote de silo de origen, la nave y el código de siempre (PT apagado)');
select pg_temp.verificar((select nave = 'Nave 2' from public.envasados_silo where id = (:'v1'::jsonb ->> 'id')::uuid), 'el envasado guarda la nave');

-- 3. Trazabilidad: el lote de sacos sale del lote a granel y el granel lleva al lote de sacos.
select pg_temp.verificar((select count(*) = 1 and min(kg) = 1000 from public.lotes_entrada_lote(:'ls1') where lote_id = :'lg'::uuid),
                         'hacia atrás, los sacos salen del lote de silo (1.000 kg)');
select pg_temp.verificar((select count(*) = 1 and min(kg) = 1000 from public.lotes_salida_lote(:'lg') where lote_id = :'ls1'::uuid),
                         'hacia adelante, el lote de silo llega al lote de sacos');

-- 4. Con un conteo firmado que muestra más harina, se puede pasar del saldo (con ajuste, como antes).
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.envasar_desde_silo(%L::jsonb)',
           jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                              'unidades', 6, 'jefe_id', :'jefe', 'pin', '488123'))) like 'El silo EX-488 tiene 190 kg%',
                         'sin conteo, 300 kg con 190 en el silo se rechazan');
select public.registrar_conteo_silo(:'x1', jsonb_build_object('kg', 310, 'jefe_id', :'jefe', 'pin', '488123')) as c1 \gset
select public.tope_envasado_silo(:'x1') as tope2 \gset
select pg_temp.verificar((:'tope2'::jsonb ->> 'conteo_kg')::numeric = 310 and (:'tope2'::jsonb ->> 'tope_kg')::numeric = 316.2,
                         'con el conteo de 310 kg el tope sube a 316,2 kg');
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 6, 'jefe_id', :'jefe', 'pin', '488123')) as v2 \gset
select pg_temp.verificar((:'v2'::jsonb ->> 'ajuste_kg')::numeric = 110, 'con el conteo firmado se envasan 300 kg y la diferencia queda como ajuste');
select public.tope_envasado_silo(:'x1') as tope3 \gset
select pg_temp.verificar((:'tope3'::jsonb ->> 'conteo_kg') is null, 'el conteo deja de valer después de un envasado');
reset role;

-- 5. Código PT encendido: cada envasado crea su lote PT-<lote de silo>, con sufijo -2 si se repite.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('envasado_codigo_pt', true, 'Prueba del código PT') as _f \gset
reset role;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HV-488-02', :'ayer', 'granel', 'en_produccion', 'produccion', 'terminado', 2000, :'x1') returning id as lg2 \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lg2', 'produccion', 2000);
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 10, 'jefe_id', :'jefe', 'pin', '488123')) as v3 \gset
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 10, 'jefe_id', :'jefe', 'pin', '488123')) as v4 \gset
reset role;
select pg_temp.verificar(:'v3'::jsonb -> 'partes' -> 0 ->> 'codigo' = 'PT-HV-488-02' and :'v4'::jsonb -> 'partes' -> 0 ->> 'codigo' = 'PT-HV-488-02-2',
                         'con el código PT: PT-HV-488-02 y luego PT-HV-488-02-2');
select pg_temp.verificar((select lote_origen_id = :'lg2'::uuid and estado = 'en_analisis' from public.lotes_producidos where codigo = 'PT-HV-488-02-2'),
                         'el lote PT guarda su lote de silo y queda en análisis');
select pg_temp.verificar((select codigo from public.lotes_producidos where id = :'ls1') not like 'PT-%', 'los lotes anteriores no se renombran');

-- 6. Con el tope apagado vuelve el comportamiento anterior (ajuste sin conteo).
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('envasado_tope_silo', false, 'Prueba sin tope') as _f \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 100, 'jefe_id', :'jefe', 'pin', '488123')) as v5 \gset
reset role;
select pg_temp.verificar((:'v5'::jsonb ->> 'ajuste_kg')::numeric > 0, 'con el tope apagado, envasar de más queda como ajuste');

-- Se deja todo como estaba.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('envasado_tope_silo', false, 'Fin de la prueba') as _f \gset
select public.fijar_control_produccion('envasado_codigo_pt', false, 'Fin de la prueba') as _f \gset
reset role;
select set_config('request.jwt.claims', '', false) \gset
