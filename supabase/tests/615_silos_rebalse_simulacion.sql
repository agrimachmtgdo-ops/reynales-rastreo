-- Llenado de los silos por rebalse, en simulación: los casos obligatorios de Gerencia con datos inventados. Se deshace al final.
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

-- Cuatro silos de 21.700 kg y un día que empieza a las 00:00. Las horas se escriben como número de horas desde ahí.
create function pg_temp.hora(h numeric) returns timestamptz language sql immutable as $$ select '2026-01-05 00:00-04'::timestamptz + make_interval(secs => (h * 3600)::float8) $$;
create function pg_temp.ent(id text, a numeric, b numeric, kg numeric, turno text default 'T1') returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'turno', turno, 'lote', turno, 'desde', pg_temp.hora(a), 'hasta', pg_temp.hora(b), 'kg', kg) $$;
create function pg_temp.sal(id text, silo int, a numeric, b numeric, kg numeric) returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'silo', silo::text, 'desde', pg_temp.hora(a), 'hasta', pg_temp.hora(b), 'kg', kg, 'exacto', b > a) $$;
create function pg_temp.sim(ini numeric[], ent jsonb[], sal jsonb[], fin numeric, ctl jsonb[] default '{}') returns jsonb language sql as $$
  select public.simular_rebalse(jsonb_build_object('desde', pg_temp.hora(0), 'hasta', pg_temp.hora(fin),
    'silos', (select jsonb_agg(jsonb_build_object('id', i::text, 'codigo', 'EX-0' || i, 'capacidad_kg', 21700, 'inicial_kg', ini[i], 'inicial_comprobado', true) order by i) from generate_series(1, 4) i),
    'ingresos', to_jsonb(ent), 'salidas', to_jsonb(sal), 'controles', to_jsonb(ctl))) $$;
create function pg_temp.fin(r jsonb) returns numeric[] language sql as $$ select array_agg((x ->> 'final_kg')::numeric order by x ->> 'codigo') from jsonb_array_elements(r -> 'silos') x $$;
create function pg_temp.t(r jsonb, k text) returns numeric language sql as $$ select (r -> 'total' ->> k)::numeric $$;
create function pg_temp.s(r jsonb, i int) returns jsonb language sql as $$ select r -> 'silos' -> (i - 1) $$;

-- Caso numérico de Gerencia
select pg_temp.sim('{18000,19000,15000,5000}', array[pg_temp.ent('a', 0, 5, 10000)], '{}', 5) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,18600,5000}' and pg_temp.t(:'r', 'final_kg') = 67000, 'caso numérico, primera parte: 21.700 / 21.700 / 18.600 / 5.000 = 67.000');
select pg_temp.sim('{21700,21700,18600,5000}', array[pg_temp.ent('a', 0, 2, 3400)], array[pg_temp.sal('e', 1, 0, 2, 5000)], 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{20100,21700,18600,5000}' and pg_temp.t(:'r', 'final_kg') = 65400, 'caso numérico, segunda parte: 20.100 / 21.700 / 18.600 / 5.000 = 65.400');

select pg_temp.sim('{0,0,0,0}', array[pg_temp.ent('a', 0, 6, 10200)], '{}', 6) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{10200,0,0,0}', 'caso 1: con los silos vacíos, todo entra a EX-01');
select pg_temp.sim('{0,0,0,0}', array[pg_temp.ent('a', 0, 12, 20400), pg_temp.ent('b', 12, 24, 20400, 'T2'), pg_temp.ent('c', 24, 36, 20400, 'T3')], '{}', 36) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,17800,0}' and (:'r'::jsonb -> 'ingresos' -> 1 -> 'silos') = '{"EX-01": 1300, "EX-02": 19100}', 'caso 2: se llenan en orden, y cada turno sabe a qué silos fue');
select pg_temp.verificar((select array_agg(x ->> 'silo') from jsonb_array_elements(:'r'::jsonb -> 'hechos') x where x ->> 'tipo' = 'lleno') = '{EX-01,EX-02}'
  and (:'r'::jsonb -> 'hechos' -> 0 ->> 'en')::timestamptz between pg_temp.hora(12.76) and pg_temp.hora(12.77), 'caso 3: el rebalse ocurre en el minuto en que el silo se llena (12 h 46 min)');
select pg_temp.sim('{12000,21700,9000,0}', array[pg_temp.ent('a', 0, 2, 3400)], '{}', 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{15400,21700,9000,0}', 'caso 4: con EX-01 a medias, recibe EX-01 aunque EX-03 ya se estuviera llenando');
select pg_temp.sim('{10000,21700,0,0}', array[pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('e', 1, 0, 4, 4000)], 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{12800,21700,0,0}', 'caso 5: producir y envasar a la vez del mismo silo');
select pg_temp.sim('{21700,21700,5000,0}', array[pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('e', 1, 2, 4, 2000)], 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,9800,0}' and (:'r'::jsonb -> 'ingresos' -> 0 -> 'silos') = '{"EX-01": 2000, "EX-03": 4800}', 'caso 6: envasar de EX-01 mientras se llena EX-03: la harina vuelve a EX-01 y solo el resto sigue a EX-03');
select pg_temp.sim('{21700,21700,21700,8000}', array[pg_temp.ent('a', 0, 2, 3400)], array[pg_temp.sal('e', 4, 0, 2, 5000)], 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,21700,6400}', 'caso 7: envasar de EX-04 con los anteriores llenos');
select pg_temp.sim('{21700,21700,10000,0}', array[pg_temp.ent('a', 0, 2, 3400)], array[pg_temp.sal('e', 1, 0, 2, 6000)], 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{19100,21700,10000,0}', 'caso 8: envasado mayor que la producción: el silo baja');
select pg_temp.sim('{21700,21700,10000,0}', array[pg_temp.ent('a', 0, 2, 3400)], array[pg_temp.sal('e', 1, 0, 2, 1000)], 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,12400,0}', 'caso 9: envasado menor que la producción: el silo sigue lleno y el resto rebalsa');
select pg_temp.sim('{21700,21700,10000,0}', array[pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('e', 1, 0, 2, 5000), pg_temp.sal('f', 2, 2, 4, 5000)], 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,18500,10000,0}', 'caso 10: cambia el silo de envasado: primero se repone EX-01 y después EX-02');
select pg_temp.sim('{0,0,0,0}', array[pg_temp.ent('x1', 0, 4, 3400)], '{}', 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{3400,0,0,0}' and (:'r'::jsonb -> 'tramos' -> 0 ->> 'produccion')::numeric = 850, 'caso 11: una extrusora');
select pg_temp.sim('{0,0,0,0}', array[pg_temp.ent('x1', 0, 4, 3400), pg_temp.ent('x2', 1, 4, 2550)], '{}', 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{5950,0,0,0}' and (:'r'::jsonb -> 'tramos' -> 1 ->> 'produccion')::numeric = 1700, 'caso 12: dos extrusoras que arrancan a distinta hora');
select pg_temp.sim('{21000,0,0,0}', array[pg_temp.ent('x1:1', 0, 1, 850), pg_temp.ent('x1:2', 3, 4, 850)], array[pg_temp.sal('e', 1, 1, 3, 1000)], 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21550,150,0,0}', 'caso 13: en la parada no entra harina y el envasado sigue; al volver, primero se llena EX-01');
select pg_temp.sim('{21700,21700,21700,20000}', array[pg_temp.ent('a', 0, 4, 6800)], '{}', 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,21700,21700,21700}' and pg_temp.t(:'r', 'por_ubicar_kg') = 5100, 'caso 14: con los cuatro llenos, lo que no cabe no se carga a EX-04');
select pg_temp.verificar((:'r'::jsonb -> 'ingresos' -> 0 ->> 'por_ubicar_kg')::numeric = 5100 and pg_temp.t(:'r', 'producido_kg') = 6800 and pg_temp.t(:'r', 'control_kg') = 0, 'caso 15: la producción se conserva completa, con sus kilos pendientes de ubicación y su turno');
select pg_temp.sim('{21700,21700,21700,20000}', array[pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('e', 1, 5, 6, 8000)], 6) as r \gset
select pg_temp.verificar(pg_temp.t(:'r', 'por_ubicar_kg') = 5100 and pg_temp.fin(:'r') = '{13700,21700,21700,21700}', 'caso 15: lo pendiente no se acomoda solo cuando después aparece lugar');

-- Hechos cargados tarde: el orden en que llegan no cambia el resultado, cuenta la hora en que ocurrieron.
select pg_temp.sim('{21700,0,0,0}', array[pg_temp.ent('a', 0, 4, 6800), pg_temp.ent('b', 4, 8, 6800, 'T2')], array[pg_temp.sal('e', 1, 1, 2, 3000), pg_temp.sal('f', 1, 5, 6, 3000)], 8) as r \gset
select pg_temp.sim('{21700,0,0,0}', array[pg_temp.ent('b', 4, 8, 6800, 'T2'), pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('f', 1, 5, 6, 3000), pg_temp.sal('e', 1, 1, 2, 3000)], 8) as r2 \gset
select pg_temp.verificar(pg_temp.fin(:'r') = pg_temp.fin(:'r2') and pg_temp.fin(:'r') = '{21700,7600,0,0}', 'casos 16 y 17: producción y envasado cargados tarde dan lo mismo que cargados a tiempo');
select pg_temp.sim('{9000,0,0,0}', array[pg_temp.ent('a', 3, 5, 3400)], array[pg_temp.sal('e', 1, 0, 1, 8000)], 5,
  array[jsonb_build_object('silo', '1', 'en', pg_temp.hora(2), 'kg', 0, 'aplica', true, 'comprobado', true)]) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{3400,0,0,0}' and (pg_temp.s(:'r', 1) -> 'origenes') = '["T1"]' and (:'r'::jsonb -> 'controles' -> 0 ->> 'diferencia_kg')::numeric = -1000 and pg_temp.t(:'r', 'control_kg') = 0,
  'caso 18: vacío comprobado y vuelto a llenar: la diferencia queda a la vista y empieza un contenido nuevo');
select pg_temp.sim('{9000,0,0,0}', array[pg_temp.ent('a', 3, 5, 3400)], array[pg_temp.sal('e', 1, 0, 1, 9000)], 5,
  array[jsonb_build_object('silo', '1', 'en', pg_temp.hora(2), 'kg', 0, 'aplica', true, 'comprobado', false)]) as r \gset
select pg_temp.verificar((pg_temp.s(:'r', 1) -> 'origenes') = '["Saldo inicial", "T1"]' and pg_temp.s(:'r', 1) ->> 'confianza' = 'baja' and (pg_temp.s(:'r', 1) -> 'motivos') ? 'Se declaró vacío sin comprobación física',
  'caso 18: un vacío declarado sin comprobar no borra lo que pudo quedar adentro');
select public.simular_rebalse(jsonb_build_object('desde', pg_temp.hora(0), 'hasta', pg_temp.hora(1), 'silos', '[{"id":"1","codigo":"EX-01","capacidad_kg":21700,"inicial_kg":5000}]'::jsonb)) as r \gset
select pg_temp.verificar(pg_temp.s(:'r', 1) ->> 'confianza' = 'baja' and (pg_temp.s(:'r', 1) -> 'motivos') ? 'El saldo de partida no se comprobó en planta', 'caso 19: un saldo sin comprobar queda con confianza baja y su motivo');
select pg_temp.sim('{25000,0,0,0}', array[pg_temp.ent('a', 0, 4, 6800)], array[pg_temp.sal('e', 1, 0, 2, 4000)], 4) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{21700,6100,0,0}' and (pg_temp.s(:'r', 1) -> 'motivos') ? 'Empieza con más de lo que cabe', 'caso 20: un silo pasado de su capacidad no recibe hasta bajar de ella, y el exceso no se mueve solo');
select pg_temp.sim('{1000,0,0,0}', '{}', array[pg_temp.sal('e', 1, 0, 2, 5000)], 2) as r \gset
select pg_temp.verificar(pg_temp.fin(:'r') = '{0,0,0,0}' and pg_temp.t(:'r', 'faltante_kg') = 4000 and pg_temp.t(:'r', 'envasado_kg') = 5000 and pg_temp.t(:'r', 'control_kg') = 0, 'nunca hay saldo negativo: lo que falta se informa aparte');
select pg_temp.sim('{5000,0,0,0}', array[pg_temp.ent('a', 0, 2, 3400, 'Lote nuevo')], array[pg_temp.sal('e', 1, 1, 2, 1000)], 2) as r \gset
select pg_temp.verificar((:'r'::jsonb -> 'salidas' -> 0 -> 'origenes') = '["Lote nuevo", "Saldo inicial"]', 'caso 25: lo envasado después de entrar harina nueva nombra todos los orígenes posibles');
select pg_temp.verificar((pg_temp.sim('{5000,0,0,0}', '{}', array[pg_temp.sal('e', 1, 1, 1, 1000)], 2) -> 'silos' -> 0 -> 'motivos') ? 'Hay envasados sin hora de inicio y fin', 'un envasado sin inicio y fin baja la confianza');

-- Reconstrucción de tres turnos cargados tarde, con datos inventados: el sistema los puso en EX-04; el rebalse, no.
select pg_temp.sim('{19000,20000,21000,12000}', array[pg_temp.ent('m', 6, 12, 10200, 'Mañana'), pg_temp.ent('t', 15, 27, 20400, 'Tarde'), pg_temp.ent('n', 28, 35, 10200, 'Mañana siguiente')],
  array[pg_temp.sal('a', 1, 1, 5, 18000), pg_temp.sal('b', 2, 8, 14, 20000), pg_temp.sal('c', 3, 16, 20, 9000)], 36) as r \gset
select pg_temp.verificar(pg_temp.t(:'r', 'control_kg') = 0 and pg_temp.t(:'r', 'por_ubicar_kg') = 0 and (pg_temp.fin(:'r'))[4] = 12000 and pg_temp.t(:'r', 'final_kg') = 65800,
  'caso 30: los tres turnos entran a los silos que se iban liberando y EX-04 no recibe nada');

-- Casos al azar: lo que tiene que cumplirse siempre.
do $$
declare k int; c jsonb; r jsonb;
begin
  perform setseed(0.42);
  for k in 1 .. 300 loop
    c := jsonb_build_object('desde','2026-01-05 00:00-04','hasta','2026-01-07 00:00-04',
     'silos',(select jsonb_agg(jsonb_build_object('id',i::text,'codigo','S'||i,'capacidad_kg',21700,'inicial_kg',round((random()*21700)::numeric)) order by i) from generate_series(1,4) i),
     'ingresos',(select jsonb_agg(jsonb_build_object('id','i'||i,'turno','t'||i,'desde','2026-01-05 00:00-04'::timestamptz+make_interval(mins=>a),'hasta','2026-01-05 00:00-04'::timestamptz+make_interval(mins=>a+(random()*600)::int+1),'kg',round((random()*12000)::numeric))) from (select i,(random()*2200)::int a from generate_series(1,6) i) z),
     'salidas',(select jsonb_agg(jsonb_build_object('id','s'||i,'silo',(1+floor(random()*4))::int::text,'desde','2026-01-05 00:00-04'::timestamptz+make_interval(mins=>a),'hasta','2026-01-05 00:00-04'::timestamptz+make_interval(mins=>a+(random()*400*(i%3))::int),'kg',round((random()*9000)::numeric))) from (select i,(random()*2000)::int a from generate_series(1,8) i) z));
    r := public.simular_rebalse(c);
    if abs((r->'total'->>'control_kg')::numeric)>0.2 or exists(select 1 from jsonb_array_elements(r->'silos') s where (s->>'final_kg')::numeric<0 or (s->>'maximo_kg')::numeric>21700.01) or exists (select 1 from jsonb_array_elements(r->'ingresos') y where abs((y->>'kg')::numeric-(y->>'por_ubicar_kg')::numeric-coalesce((select sum(value::numeric) from jsonb_each_text(y->'silos')),0))>0.5) then raise exception 'caso % %', k, r->'total'; end if;
  end loop;
  raise notice 'ok - 300 casos al azar: nada se crea ni se pierde, ningún silo baja de cero ni pasa su capacidad, y cada ingreso queda completo';
end $$;

-- Con la base: una línea con cuatro silos y turnos cargados.
insert into auth.users (email) values ('adm615@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger615@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('pro615@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
create function pg_temp.soy(p uuid) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 615', 'terminado', 'HX', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 615', 'materia_prima', 'SX') returning id as psoya \gset
create temp table his_activos_615 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_615);
select pg_temp.soy(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 615', '6151', true) as jefe \gset
reset role;

-- Una línea de 1.000 kg/h con cuatro silos de 21.700 kg.
create temp table s615 (l text, n int, silo uuid);
create temp table l615 (l text, lin uuid, ext uuid, t1 uuid, t2 uuid);
do $$
declare x text; v_lin uuid; v_e uuid; v_s uuid; v_ss uuid; a uuid; b uuid; v_l uuid; i int;
  v_prod uuid := (select id from public.productos where nombre = 'Harina 615'); v_soya uuid := (select id from public.productos where nombre = 'Soya 615');
begin
  foreach x in array array['A'] loop
    insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
    values ('harina_rebalse_' || lower(x), 'Harina 615 ' || x, 615, true, v_prod, 1000, 'estimado', 1.00) returning id into v_lin;
    insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (v_lin, 'Extrusora 615 ' || x, 1000) returning id into v_e;
    for i in 1 .. 4 loop
      insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values (format('Z%s-615-%s', x, i), 'Harina 615', 21700, v_prod, v_lin) returning id into v_s;
      insert into s615 values (x, i, v_s);
    end loop;
    insert into public.silos (codigo, nombre) values ('SV-615-' || x, 'Soya 615') returning id into v_ss;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
    values (v_soya, 'SV-615-' || x, current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 400000, v_ss) returning id into v_l;
    insert into public.movimientos_lote (lote_id, tipo, kg) values (v_l, 'inventario_inicial', 400000);
    update public.lineas_planta set silo_llenado_id = (select silo from s615 where l = x and n = 1), silo_materia_prima_id = v_ss where id = v_lin;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 615' || x, '03:00', '15:00', 1, v_lin) returning id into a;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 615' || x, '15:00', '03:00', 2, v_lin) returning id into b;
    insert into l615 values (x, v_lin, v_e, a, b);
  end loop;
end $$;
update public.controles_produccion set activo = true where clave in ('envasado_ajuste_controlado', 'cierre_con_datos_reales');
update public.controles_produccion set activo = false where clave in ('envasado_tope_silo', 'exigir_arranque_parada');

select (now() at time zone 'America/La_Paz')::date - 3 as d \gset
create function pg_temp.ts(p_dia int, p_h text) returns timestamptz language sql as
$$ select ((now() at time zone 'America/La_Paz')::date - 3 + p_dia + p_h::time) at time zone 'America/La_Paz' $$;
-- Carga un turno (1 mañana, 2 tarde) del día indicado, con su arranque y su parada, ahora mismo.
create function pg_temp.cargar(p_l text, p_dia int, p_t int, p_horas text default '12', p_a text default null, p_p text default null) returns uuid language plpgsql as $$
declare v l615; v_id uuid; v_ini text := case p_t when 1 then '03:00' else '15:00' end; v_fin text := case p_t when 1 then '15:00' else '03:00' end; r jsonb;
begin
  select * into v from l615 where l = p_l;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (v.lin, (now() at time zone 'America/La_Paz')::date - 3 + p_dia, case p_t when 1 then v.t1 else v.t2 end,
          (select id from public.jefes_turno where nombre = 'Jefe 615'), pg_temp.ts(p_dia, v_ini), 'abierto', v_ini::time, v_fin::time, true, true) returning id into v_id;
  r := public.cerrar_turno_con_horas(v_id, (select id from public.jefes_turno where nombre = 'Jefe 615'), '6151', null, '[]', null, null, false, null,
         jsonb_build_array(jsonb_build_object('equipo_id', v.ext, 'horas', p_horas, 'arranque', coalesce(p_a, v_ini), 'parada', coalesce(p_p, v_fin), 'motivo', null)));
  if r ->> 'estado' <> 'ok' then raise exception 'no cerró: %', r; end if;
  return v_id;
end $$;
create function pg_temp.envasar(p_l text, p_n int, p_u int, p_en timestamptz, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select silo from s615 where l = p_l and n = p_n),
    'producto_id', (select id from public.productos where nombre = 'Harina 615'), 'presentacion', 'saco_50', 'unidades', p_u, 'envasado_en', p_en,
    'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 615'), 'pin', '6151') || p_mas) $$;
create function pg_temp.saldos(p_l text) returns text language sql as $$
  select string_agg(trim_scale(round(public.saldo_silo(silo)))::text, '/' order by n) from s615 where l = p_l $$;
create function pg_temp.silo(p_l text, p_n int) returns uuid language sql as $$ select silo from s615 where l = p_l and n = p_n $$;

create function pg_temp.huella() returns text language sql as $$
  select md5(concat((select string_agg(l::text, '|' order by l.id) from public.lotes_producidos l), (select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m),
                    (select string_agg(e::text, '|' order by e.id) from public.eventos_turno e), (select string_agg(v::text, '|' order by v.id) from public.envasados_silo v),
                    (select string_agg(c::text, '|' order by c.clave) from public.controles_produccion c))) $$;


create function pg_temp.sis(p_desde timestamptz, p_ini jsonb default null) returns jsonb language sql as $$ select public.simular_silos_harina(p_desde, now(), p_ini, (select lin from l615)) $$;
create function pg_temp.zs(r jsonb) returns text language sql as $$
  select string_agg(trim_scale(round((x ->> 'final_kg')::numeric))::text, '/' order by x ->> 'codigo') from jsonb_array_elements(r -> 'simulacion' -> 'silos') x where x ->> 'codigo' like 'ZA-615-%' $$;

-- Quién consulta.
create function pg_temp.denegado(p uuid) returns boolean language plpgsql as $$
begin
  perform pg_temp.soy(p);
  return pg_temp.error_de($q$select public.simular_silos_harina(now() - interval '1 day')$q$) like 'La simulación de los silos la consultan gerencia%';
end $$;
select pg_temp.verificar(pg_temp.denegado(:'pro') and not has_function_privilege('anon', 'public.simular_silos_harina(timestamptz, timestamptz, jsonb, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.simular_rebalse(jsonb)', 'execute'), 'producción y quien no inició sesión no consultan la simulación');
select pg_temp.soy(:'adm') \gset

-- Dos turnos y un envasado intermedio, cargados al final: el sistema los reparte de una vez; la simulación, a su hora.
select pg_temp.cargar('A', 0, 1) as t1, pg_temp.cargar('A', 0, 2) as t2 \gset
select pg_temp.envasar('A', 1, 160, pg_temp.ts(0, '14:00')) \g /dev/null
select pg_temp.saldos('A') as antes, pg_temp.huella() as h1 \gset
select pg_temp.sis(pg_temp.ts(0, '02:00')) as r \gset
select pg_temp.verificar(pg_temp.zs(:'r') = '16000/0/0/0' and pg_temp.t(:'r'::jsonb -> 'simulacion', 'control_kg') = 0, 'con la base: lo envasado a las 14:00 deja lugar en EX-01 y la harina siguiente entra ahí (caso 17)');
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(:'r'::jsonb -> 'turnos') x) = 24000 and pg_temp.t(:'r'::jsonb -> 'simulacion', 'producido_kg') = 24000 and pg_temp.t(:'r'::jsonb -> 'simulacion', 'envasado_kg') = 8000
  and pg_temp.t(:'r'::jsonb -> 'simulacion', 'final_kg') = (select sum(public.saldo_silo(silo)) from s615), 'caso 28: la producción cuenta una vez, el envasado es una transferencia y el total es el mismo que el del sistema');
select pg_temp.verificar((select bool_and(x ->> 'tarde' = 'true') from jsonb_array_elements(:'r'::jsonb -> 'turnos') x) and (:'r'::jsonb -> 'avisos')::text like '%después de terminar%', 'caso 16: avisa qué turnos se cargaron tarde y usa la hora en que se produjo');
select pg_temp.verificar(pg_temp.zs(pg_temp.sis(pg_temp.ts(0, '02:00'), jsonb_build_object(pg_temp.silo('A', 1), 21000))) = '21700/15300/0/0', 'se puede partir de una medición en lugar del saldo del sistema');

-- Una parada con hora corta la entrada de harina.
select pg_temp.cargar('A', 1, 1, '10') as t3 \gset
insert into public.motivos_planta (tipo, nombre) values ('parada', 'Parada 615') returning id as mot \gset
insert into public.eventos_turno (uid, turno_id, tipo, minutos, motivo_id, equipo_id, parada_tipo, parada_inicio, parada_fin)
select gen_random_uuid(), :'t3', 'parada', 120, :'mot', (select ext from l615), 'no_planificada', pg_temp.ts(1, '06:00'), pg_temp.ts(1, '08:00');
select pg_temp.sis(pg_temp.ts(0, '02:00')) as r \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'r'::jsonb -> 'simulacion' -> 'tramos') x where (x ->> 'desde')::timestamptz = pg_temp.ts(1, '06:00') and (x ->> 'hasta')::timestamptz = pg_temp.ts(1, '08:00') and (x ->> 'produccion')::numeric = 0)
  and pg_temp.t(:'r'::jsonb -> 'simulacion', 'producido_kg') = 34000, 'caso 13, con la base: en la parada anotada no entra harina y los kilos del turno no cambian');

-- Un envasado anulado no cuenta; uno corregido, tampoco dos veces.
select public.anular_envasado_silo((select id from public.envasados_silo where silo_id = pg_temp.silo('A', 1)), 'Se contó dos veces') \g /dev/null
select pg_temp.sis(pg_temp.ts(0, '02:00')) as r \gset
select pg_temp.verificar(pg_temp.t(:'r'::jsonb -> 'simulacion', 'envasado_kg') = 0 and pg_temp.zs(:'r') = '21700/12300/0/0', 'caso 24: el envasado anulado sale de la simulación');
update public.turnos_planta set estado = 'aprobado', aprobado_en = now() where id = :'t3';
update public.horas_efectivas_turno set horas = 11 where turno_id = :'t3';
select public.asentar_estimado_turno(:'t3') \g /dev/null
select pg_temp.verificar(pg_temp.t(pg_temp.sis(pg_temp.ts(0, '02:00')) -> 'simulacion', 'producido_kg') = 35000, 'caso 29: la corrección de un turno ya aprobado reemplaza sus kilos en la simulación, no los suma');

-- Conteo físico: se compara con la simulación; y con el conteo abierto quien puede contar no ve saldos.
select public.registrar_conteo_silo(pg_temp.silo('A', 1), jsonb_build_object('kg', 21000, 'jefe_id', :'jefe', 'pin', '6151', 'medido_en', now())) ->> 'estado' as e \gset
select pg_temp.verificar((select count(*) = 1 and bool_and((x ->> 'medido_kg')::numeric = 21000 and (x ->> 'simulado_kg')::numeric = 21700) from jsonb_array_elements(pg_temp.sis(pg_temp.ts(0, '02:00')) -> 'simulacion' -> 'controles') x), 'un conteo se compara con lo simulado sin corregirlo');
select public.cierre_lote_silo_interno(pg_temp.silo('A', 2), 'Vaciado 615') \g /dev/null
select pg_temp.verificar((select count(*) = 1 and bool_and(x ->> 'aplica' = 'false' and x ->> 'comprobado' = 'false' and (x ->> 'medido_kg')::numeric = 0 and (x ->> 'simulado_kg')::numeric > 0) from jsonb_array_elements(pg_temp.sis(pg_temp.ts(0, '02:00')) -> 'simulacion' -> 'controles') x where x ->> 'silo' = 'ZA-615-2'),
  'un cierre de lote sin comprobación física se compara, pero no vacía el silo en la simulación');
insert into public.conteos_corte (corte, creado_por) values (now(), :'adm');
select pg_temp.verificar(pg_temp.sis(pg_temp.ts(0, '02:00')) -> 'simulacion' = 'null', 'caso 27: con el conteo físico abierto, el administrador (que puede contar) no recibe saldos');
select pg_temp.soy(:'ger') \gset
select pg_temp.verificar(pg_temp.sis(pg_temp.ts(0, '02:00')) -> 'simulacion' <> 'null', 'caso 27: gerencia, que no cuenta, sí consulta');
select pg_temp.soy(:'adm') \gset

-- Solo lectura.
select pg_temp.huella() as h2 \gset
select pg_temp.soy(:'ger') \gset
select pg_temp.sis(pg_temp.ts(0, '02:00')) \g /dev/null
select pg_temp.verificar(pg_temp.huella() = :'h2', 'simular no escribe nada: lotes, movimientos, turnos, envasados e interruptores quedan iguales');
select pg_temp.verificar(pg_temp.error_de($q$select public.simular_silos_harina(now() - interval '1 day', now() + interval '1 day')$q$) like '%hora actual%' and pg_temp.error_de($q$select public.simular_silos_harina(now() - interval '60 days')$q$) like 'Elija hasta 31%', 'rechaza fechas futuras y períodos largos');
rollback;
