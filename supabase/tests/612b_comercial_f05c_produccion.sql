-- F05-C. Escenario de turnos y silos de la prueba 604 con producción compartida.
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

insert into auth.users (email) values ('adm604@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro604@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger604@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
-- Producción con cargo de gerencia, pero sin el perfil: no aprueba ajustes de harina.
update public.usuarios set activo = true, rol = 'gerencia', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
create function pg_temp.soy(p uuid) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 604', 'terminado', 'HQ', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 604', 'materia_prima', 'SQ') returning id as psoya \gset
create temp table his_activos_604 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_604);
select pg_temp.soy(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 604', '6041', true) as jefe \gset
reset role;

-- Dos líneas iguales (1.000 kg/h; cuatro silos de 10.000 kg): A reparte a la hora del turno; B, al cargar.
create temp table s604 (l text, n int, silo uuid);
create temp table l604 (l text, lin uuid, ext uuid, t1 uuid, t2 uuid);
do $$
declare x text; v_lin uuid; v_e uuid; v_s uuid; v_ss uuid; a uuid; b uuid; v_l uuid; i int;
  v_prod uuid := (select id from public.productos where nombre = 'Harina 604'); v_soya uuid := (select id from public.productos where nombre = 'Soya 604');
begin
  foreach x in array array['A', 'B'] loop
    insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
    values ('harina_hora_' || lower(x), 'Harina 604 ' || x, 604, true, v_prod, 1000, 'estimado', 1.00) returning id into v_lin;
    insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (v_lin, 'Extrusora 604 ' || x, 1000) returning id into v_e;
    for i in 1 .. 4 loop
      insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values (format('Z%s-604-%s', x, i), 'Harina 604', 10000, v_prod, v_lin) returning id into v_s;
      insert into s604 values (x, i, v_s);
    end loop;
    insert into public.silos (codigo, nombre) values ('SV-604-' || x, 'Soya 604') returning id into v_ss;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
    values (v_soya, 'SV-604-' || x, current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 400000, v_ss) returning id into v_l;
    insert into public.movimientos_lote (lote_id, tipo, kg) values (v_l, 'inventario_inicial', 400000);
    update public.lineas_planta set silo_llenado_id = (select silo from s604 where l = x and n = 1), silo_materia_prima_id = v_ss where id = v_lin;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 604' || x, '03:00', '15:00', 1, v_lin) returning id into a;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 604' || x, '15:00', '03:00', 2, v_lin) returning id into b;
    insert into l604 values (x, v_lin, v_e, a, b);
  end loop;
end $$;
select pg_temp.verificar(not (select activo from public.controles_produccion where clave = 'reparto_por_hora'), 'el reparto a la hora del turno nace apagado');
update public.controles_produccion set activo = true where clave in ('envasado_ajuste_controlado', 'cierre_con_datos_reales');
update public.controles_produccion set activo = false where clave in ('envasado_tope_silo', 'exigir_arranque_parada');

select (now() at time zone 'America/La_Paz')::date - 3 as d \gset
create function pg_temp.ts(p_dia int, p_h text) returns timestamptz language sql as
$$ select ((now() at time zone 'America/La_Paz')::date - 3 + p_dia + p_h::time) at time zone 'America/La_Paz' $$;
-- Carga un turno (1 mañana, 2 tarde) del día indicado, con su arranque y su parada, ahora mismo.
create function pg_temp.cargar(p_l text, p_dia int, p_t int, p_horas text default '12', p_a text default null, p_p text default null) returns uuid language plpgsql as $$
declare v l604; v_id uuid; v_ini text := case p_t when 1 then '03:00' else '15:00' end; v_fin text := case p_t when 1 then '15:00' else '03:00' end; r jsonb;
begin
  select * into v from l604 where l = p_l;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (v.lin, (now() at time zone 'America/La_Paz')::date - 3 + p_dia, case p_t when 1 then v.t1 else v.t2 end,
          (select id from public.jefes_turno where nombre = 'Jefe 604'), pg_temp.ts(p_dia, v_ini), 'abierto', v_ini::time, v_fin::time, true, true) returning id into v_id;
  r := public.cerrar_turno_con_horas(v_id, (select id from public.jefes_turno where nombre = 'Jefe 604'), '6041', null, '[]', null, null, false, null,
         jsonb_build_array(jsonb_build_object('equipo_id', v.ext, 'horas', p_horas, 'arranque', coalesce(p_a, v_ini), 'parada', coalesce(p_p, v_fin), 'motivo', null)));
  if r ->> 'estado' <> 'ok' then raise exception 'no cerró: %', r; end if;
  return v_id;
end $$;
create function pg_temp.envasar(p_l text, p_n int, p_u int, p_en timestamptz, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select silo from s604 where l = p_l and n = p_n),
    'producto_id', (select id from public.productos where nombre = 'Harina 604'), 'presentacion', 'saco_50', 'unidades', p_u, 'envasado_en', p_en,
    'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 604'), 'pin', '6041') || p_mas) $$;
create function pg_temp.saldos(p_l text) returns text language sql as $$
  select string_agg(trim_scale(round(public.saldo_silo(silo)))::text, '/' order by n) from s604 where l = p_l $$;
create function pg_temp.silo(p_l text, p_n int) returns uuid language sql as $$ select silo from s604 where l = p_l and n = p_n $$;

select pg_temp.soy(:'adm') \gset

update public.controles_produccion set activo=true where clave='reparto_por_hora';
select pg_temp.cargar('A', 0, 1) as ta1, pg_temp.cargar('A', 0, 2) as ta2 \gset
select pg_temp.envasar('A', 1, 200, pg_temp.ts(1, '17:00')) \g /dev/null
select pg_temp.cargar('A', 1, 1) as ta3 \gset
update public.horas_efectivas_turno set horas=11 where turno_id=:'ta3';
select public.asentar_estimado_turno(:'ta3', false) \g /dev/null
select pg_temp.verificar(not has_function_privilege('authenticated','public.f05c__produccion()','execute'), 'detalle privado');
select pg_temp.verificar((select sum(kg)=35000 from public.f05c__produccion() where producto_id=:'prod'),
  'el envasado y el asiento sustituido no suman');
select public.cumplimiento_plan(:'d',date :'d'+1) as c \gset
select pg_temp.verificar((select count(*)=3 and bool_and((x->>'real_kg')::numeric=case when (x->>'id')::uuid=:'ta3' then 11000 else 12000 end)
  from jsonb_array_elements(:'c'::jsonb->'turnos') x where (x->>'id')::uuid in (:'ta1',:'ta2',:'ta3')),
  'cada turno conserva su llenado aunque comparta lote');
select pg_temp.verificar((select sum((x->>'real_kg')::numeric)=35000 from jsonb_array_elements(:'c'::jsonb->'dias') x
  where (x->>'linea_id')::uuid=(select lin from l604 where l='A')), 'día y turnos concilian');
select pg_temp.verificar((select (x->>'kg')::numeric=35000 from jsonb_array_elements(public.datos_plan_produccion()->'producido') x
  where (x->>'producto_id')::uuid=:'prod'), 'histórico sin envasado duplicado');
rollback;
