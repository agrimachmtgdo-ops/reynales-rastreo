-- «Aprobación excepcional de turno histórico» (Gerencia, 23-dic-2026): resuelve solo las horas que nunca se
-- registraron; no toca existencias, lotes ni movimientos. Todo se deshace al final. Datos inventados.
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
-- Todas las existencias de la planta y toda la tesorería: nada de esto puede moverse al aprobar.
create function pg_temp.todo() returns jsonb language sql as $$
  select jsonb_build_object(
    'movimientos', (select count(*) || '/' || coalesce(sum(kg), 0) from public.movimientos_lote),
    'eventos', (select count(*) || '/' || coalesce(sum(kg), 0) from public.eventos_turno),
    'lotes', (select md5(string_agg(id::text || estado || coalesce(saldo_kg, 0) || coalesce(silo_id::text, ''), ',' order by id)) from public.lotes_producidos),
    'horas', (select count(*) from public.horas_efectivas_turno),
    'cxc', (select count(*) from public.cxc_abonos), 'tesoreria', (select count(*) from public.tesoreria_movimientos), 'libro', (select count(*) from public.erp_libro),
    'reservas', (select count(*) from public.exi_reservas))
$$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (email) values ('ger588@ficticio.test') returning id as ger \gset
insert into auth.users (email) values ('pro588@ficticio.test') returning id as pro \gset
insert into auth.users (email) values ('tab588@ficticio.test') returning id as tab \gset
insert into auth.users (email) values ('con588@ficticio.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{gerencia}', nombre = 'Gerencia 588' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'con';
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora');

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 588', 'terminado', 'HX', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 588', 'materia_prima', 'SX') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 588', 'materia_prima', 'AX') returning id as padit \gset
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 588', 'x') returning id as jefe \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_excepcional', 'Harina 588', 588, false, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 588', 1000, 100) returning id as ea \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('HX-588', 'Harina 588', 200000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre) values ('SX-588', 'Soya 588') returning id as ssy \gset
insert into public.silos (codigo, nombre, producto_id) values ('AX-588', 'Aditivo 588', :'padit') returning id as sad \gset
update public.lineas_planta set silo_llenado_id = :'ya', silo_materia_prima_id = :'ssy', silos_aditivos = array[:'sad'::uuid] where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SX-588-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('X588', '06:00', '18:00', 1, :'lin') returning id as pl \gset
update public.controles_produccion set activo = false where clave = 'cierre_con_datos_reales';

-- Tres turnos cargados tarde: h1 y h2 «históricos» sin horas; n1, uno actual, también sin horas.
create temp table turnos588 as
with nuevo as (
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, registro_tardio, correccion_hasta)
  select :'lin', current_date - d, :'pl', :'jefe', ((current_date - d) + time '06:00') at time zone 'America/La_Paz', 'cerrado',
         ((current_date - d) + time '18:00') at time zone 'America/La_Paz', :'jefe', :'tab', '06:00', '18:00', true, now() + interval '2 hours'
    from unnest(array[7, 6, 1]) d returning id, fecha)
select id, fecha from nuevo;
grant select on turnos588 to authenticated;
select id as h1 from turnos588 where fecha = current_date - 7 \gset
select id as h2 from turnos588 where fecha = current_date - 6 \gset
select id as n1 from turnos588 where fecha = current_date - 1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase) select id, gen_random_uuid(), 'consumo', 300, :'sad', 'aditivo' from turnos588 where id <> :'h2';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select count(public.asentar_estimado(id)) from turnos588 \gset
reset role;
update public.turnos_planta set correccion_hasta = null where id in (select id from turnos588);
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';
insert into public.turnos_historicos_susceptibles (turno_id, equipos)
select id, jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'nombre', 'Extrusora 588')) from turnos588 where id <> :'n1';
select pg_temp.verificar((select count(*) = 3 from public.eventos_turno where tipo = 'llenado' and turno_id in (select id from turnos588) and kg = 12000),
  'preparación: los tres turnos ya tienen su producción asentada');

-- 1. Sin excepción, nada cambia: las horas se siguen exigiendo.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'h1', 'Motivo cualquiera')) like 'Falta anotar las horas%', 'la aprobación normal sigue pidiendo las horas');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'h1', 'No existe registro histórico de horas')) like 'Solo Gerencia%', 'producción no aprueba por excepción');
select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'h1', 'No existe registro histórico de horas')) like 'Solo Gerencia%', 'otro cargo con perfil de gerencia tampoco');

-- 2. Alcance y requisitos.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'n1', 'No existe registro histórico de horas')) like 'Este turno no está entre%', 'un turno actual no admite la excepción');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.turnos_historicos_susceptibles values (%L, %L)', :'n1', '[]')) like 'permission denied%', 'nadie amplía la lista desde la aplicación');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'h1', 'corto')) like 'Escriba el motivo%', 'el motivo es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'h2', 'No existe registro histórico de horas')) like 'La excepción resuelve solo las horas. Falta resolver: Aditivos pesados%',
  'si falta otro dato (aditivos), la excepción no lo tapa');
select public.turno_excepcion_ver(:'h1') as v \gset
select pg_temp.verificar((:'v'::jsonb ->> 'puede')::boolean and :'v'::jsonb #> '{equipos,0,horas}' = 'null'::jsonb and :'v'::jsonb #>> '{equipos,0,dato}' = 'Sin registro histórico',
  'la vista previa muestra las horas como «Sin registro histórico», nulas');
select pg_temp.verificar(not (public.turno_excepcion_ver(:'n1') ->> 'susceptible')::boolean, 'la vista previa no se ofrece en otros turnos');
reset role;

-- 3. Aprobar: nada se mueve.
select pg_temp.todo() as antes \gset
select public.turno_integridad(:'h1') as iantes \gset
select estado as lote_antes from public.lotes_producidos where id = (select lote_id from public.movimientos_lote where evento_turno_id = (select id from public.eventos_turno where turno_id = :'h1' and tipo = 'llenado') limit 1) \gset
set role authenticated;
select public.aprobar_turno_excepcional(:'h1', 'Primeros días de operación: no existe registro de horas', 'Nota de Gerencia del 23/12') as r \gset
reset role;
select pg_temp.verificar(pg_temp.todo() = :'antes'::jsonb, 'aprobar no crea ni cambia movimientos, registros, lotes, reservas ni dinero en toda la base');
select pg_temp.verificar(public.turno_integridad(:'h1') = :'iantes'::jsonb, 'producción, consumo, merma, lotes y silos del turno quedan iguales');
select pg_temp.verificar((select estado from public.lotes_producidos where id = (select lote_id from public.movimientos_lote where evento_turno_id = (select id from public.eventos_turno where turno_id = :'h1' and tipo = 'llenado') limit 1)) = :'lote_antes',
  'el lote conserva su estado de Calidad');
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'ger' and motivo_aprobacion like 'Primeros días%' from public.turnos_planta where id = :'h1')
  and (select count(*) = 1 from public.turnos_historial where turno_id = :'h1' and accion = 'aprobado_excepcional' and motivo like 'Horas sin registro histórico.%' and usuario_id = :'ger'),
  'queda aprobado excepcionalmente, con usuario, fecha y motivo');
select pg_temp.verificar(not exists (select 1 from public.horas_efectivas_turno where turno_id = :'h1')
  and (select equipos #> '{0,horas}' = 'null'::jsonb and respaldo is not null from public.aprobaciones_excepcionales_turno where turno_id = :'h1'), 'no se inventaron horas ni ceros');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno_excepcional(%L, %L)', :'h1', 'No existe registro histórico de horas')) like 'El turno ya está aprobado%', 'no se aprueba dos veces');
reset role;
select pg_temp.verificar(pg_temp.error_de('update public.aprobaciones_excepcionales_turno set motivo = ''otro motivo distinto, largo''') like '%no se modifica%'
  and pg_temp.error_de('delete from public.aprobaciones_excepcionales_turno') like '%no se borra%', 'la excepción no se edita ni se borra');

-- 4. Indicadores: el turno sale de los que dependen de las horas y conserva los demás.
update public.controles_produccion set activo = false where clave = 'cierre_con_datos_reales';
select pg_temp.verificar(public.oee_turnos(array[:'h1'::uuid]) is null and public.oee_turnos_todos(array[:'h1'::uuid]) is not null, 'no entra en el OEE; los controles lo siguen calculando');
select pg_temp.verificar((public.oee_turnos(array[:'h1', :'n1']::uuid[]) ->> 'turnos')::int = 1, 'en un período, el OEE cuenta solo el turno con horas');
select pg_temp.verificar(public.energia_turno_interna(:'h1') -> 'kwh' = 'null'::jsonb and (public.energia_turno_interna(:'n1') ->> 'kwh')::numeric > 0, 'su energía queda sin dato, no en cero');
select public.calcular_balance_planta(:'lin', array[:'h1'::uuid], 'turno') as b \gset
select pg_temp.verificar(:'b'::jsonb -> 'kwh_t' = 'null'::jsonb and (:'b'::jsonb ->> 'llenado_kg')::numeric = 12000 and (:'b'::jsonb ->> 'turnos_sin_horas')::int = 1, 'el balance conserva los kilos y deja vacío el kWh por tonelada');
select public.datos_costo_turnos(array[:'h1', :'n1']::uuid[]) as d \gset
select pg_temp.verificar((:'d'::jsonb ->> 'salida_kg')::numeric = 24000 and (:'d'::jsonb ->> 'kg_h_efectivo')::numeric = 1000 and (:'d'::jsonb ->> 'turnos_sin_horas')::int = 1,
  'el costo suma los kilos de los dos y calcula kg/h solo con el que tiene horas');
select public.resumen_produccion_linea(:'lin', current_date - 7, current_date - 1) as z \gset
select pg_temp.verificar((:'z'::jsonb ->> 'llenado_kg')::numeric = 36000 and (:'z'::jsonb #>> '{horas,horario_h}')::numeric = 24 and (:'z'::jsonb ->> 'turnos_sin_horas')::int = 1,
  'el resumen conserva la producción y cuenta horas solo de dos turnos');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select x -> 'marcha_h' = 'null'::jsonb and x ->> 'fuente' = 'desconocido' and x -> 'disponibilidad_pct' = 'null'::jsonb
  from jsonb_array_elements(public.turnos_produccion(current_date - 7, current_date - 1, :'lin')) x where x ->> 'id' = :'h1'), 'el reporte por turno dice «desconocido»');
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where jsonb_array_length(x -> 'excepciones') = 1) = 1 from jsonb_array_elements(public.turnos_excepcionales()) x where x ->> 'linea' = 'Harina 588'),
  'la lista muestra los turnos identificados y sus excepciones');
reset role;

-- 5. Si el administrador corrige el turno, la excepción se revierte y las horas vuelven a pedirse.
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';
update public.turnos_planta set estado = 'cerrado', aprobado_por = null, aprobado_en = null where id = :'h1';
select pg_temp.verificar((select estado = 'revertida' and revertido_en is not null from public.aprobaciones_excepcionales_turno where turno_id = :'h1')
  and jsonb_array_length(public.faltantes_cierre_turno(:'h1') -> 'horas') = 1 and pg_temp.todo() = :'antes'::jsonb, 'revertir devuelve el requisito de horas y tampoco mueve existencias');
rollback;
