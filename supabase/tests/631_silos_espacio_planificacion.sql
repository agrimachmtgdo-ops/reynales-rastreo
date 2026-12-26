-- Espacio en los silos de harina para la planificación: permisos, total sin compensar excesos, capacidad comprobada y conteo a ciegas. Se deshace al final.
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
begin execute sql; return null; exception when others then return sqlerrm; end $$;
create function pg_temp.soy(p text) returns text language sql security definer as $$ select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p || '631@reynales.test'), 'role', 'authenticated')::text, false) $$;
insert into auth.users (email) select x || '631@reynales.test' from unnest(array['administrador', 'produccion', 'gerencia', 'planta', 'almacen', 'comercial']) x;
update public.usuarios u set activo = true, perfiles = array[split_part(a.email, '631', 1)] from auth.users a where a.id = u.id and a.email like '%631@reynales.test';
select pg_temp.soy('administrador') \gset
-- Solo los silos de esta prueba.
update public.silos set activo = false where activo;
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 631', 'terminado', 'HY', true, 90, 1000) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_espacio', 'Harina 631', 631, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) select 'E' || n || '-631', 'Harina 631', 10000, :'prod', :'lin' from generate_series(1, 4) n;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
select :'prod', s.codigo || '-A', current_date - 1, 'granel', 'liberado', 'produccion', 'terminado', 20000, s.id from public.silos s where s.codigo like '%-631';
insert into public.movimientos_lote (lote_id, tipo, kg) select l.id, 'produccion', x.kg from (values ('E1-631-A', 1000), ('E3-631-A', 10000), ('E4-631-A', 10500)) x(c, kg) join public.lotes_producidos l on l.codigo = x.c;
create temp table antes631 as select id, capacidad_kg from public.silos;

set role authenticated;
select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.error_de('select public.espacio_silos_harina()') is not null, 'planta no lo consulta');
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(pg_temp.error_de('select public.espacio_silos_harina()') is not null, 'almacén tampoco');
select pg_temp.soy('comercial') \gset
select pg_temp.verificar(pg_temp.error_de('select public.espacio_silos_harina()') is not null, 'comercial tampoco');
select pg_temp.soy('produccion') \gset
select public.espacio_silos_harina() as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'libre_kg')::numeric = 19000 and (:'r'::jsonb ->> 'exceso_kg')::numeric = 500, 'el exceso de un silo se informa aparte del lugar de los otros');
select pg_temp.verificar((:'r'::jsonb ->> 'saldo_kg')::numeric = 21500 and (:'r'::jsonb ->> 'capacidad_kg')::numeric = 40000 and not :'r'::jsonb ? 'detalle' and :'r'::text not like '%-631-A%', 'producción recibe el total de la línea, no el saldo de cada silo');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'capacidad_sin_medir') = 4 and jsonb_array_length(:'r'::jsonb -> 'saldo_sin_medir') = 4, 'sin ensayos ni conteo: capacidad y saldo figuran sin medir');
select pg_temp.verificar(:'r'::jsonb -> 'productos' = jsonb_build_array(:'prod'), 'dice qué producto llena los silos');

-- Dos ensayos no comprueban; tres sí, y vale la mediana. Uno anulado no cuenta.
reset role;
create function pg_temp.ensayo(p_alto numeric) returns void language sql as $$
  insert into public.silos_ensayos (uid, silo_id, ensayado_en, responsable, forma, ancho_m, largo_m, alto_cuerpo_m, altura_util_m, densidad_kg_m3, evidencia)
  values (gen_random_uuid(), (select id from public.silos where codigo = 'E4-631'), now(), 'Prueba', 'rectangular', 2, 2, 10, p_alto, 500, 'Planilla 1') $$;
select pg_temp.ensayo(5); select pg_temp.ensayo(6);
select pg_temp.verificar(public.capacidad_comprobada_silo((select id from public.silos where codigo = 'E4-631')) is null, 'con dos ensayos la capacidad sigue sin comprobar');
select pg_temp.ensayo(4.5);
select pg_temp.verificar(public.capacidad_comprobada_silo((select id from public.silos where codigo = 'E4-631')) = 10000, 'con tres ensayos vale la mediana');
update public.silos_ensayos set anulado_en = now(), motivo_anulacion = 'mal medido' where altura_util_m = 6;
select pg_temp.verificar(public.capacidad_comprobada_silo((select id from public.silos where codigo = 'E4-631')) is null, 'un ensayo anulado no cuenta');
select pg_temp.ensayo(4);
set role authenticated;
select public.espacio_silos_harina() as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'exceso_kg')::numeric = 1500 and (:'r'::jsonb ->> 'capacidad_kg')::numeric = 39000 and jsonb_array_length(:'r'::jsonb -> 'capacidad_sin_medir') = 3, 'con capacidad comprobada, el espacio se calcula con ella');

-- Conteo abierto: quien puede contar no recibe cifras; gerencia sí.
select public.conteo_corte_abrir(now() - interval '1 minute') as co \gset
select pg_temp.verificar(public.espacio_silos_harina() -> 'libre_kg' is null and public.espacio_silos_harina() ->> 'conteo_abierto' is not null, 'con un conteo abierto producción no recibe cifras');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar((public.espacio_silos_harina() ->> 'saldo_kg')::numeric = 21500, 'gerencia sí');
select public.conteo_corte_terminar(:'co', 'prueba terminada');
reset role;
update public.silos set capacidad_kg = null where codigo = 'E2-631';
set role authenticated;
select pg_temp.verificar(public.espacio_silos_harina() -> 'sin_capacidad' = '["E2-631"]' and (public.espacio_silos_harina() ->> 'libre_kg')::numeric = 9000, 'un silo sin capacidad cargada no suma lugar y se nombra');
reset role;
select pg_temp.verificar(not exists (select 1 from public.silos s join antes631 a using (id) where s.capacidad_kg is distinct from a.capacidad_kg and s.codigo <> 'E2-631')
  and (select sum(saldo_kg) from public.lotes_producidos where codigo like '%-631-A') = 21500, 'consultar no cambia capacidades ni saldos');
rollback;
