-- Jefe de turno · J3: borrador de mermas por turno, pesaje del día (quién pesó) y reparto por el borrador.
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

insert into auth.users (email) values ('tab544@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro544@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger544@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('adm544@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
select valor as desde_antes from public.configuracion where clave = 'jefe_turno_j3_desde' \gset
update public.configuracion set valor = to_jsonb(to_char(:'ayer'::date, 'YYYY-MM-DD')) where clave = 'jefe_turno_j3_desde';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 544', 'terminado', 'YJ', true, 90) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('soya_jtres_prueba', 'Soya J3 544', 544, false, :'prod', 'dia', :'ayer'::date - 5) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id)
values ('otra_jtres_prueba', 'Otra 544', 545, false, :'prod') returning id as otra \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M544', '03:00', '11:00', 1, :'lin'), ('T544', '11:00', '19:00', 2, :'lin'), ('N544', '19:00', '03:00', 3, :'lin');
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-544', 'Silo soya 544', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-544-A', :'ayer'::date - 9, 'granel', 'liberado', 90000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'recepcion', 90000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YJ-544', :'ayer', 'saco_50', 'liberado', 40000, 800) returning id as lote \gset
-- Motivos propios de la línea: uno aprovechado (big bag) y uno de descarte (bolsas); otro de otra línea.
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id, lineas)
select 'merma', 'Partido 544', 'his_ext', 1, silo_id, producto_id, array[:'lin'::uuid] from public.motivos_planta where nombre = 'Grano partido'
returning id as partido \gset
insert into public.motivos_planta (tipo, nombre, destino, orden, lineas) values ('merma', 'Granillo 544', 'descarte', 2, array[:'lin'::uuid]) returning id as granillo \gset
insert into public.motivos_planta (tipo, nombre, destino, orden, lineas) values ('merma', 'Ajena 544', 'descarte', 3, array[:'otra'::uuid]) returning id as ajena \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe de día 544', '5441', true) as jefe \gset
reset role;
-- Personal: quien pesa (sin cuenta) y el jefe de día (su trabajador lleva su PIN).
insert into public.trabajadores (nombre, linea_id) values ('Pesador 544', :'lin') returning id as w1 \gset
insert into public.trabajadores (nombre, linea_id, jefe_turno_id) values ('Jefe de día 544', :'lin', :'jefe') returning id as w2 \gset

-- Tres turnos de ayer, cerrados, con envasado 10.000 / 8.000 / 12.000 kg.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer', p.id, :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', p.hora_inicio, p.hora_fin
  from public.turnos_plantilla p where p.linea_id = :'lin';
select id as tm from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'M544') \gset
select id as tt from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'T544') \gset
select id as tn from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'N544') \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tm', gen_random_uuid(), 'envasado', 10000, :'prod', 'saco_50', 200, :'lote', :'jefe', :'tab'),
  (:'tt', gen_random_uuid(), 'envasado', 8000, :'prod', 'saco_50', 160, :'lote', :'jefe', :'tab'),
  (:'tn', gen_random_uuid(), 'envasado', 12000, :'prod', 'saco_50', 240, :'lote', :'jefe', :'tab');
set session_replication_role = origin;

-- 1. El cierre del turno pide el borrador (línea por día, desde la fecha de J3).
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select x ->> 'ok' = 'false' and x ->> 'bloquea' = 'true' from jsonb_array_elements(public.controles_cierre_turno(:'tn') -> 'items') x where x ->> 'clave' = 'borrador_mermas'),
  'sin borrador, el control del cierre lo marca y bloquea');
select pg_temp.verificar(public.controles_cierre_turno(:'tn') -> 'bloqueos' ? 'Falta el borrador de mermas', 'el borrador aparece entre lo que falta para cerrar');
select pg_temp.verificar((public.borrador_mermas_turno(:'tn') ->> 'aplica')::boolean and (public.borrador_mermas_turno(:'tn') ->> 'editable')::boolean,
  'el borrador aplica y se puede editar');
select pg_temp.verificar((select string_agg(x ->> 'nombre' || ':' || (x ->> 'unidad'), ',') from jsonb_array_elements(public.borrador_mermas_turno(:'tn') -> 'motivos') x
                           where x ->> 'nombre' like '%544') = 'Partido 544:big_bag,Granillo 544:bolsa',
  'motivos de la línea: lo aprovechado en big bag (primero) y el descarte en bolsas; el de otra línea no aparece');

-- 2. Validaciones del borrador.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_borrador_mermas(%L, %L)', :'tm',
  jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'cantidad', 0.3)))) like '%por cuartos%', 'big bag solo en cuartos');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_borrador_mermas(%L, %L)', :'tm',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'cantidad', 2.5)))) like '%bolsas enteras%', 'bolsas enteras');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_borrador_mermas(%L, %L)', :'tm',
  jsonb_build_array(jsonb_build_object('motivo_id', :'ajena', 'cantidad', 1)))) like '%no es de esta línea%', 'un motivo de otra línea no');

-- 3. Borradores de los tres jefes: Partido 1½ / 1¾ / 2 big bag; Granillo 8 / 9 / 12 bolsas.
select public.guardar_borrador_mermas(:'tm', jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'cantidad', 1.5), jsonb_build_object('motivo_id', :'granillo', 'cantidad', 8)));
select public.guardar_borrador_mermas(:'tt', jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'cantidad', 1.75), jsonb_build_object('motivo_id', :'granillo', 'cantidad', 9)));
select public.guardar_borrador_mermas(:'tn', jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'cantidad', 2), jsonb_build_object('motivo_id', :'granillo', 'cantidad', 12)));
select pg_temp.verificar((select x ->> 'ok' = 'true' from jsonb_array_elements(public.controles_cierre_turno(:'tn') -> 'items') x where x ->> 'clave' = 'borrador_mermas')
  and jsonb_array_length(public.controles_cierre_turno(:'tn') -> 'bloqueos') = 0, 'con el borrador anotado ya no bloquea');
select pg_temp.verificar((select count(*) from public.mermas_borrador_turno where turno_id = :'tn') = jsonb_array_length(public.borrador_mermas_turno(:'tn') -> 'motivos'),
  'se guardan todos los motivos de la línea (los no anotados en 0)');
select pg_temp.verificar((public.borrador_mermas_dia(:'lin', :'ayer') -> 'turnos' -> 1 -> 'cantidades' ->> :'partido')::numeric = 1.75, 'el día muestra el borrador de cada turno');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.mermas_borrador_turno (turno_id, motivo_id, unidad, cantidad) values (%L, %L, %L, 1)', :'tm', :'ajena', 'bolsa')) is not null,
  'la tabla no se escribe directo');
reset role;

-- 4. Cierre del día: pide quién pesó; reparte cada peso por el borrador.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid())', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'kg', 5297)), :'jefe', '5441')) like 'Elija quién pesó%', 'sin quién pesó no se registra');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid(), null, %L)', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'kg', 5297)), :'jefe', '5441',
  jsonb_build_object('pesado_por', :'w1', 'pesado_en', now() + interval '1 day'))) like '%no puede ser futura%', 'la hora del pesaje no es futura');
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(
  jsonb_build_object('motivo_id', :'partido', 'kg', 5297), jsonb_build_object('motivo_id', :'granillo', 'kg', 788.9)),
  :'jefe', '5441', null, gen_random_uuid(), null, jsonb_build_object('pesado_por', :'w1', 'pesado_en', now() - interval '1 hour')) as r1 \gset
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and :'r1'::jsonb ->> 'reparto_por' = 'borrador' and not (:'r1'::jsonb ->> 'misma_persona_pesaje')::boolean,
  'registrado: reparto por borrador, pesó otra persona');
select :'r1'::jsonb ->> 'cierre_id' as c1 \gset
reset role;
select pg_temp.verificar((select pesado_por = :'w1' and pesado_en is not null and not misma_persona_pesaje and reparto_por = 'borrador' from public.cierres_dia_planta where id = :'c1'),
  'el cierre guarda quién pesó, la hora y el reparto');
select pg_temp.verificar((select array_agg(e.kg order by t.hora_inicio) = '{1513.4,1765.7,2017.9}' from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                           where e.cierre_dia_id = :'c1' and e.tipo = 'merma' and e.motivo_id = :'partido'), 'Partido 5.297 kg repartido 1½ : 1¾ : 2 big bag');
select pg_temp.verificar((select array_agg(e.kg order by t.hora_inicio) = '{217.6,244.8,326.5}' from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                           where e.cierre_dia_id = :'c1' and e.tipo = 'merma' and e.motivo_id = :'granillo'), 'Granillo 788,9 kg repartido 8 : 9 : 12 bolsas');
select pg_temp.verificar((select bool_and(e.nota = 'Cierre del día (repartido por borrador)') from public.eventos_turno e where e.cierre_dia_id = :'c1' and e.tipo = 'merma'),
  'las mermas dicen que se repartieron por el borrador');
select pg_temp.verificar((select array_agg(e.kg order by t.hora_inicio) = '{11731.0,10010.5,14344.4}' from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                           where e.cierre_dia_id = :'c1' and e.tipo = 'consumo'), 'la soya de cada turno = su envasado + su merma');
select pg_temp.verificar((select sum(kg) = 36085.9 from public.eventos_turno where cierre_dia_id = :'c1' and tipo = 'consumo'), 'el reparto de la soya suma la salida del día');
select pg_temp.verificar((select (m -> 'reparto' -> 0 ->> 'cantidad')::numeric = 1.5 and m ->> 'unidad' = 'big_bag' from public.cierres_dia_planta c, jsonb_array_elements(c.mermas) m
                           where c.id = :'c1' and m ->> 'motivo_id' = :'partido'), 'el cierre guarda la cantidad del borrador junto al kg de cada turno');
select pg_temp.verificar((select (x ->> 'merma_kg')::numeric = 1731.0 from public.cierres_dia_planta c, jsonb_array_elements(c.turnos) x where c.id = :'c1' and x ->> 'turno_id' = :'tm'),
  'el resumen de turnos guarda la merma de cada uno');

-- 5. Con el cierre registrado, el borrador ya no cambia.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_borrador_mermas(%L, %L)', :'tm', '[]')) like 'El cierre del día ya está registrado%', 'borrador cerrado tras el cierre del día');
select pg_temp.verificar(not (public.borrador_mermas_turno(:'tm') ->> 'editable')::boolean, 'ya no se muestra editable');
reset role;

-- 6. Gerencia no aprueba un día que pesó otra persona; producción sí.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_cierre_dia(%L)', :'c1')) like 'Gerencia aprueba solo%', 'gerencia no aprueba si pesó otra persona');
reset role;

-- 7. Si un turno no dejó borrador, todo el día se reparte por lo envasado (señalado).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_cierre_dia(:'c1', 'Prueba de reparto');
reset role;
update public.turnos_planta set borrador_mermas_en = null where id = :'tt';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'kg', 3000)),
  :'jefe', '5441', null, gen_random_uuid(), null, jsonb_build_object('pesado_por', :'w1', 'pesado_en', now() - interval '1 hour')) as r2 \gset
select :'r2'::jsonb ->> 'cierre_id' as c2 \gset
reset role;
select pg_temp.verificar(:'r2'::jsonb ->> 'reparto_por' = 'envasado', 'un turno sin borrador: el día va por lo envasado');
select pg_temp.verificar((select array_agg(e.kg order by t.hora_inicio) = '{1000.0,800.0,1200.0}' from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                           where e.cierre_dia_id = :'c2' and e.tipo = 'merma'), 'Partido 3.000 kg repartido por lo envasado (10 : 8 : 12)');

-- 8. Pesó y registra la misma persona (firma con su PIN): lo aprueba gerencia, no producción.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_cierre_dia(:'c2', 'Prueba de misma persona');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'partido', 'kg', 3000)),
  :'jefe', '5441', null, gen_random_uuid(), null, jsonb_build_object('pesado_por', :'w2', 'pesado_en', now() - interval '1 hour')) as r3 \gset
select :'r3'::jsonb ->> 'cierre_id' as c3 \gset
reset role;
select pg_temp.verificar((:'r3'::jsonb ->> 'misma_persona_pesaje')::boolean, 'firma con el PIN de quien pesó: queda marcado');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_cierre_dia(%L)', :'c3')) like 'Pesó y registró la misma persona%', 'producción no lo aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_cierre_dia(:'c3');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'ger' from public.cierres_dia_planta where id = :'c3'), 'gerencia lo aprueba');

-- 9. Antes de J3 el pesaje no se pide (fechas anteriores a jefe_turno_j3_desde).
reset role;
select pg_temp.verificar((public.borrador_mermas_dia(:'lin', :'ayer'::date - 2) ->> 'aplica')::boolean = false, 'días anteriores a J3: sin borrador');

-- Se deja la configuración como estaba (los datos de prueba quedan, como en 444).
update public.configuracion set valor = :'desde_antes'::jsonb where clave = 'jefe_turno_j3_desde';
