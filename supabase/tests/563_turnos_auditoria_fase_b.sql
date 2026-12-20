-- Auditoría del módulo de turnos (19-dic) · Fase B: el turno atrasado lleva fecha y no se cruza con otro; terminar la
-- corrección y aprobar piden los controles del cierre (desde la fecha de la fase B); el consumo sale de los silos de la
-- línea y el aditivo se registra con su peso real aunque pase el saldo.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm563@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
select (now() at time zone 'America/La_Paz')::date as hoy \gset
select (select valor from public.configuracion where clave = 'turnos_fase_b_desde') as desde_antes \gset
select pg_temp.verificar(:'desde_antes'::jsonb #>> '{}' = :'hoy', 'la fase B rige desde el día de la migración');

insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 563', 'materia_prima', 'SQ') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 563', 'materia_prima', 'AQ') returning id as padit \gset
insert into public.lineas_planta (codigo, nombre, orden) values ('soya_auditoria_fase_b', 'Línea 563', 563) returning id as lin \gset
insert into public.silos (codigo, nombre) values ('SM-563', 'Soya de la línea') returning id as smp \gset
insert into public.silos (codigo, nombre) values ('SO-563', 'Soya de otra línea') returning id as sotro \gset
insert into public.silos (codigo, nombre, producto_id) values ('AD-563', 'Aditivo de la línea', :'padit') returning id as sad \gset
insert into public.silos (codigo, nombre, producto_id) values ('AX-563', 'Aditivo de otra línea', :'padit') returning id as sax \gset
insert into public.silos (codigo, nombre, producto_id) values ('AE-563', 'Aditivo vacío', :'padit') returning id as sae \gset
update public.lineas_planta set silo_materia_prima_id = :'smp', silos_aditivos = array[:'sad', :'sae']::uuid[] where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'psoya', 'SQ-563-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 5000, :'smp'),
  (:'psoya', 'SQ-563-B', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 5000, :'sotro'),
  (:'padit', 'AQ-563-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'aditivo', 10, :'sad'),
  (:'padit', 'AQ-563-X', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'aditivo', 10, :'sax');
insert into public.movimientos_lote (lote_id, tipo, kg)
select id, 'inventario_inicial', kg_producidos from public.lotes_producidos where codigo like '%Q-563-%';
select id as lad from public.lotes_producidos where codigo = 'AQ-563-A' \gset

-- Dos plantillas activas (no se pisan); las que se cruzan se activan después, como al cambiar de juego de turnos.
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('A563', '06:00', '18:00', 1, :'lin'), ('C563', '18:00', '06:00', 2, :'lin');
select id as pa from public.turnos_plantilla where nombre = 'A563' \gset
select id as pc from public.turnos_plantilla where nombre = 'C563' \gset
select to_char((now() at time zone 'America/La_Paz') - interval '3 hours', 'HH24:MI') as ini_e,
       to_char((now() at time zone 'America/La_Paz') + interval '5 hours', 'HH24:MI') as fin_e,
       ((now() at time zone 'America/La_Paz') - interval '3 hours')::date as fecha_e \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 563', '5631', true) as jefe \gset
select public.guardar_trabajador(null, 'Jefe Cinco 563', null, null, 'planta', :'lin', 'Jefe de turno', 'jefe_turno', 'planta', null, true, null, :'jefe', null) as tj \gset
select public.guardar_equipo_turno(null, :'lin', 'Grupo 563', :'tj', '{}'::uuid[]) as eq \gset

-- 1. Turno atrasado: fecha obligatoria, solo turnos ya terminados y sin cruces de horario.
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', null, '%s', '5631', '[]', false, 'Se cargó al día siguiente')$$,
  :'lin', :'pa', :'jefe')) like '%Elija la fecha del turno atrasado%', 'el turno atrasado pide la fecha');
select public.abrir_turno(:'lin', :'pa', :'hoy'::date - 1, :'jefe', '5631', '[]', false, 'Se cargó al día siguiente') ->> 'turno_id' as t1 \gset
select public.abrir_turno(:'lin', :'pc', :'hoy'::date - 2, :'jefe', '5631', '[]', false, 'Se cargó al día siguiente') ->> 'turno_id' as t2 \gset
reset role;
-- Cambio de juego: se desactivan A y C y se activa B (12:00 a 20:00), que se cruza con la A de ayer.
update public.turnos_plantilla set activo = false where id in (:'pa', :'pc');
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('B563', '12:00', '20:00', 3, :'lin') returning id as pb \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '5631', '[]', false, 'Se cargó al día siguiente')$$,
  :'lin', :'pb', :'hoy'::date - 1, :'jefe')) like '%se cruza en horario con el turno a563%', 'un turno que se cruza en horario no se registra');
reset role;
update public.turnos_plantilla set activo = false where id = :'pb';
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('E563', :'ini_e', :'fin_e', 4, :'lin') returning id as pe \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '5631', '[]', false, 'Se cargó al día siguiente')$$,
  :'lin', :'pe', :'fecha_e', :'jefe')) like '%todavía no termina%', 'un turno que no terminó no entra como atrasado');
reset role;
select pg_temp.verificar((select count(*) from public.turnos_planta where linea_id = :'lin' and registro_tardio) = 2,
  'el turno que termina cuando empieza el otro sí se registra');

-- 2. Controles del cierre al terminar la corrección y al aprobar (turnos desde la fecha de la fase B).
select pg_temp.verificar(public.controles_pendientes_turno(:'t1') = '[]'::jsonb, 'un turno anterior a la fase B no se traba');
update public.configuracion set valor = to_jsonb((:'hoy'::date - 7)::text) where clave = 'turnos_fase_b_desde';
select pg_temp.verificar(public.controles_pendientes_turno(:'t1')::text like '%Falta anotar el equipo%', 'falta el equipo del turno atrasado');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.terminar_correccion('%s')$$, :'t1')) like '%No se puede terminar la corrección todavía%equipo%',
  'sin equipo no se termina la corrección');
reset role;
update public.turnos_planta set correccion_hasta = now() - interval '1 minute' where id = :'t1';
select pg_temp.verificar(pg_temp.error_de(format($$update public.turnos_planta set estado = 'aprobado', aprobado_por = '%s', aprobado_en = now() where id = '%s'$$, :'adm', :'t1'))
  like '%No se puede aprobar el turno todavía%equipo%', 'una corrección vencida no deja aprobar el turno sin los controles');
update public.turnos_planta set correccion_hasta = now() + interval '2 hours' where id = :'t1';
insert into public.turno_personal (turno_id, trabajador_id, rol, horas) values (:'t1', :'tj', 'jefe', 12);
select pg_temp.verificar(public.controles_pendientes_turno(:'t1') = '[]'::jsonb, 'con el equipo anotado no queda nada pendiente');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.terminar_correccion('%s')$$, :'t1')) = '', 'con el equipo anotado termina la corrección');
reset role;
update public.configuracion set valor = :'desde_antes'::jsonb where clave = 'turnos_fase_b_desde';

-- 3. Consumo: soya del silo de la línea, aditivos de sus silos, aditivo con peso real aunque pase el saldo.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","kg":100,"silo_id":"%s","clase":"materia_prima"}')$$,
  :'t2', gen_random_uuid(), :'sotro')) like '%sale del silo SM-563%', 'la soya no sale de un silo de otra línea');
select pg_temp.verificar((public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 100, 'silo_id', :'smp', 'clase', 'materia_prima')) ->> 'estado') = 'ok',
  'la soya sale del silo de la línea');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","kg":5,"silo_id":"%s","clase":"aditivo"}')$$,
  :'t2', gen_random_uuid(), :'sax')) like '%salen de AD-563, AE-563%', 'el aditivo no sale de un silo de otra línea');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","kg":5,"silo_id":"%s","clase":"aditivo"}')$$,
  :'t2', gen_random_uuid(), :'sae')) like '%no tiene aditivo en el sistema%recepción%', 'sin saldo de aditivo pide registrar la recepción');
select gen_random_uuid() as ua \gset
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', :'ua', 'tipo', 'consumo', 'kg', 30.5, 'silo_id', :'sad', 'clase', 'aditivo')) as ra \gset
select pg_temp.verificar((:'ra'::jsonb ->> 'estado') = 'ok' and (:'ra'::jsonb ->> 'faltante_kg')::numeric = 20.5
    and (:'ra'::jsonb ->> 'aviso') like '%30,5 kg%AD-563%10 kg%faltan 20,5 kg%',
  'el aditivo se registra con su peso real aunque pase el saldo, con aviso');
select pg_temp.verificar((public.registrar_evento_turno(:'t2', jsonb_build_object('uid', :'ua', 'tipo', 'consumo', 'kg', 30.5, 'silo_id', :'sad', 'clase', 'aditivo')) ->> 'estado') = 'repetido',
  'el mismo envío no se registra dos veces');
reset role;
select pg_temp.verificar((select kg from public.eventos_turno where uid = :'ua') = 30.5
    and (select nota from public.eventos_turno where uid = :'ua') like '%faltan 20,5 kg%'
    and (select sum(m.kg) from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.uid = :'ua') = -10
    and (select saldo_kg from public.lotes_producidos where id = :'lad') = 0,
  'el evento guarda el peso real y el silo solo descuenta lo que tenía');

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text)', 'execute')
    and not has_function_privilege('authenticated', 'public.registrar_evento_turno_base(uuid, jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'public.exigir_controles_turno(uuid, text)', 'execute')
    and not has_function_privilege('anon', 'public.controles_pendientes_turno(uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text)', 'execute')
    and has_function_privilege('authenticated', 'public.registrar_evento_turno(uuid, jsonb)', 'execute'),
  'permisos: la app llama solo a las funciones con control');
select set_config('request.jwt.claims', '', false) \gset
