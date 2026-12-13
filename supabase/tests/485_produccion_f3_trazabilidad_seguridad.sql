-- Producción · Fase 3: lote con turno, código único, vencimiento, certificado congelado, trazabilidad
-- hacia atrás y hacia adelante, PIN del jefe, anular con firma, sin TRUNCATE y fecha de La Paz.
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

insert into auth.users (email) values ('adm485@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro485@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab485@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

-- 1. Interruptores de la fase 3, todos apagados.
select pg_temp.verificar((select count(*) = 5 and bool_and(not activo) from public.controles_produccion where fase = 3),
  'la fase 3 trae cinco interruptores, apagados');

-- Datos: soya recibida de un productor → turno A hace granel → turno B envasa el granel en sacos → despacho.
select (now() at time zone 'America/La_Paz')::date as hoy \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 485', 'terminado', 'YT', true, 90) returning id as prod \gset
insert into public.proveedores (codigo, nombre) values ('PR-485', 'Productor 485') returning id as prov \gset
insert into public.lineas_planta (codigo, nombre, orden, producto_id, registro_consumo, capacidad_kg_h)
values ('soya_traza', 'Soya trazabilidad 485', 485, :'prod', 'turno', 1000) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('P485', '06:00', '14:00', 1, :'lin') returning id as pl \gset

insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, origen)
values (:'mp', 'SH-485-A', :'hoy'::date - 5, 'granel', 'liberado', 20000, 'materia_prima', 'recepcion') returning id as lmp \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lmp', 'recepcion', 20000);
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-485', 'Silo soya 485', 'silo', :'mp') returning id as silo \gset
set session_replication_role = replica;
insert into public.recepciones_planta (fecha, proveedor_id, producto_id, bruto_kg, tara_kg, humedad_base, impurezas_base, lote_id, silo_id, guia, placa)
values (now() - interval '5 days', :'prov', :'mp', 30000, 10000, 13, 1, :'lmp', :'silo', 'G-485', '4851-AAA');
set session_replication_role = origin;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, origen)
values (:'prod', 'YT-485-G', :'hoy', 'granel', 'en_analisis', 0, 'produccion') returning id as lg \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas, origen)
values (:'prod', 'YT-485-B', :'hoy', 'saco_50', 'liberado', 0, 0, 'produccion') returning id as lb \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 485', '4851', true) as jefe \gset
select public.guardar_jefe_turno(null, 'Jefe 485 bis', '4852', true) as jefe2 \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'hoy'::date - 1, :'pl', :'jefe', now() - interval '30 hours', 'cerrado', now() - interval '22 hours', :'jefe', :'tab', '06:00', '14:00') returning id as ta \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'hoy', :'pl', :'jefe', now() - interval '2 hours', 'abierto', :'tab', '06:00', '14:00') returning id as tb \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, registrado_por) values (:'ta', gen_random_uuid(), 'consumo', 10000, :'silo', 'materia_prima', :'tab') returning id as ea1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, lote_id, producto_id, silo_id, asiento_estimado, registrado_por) values (:'ta', gen_random_uuid(), 'llenado', 9000, :'lg', :'prod', :'silo', true, :'tab') returning id as ea2 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, registrado_por) values (:'tb', gen_random_uuid(), 'consumo', 5000, :'silo', 'materia_prima', :'tab') returning id as eb1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, lote_id, producto_id, presentacion, unidades, jefe_id, registrado_por) values (:'tb', gen_random_uuid(), 'envasado', 5000, :'lb', :'prod', 'saco_50', 100, :'jefe', :'tab') returning id as eb2 \gset
insert into public.eventos_turno (turno_id, uid, tipo, nota, registrado_por) values (:'tb', gen_random_uuid(), 'nota', 'Nota 1', :'tab') returning id as nota1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, nota, registrado_por) values (:'tb', gen_random_uuid(), 'nota', 'Nota 2', :'tab') returning id as nota2 \gset
set session_replication_role = origin;
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (:'lmp', 'consumo', -10000, :'ea1');
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (:'lg', 'produccion', 9000, :'ea2');
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (:'lg', 'consumo', -5000, :'eb1');
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (:'lb', 'produccion', 5000, :'eb2');

-- 2. Lote con turno: el lote que recibe producción de un evento guarda el turno.
select pg_temp.verificar((select turno_id = :'ta'::uuid from public.lotes_producidos where id = :'lg'), 'el granel guarda el turno que lo produjo');
select pg_temp.verificar((select turno_id = :'tb'::uuid from public.lotes_producidos where id = :'lb'), 'los sacos guardan el turno que los envasó');

-- Despacho de los sacos: una carga ligada al lote y otra anotada solo con el código.
select a.id as asig, c.razon_social as cliente from public.asignaciones a join public.misiones m on m.id = a.mision_id
  join public.clientes c on c.id = m.cliente_id order by a.creado_en limit 1 \gset
set session_replication_role = replica;
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg, unidades, lote_producido_id)
values (:'asig', :'prod', 'YT-485-B', 'saco_50', 1000, 20, :'lb');
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg, unidades)
values (:'asig', :'prod', 'YT-485-B', 'saco_40', 500, 10);
set session_replication_role = origin;

-- 3. Trazabilidad hacia atrás: sacos → granel → soya → productor.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.trazabilidad_lote(:'lb') as tz_b \gset
select public.trazabilidad_lote(:'lmp') as tz_mp \gset
reset role;
select pg_temp.verificar((select jsonb_path_exists(:'tz_b'::jsonb, '$.atras[*] ? (@.codigo == "YT-485-G" && @.nivel == 1)')
                             and jsonb_path_exists(:'tz_b'::jsonb, '$.atras[*] ? (@.codigo == "SH-485-A" && @.nivel == 2 && @.kg == 10000)')),
  'hacia atrás: los sacos vienen del granel (nivel 1) y de la soya SH-485-A (nivel 2)');
select pg_temp.verificar((select (:'tz_b'::jsonb -> 'proveedores') = '["Productor 485"]'::jsonb
                             and jsonb_path_exists(:'tz_b'::jsonb, '$.recepciones[*] ? (@.guia == "G-485")')
                             and jsonb_array_length(:'tz_b'::jsonb -> 'sin_origen') = 0),
  'hacia atrás llega a la recepción y al productor, sin cortes');
select pg_temp.verificar((select jsonb_path_exists(:'tz_mp'::jsonb, '$.adelante[*] ? (@.codigo == "YT-485-G" && @.nivel == 1)')
                             and jsonb_path_exists(:'tz_mp'::jsonb, '$.adelante[*] ? (@.codigo == "YT-485-B" && @.nivel == 2)')),
  'hacia adelante: la soya pasó al granel y a los sacos');
select pg_temp.verificar((select jsonb_array_length(:'tz_mp'::jsonb -> 'despachos') = 2
                             and jsonb_path_exists(:'tz_mp'::jsonb, '$.despachos[*] ? (@.por_texto == true && @.kg == 500)')
                             and (:'tz_mp'::jsonb -> 'clientes') ? :'cliente'),
  'hacia adelante llega a las cargas (también la anotada solo con el código) y al cliente');
update public.lotes_producidos set origen = 'produccion' where id = :'lmp';
delete from public.recepciones_planta where lote_id = :'lmp';
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(jsonb_path_exists(public.trazabilidad_lote(:'lb'), '$.sin_origen[*] ? (@.codigo == "SH-485-A")'),
  'un lote sin recepción ni lotes de entrada aparece como corte del rastro');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.trazabilidad_lote(%L)', :'lb')) like 'Sin permiso%', 'la tableta de planta no ve la trazabilidad');
reset role;

-- 4. Código de lote único en toda la planta.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos)
values (:'mp', 'YT-485-B', :'hoy', 'granel', 0) returning id as dup \gset
delete from public.lotes_producidos where id = :'dup';
select pg_temp.verificar(true, 'apagado, un código repetido entra como antes');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('lote_codigo_unico', true, 'Código de lote único');
select public.fijar_control_produccion('lote_vence_automatico', true, 'Vencimiento en todo lote');
select public.fijar_control_produccion('coa_congelado', true, 'Certificado congelado');
select public.fijar_control_produccion('pin_jefe_seguro', true, 'PIN de 6 a 8');
select public.fijar_control_produccion('anulacion_con_firma', true, 'Anular con firma');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos) values (%L, %L, %L, %L, 0)', :'mp', ' yt-485-b', :'hoy', 'granel'))
  like 'Ya existe un lote con el código%', 'encendido, el código no se repite aunque sea de otro producto o en minúsculas');
select pg_temp.verificar(pg_temp.error_de(format('update public.lotes_producidos set codigo = %L where id = %L', 'YT-485-B', :'lg'))
  like 'Ya existe un lote con el código%', 'tampoco al cambiar el código de un lote');

-- 5. Vencimiento: fecha de producción + vida útil del producto (90 días).
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos)
values (:'prod', 'YT-485-V', :'hoy', 'granel', 0) returning id as lv \gset
select pg_temp.verificar((select vence = :'hoy'::date + 90 from public.lotes_producidos where id = :'lv'), 'el lote nuevo sin vencimiento toma la vida útil del producto');

-- 6. Certificado de análisis congelado.
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, registrado_por, creado_en)
values (:'lb', 'en_analisis', 'liberado', 'Análisis conforme', :'pro', now() - interval '1 hour');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.congelar_coa(:'lb', '{"humedad": "11,0"}') ->> 'nuevo')::boolean, 'el certificado se guarda la primera vez');
select pg_temp.verificar((public.congelar_coa(:'lb', '{"humedad": "12,5"}') -> 'contenido' ->> 'humedad') = '11,0',
  'un cambio posterior en los análisis no cambia el certificado guardado');
select pg_temp.verificar((public.congelar_coa(:'lg', '{"humedad": "12,5"}') ->> 'estado') = 'sin_liberar', 'un lote sin liberar no guarda certificado');
reset role;
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, registrado_por)
values (:'lb', 'retenido', 'liberado', 'Reanálisis conforme', :'pro');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.congelar_coa(:'lb', '{"humedad": "12,5"}') -> 'contenido' ->> 'humedad') = '12,5',
  'si el lote se libera de nuevo, el certificado se guarda de nuevo');
reset role;

-- 7. PIN del jefe: 6 a 8 números y bloqueos que duran el doble.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_jefe_turno(%L, %L, %L, true)', :'jefe2', 'Jefe 485 bis', '4853')) = 'El PIN lleva de 6 a 8 números.',
  'encendido, un PIN nuevo de 4 números no se acepta');
\o /dev/null
select public.guardar_jefe_turno(:'jefe2', 'Jefe 485 bis', '48521234', true);
\o
reset role;
select pg_temp.verificar((public.verificar_pin_jefe(:'jefe2', '48521234') ->> 'estado') = 'ok', 'el PIN de 8 números sirve');
\o /dev/null
select public.verificar_pin_jefe(:'jefe2', '000000') from generate_series(1, 5);
\o
select pg_temp.verificar((select pin_bloqueado_hasta between now() + interval '14 minutes' and now() + interval '16 minutes' and pin_bloqueos = 1
                            from public.jefes_turno where id = :'jefe2'), 'el primer bloqueo dura 15 minutos');
update public.jefes_turno set pin_bloqueado_hasta = now() - interval '1 second' where id = :'jefe2';
\o /dev/null
select public.verificar_pin_jefe(:'jefe2', '000000') from generate_series(1, 5);
\o
select pg_temp.verificar((select pin_bloqueado_hasta between now() + interval '29 minutes' and now() + interval '31 minutes' and pin_bloqueos = 2
                            from public.jefes_turno where id = :'jefe2'), 'el segundo bloqueo dura el doble');
update public.jefes_turno set pin_bloqueado_hasta = now() - interval '1 second' where id = :'jefe2';
\o /dev/null
select public.verificar_pin_jefe(:'jefe2', '48521234');
\o
select pg_temp.verificar((select pin_bloqueos = 0 and pin_intentos = 0 from public.jefes_turno where id = :'jefe2'), 'el PIN correcto deja los bloqueos en cero');
select pg_temp.verificar((public.verificar_pin_jefe(:'jefe', '4851') ->> 'estado') = 'ok', 'el PIN corto que ya existía sigue sirviendo');

-- 8. Anular con la firma del jefe.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_evento_turno(%L, %L)', :'nota1', 'Nota repetida')) like 'Anular un registro lleva la firma del jefe%',
  'encendido, anular sin jefe no se puede');
select pg_temp.verificar((public.anular_evento_turno(:'nota1', 'Nota repetida', :'jefe', '9999') ->> 'estado') = 'pin_incorrecto', 'con un PIN incorrecto no se anula');
reset role;
select pg_temp.verificar((select anulado_en is null from public.eventos_turno where id = :'nota1')
                         and (select pin_intentos = 1 from public.jefes_turno where id = :'jefe'), 'el PIN incorrecto cuenta como intento fallido');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.anular_evento_turno(:'nota1', 'Nota repetida', :'jefe', '4851') ->> 'estado') = 'ok', 'con el PIN del jefe se anula');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar((public.anular_evento_turno(:'nota2', 'Nota de prueba') ->> 'estado') = 'ok', 'el administrador anula sin PIN');
reset role;
select pg_temp.verificar((select anulado_jefe_id = :'jefe'::uuid from public.eventos_turno where id = :'nota1')
                         and (select anulado_jefe_id is null and anulado_en is not null from public.eventos_turno where id = :'nota2'),
  'la anulación guarda el jefe que la firmó');

-- 9. Sin TRUNCATE para los usuarios de la app.
select pg_temp.verificar(not exists (select 1 from information_schema.role_table_grants
                                     where table_schema = 'public' and privilege_type = 'TRUNCATE' and grantee in ('anon', 'authenticated')),
  'anon y authenticated no pueden vaciar tablas');

-- 10. Fecha de La Paz en los resúmenes.
select pg_temp.verificar(position('current_date' in pg_get_functiondef('public.resumen_produccion_linea(uuid,date,date)'::regprocedure)) = 0
                         and position('current_date' in pg_get_functiondef('public.lotes_en_silos(uuid)'::regprocedure)) = 0,
  'los resúmenes de línea y silos cuentan los días con la fecha de La Paz');

-- Todo apagado al final.
update public.controles_produccion set activo = false where fase = 3;
