-- Panel de confiabilidad y conteo físico con hora de corte. Se deshace al final.
begin;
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
insert into auth.users (email) values ('adm603@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab603@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com603@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 603', 'terminado', 'HV', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 603', 'materia_prima', 'SV') returning id as psoya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_conf_prueba', 'Harina 603', 603, true, :'prod', 1000, 'estimado', 1) returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-603', 'Harina 603', 20000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg) values ('SV-603', 'Soya 603', 100000) returning id as s1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SV-603-A', current_date, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'s1') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HV-603-G', current_date, 'granel', 'liberado', 'produccion', 'terminado', 30000, :'x1') returning id as lg \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos)
values (:'prod', 'HV-603-S', current_date, 'saco_50', 'liberado', 'produccion', 'terminado', 100, 5000) returning id as ls \gset
insert into public.movimientos_lote (lote_id, tipo, kg, unidades, creado_en) values (:'la', 'inventario_inicial', 40000, null, now() - interval '3 hours'), (:'lg', 'produccion', 30000, null, now() - interval '30 hours'),
  (:'ls', 'produccion', 5000, 100, now() - interval '3 hours'), (:'la', 'consumo', -4000, null, now() - interval '30 minutes');
create function pg_temp.control(p_clave text, p_ref text) returns jsonb language sql as $$
  select d from jsonb_array_elements(public.confiabilidad_planta() -> 'controles') c, jsonb_array_elements(c -> 'detalle') d where c ->> 'clave' = p_clave and d ->> 'referencia' like p_ref limit 1 $$;
create function pg_temp.silo(p_silo text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.confiabilidad_planta() -> 'silos') x where x ->> 'silo' = p_silo $$;
grant execute on function pg_temp.control(text, text), pg_temp.silo(text) to authenticated;
select count(*) as movs, sum(saldo_kg) as saldo from public.lotes_producidos \gset
select count(*) as nmov from public.movimientos_lote \gset

-- 1 · Quién lo ve.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.confiabilidad_planta()') like 'La confiabilidad la ven%' and pg_temp.error_de('select public.conteo_corte_abrir(now())') like 'El conteo general lo abre%', 'comercial no ve el panel ni abre conteos');
select pg_temp.verificar(pg_temp.error_de('select * from public.conteos_corte_partidas') like '%permission denied%' and pg_temp.error_de('select public.saldo_libros_al(null, null, now())') like '%permission denied%', 'las tablas y el saldo a una hora no se leen directamente');
reset role;

-- 2 · Controles antes de contar.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((pg_temp.control('silo_sobre_capacidad', 'EX-603') ->> 'kg')::numeric = 10000 and (pg_temp.silo('EX-603') ->> 'exceso_kg')::numeric = 10000, 'marca los kilos sobre la capacidad');
select pg_temp.verificar(pg_temp.control('silo_sin_envasar', 'EX-603') is not null, 'silo lleno más de 24 horas sin envasado');
select pg_temp.verificar(pg_temp.control('sin_conteo', 'EX-603') ->> 'detalle' = 'Nunca se contó' and pg_temp.silo('EX-603') ->> 'contado_en' is null, 'un saldo que cuadra no figura como contado');
select pg_temp.verificar(pg_temp.control('liberado_sin_respaldo', 'HV-603-S') is not null and pg_temp.control('movimiento_sin_respaldo', 'HV-603-S') is not null, 'sacos liberados sin análisis y sin materia prima asociada');
select pg_temp.verificar((select (c ->> 'pct')::numeric < 100 and (c ->> 'pendientes')::int > 0 from (select public.confiabilidad_planta() -> 'cobertura' as c) q), 'con pendientes nunca llega a 100 %');
select pg_temp.verificar((select count(*) = 16 and bool_and(x ->> 'nivel' in ('informativo', 'advertencia', 'bloqueo') and length(x ->> 'efecto') > 10) from jsonb_array_elements(public.confiabilidad_planta() -> 'controles') x), 'cada control tiene nivel e impacto');

-- 3 · Conteo a ciegas con corte.
select pg_temp.verificar(pg_temp.error_de('select public.conteo_corte_abrir(now() + interval ''1 hour'')') like '%no puede ser futura%' and pg_temp.error_de('select public.conteo_corte_abrir(now() - interval ''9 days'')') like '%hasta 3 días%', 'el corte no es futuro ni viejo');
select public.conteo_corte_abrir(now() - interval '1 hour', 'Prueba 603') as co \gset
select pg_temp.verificar(pg_temp.error_de('select public.conteo_corte_abrir(now())') like 'Ya hay un conteo abierto%', 'un solo conteo abierto');
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_terminar(%L)', :'co')) like 'Anote al menos una%', 'no se cierra vacío');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_anotar(%L, %L)', :'co', jsonb_build_object('silo_id', :'x1', 'kg', 53000, 'metodo', 'altura', 'responsable', 'Contador uno'))) like 'El conteo pasa la capacidad de EX-603%', 'no acepta más de lo que cabe');
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_anotar(%L, %L)', :'co', jsonb_build_object('silo_id', :'x1', 'kg', 100, 'responsable', 'Contador uno'))) like 'Elija cómo se midió%'
                     and pg_temp.error_de(format('select public.conteo_corte_anotar(%L, %L)', :'co', jsonb_build_object('lote_id', :'lg', 'unidades', 5, 'metodo', 'unidades', 'responsable', 'Contador uno'))) like 'Elija un lote en sacos%', 'pide el método y no acepta granel por lote');
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'x1', 'kg', 17000, 'metodo', 'altura', 'responsable', 'Contador uno'));
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'x1', 'kg', 18500, 'metodo', 'altura', 'responsable', 'Contador uno'));
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'s1', 'kg', 39000, 'metodo', 'altura', 'responsable', 'Contador uno'));
select public.conteo_corte_anotar(:'co', jsonb_build_object('lote_id', :'ls', 'unidades', 98, 'metodo', 'unidades', 'responsable', 'Contador dos'));
select pg_temp.verificar((select jsonb_array_length(v -> 'partidas') = 3 and bool_and(p -> 'teorico_kg' = 'null' and p -> 'diferencia_kg' = 'null') from (select public.conteo_corte_ver() as v) q, jsonb_array_elements(v -> 'partidas') p group by v), 'abierto, no muestra el saldo en libros; un recuento reemplaza al anterior');
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_terminar(%L)', :'co')) like 'El conteo general lo cierra%', 'la tableta no cierra el conteo');
reset role;
select pg_temp.verificar((select count(*) = 1 and bool_and(contado_kg = 17000 and anulada_por = :'tab') from public.conteos_corte_partidas where corte_id = :'co' and anulada_en is not null), 'el primer conteo queda guardado como anulado');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.silo('EX-603') ->> 'contado_en' is null, 'un conteo abierto todavía no comprueba nada');
select public.conteo_corte_terminar(:'co');
select public.conteo_corte_ver(:'co') as v \gset
create function pg_temp.partida(v jsonb, n text) returns jsonb language sql as $$ select p from jsonb_array_elements(v -> 'partidas') p where p ->> 'nombre' = n $$;
select pg_temp.verificar((pg_temp.partida(:'v', 'SV-603') ->> 'teorico_kg')::numeric = 40000 and (pg_temp.partida(:'v', 'SV-603') ->> 'diferencia_kg')::numeric = -1000 and pg_temp.partida(:'v', 'SV-603') ->> 'categoria' = 'materia_prima', 'compara con los libros a la hora del corte, no con los de ahora');
select pg_temp.verificar((pg_temp.partida(:'v', 'HV-603-S') ->> 'contado_kg')::numeric = 4900 and (pg_temp.partida(:'v', 'HV-603-S') ->> 'diferencia_kg')::numeric = -100, 'los sacos se cuentan en unidades');
select pg_temp.verificar((pg_temp.silo('EX-603') ->> 'fisico_kg')::numeric = 18500 and (pg_temp.silo('EX-603') ->> 'diferencia_kg')::numeric = -11500 and pg_temp.control('diferencia_sin_justificar', 'EX-603') is not null and pg_temp.control('sin_conteo', 'EX-603') is null, 'la diferencia queda sin justificar; el silo ya figura contado');
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_anotar(%L, %L)', :'co', jsonb_build_object('silo_id', :'x1', 'kg', 1, 'metodo', 'altura', 'responsable', 'Contador uno'))) like 'El conteo ya no está abierto%', 'cerrado no se modifica');
select public.conteo_corte_abrir(now()) as c3 \gset
select public.conteo_corte_anotar(:'c3', jsonb_build_object('silo_id', :'s1', 'kg', 36000, 'metodo', 'visual', 'responsable', 'Contador uno'));
select public.conteo_corte_terminar(:'c3');
select pg_temp.verificar(pg_temp.silo('SV-603') ->> 'control' = 'a la vista' and pg_temp.control('sin_conteo', 'SV-603') is not null, 'lo estimado a la vista no vale como conteo');
select public.conteo_corte_abrir(now()) as c2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_terminar(%L, %L)', :'c2', 'no')) like 'Escriba el motivo%', 'anular pide motivo');
select public.conteo_corte_terminar(:'c2', 'Prueba de anulación');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.controles_fisicos_silo(:'x1')) and (select count(*) = 1 from public.controles_fisicos_silo(:'s1')), 'solo el conteo cerrado cuenta como control físico');
select pg_temp.verificar((select count(*) = :movs and sum(saldo_kg) = :saldo from public.lotes_producidos) and (select count(*) = :nmov from public.movimientos_lote), 'ningún saldo ni movimiento cambió');

-- 4 · Un conteo comprueba la existencia, no la producción anterior.
create function pg_temp.prod(p_silo text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.produccion_calculada_comprobada()) x where x ->> 'silo' = p_silo $$;
grant execute on function pg_temp.prod(text) to authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(f -> 'comprobado' = 'null' and f #>> '{conciliado,falta}' = 'Falta un conteo inicial del silo' and (f #>> '{sin_comprobar,calculada_kg}')::numeric = 30000, 'el primer conteo no vuelve comprobada la producción histórica') from pg_temp.prod('EX-603') f;
select pg_temp.verificar((public.confiabilidad_planta() #> '{produccion,comprobada_kg}') = 'null' or not exists (select 1 from jsonb_array_elements(public.produccion_calculada_comprobada()) x where x ->> 'silo' = 'EX-603' and x -> 'comprobado' <> 'null'), 'el panel separa existencia contada de producción comprobada');
reset role;
-- Segundo período: con sacos de peso nominal sigue estimada; con sacos pesados queda comprobada.
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'lg', 'produccion', 6000, now() - interval '40 minutes');
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en) values (gen_random_uuid(), :'x1', :'lin', :'prod', 'saco_50', 100, 5000, 'nominal', now() - interval '30 minutes') returning id as env \gset
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en, envasado_silo_id) values (:'lg', 'consumo', -5000, now() - interval '30 minutes', :'env');
insert into public.conteos_corte (corte, estado, cerrado_en) values (now() - interval '20 minutes', 'cerrado', now()) returning id as c4 \gset
insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, contado_kg, metodo, teorico_kg, responsable) values (:'c4', 'granel', :'x1', 19300, 'altura', 31000, 'Contador uno');
set role authenticated;
select pg_temp.verificar(f -> 'comprobado' = 'null' and f #>> '{conciliado,falta}' = 'Sacos con peso nominal, sin pesar' and (f #>> '{conciliado,comprobada_kg}')::numeric = 5800 and (f #>> '{sin_comprobar,calculada_kg}')::numeric = 36000, 'dos conteos con sacos nominales: conciliada, pero sigue estimada') from pg_temp.prod('EX-603') f;
reset role;
update public.envasados_silo set peso_origen = 'pesado' where id = :'env';
set role authenticated;
select pg_temp.verificar((f #>> '{comprobado,comprobada_kg}')::numeric = 5800 and (f #>> '{comprobado,calculada_kg}')::numeric = 6000 and (f #>> '{comprobado,diferencia_kg}')::numeric = -200 and (f #>> '{sin_comprobar,calculada_kg}')::numeric = 30000, 'con dos conteos y sacos pesados: comprobado solo ese período; lo anterior sigue estimado') from pg_temp.prod('EX-603') f;
reset role;
rollback;
