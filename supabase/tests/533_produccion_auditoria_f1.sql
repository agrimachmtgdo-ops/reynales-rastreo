-- Auditoría del módulo de producción (17-dic) · Fase 1: el turno tardío no termina la corrección ni se aprueba sin las
-- horas de cada extrusora y el peso real de cada aditivo; el cierre del día solo saca soya del silo de la línea.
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
  return '';
exception when others then return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;
grant execute on function pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm533@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab533@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select coalesce((select activo from public.controles_produccion where clave = 'cierre_con_datos_reales'), false) as control_antes \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 533', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 533', 'materia_prima', 'SY') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 533', 'materia_prima', 'AY') returning id as padit \gset
create temp table his_activos_533 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_533);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 533', '5331', true) as jefe \gset
reset role;

insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_auditoria_fase_uno', 'Harina 533', 533, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 533', 1000) returning id as ea \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('HY-533', 'Harina 533', 200000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre) values ('SY-533', 'Soya 533') returning id as ssy \gset
insert into public.silos (codigo, nombre) values ('SX-533', 'Otra soya 533') returning id as sotro \gset
insert into public.silos (codigo, nombre, producto_id) values ('AY-533', 'Aditivo 533', :'padit') returning id as sad \gset
update public.lineas_planta set silo_llenado_id = :'ya', silo_materia_prima_id = :'ssy', silos_aditivos = array[:'sad'::uuid] where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SY-533-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Y533', '06:00', '18:00', 1, :'lin') returning id as pl \gset

-- Turno cargado tarde: con el interruptor apagado cierra como antes y queda en corrección.
update public.controles_produccion set activo = false where clave = 'cierre_con_datos_reales';
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
values (:'lin', current_date - 1, :'pl', :'jefe', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz',
        'abierto', :'tab', '06:00', '18:00', true) returning id as t1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '5331', null, '[]'::jsonb) ->> 'estado' as c1 \gset
reset role;
update public.turnos_planta set correccion_hasta = now() + interval '2 hours' where id = :'t1';
select pg_temp.verificar(:'c1' = 'ok' and (select estado = 'cerrado' from public.turnos_planta where id = :'t1'),
  'con el interruptor apagado el turno tardío cierra como antes');

-- 1. Interruptor encendido: sin horas no termina la corrección ni se aprueba.
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';
set role authenticated;
select pg_temp.error_de(format('select public.terminar_correccion(%L)', :'t1')) as e1 \gset
reset role;
select pg_temp.verificar(:'e1' like 'Falta anotar las horas efectivas de Extrusora 533 antes de terminar la corrección%',
  'sin horas anotadas el turno tardío no termina la corrección');
select pg_temp.error_de(format('update public.turnos_planta set estado = %L where id = %L', 'aprobado', :'t1')) as e2 \gset
select pg_temp.verificar(:'e2' like 'Falta anotar las horas efectivas de Extrusora 533 antes de aprobar el turno%',
  'sin horas anotadas el turno no se aprueba');

-- 2. Con horas pero sin el aditivo pesado: tampoco.
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t1', jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '6'))) as r2 \gset
select pg_temp.error_de(format('select public.terminar_correccion(%L)', :'t1')) as e3 \gset
reset role;
select pg_temp.verificar(:'e3' like 'Falta el peso real de Aditivo 533 (AY-533) antes de terminar la corrección%',
  'sin el peso del aditivo el turno tardío no termina la corrección');

-- 3. Con horas y aditivo pesado termina la corrección.
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase) values (:'t1', gen_random_uuid(), 'consumo', 250, :'sad', 'aditivo');
set role authenticated;
select public.terminar_correccion(:'t1');
reset role;
select pg_temp.verificar((select correccion_hasta <= now() from public.turnos_planta where id = :'t1'),
  'con horas y aditivo anotados el turno termina la corrección');

-- 4. Cierre del día: la soya solo sale del silo de la línea.
select pg_temp.error_de(format(
  'insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, salida_kg) values (gen_random_uuid(), %L, current_date - 1, %L, %L, 100, 100)',
  :'lin', :'sotro', :'jefe')) as e4 \gset
select pg_temp.verificar(:'e4' like 'La soya de esta línea sale del silo SY-533, no del SX-533%',
  'el cierre del día no saca soya de otro silo');
do $$
declare v_msg text;
begin
  begin
    insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, salida_kg)
    select gen_random_uuid(), l.id, current_date - 1, l.silo_materia_prima_id, (select id from public.jefes_turno where nombre = 'Jefe 533'), 100, 100
      from public.lineas_planta l where l.codigo = 'harina_auditoria_fase_uno';
    raise exception 'insertado';
  exception when others then v_msg := sqlerrm;
  end;
  if v_msg is distinct from 'insertado' then raise exception 'FALLÓ: el cierre con el silo de la línea debía pasar (%)', v_msg; end if;
  raise notice 'ok - el cierre del día con el silo de la línea pasa';
end $$;

select pg_temp.verificar(not has_function_privilege('anon', 'public.exigir_datos_reales_turno(uuid, text)', 'execute'),
  'anon no ejecuta exigir_datos_reales_turno');

update public.controles_produccion set activo = :'control_antes'::boolean where clave = 'cierre_con_datos_reales';
update public.motivos_planta set activo = true where id in (select id from his_activos_533);
select set_config('request.jwt.claims', '', false) \gset
