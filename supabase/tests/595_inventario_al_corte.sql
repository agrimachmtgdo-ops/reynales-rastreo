-- Inventario al corte: el saldo a una fecha y hora es la suma de sus movimientos, separando lo automático de lo registrado.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return '';
exception when others then return sqlerrm;
end $$;
create function pg_temp.saldo(c text) returns numeric language sql security definer as $$ select public.saldo_silo(id) from public.silos where codigo = c $$;
create function pg_temp.lote(l uuid) returns numeric language sql security definer as $$ select saldo_kg from public.lotes_producidos where id = l $$;
create function pg_temp.hace(h numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (email) values ('adm595@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab595@ficticio.test') returning id as tab \gset
insert into auth.users (email) values ('con595@ficticio.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'con';
insert into public.erp_cargos (usuario_id, cargo) values (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 595', 'terminado', 'HZ', 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 595', 'materia_prima', 'ZS') returning id as soya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 595', 'aditivo', 'ZE') returning id as ses \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Expeller 595', 'aditivo', 'ZX') returning id as expe \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Subproducto 595', 'subproducto', 'ZH') returning id as his \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Z-S1','Z-S2','Z-G1','Z-G3','Z-H1']) x;
select id as s1 from public.silos where codigo = 'Z-S1' \gset
select id as s2 from public.silos where codigo = 'Z-S2' \gset
select id as g1 from public.silos where codigo = 'Z-G1' \gset
select id as g3 from public.silos where codigo = 'Z-G3' \gset
select id as h1 from public.silos where codigo = 'Z-H1' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, materia_prima_id, silo_materia_prima_id, silos_aditivos)
values ('harina_corte', 'Harina 595', 595, true, :'prod', 2000, 'estimado', 1.00, :'soya', :'s1', array[:'g1', :'g3']::uuid[]) returning id as lin \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E1', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e1 \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E2', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e2 \gset
update public.lineas_planta set silo_llenado_id = :'e1' where id = :'lin';
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 595', 'his_ext', 992, :'h1', :'his');
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora A595', 1000) returning id as eqa \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora B595', 1000) returning id as eqb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Z595', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'ZS-595-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s1'),
  (:'soya', 'ZS-595-2', current_date - 8, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s2'),
  (:'ses', 'ZE-595-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 1000, :'g1'),
  (:'expe', 'ZX-595-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'expe', 'ZX-595-2', current_date - 7, 'granel', 'retenido', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'his', 'ZH-595-1', current_date - 2, 'granel', 'liberado', 'produccion', 'subproducto', 9000, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo like 'Z_-595-_' and saldo_kg = 0;
select id as lse from public.lotes_producidos where codigo = 'ZE-595-1' \gset
select id as lret from public.lotes_producidos where codigo = 'ZX-595-2' \gset
select id as lhis from public.lotes_producidos where codigo = 'ZH-595-1' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 595', '5950', true) as jefe \gset
reset role;


create function pg_temp.pend(t uuid) returns numeric language sql security definer as $$ select (public.calcular_estimado_turno(t) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric $$;
create function pg_temp.autom(t uuid, c text) returns numeric language sql security definer as $$ select coalesce(sum(kg), 0) from public.eventos_turno where turno_id = t and tipo = 'consumo' and asiento_estimado and anulado_en is null and clase = c $$;
create function pg_temp.asentar(t uuid) returns jsonb language sql security definer as $$ select public.asentar_estimado_turno(t) $$;
create function pg_temp.turno(h numeric, est text, lin uuid, pl uuid, je uuid, tab uuid, a uuid, b uuid) returns uuid language plpgsql security definer as $$
declare v uuid;
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (lin, (now() at time zone 'America/La_Paz')::date - (h / 24)::int, pl, je, now() - make_interval(hours => h::int), est, case when est = 'cerrado' then now() end, case when est = 'cerrado' then je end, tab,
          ((now() - interval '8 hours') at time zone 'America/La_Paz')::time, ((now() + interval '4 hours') at time zone 'America/La_Paz')::time, false, true) returning id into v;
  insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (v, a, 5, 'manual'), (v, b, 5, 'manual');
  perform set_config('session_replication_role', 'origin', true);
  return v;
end $$;
grant execute on all functions in schema pg_temp to authenticated;
-- 10 h × 1.000 kg/h = 10.000 kg; entre 0,97 = 10.309,3 kg de materia prima. HIS-EXT liberado: 9.000 kg.


create function pg_temp.fila(j jsonb, c text) returns jsonb language sql as $$ select x from jsonb_array_elements(j -> 'lotes') x where x ->> 'lote' = c $$;
grant execute on all functions in schema pg_temp to authenticated;
update public.lineas_planta set his_ext_registro_desde = now() - interval '9 hours' where id = :'lin';
select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t \gset
select pg_temp.asentar(:'t') \gset
-- Los movimientos de apertura pasan a ayer: así el corte de hace una hora los ve y no ve el turno.
set session_replication_role = replica;
update public.movimientos_lote m set creado_en = now() - interval '1 day' where tipo = 'recepcion' and lote_id in (select id from public.lotes_producidos where codigo like 'Z_-595-_');
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_his_ext_turno(:'t', gen_random_uuid(), 2700, 'big_bags', '3 big bags de 900 kg') \gset
select public.inventario_al_corte(now()) as a \gset
select public.inventario_al_corte(now() - interval '1 hour') as b \gset
select pg_temp.verificar((pg_temp.fila(:'a', 'ZH-595-1') ->> 'saldo_kg')::numeric = 6300 and (pg_temp.fila(:'a', 'ZH-595-1') ->> 'consumo_manual_kg')::numeric = 2700 and (pg_temp.fila(:'a', 'ZH-595-1') ->> 'consumo_auto_kg')::numeric = 0, 'HIS-EXT: 6.300 kg, con 2.700 registrados y nada automático');
select pg_temp.verificar((pg_temp.fila(:'a', 'ZS-595-1') ->> 'consumo_auto_kg')::numeric = 1309.3 and (pg_temp.fila(:'a', 'ZS-595-1') ->> 'por_regularizar')::int > 0, 'soya: el consumo automático se ve aparte y como pendiente de aprobar');
select pg_temp.verificar((pg_temp.fila(:'b', 'ZH-595-1') ->> 'saldo_kg')::numeric = 9000 and (pg_temp.fila(:'b', 'ZS-595-1') ->> 'saldo_kg')::numeric = 50000, 'con el corte de hace una hora, los saldos son los de antes del turno');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'a'::jsonb -> 'turnos') x where x ->> 'linea' = 'Harina 595' and (x ->> 'his_ext_pendiente_kg')::numeric = 6300), 'el turno sin aprobar muestra su HIS-EXT por declarar');
select pg_temp.verificar(pg_temp.error_de('select public.inventario_al_corte(now() + interval ''1 day'')') like 'Elija una fecha%', 'no hay corte futuro');
reset role;
select pg_temp.verificar((select round(sum((x ->> 'saldo_kg')::numeric), 1) from jsonb_array_elements(:'a'::jsonb -> 'lotes') x where x ->> 'silo' like 'Z-__') = (select round(sum(l.saldo_kg), 1) from public.lotes_producidos l join public.silos s on s.id = l.silo_id where s.codigo like 'Z-__'), 'el total al corte de ahora es igual al saldo de los lotes');
select pg_temp.verificar(not has_function_privilege('anon', 'public.inventario_al_corte(timestamptz)', 'execute'), 'sin acceso anónimo');
rollback;
