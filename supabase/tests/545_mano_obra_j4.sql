-- Jefe de turno · J4: mano de obra por turno (HH, kg, bolsas, paradas, costo), acuerdos del lunes y meta de HH/t.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

insert into auth.users (email) values ('pro545@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger545@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('log545@reynales.test') returning id as log \gset
insert into auth.users (email) values ('tab545@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 545', 'terminado', 'YK', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id)
values ('soya_jcuatro_prueba', 'Soya J4 545', 545, false, :'prod') returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M545', '03:00', '11:00', 1, :'lin'), ('T545', '11:00', '19:00', 2, :'lin'), ('N545', '19:00', '03:00', 3, :'lin');
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YK-545', :'ayer', 'saco_50', 'liberado', 40000, 800) returning id as lote \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Cambio de mallas 545', 1) returning id as mpar \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 545', '5451', true) as pin \gset
reset role;
insert into public.trabajadores (nombre, linea_id, categoria, jefe_turno_id) values ('Jefa 545', :'lin', 'jefe_turno', :'pin') returning id as wj \gset
insert into public.trabajadores (nombre, linea_id, categoria) values ('Ope 545', :'lin', 'operario') returning id as wo \gset
insert into public.equipos_turno (linea_id, nombre, jefe_id) values (:'lin', 'Grupo 545', :'wj') returning id as eq \gset

-- Mañana: cerrado, con equipo (jefe 8 h + operario 8 h), 9.000 kg y una parada de 30 min.
-- Tarde: cerrado, sin equipo, 6.000 kg. Noche: abierto (no entra).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, equipo_id)
select :'lin', :'ayer', p.id, :'pin', now() - interval '20 hours',
       case when p.nombre = 'N545' then 'abierto' else 'cerrado' end,
       case when p.nombre = 'N545' then null else now() - interval '2 hours' end,
       case when p.nombre = 'N545' then null else :'pin'::uuid end, :'tab', p.hora_inicio, p.hora_fin,
       case when p.nombre = 'M545' then :'eq'::uuid end
  from public.turnos_plantilla p where p.linea_id = :'lin';
select id as tm from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'M545') \gset
select id as tt from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'T545') \gset
insert into public.turno_personal (turno_id, trabajador_id, rol, horas) values (:'tm', :'wj', 'jefe', 8), (:'tm', :'wo', 'operador', 8);
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tm', gen_random_uuid(), 'envasado', 9000, :'prod', 'saco_50', 180, :'lote', :'pin', :'tab'),
  (:'tt', gen_random_uuid(), 'envasado', 6000, :'prod', 'saco_50', 120, :'lote', :'pin', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo, registrado_por)
values (:'tm', gen_random_uuid(), 'parada', 30, :'mpar', 'no_planificada', :'tab');
set session_replication_role = origin;

-- Costo por hora: solo el jefe de turno (el operario sin costo cargado).
delete from public.costos_hora_categoria where categoria in ('jefe_turno', 'operario');
insert into public.costos_hora_categoria (categoria, vigente_desde, costo_mensual, horas_mes) values ('jefe_turno', :'ayer'::date - 30, 4000, 240);

-- 1. Producción ve HH, kg y paradas, sin costo.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.mano_obra_turnos(:'ayer', :'ayer', :'lin') as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 've_costo')::boolean = false, 'producción no ve el costo');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'turnos') = 2, 'el turno abierto no entra');
select (:'r'::jsonb -> 'turnos' -> 0) as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'turno_id') = :'tm' and (:'m'::jsonb ->> 'equipo') = 'Grupo 545' and (:'m'::jsonb ->> 'jefe') = 'Jefa 545',
  'la mañana va primero con su equipo y su jefe');
select pg_temp.verificar((:'m'::jsonb ->> 'hh')::numeric = 16 and (:'m'::jsonb ->> 'personas')::int = 2
  and (:'m'::jsonb ->> 'kg')::numeric = 9000 and (:'m'::jsonb ->> 'bolsas')::numeric = 180 and (:'m'::jsonb ->> 'turno_h')::numeric = 8,
  '16 HH, 2 personas, 9.000 kg, 180 bolsas, turno de 8 h');
select pg_temp.verificar((:'m'::jsonb ->> 'paradas_min')::numeric = 30 and (:'m'::jsonb -> 'paradas' -> 0 ->> 'motivo') = 'Cambio de mallas 545',
  'paradas por motivo');
select pg_temp.verificar((:'m'::jsonb -> 'costo') = 'null'::jsonb and (:'m'::jsonb -> 'costo_completo') = 'null'::jsonb, 'sin costo para producción');
select pg_temp.verificar((:'r'::jsonb -> 'turnos' -> 1 ->> 'hh')::numeric = 0 and (:'r'::jsonb -> 'turnos' -> 1 ->> 'kg')::numeric = 6000,
  'el turno sin equipo trae 0 HH y sus kg');
select pg_temp.verificar(pg_temp.error_de(format($$select public.mano_obra_turnos(%L::date - 100, %L, null)$$, :'ayer', :'ayer')) like '%93 días%',
  'período de hasta 93 días');
reset role;

-- 2. Gerencia ve el costo; incompleto mientras falte el costo del operario.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.mano_obra_turnos(:'ayer', :'ayer', :'lin') -> 'turnos' -> 0 as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'costo')::numeric = 133.36 and (:'m'::jsonb ->> 'costo_completo')::boolean = false,
  'gerencia: 8 h × 16,67 = 133,36 y costo incompleto (falta el operario)');
reset role;
insert into public.costos_hora_categoria (categoria, vigente_desde, costo_mensual, horas_mes) values ('operario', :'ayer'::date - 30, 3200, 240);
set role authenticated;
select public.mano_obra_turnos(:'ayer', :'ayer', :'lin') -> 'turnos' -> 0 as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'costo')::numeric = 240 and (:'m'::jsonb ->> 'costo_completo')::boolean,
  'con el operario (13,33 × 8): 240,00 y costo completo');
reset role;

-- 3. Logística no ve el reporte.
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.mano_obra_turnos(%L, %L, null)$$, :'ayer', :'ayer')) like 'Sin permiso%',
  'logística no ve la mano de obra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_acuerdos_semana(%L, %L, array['Acuerdo de logística'])$$, :'lin', :'ayer')) like 'Solo producción%',
  'logística no guarda acuerdos');
reset role;

-- 4. Acuerdos del lunes.
select (:'ayer'::date - (extract(isodow from :'ayer'::date)::int - 1)) as lunes \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_acuerdos_semana(:'lin', :'lunes'::date - 7, array['Preparar mallas antes del cambio', 'Revisar arranque de la tarde']) as a \gset
select pg_temp.verificar(jsonb_array_length(:'a'::jsonb -> 'actuales') = 2 and (:'a'::jsonb ->> 'semana')::date = :'lunes'::date - 7,
  'dos acuerdos en la semana anterior');
select id as ac1 from public.acuerdos_semana_planta where linea_id = :'lin' and semana = :'lunes'::date - 7 and orden = 1 \gset
select public.marcar_acuerdo_semana(:'ac1', true);
select public.guardar_acuerdos_semana(:'lin', :'ayer', array['Grupo 2: revisar el arranque', '']) as a \gset
select pg_temp.verificar((:'a'::jsonb ->> 'semana')::date = :'lunes'::date and jsonb_array_length(:'a'::jsonb -> 'actuales') = 1,
  'cualquier día va a su lunes; el texto vacío no guarda');
select pg_temp.verificar((:'a'::jsonb -> 'anteriores' -> 0 ->> 'cumplido')::boolean and (:'a'::jsonb -> 'anteriores' -> 1 -> 'cumplido') = 'null'::jsonb,
  'la semana anterior muestra cuál se cumplió');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_acuerdos_semana(%L, %L, array['Corto'::text, 'x', 'y'])$$, :'lin', :'ayer')) like '%máximo dos%',
  'como máximo dos acuerdos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_acuerdos_semana(%L, %L, array['abc'])$$, :'lin', :'ayer')) like '%muy corto%',
  'acuerdo muy corto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_acuerdos_semana(%L, %L::date + 21, array['Acuerdo del futuro'])$$, :'lin', :'ayer')) like '%próxima semana%',
  'no se anotan semanas lejanas');
select public.guardar_acuerdos_semana(:'lin', :'lunes'::date - 7, array['Preparar mallas antes del cambio de clase', 'Revisar arranque de la tarde']) as a \gset
select pg_temp.verificar((:'a'::jsonb -> 'actuales' -> 0 -> 'cumplido') = 'null'::jsonb, 'cambiar el texto borra la marca de cumplido');
select pg_temp.verificar(pg_temp.error_de($$insert into public.acuerdos_semana_planta (linea_id, semana, orden, texto) values (gen_random_uuid(), current_date, 1, 'directo')$$) is not null,
  'no se escribe directo en la tabla');
reset role;

-- 5. Meta de horas-hombre por tonelada (opcional).
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_metas_produccion(%L, %L, null, 'Meta inicial de mano de obra')$$, :'lin',
  '{"disponibilidad_bien":85,"disponibilidad_bajo":70,"calidad_bien":97,"calidad_bajo":93,"capacidad_bien":90,"capacidad_bajo":75,"capacidad_revisar":120,"factor_atencion":5,"factor_bajo":10,"silo_atencion":20,"silo_bajo":40,"hh_t_meta":1.75}')) is null,
  'gerencia guarda la meta de HH por tonelada');
reset role;
select pg_temp.verificar((select (valores ->> 'hh_t_meta')::numeric from public.metas_produccion where linea_id = :'lin') = 1.75, 'la meta queda guardada');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_metas_produccion(%L, %L, null, 'Meta fuera de rango')$$, :'lin',
  '{"disponibilidad_bien":85,"disponibilidad_bajo":70,"calidad_bien":97,"calidad_bajo":93,"capacidad_bien":90,"capacidad_bajo":75,"capacidad_revisar":120,"factor_atencion":5,"factor_bajo":10,"silo_atencion":20,"silo_bajo":40,"hh_t_meta":60}')) like '%0,10 a 50%',
  'la meta de HH por tonelada va de 0,10 a 50');
reset role;
