-- Lotes · los sacos envasados desde silo heredan la liberación (y la retención) de su lote de silo.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

insert into auth.users (email) values ('adm513@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab513@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro513@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

-- Datos: harina con rojo fenol, un parámetro del laboratorio (proteína ≥ 30 %, no retiene), línea estimada y silos.
select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, control_rojo_fenol)
values ('Harina 513', 'terminado', 'HZ', true, 180, true) returning id as prod \gset
insert into public.parametros_analisis (producto_id, nombre, momento, tipo, minimo, obligatorio, retiene, activo, orden)
values (:'prod', 'Proteína 513', 'laboratorio', 'numero', 30, false, false, true, 1) returning id as par \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_hereda_quinientos', 'Harina 513', 513, false, :'prod', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-513A', 'Harina 513 A', :'prod', :'lin') returning id as sa \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-513B', 'Harina 513 B', :'prod', :'lin') returning id as sb \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-513C', 'Harina 513 C', :'prod', :'lin') returning id as sc \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-513D', 'Harina 513 D', :'prod', :'lin') returning id as sd \gset

create function pg_temp.granel(p_prod uuid, p_silo uuid, p_codigo text, p_fecha date, p_kg numeric, p_estado text) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
  values (p_prod, p_codigo, p_fecha, 'granel', 'en_produccion', 'produccion', 'terminado', p_kg, p_silo) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v, 'produccion', p_kg);
  if p_estado <> 'en_produccion' then perform public.cambiar_estado_lote(v, p_estado, 'Prueba 513', false); end if;
  return v;
end $$;

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 513', '513123', true) as jefe \gset
reset role;

create function pg_temp.envasar(p_silo uuid, p_prod uuid, p_jefe uuid, p_sacos integer, p_nave text) returns jsonb language plpgsql as $$
begin
  return public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', p_silo, 'producto_id', p_prod,
           'presentacion', 'saco_50', 'unidades', p_sacos, 'jefe_id', p_jefe, 'pin', '513123', 'nave', p_nave));
end $$;
grant execute on function pg_temp.envasar(uuid, uuid, uuid, integer, text) to authenticated;

-- 1. Silo ya liberado: los sacos nacen liberados, sin análisis propio.
select pg_temp.granel(:'prod', :'sa', 'HZ-513-01', :'ayer', 2000, 'liberado') as g1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'sa', :'prod', :'jefe', 10, 'Nave 1') as v1 \gset
reset role;
select (:'v1'::jsonb -> 'partes' -> 0 ->> 'lote_id') as s1 \gset
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'s1'),
  'con el silo liberado, el lote de sacos nace liberado');
select pg_temp.verificar((select automatico and motivo = 'Liberado por su lote de silo HZ-513-01 · Nave 1' from public.cambios_estado_lote
                           where lote_id = :'s1' and estado_nuevo = 'liberado'), 'el historial dice que lo liberó su lote de silo');
select pg_temp.verificar(not exists (select 1 from public.analisis_lote where lote_id = :'s1'), 'sin cargar otra vez el análisis');

-- 2. Silo en producción: los sacos esperan; al liberar el silo se liberan solos.
select pg_temp.granel(:'prod', :'sb', 'HZ-513-02', :'ayer', 2000, 'en_produccion') as g2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'sb', :'prod', :'jefe', 10, 'Nave 2') as v2 \gset
reset role;
select (:'v2'::jsonb -> 'partes' -> 0 ->> 'lote_id') as s2 \gset
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'s2'), 'con el silo sin liberar, los sacos esperan');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 1 and bool_and(requisito = 'Lote de silo de origen liberado (0 de 1)' and not cumple and not exige_motivo)
                            from public.requisitos_liberar(:'s2')),
  'el único requisito de los sacos es su lote de silo (sin informe ni rojo fenol propios)');
select o.codigo = 'HZ-513-02' and o.estado = 'en_produccion' as ok_origen from public.origenes_silo_lote(:'s2') o \gset
select pg_temp.verificar(:'ok_origen', 'la ficha ve el lote de silo de origen y su estado');
reset role;
select public.cambiar_estado_lote(:'g2', 'liberado', 'Prueba 513: certificado', false);
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'s2'), 'al liberar el silo, los sacos se liberan solos');

-- 3. Retención del silo: sus sacos se retienen; al volver a liberarse, se liberan otra vez.
select public.cambiar_estado_lote(:'g2', 'retenido', 'Prueba 513: reclamo', false);
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'s2'), 'al retener el silo, los sacos se retienen');
select pg_temp.verificar((select motivo = 'Retenido con su lote de silo HZ-513-02' from public.cambios_estado_lote
                           where lote_id = :'s2' and estado_nuevo = 'retenido' order by creado_en desc limit 1), 'el motivo nombra el lote de silo');
select public.cambiar_estado_lote(:'g2', 'liberado', 'Prueba 513: reclamo resuelto', false);
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'s2'), 'retención heredada: al liberar el silo se levanta sola');
-- Una retención puesta por una persona no la levanta el silo.
select public.cambiar_estado_lote(:'s2', 'retenido', 'Sacos mojados', false);
select public.cambiar_estado_lote(:'g2', 'en_analisis', 'Prueba 513', false);
select public.cambiar_estado_lote(:'g2', 'liberado', 'Prueba 513', false);
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'s2'), 'una retención propia de los sacos no se levanta sola');

-- 4. Sin nave: los sacos quedan listos (requisitos cumplidos) y una persona los libera indicando la nave.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'sa', :'prod', :'jefe', 4, null) as v4 \gset
reset role;
select (:'v4'::jsonb -> 'partes' -> 0 ->> 'lote_id') as s4 \gset
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'s4'), 'sin nave no se libera solo');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select bool_and(cumple) from public.requisitos_liberar(:'s4')), 'sin nave, los requisitos de calidad igual están cumplidos');
select public.decidir_lote(:'s4', 'liberar', null, 'Nave 4');
reset role;
select pg_temp.verificar((select estado = 'liberado' and nave = 'Nave 4' from public.lotes_producidos where id = :'s4'), 'se libera con un clic indicando la nave');

-- 5. Dos lotes de silo en el mismo lote de sacos (código PT apagado): espera a que ambos estén liberados.
select pg_temp.granel(:'prod', :'sc', 'HZ-513-03', :'ayer' :: date - 1, 300, 'liberado') as g3 \gset
select pg_temp.granel(:'prod', :'sc', 'HZ-513-04', :'ayer' :: date - 1, 2000, 'en_produccion') as g4 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'sc', :'prod', :'jefe', 10, 'Nave 5') as v5 \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'v5'::jsonb -> 'partes') = 2
                         and :'v5'::jsonb -> 'partes' -> 0 ->> 'lote_id' = :'v5'::jsonb -> 'partes' -> 1 ->> 'lote_id',
  'el envasado tomó de los dos lotes de silo y fue al mismo lote de sacos');
select (:'v5'::jsonb -> 'partes' -> 0 ->> 'lote_id') as s5 \gset
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'s5'), 'con un origen sin liberar, los sacos esperan');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select requisito = 'Lotes de silo de origen liberados (1 de 2)' from public.requisitos_liberar(:'s5') limit 1),
  'el requisito cuenta los dos orígenes (1 de 2)');
reset role;
select public.cambiar_estado_lote(:'g4', 'liberado', 'Prueba 513', false);
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'s5'), 'con los dos orígenes liberados, los sacos se liberan');

-- 6. Un análisis propio de los sacos fuera de límite frena la liberación automática (decide una persona con motivo).
select pg_temp.granel(:'prod', :'sd', 'HZ-513-05', :'ayer', 2000, 'en_produccion') as g5 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'sd', :'prod', :'jefe', 10, 'Nave 6') as v6 \gset
reset role;
select (:'v6'::jsonb -> 'partes' -> 0 ->> 'lote_id') as s6 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_analisis(:'s6', 'laboratorio', jsonb_build_object('valores', jsonb_build_object(:'par', 20))) as a6 \gset
reset role;
select public.cambiar_estado_lote(:'g5', 'liberado', 'Prueba 513', false);
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'s6'),
  'con un análisis propio fuera de límite, los sacos no se liberan solos');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select not cumple and exige_motivo from public.requisitos_liberar(:'s6')
                           where requisito = 'Análisis propio de los sacos: valores dentro de límite'),
  'el análisis propio fuera de límite pide motivo para liberar');
reset role;

-- 7. Un lote sin silo (envasado directo, como la soya) sigue pidiendo su análisis.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 20)) as d7 \gset
select pg_temp.verificar((select not cumple from public.requisitos_liberar(:'d7') where requisito = 'Informe del laboratorio'),
  'un lote sin silo sigue pidiendo el informe del laboratorio');
select pg_temp.verificar(not exists (select 1 from public.origenes_silo_lote(:'d7')), 'y no tiene lote de silo de origen');
reset role;

-- 8. Las funciones internas no se pueden llamar desde la app.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.sincronizar_sacos_silo(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.origenes_silo_ids(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.sacos_sin_reparos(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.origenes_silo_lote(uuid)', 'execute'),
  'las funciones internas quedan cerradas para la app y anon no ve orígenes');
select set_config('request.jwt.claims', '', false) \gset
