-- Control de producción · T1b: producto en proceso, peso real del envasado, muestra de 5 sacos,
-- rendimiento en tres cifras y balance oficial del día y la semana (hallazgos 3, 7 y 10).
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

insert into auth.users (email) values ('adm202@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab202@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro202@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com202@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T1b actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 95) returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('T1b previo', '00:00', '06:00', 96) returning id as pl_prev \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 202', 'terminado', 'HY', true, 90) returning id as prod \gset
insert into public.productos (nombre, tipo_material) values ('Soya 202', 'materia_prima') returning id as soya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_c', 'Línea 202 C', 95, true, :'prod') returning id as lc \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_d', 'Línea 202 D', 96, true, :'prod') returning id as ld \gset
insert into public.etapas_planta (linea_id, orden, nombre, humedad_entrada) values (:'lc', 1, 'Alimentación 202', true) returning id as e_ent \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lc', 2, 'Extrusora 202') returning id as e_ext \gset
insert into public.etapas_planta (linea_id, orden, nombre, humedad_salida) values (:'lc', 3, 'Envasado 202', true) returning id as e_sal \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'ld', 1, 'Extrusora 202 D') returning id as e_otra \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-202', 'Silo 202', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'soya', 'S202-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 30000, :'silo') returning id as lote_s \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_s', 'recepcion', 30000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 202', '4822', true) as jefe \gset
reset role;

-- Turno anterior de la línea, ya cerrado, que dejó 300 kg dentro de la línea.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lc', :'f_actual', :'pl_prev', :'jefe', now() - interval '8 hours', 'cerrado', now() - interval '5 hours', :'jefe') returning id as t_prev \gset
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (:'t_prev', :'e_ext', 'cierre', 200), (:'t_prev', :'e_sal', 'cierre', 100);

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lc', :'pl', :'f_actual', :'jefe', '4822', '[]') ->> 'turno_id' as t2 \gset
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 10000, 'silo_id', :'silo', 'clase', 'materia_prima'));
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'e_ent', 'valor', 12));
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'e_sal', 'valor', 8));

-- 10 · Peso real del envasado
select pg_temp.verificar(pg_temp.error_de(format($$select public.envasar_turno('%s', '{"uid":"%s","producto_id":"%s","presentacion":"big_bag_1200","unidades":2,"kg_balanza":5000,"jefe_id":"%s","pin":"4822"}')$$,
  :'t2', gen_random_uuid(), :'prod', :'jefe')) like 'Revise el peso de balanza%', 'un peso de balanza lejos del nominal se rechaza');
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'big_bag_1200',
  'unidades', 2, 'kg_balanza', 2390, 'jefe_id', :'jefe', 'pin', '4822')) ->> 'estado' as e1 \gset
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 100, 'jefe_id', :'jefe', 'pin', '4822')) ->> 'estado' as e2 \gset
reset role;
select pg_temp.verificar((select kg = 2390 and peso_origen = 'pesado' from public.eventos_turno where turno_id = :'t2' and presentacion = 'big_bag_1200'),
  'el big bag guarda el peso de balanza como «pesado»');
select pg_temp.verificar((select kg = 5000 and peso_origen = 'nominal' from public.eventos_turno where turno_id = :'t2' and presentacion = 'saco_50'),
  'los sacos quedan con su peso nominal');
select public.calcular_balance_planta(:'lc', array[:'t2'::uuid], 'turno') as b0 \gset
select pg_temp.verificar((:'b0'::jsonb -> 'avisos') @> '[{"tipo":"peso_nominal"}]', 'sin muestra, el balance avisa el peso nominal');
select pg_temp.verificar((select x ->> 'origen' = 'nominal' from jsonb_array_elements(:'b0'::jsonb -> 'envasado') x where x ->> 'presentacion' = 'saco_50'),
  'sacos sin muestra: origen «nominal»');

-- Muestra de 5 sacos
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_muestra_sacos('%s', '{"uid":"%s","presentacion":"saco_50","pesos":[50,50,50,50]}')$$,
  :'t2', gen_random_uuid())) = 'Escriba el peso de los 5 sacos.', 'la muestra pide 5 pesos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_muestra_sacos('%s', '{"uid":"%s","presentacion":"saco_50","pesos":[50,50,50,50,70]}')$$,
  :'t2', gen_random_uuid())) like 'Revise los pesos%', 'un saco de 70 kg en la muestra se rechaza');
select public.registrar_muestra_sacos(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'presentacion', 'saco_50',
  'pesos', jsonb_build_array(50.6, 50.2, 50.4, 50.3, 50.5))) ->> 'promedio' as prom \gset
select pg_temp.verificar(:'prom'::numeric = 50.40, 'promedio de la muestra: 50,4 kg');

-- 3 · Producto en proceso
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_en_proceso('%s', 'cierre', '[{"etapa_id":"%s","kg":10}]')$$, :'t2', :'e_otra'))
  = 'Esa etapa no es de esta línea.', 'el producto en proceso es de etapas de la línea');
select public.guardar_en_proceso(:'t2', 'cierre', jsonb_build_array(jsonb_build_object('etapa_id', :'e_ext', 'kg', 150),
  jsonb_build_object('etapa_id', :'e_sal', 'kg', 50))) ->> 'total_kg' as tot \gset
select pg_temp.verificar(:'tot'::numeric = 200, 'en proceso al cerrar: 200 kg');
reset role;

select public.calcular_balance_planta(:'lc', array[:'t2'::uuid], 'turno') as b \gset
select pg_temp.verificar((:'b'::jsonb -> 'proceso' ->> 'inicio_kg')::numeric = 300, 'al abrir toma lo que dejó el turno anterior (300 kg)');
select pg_temp.verificar((:'b'::jsonb -> 'proceso' ->> 'fin_kg')::numeric = 200, 'al cerrar quedan 200 kg');
select pg_temp.verificar((:'b'::jsonb -> 'proceso' ->> 'disponible_kg')::numeric = 10100, 'disponible: 10.000 + 300 − 200');
select pg_temp.verificar((:'b'::jsonb ->> 'envasado_kg')::numeric = 7430, 'envasado con peso real: 5.040 de sacos + 2.390 de big bags');
select pg_temp.verificar((select x ->> 'origen' = 'estimado' and (x ->> 'muestra_kg')::numeric = 50.40
                            from jsonb_array_elements(:'b'::jsonb -> 'envasado') x where x ->> 'presentacion' = 'saco_50'),
  'sacos corregidos por la muestra: origen «estimado»');
select pg_temp.verificar((select x ->> 'origen' = 'pesado' from jsonb_array_elements(:'b'::jsonb -> 'envasado') x where x ->> 'presentacion' = 'big_bag_1200'),
  'big bag con balanza: origen «pesado»');
select pg_temp.verificar(not ((:'b'::jsonb -> 'avisos') @> '[{"tipo":"peso_nominal"}]'), 'con muestra y balanza ya no hay aviso de peso nominal');
select pg_temp.verificar(abs((:'b'::jsonb ->> 'diferencia_ms_kg')::numeric - (10100 * 0.88 - 7430 * 0.92)) < 0.2, 'diferencia en materia seca sobre lo disponible');

-- 7 · Rendimiento en tres cifras
select pg_temp.verificar((:'b'::jsonb -> 'rendimiento' ->> 'kg_t')::numeric = 743, 'producto por tonelada de soya: 743 kg/t');
select pg_temp.verificar((:'b'::jsonb -> 'rendimiento' ->> 'ms_pct')::numeric = round(7430 * 0.92 / (10100 * 0.88) * 100, 1), 'rendimiento en materia seca');
select pg_temp.verificar((:'b'::jsonb -> 'rendimiento' ->> 'teorico_pct') is null, 'sin teórico, no hay % del teórico');

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_teorico_producto('%s', 950)$$, :'prod')) like 'Solo producción%', 'comercial no cambia el teórico');
select pg_temp.verificar(pg_temp.error_de(format($$select public.balance_oficial('%s', '%s', 'dia')$$, :'lc', :'f_actual')) like 'El balance de planta lo ven%', 'comercial no ve el balance oficial');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_teorico_producto('%s', 50)$$, :'prod')) like 'El rendimiento teórico va%', 'un teórico de 50 kg/t se rechaza');
select public.guardar_teorico_producto(:'prod', 950);
select pg_temp.verificar((public.balance_turno(:'t2') -> 'rendimiento' ->> 'teorico_pct')::numeric = 78.2, '743 de 950 kg/t: 78,2 % del teórico');

-- Al abrir anotado a mano reemplaza lo que dejó el turno anterior.
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_en_proceso(:'t2', 'apertura', jsonb_build_array(jsonb_build_object('etapa_id', :'e_ext', 'kg', 500)));
reset role;
select pg_temp.verificar((public.calcular_balance_planta(:'lc', array[:'t2'::uuid], 'turno') -> 'proceso' ->> 'inicio_kg')::numeric = 500,
  'lo anotado al abrir manda sobre lo del turno anterior');

-- Balance oficial del día y de la semana
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.balance_oficial(:'lc', :'f_actual', 'dia') as dia \gset
select pg_temp.verificar(jsonb_array_length(:'dia'::jsonb -> 'turnos') = 2 and :'dia'::jsonb -> 'balance' ->> 'periodo' = 'dia', 'el día trae sus 2 turnos y el balance del día');
select pg_temp.verificar((:'dia'::jsonb -> 'balance' -> 'proceso' ->> 'inicio_registrado')::boolean = false
                         and (:'dia'::jsonb -> 'balance' -> 'proceso' ->> 'fin_kg')::numeric = 200,
  'el día empieza en el primer turno (sin dato al abrir) y termina con lo que dejó el último');
select pg_temp.verificar((select (x ->> 'envasado_kg')::numeric = 7430 from jsonb_array_elements(:'dia'::jsonb -> 'turnos') x where x ->> 'id' = :'t2'),
  'cada turno del día trae su envasado');
select public.balance_oficial(:'lc', :'f_actual', 'semana') as sem \gset
select pg_temp.verificar(jsonb_array_length(:'sem'::jsonb -> 'dias') = 7 and extract(isodow from (:'sem'::jsonb ->> 'desde')::date) = 1,
  'la semana va de lunes a domingo');
select pg_temp.verificar((select (x ->> 'turnos')::integer = 2 from jsonb_array_elements(:'sem'::jsonb -> 'dias') x where x ->> 'fecha' = :'f_actual'),
  'el día de hoy aparece en la semana con 2 turnos');
select pg_temp.verificar((:'sem'::jsonb -> 'balance' ->> 'periodo') = 'semana' or (:'sem'::jsonb -> 'excluidos') @> to_jsonb(:'f_actual'::text),
  'el día cuenta en la semana o queda nombrado como excluido');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.balance_oficial(uuid, date, text)', 'execute'), 'anon no ve el balance oficial');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.envasado_balance(uuid[])', 'execute'), 'el cálculo del envasado es interno');

create table public._prueba_t1b as select :'t2'::uuid as turno;
