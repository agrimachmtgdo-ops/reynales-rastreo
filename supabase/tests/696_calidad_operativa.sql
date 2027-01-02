-- Módulo operativo de Calidad: criterios 2 a 8 en la base. Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 696', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'suplente', 'Prueba 696');
update public.trabajadores set activo = false; update public.jefes_turno set activo = false;
select pg_temp.verificar((select not activo and valor = 30 from public.controles_produccion where clave = 'calidad_operativa'), 'las reglas del módulo nacen apagadas');
select count(*) || '/' || coalesce(sum(saldo_kg), 0) as saldos from public.lotes_producidos \gset

-- Personas con ficha: el jefe (cal) produce; sup y log son ajenos.
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 696', 'x') returning id as j1 \gset
insert into public.trabajadores (nombre, usuario_id, jefe_turno_id, categoria, area) values ('Ficha Cal 696', :'cal', :'j1', 'supervisor', 'planta');
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 696', :'sup', 'otro', 'oficina'), ('Ficha Log 696', :'log', 'otro', 'oficina'), ('Ficha Pro 696', :'pro', 'otro', 'oficina');
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Operaria 696', :'pla', 'operario', 'planta') returning id as op \gset

-- Línea de harina con dos extrusoras y un turno de noche que cruza la medianoche.
insert into public.lineas_planta (codigo, nombre) values ('prueba_calidad', 'Harina 696') returning id as lin \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin', 1, 'Extrusado') returning id as eta \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin', :'eta', 'Extrusora A') returning id as e1 \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin', :'eta', 'Extrusora B') returning id as e2 \gset
select id as noche from public.turnos_plantilla where hora_fin < hora_inicio limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en, marcha_desde)
  values (:'lin', (now() at time zone 'America/La_Paz')::date - 1, :'noche', :'j1', '22:00', '06:00', ((now() at time zone 'America/La_Paz')::date - 1 + time '22:00') at time zone 'America/La_Paz',
          ((now() at time zone 'America/La_Paz')::date - 1 + time '22:10') at time zone 'America/La_Paz') returning id as turno \gset
insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, horas) values (:'turno', :'op', 'operador', 'presente', 8);
select marcha_desde + interval '3 hours' as m1, marcha_desde + interval '4 hours' as m2, marcha_desde + interval '1 hour' as m0 from public.turnos_planta where id = :'turno' \gset
insert into public.productos (nombre, presentacion, control_rojo_fenol, intervalo_rojo_fenol_min) values ('Harina 696', 'Granel', true, 120) returning id as har \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values
  (:'har', 'laboratorio', 'Proteína 696', '%', 'numero', null, null, true, false, 1), (:'har', 'laboratorio', 'Ureasa 696', 'ΔpH', 'numero', 0.05, 0.20, true, true, 2);
select max(id::text) filter (where nombre like 'Prot%') as p_pro, max(id::text) filter (where nombre like 'Ure%') as p_ure from public.parametros_analisis where producto_id = :'har' \gset
create function pg_temp.proceso(p jsonb) returns uuid language sql as $$ select public.calidad_registrar_proceso(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'rojo_fenol', 'tardio_motivo', 'Anotado al terminar el turno') || p) $$;
create function pg_temp.lab(p_lote uuid, p jsonb) returns uuid language sql as $$
  select public.calidad_evaluar_lote(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'laboratorio', 'tomada_en', now() - interval '5 minutes', 'cubre_lote', true,
    'version_lote', public.calidad_lote_ficha(p_lote) ->> 'version', 'laboratorio', 'Laboratorio 696', 'numero_informe', 'INF-696', 'archivos', jsonb_build_array('calidad/' || p_lote || '/informe.pdf')) || p) $$;
create function pg_temp.falta(p_lote uuid) returns text language sql as $$ select string_agg(requisito, ' | ') from public.requisitos_liberar(p_lote) where not cumple $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.como(:'adm');
savepoint base;

-- ═════ Criterio 3 · Dos extrusoras independientes, turno de noche y hora real
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.verificar((select jsonb_array_length(t -> 'equipos') = 2 and t ->> 'intervalo' is not null from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t where t ->> 'id' = :'turno'), 'el turno muestra sus dos extrusoras');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1', 'temperatura_c', 138.5)) as r1 \gset
select pg_temp.verificar((select e ->> 'ultima' is null and (e ->> 'cuenta_desde')::timestamptz = (select marcha_desde from public.turnos_planta where id = :'turno')
    from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t, jsonb_array_elements(t -> 'equipos') e where e ->> 'id' = :'e2'), 'una prueba de la A no satisface a la B: su plazo sigue contando desde el arranque');
select pg_temp.verificar((select lote_id is null and tomada_en = :'m1'::timestamptz and creado_en <> tomada_en and tardio_motivo is not null from public.pruebas_rojo_fenol where id = :'r1'), 'sin lote todavía: guarda turno, extrusora y las dos horas');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1', 'tardio_motivo', ''))) like '%registro es tardío%', 'lo tardío pide justificación');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', now() + interval '1 hour'))) like '%futura%', 'no admite horas futuras');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1'::timestamptz - interval '1 day'))) like '%no corresponde al turno%', 'ni horas de otro turno');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'resultado', 'adecuado', 'tomada_en', :'m1'))) like '%Elija la extrusora%', 'la extrusora es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'tomada_en', :'m1'))) like '%Elija el resultado%', 'el resultado no tiene valor por defecto');
reset role; select id as mot from public.motivos_planta limit 1 \gset
insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en) values (gen_random_uuid(), :'turno', :'e2', 'inicio', :'m0');
insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en, motivo_id, parada_tipo) values (gen_random_uuid(), :'turno', :'e2', 'parada', :'m1', :'mot', 'planificada');
set role authenticated;
select pg_temp.verificar((select bool_and((e ->> 'parado')::boolean = (e ->> 'id' = :'e2')) from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t, jsonb_array_elements(t -> 'equipos') e where t ->> 'id' = :'turno'), 'la parada declarada de la B no detiene el reloj de la A');
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1'))) like '42501%', 'no se ampliaron permisos: la cuenta de tableta sigue sin registrar pruebas');
reset role; rollback to base;

-- ═════ Permiso exclusivo de rojo fenol · solo su turno, solo mientras dura
select id as dia from public.turnos_plantilla where hora_fin > hora_inicio order by 1 limit 1 \gset
-- Turnos de seis horas alrededor de este momento, también si la prueba corre cerca de la medianoche.
create function pg_temp.turno(p_lin uuid, p_turno uuid, p_jefe uuid, p_ini timestamptz, p_fin timestamptz) returns uuid language sql as $$
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en)
    values (p_lin, (p_ini at time zone 'America/La_Paz')::date, p_turno, p_jefe, (p_ini at time zone 'America/La_Paz')::time, (p_fin at time zone 'America/La_Paz')::time, p_ini) returning id $$;
insert into public.lineas_planta (codigo, nombre) values ('prueba_cal_b', 'Harina 696 B') returning id as lin2 \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin2', 1, 'Extrusado') returning id as eta2 \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin2', :'eta2', 'Extrusora D') returning id as e4 \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefa 696', 'x') returning id as j2 \gset
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'j1' where linea_id = :'lin';
select pg_temp.turno(:'lin', :'dia', :'j2', now() - interval '3 hours', now() + interval '3 hours') as mio \gset
select pg_temp.turno(:'lin2', :'dia', :'j1', now() - interval '3 hours', now() + interval '3 hours') as ajeno \gset
update public.trabajadores set jefe_turno_id = :'j2' where id = :'op';
create function pg_temp.rojo(p_turno uuid, p_equipo uuid, p jsonb default '{}') returns uuid language sql as $$
  select public.calidad_registrar_proceso(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'rojo_fenol', 'turno_id', p_turno, 'equipo_id', p_equipo, 'resultado', 'adecuado', 'tomada_en', now() - interval '5 minutes') || p) $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.verificar((select count(*) = 0 from public.calidad_rojo_fenol_autorizados), 'el permiso exclusivo nace sin nadie autorizado');
set role authenticated; select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L)', :'mio', :'e1')) like '42501%registran pruebas%', 'sin permiso, ni en su propio turno');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_autorizar_rojo_fenol(%L, true, %L)', :'pla', 'Me autorizo')) like '42501%', 'nadie se autoriza a sí mismo');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_autorizar_rojo_fenol(%L, true, %L)', :'com', 'No opera la planta')) like '%tableta de planta%', 'solo para quien opera la tableta de planta');
select public.calidad_autorizar_rojo_fenol(:'pla', true, 'Prueba 696') ->> 'estado' = 'ok';
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.calidad_rojo_fenol_autorizados_lista()) x where x ->> 'id' = :'pla' and x ->> 'desde' is not null and (x ->> 'ficha')::boolean), 'la lista dice desde cuándo y si tiene ficha');
select pg_temp.como(:'pla');
select pg_temp.rojo(:'mio', :'e1') as rp \gset
select pg_temp.verificar((select t ->> 'registra_rojo' = 'true' from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t where t ->> 'id' = :'mio')
  and (select t ->> 'registra_rojo' = 'false' from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t where t ->> 'id' = :'ajeno'), 'anota en su turno; la pantalla sabe en cuál puede y en cuál no');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L)', :'ajeno', :'e4')) like '42501%solo en su turno%', 'en un turno ajeno no');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L, %L)', :'mio', :'e1', '{"tipo": "seleccion"}')) like '42501%solo para anotar pruebas de rojo fenol%', 'ni otro control');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L, %L)', :'mio', :'e1', jsonb_build_object('corrige_id', :'rp', 'correccion_motivo', 'Otra lectura'))) like '42501%', 'ni corregir');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L, %L)', :'mio', :'e1', '{"fotos": ["x"]}')) like '42501%', 'ni adjuntar archivos');
select pg_temp.verificar(not public.puede_registrar_lotes() and not public.es_personal() and (select count(*) = 0 from public.pruebas_rojo_fenol), 'no le da ningún otro acceso');
select pg_temp.rojo(:'mio', :'e1', '{"resultado": "crudo"}') as rc \gset
select pg_temp.verificar((select (e -> 'desviacion' ->> 'id') is not null from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t, jsonb_array_elements(t -> 'equipos') e where t ->> 'id' = :'mio' and e ->> 'id' = :'e1'), '«Crudo» abre la desviación como con cualquier persona');
select e -> 'desviacion' ->> 'id' as dp from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t, jsonb_array_elements(t -> 'equipos') e where t ->> 'id' = :'mio' and e ->> 'id' = :'e1' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cerrar_desviacion(%L, %L, %L)', :'dp', 'corregida', 'Proceso corregido')) like '42501%', 'pero no la cierra');
select pg_temp.rojo(:'mio', :'e1', jsonb_build_object('desviacion_id', :'dp', 'tomada_en', now() - interval '1 minute')) is not null;
reset role; select pg_temp.verificar((select count(*) = 1 from public.calidad_seguimientos where desviacion_id = :'dp') and (select cerrada_en is null from public.calidad_desviaciones where id = :'dp'), 'su contramuestra queda unida y la desviación sigue abierta');
savepoint en_turno;
update public.turnos_planta set fecha = fecha - 1 where id = :'mio'; set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L)', :'mio', :'e1')) like '42501%mientras está en curso%', 'terminado el horario, el permiso ya no rige aunque nadie haya cerrado');
reset role; rollback to en_turno; select pg_temp.como(:'adm'); update public.trabajadores set jefe_turno_id = null where id = :'op'; set role authenticated; select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L)', :'mio', :'e1')) like '42501%', 'quien no es jefe ni figura en el personal del turno no anota');
reset role; insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, horas) values (:'mio', :'op', 'operador', 'presente', 6); set role authenticated;
select pg_temp.verificar(pg_temp.rojo(:'mio', :'e1') is not null, 'quien figura en el personal del turno, sí');
select pg_temp.como(:'adm'); select public.calidad_autorizar_rojo_fenol(:'pla', false, 'Fin de la prueba') is not null; select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rojo(%L, %L)', :'mio', :'e1')) like '42501%', 'retirado, deja de regir en el acto');
reset role; select pg_temp.verificar((select count(*) = 1 from public.calidad_rojo_fenol_autorizados where retirado_en is not null and motivo_retiro is not null) and exists (select 1 from public.pruebas_rojo_fenol where id = :'rp'), 'y queda el historial: quién, desde cuándo, hasta cuándo');
rollback to en_turno;

-- ═════ Arranque y parada por extrusora · los declara Producción, Calidad los lee
create function pg_temp.marcar(p_turno uuid, p_equipo uuid, p_accion text, p_en timestamptz default null, p_motivo text default null) returns void language sql as $$
  select public.turno_extrusora_registrar(p_turno, jsonb_build_object('uid', gen_random_uuid(), 'equipo_id', p_equipo, 'accion', p_accion, 'hora', to_char(p_en at time zone 'America/La_Paz', 'HH24:MI'), 'motivo', p_motivo)) $$;
create function pg_temp.equipo(p_turno uuid, p_equipo uuid) returns jsonb language sql as $$
  select e from jsonb_array_elements(public.calidad_proceso_estado() -> 'turnos') t, jsonb_array_elements(t -> 'equipos') e where t ->> 'id' = p_turno::text and e ->> 'id' = p_equipo::text $$;
grant execute on all functions in schema pg_temp to authenticated;
select md5(coalesce(jsonb_agg(to_jsonb(h))::text, '')) as horas_antes from public.horas_efectivas_turno h \gset
set role authenticated; select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, now())', :'mio', :'e2', 'arranque')) like '42501%Producción%', 'lo registra Producción');
select pg_temp.como(:'pla');
select pg_temp.verificar(not (public.turno_extrusoras_ver(:'mio') ->> 'obligatorio')::boolean and jsonb_array_length(public.turno_extrusoras_ver(:'mio') -> 'equipos') = 2, 'el turno muestra sus dos extrusoras y la exigencia sigue apagada');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, now())', :'mio', :'e2', 'parada')) like '%primero el arranque%', 'no hay parada sin arranque');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L)', :'mio', :'e4', 'arranque')) like '%extrusora de este turno%', 'ni extrusoras de otra línea');
select pg_temp.marcar(:'mio', :'e2', 'arranque', now() - interval '170 minutes');
select pg_temp.verificar(abs(extract(epoch from (pg_temp.equipo(:'mio', :'e2') ->> 'arranque')::timestamptz - (now() - interval '170 minutes'))) < 61 and pg_temp.equipo(:'mio', :'e2') ->> 'omitidos' = '1', 'Calidad cuenta los 120 minutos desde el arranque declarado');
select pg_temp.verificar(pg_temp.equipo(:'mio', :'e1') ->> 'arranque' is null, 'el arranque de una no vale para la otra');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, now() - interval ''100 minutes'')', :'mio', :'e2', 'arranque')) like '%motivo de la corrección%', 'cambiarlo pide motivo');
select pg_temp.marcar(:'mio', :'e2', 'arranque', now() - interval '100 minutes', 'Se anotó la hora de la otra');
select pg_temp.verificar(jsonb_array_length(jsonb_path_query_first(public.turno_extrusoras_ver(:'mio'), '$.equipos[*] ? (@.nombre == "Extrusora B").registros')) = 2 and pg_temp.equipo(:'mio', :'e2') ->> 'omitidos' = '0', 'el anterior se conserva y rige el corregido');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, now() - interval ''110 minutes'')', :'mio', :'e2', 'parada')) like '%posterior a su arranque%', 'la parada va después del arranque');
select pg_temp.marcar(:'mio', :'e2', 'parada', now() - interval '40 minutes');
select pg_temp.verificar((pg_temp.equipo(:'mio', :'e2') ->> 'parado')::boolean, 'parada declarada: su reloj deja de contar');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, null, %L)', :'mio', :'e1', 'sin_trabajo', 'Sin materia prima')) like '%sí trabajó%', 'con pruebas tomadas no puede declararse que no trabajó');
reset role; update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'j2' where id = :'mio'; select pg_temp.turno(:'lin', :'dia', :'j2', now() - interval '30 hours', now() - interval '24 hours') as ant \gset
update public.turnos_planta set estado = 'cerrado', cerrado_en = now() - interval '24 hours', jefe_cierre_id = :'j2', correccion_hasta = now() + interval '1 hour' where id = :'ant'; set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L)', :'ant', :'e2', 'sin_trabajo')) like '%por qué no trabajó%', '«No trabajó» lleva su motivo');
select pg_temp.marcar(:'ant', :'e2', 'sin_trabajo', null, 'Sin materia prima');
reset role; select pg_temp.verificar((select string_agg(f.tipo || ':' || f.equipo_id, ',') = 'sin_horario:' || :'e1' from public.calidad__faltantes_turno(:'ant') f), 'una extrusora que no trabajó no debe controles; la que no declaró nada, sí');
update public.turnos_planta set correccion_hasta = null where id = :'ant'; set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcar(%L, %L, %L, now())', :'ant', :'e2', 'arranque')) like '%ya está cerrado%', 'en un turno cerrado no se toca fuera de corrección');
reset role; select pg_temp.verificar((select md5(coalesce(jsonb_agg(to_jsonb(h))::text, '')) from public.horas_efectivas_turno h) = :'horas_antes', 'declarar la marcha no cambia horas ni producción');
rollback to base;

-- ═════ Criterio 4 · Prueba observada, seguimiento y contramuestra
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, turno_id) values (:'har', 'P696-G', current_date - 1, current_date + 60, 'granel', 'en_produccion', 'produccion', 10000, :'turno') returning id as lg \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lg', 'produccion', 10000);
savepoint con_lote;
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'lote_id', :'lg', 'resultado', 'crudo', 'tomada_en', :'m1')) as mala \gset
select id as desv from public.calidad_desviaciones where prueba_id = :'mala' \gset
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'lg'), '«Crudo» retiene el lote y abre la desviación en el acto');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_seguir_desviacion(%L, %L)', :'desv', '{"avisado_a": "Jefa de prueba", "accion": "Se subió la temperatura"}')) like '%evidencia%', 'el seguimiento pide evidencia o por qué no la hay');
select public.calidad_seguir_desviacion(:'desv', '{"avisado_a": "Jefa de prueba", "accion": "Se subió la temperatura", "sin_evidencia": "Cámara averiada"}') is not null;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'lote_id', :'lg', 'resultado', 'adecuado', 'tomada_en', :'m2', 'desviacion_id', :'desv'))) like '%misma extrusora%', 'la contramuestra es de la misma extrusora');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'lote_id', :'lg', 'resultado', 'adecuado', 'tomada_en', :'m2')) is not null;
select pg_temp.verificar((select count(*) = 1 from public.calidad_responsables() where id = :'cal' and nombre is not null) and not exists (select 1 from public.calidad_responsables() where id = :'com') and (select count(*) = 0 from public.usuarios where id <> auth.uid()), 'el historial nombra a quien registró y a nadie más: la lista de usuarios sigue cerrada');
select pg_temp.verificar(public.calidad_lote_ficha(:'lg') ->> 'abiertas' = '1', 'una prueba conforme de otra extrusora no la cierra');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cerrar_desviacion(%L, %L, %L)', :'desv', 'corregida', 'Proceso corregido')) like '%contramuestra conforme%', 'sin contramuestra conforme no se cierra como corregida');
select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'lote_id', :'lg', 'resultado', 'adecuado', 'tomada_en', :'m2', 'desviacion_id', :'desv')) as buena \gset
select pg_temp.verificar((select cerrada_en is null from public.calidad_desviaciones where id = :'desv') and (select estado = 'retenido' from public.lotes_producidos where id = :'lg'), 'la contramuestra conforme queda vinculada, pero ni cierra la desviación ni levanta la retención');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cerrar_desviacion(%L, %L, %L)', :'desv', 'corregida', 'Proceso corregido')) like '42501%', 'quien no es de Calidad no la cierra');
select pg_temp.como(:'sup');
select public.calidad_cerrar_desviacion(:'desv', 'corregida', 'Contramuestra conforme en la misma extrusora');
select pg_temp.verificar((select resolucion = 'corregida' and cerrada_por = :'sup' from public.calidad_desviaciones where id = :'desv') and (select resultado = 'crudo' from public.pruebas_rojo_fenol where id = :'mala'), 'la cierra Calidad y la prueba observada sigue en el historial');
reset role; rollback to con_lote;
-- Una prueba «Crudo» anotada antes de existir el lote lo retiene al vincularla.
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'crudo', 'tomada_en', :'m1')) as suelta \gset
select public.calidad_vincular_muestras(:'lg', array[:'suelta']::uuid[]) = 1;
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'lg'), 'al vincular una muestra «Crudo» el lote se retiene');
-- Corrección de una prueba: versión nueva con motivo, la original queda.
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1', 'corrige_id', :'suelta'))) like '%motivo de la corrección%', 'corregir pide motivo');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'resultado', 'adecuado', 'tomada_en', :'m1', 'corrige_id', :'suelta', 'correccion_motivo', 'Se leyó otra placa')) is not null;
select pg_temp.verificar((select count(*) = 2 from public.pruebas_rojo_fenol where lote_id = :'lg') and (select cerrada_en is null from public.calidad_desviaciones where prueba_id = :'suelta'), 'la corrección conserva la original y su desviación espera a Calidad');
reset role; rollback to con_lote;

-- ═════ Criterio 5 · Lo que impide liberar (con las reglas encendidas) y lo que siempre se puede
select pg_temp.como(:'adm'); select public.fijar_control_produccion('calidad_operativa', true, 'Prueba 696') is not null;
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'lote_id', :'lg', 'resultado', 'adecuado', 'tomada_en', :'m1')) is not null;
select pg_temp.verificar(pg_temp.falta(:'lg') like '%cada turno: falta Extrusora B del %', 'el dictamen señala la extrusora que quedó sin prueba');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'lote_id', :'lg', 'resultado', 'adecuado', 'tomada_en', :'m1')) is not null;
select pg_temp.como(:'pro');
select public.registrar_analisis(:'lg', 'laboratorio', jsonb_build_object('valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1))) is not null;
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.falta(:'lg') like '%Informe externo con resultados y respaldo: falta Proteína 696, Ureasa 696%' and pg_temp.falta(:'lg') like '%cubre la producción vigente%', 'un informe sin número ni archivo no respalda, y no prueba cobertura');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'lg', 'liberar', 'Todo conforme', public.calidad_lote_ficha(:'lg') ->> 'version')) like '%Para liberar falta%', 'no se libera');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.lab(%L, %L)', :'lg', jsonb_build_object('valores', '{}'::jsonb))) like '%No hay resultados%', 'un análisis vacío no se guarda');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.lab(%L, %L)', :'lg', jsonb_build_object('archivos', '[]'::jsonb, 'valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1)))) like '%archivo de respaldo%', 'ni un informe completo sin respaldo');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.lab(%L, %L)', :'lg', jsonb_build_object('cubre_lote', null, 'valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1)))) like '%representa todo el lote%', 'la representatividad se responde');
select pg_temp.lab(:'lg', jsonb_build_object('parcial', true, 'archivos', '[]'::jsonb, 'valores', jsonb_build_object(:'p_pro', '35,25'))) as av \gset
select pg_temp.verificar((select parcial and (valores ->> :'p_pro')::numeric = 35.25 from public.analisis_lote where id = :'av') and pg_temp.falta(:'lg') like '%avance parcial%', 'el avance se guarda con su precisión y no permite liberar');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.lab(%L, %L)', :'lg', jsonb_build_object('valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1)))) like '%dejó un avance%', 'no se pisa el avance de otra persona sin verlo');
select pg_temp.lab(:'lg', jsonb_build_object('corrige_id', :'av', 'valores', jsonb_build_object(:'p_pro', 35.25, :'p_ure', 0.1))) as completo \gset
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.falta(:'lg') like '%Revisión pendiente: sin límite aprobado en Proteína 696%' and pg_temp.falta(:'lg') not like '%Informe externo%', 'completo y con respaldo; la proteína sin límite aprobado queda en revisión');
select pg_temp.verificar(pg_temp.falta(:'lg') like '%Controles de rojo fenol por revisar: Extrusora A del % (3 omitidos); Extrusora B del %', 'los controles que faltaron en cada extrusora se dicen antes del dictamen');
select public.calidad_lote_ficha(:'lg') ->> 'version' as ver \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'lg', 'liberar', 'Aprobado por revisión', :'ver')) like '%Controles de rojo fenol por revisar%', 'encendido: un motivo no reemplaza la revisión de los controles omitidos');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_revisar_faltantes(%L, %L)', :'lg', 'Se revisó la bitácora')) like '42501%', 'los revisa Calidad, no quien registra');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_revisar_faltantes(%L, %L)', :'lg', '')) like '%qué se verificó%', 'y escribe qué verificó');
select public.calidad_revisar_faltantes(:'lg', 'Temperatura estable en la bitácora; ureasa dentro de límite') > 0;
select pg_temp.verificar(pg_temp.falta(:'lg') not like '%por revisar%' and (select bool_and(revisado_por = :'sup' and omitidos > 0 and minutos > 120) from public.calidad_faltantes where turno_id = :'turno'), 'una sola nota los da por revisados y el faltante queda escrito');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, null, %L)', :'lg', 'liberar', :'ver')) like '%Revisión pendiente%Escriba el motivo%', 'sin fundamento escrito no hay conformidad automática');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'lg', 'liberar', 'Aprobado por revisión', :'ver')) like '42501 La liberación la da una persona autorizada para Calidad%', 'sin autorización de Calidad no se libera');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'lg', 'liberar', 'Aprobado por revisión')) like '42501%', 'tampoco por la función de siempre');
savepoint antes_retener;
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, null)', :'lg', 'retener', 'Olor extraño en el silo')) is null, 'retener sí puede, aunque falten resultados');
rollback to antes_retener;
reset role; update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Prueba 696' where usuario_id = :'sup' and retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'cal', 'suplente', 'Prueba 696');
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'lg', 'liberar', 'Aprobado por revisión', :'ver')) like '%nadie libera su propia producción%', 'quien lo produjo no lo libera aunque sea de Calidad');
rollback to antes_retener;

-- ═════ Criterios 7 y 8 · Nueva producción, certificado con versiones y corrección con motivo
select pg_temp.como(:'sup');
select public.calidad_dictaminar(:'lg', 'liberar', 'Revisión: proteína aceptada sin límite aprobado', :'ver');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'lg') and (select version = 1 and not conforme and sustituida_en is null and jsonb_array_length(respaldo -> 'resultados') = 2 from public.coa_versiones where lote_id = :'lg'), 'libera y deja la versión 1 del certificado con su respaldo, sin llamarlo conforme');
select public.coa_registrar_consulta(:'lg', 'emision');
select pg_temp.verificar((select usuario_id = :'sup' and version = 1 from public.coa_consultas where lote_id = :'lg'), 'queda quién lo emitió');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.lab(%L, %L)', :'lg', jsonb_build_object('corrige_id', :'completo', 'valores', jsonb_build_object(:'p_pro', 34, :'p_ure', 0.1)))) like '%motivo de la corrección%', 'corregir un análisis pide motivo');
select pg_temp.lab(:'lg', jsonb_build_object('corrige_id', :'completo', 'correccion_motivo', 'El laboratorio rectificó el informe', 'valores', jsonb_build_object(:'p_pro', 34, :'p_ure', 0.1))) as corr \gset
select pg_temp.verificar((select (valores ->> :'p_pro')::numeric = 35.25 from public.analisis_lote where id = :'completo') and (select estado = 'en_analisis' from public.lotes_producidos where id = :'lg')
  and (select sustituida_en is not null and sustituida_motivo like '%rectificó%' from public.coa_versiones where lote_id = :'lg'), 'la corrección conserva la original, pide dictaminar de nuevo y deja sin vigencia el certificado');
select pg_temp.verificar(pg_temp.error_de(format('select public.coa_registrar_consulta(%L, %L)', :'lg', 'emision')) like '%no está vigente%', 'no se emite un certificado sin vigencia');
select pg_temp.como(:'sup');
select public.calidad_dictaminar(:'lg', 'liberar', 'Informe rectificado revisado', :'ver');
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where sustituida_en is null and version = 2) = 1 from public.coa_versiones where lote_id = :'lg'), 'el dictamen nuevo emite la versión 2 y conserva la 1');
-- El envasado no es producción nueva; la producción sí.
reset role; insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg) values (:'lg', 'ajuste', 'muestra', 'Muestra de prueba', -5);
set role authenticated;
select pg_temp.verificar(public.calidad_lote_ficha(:'lg') ->> 'version' = :'ver', 'sacar producto no cambia lo que la muestra cubre');
reset role; insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lg', 'produccion', 500); update public.lotes_producidos set kg_producidos = 10500, estado = 'en_analisis' where id = :'lg';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'lg', 'liberar', 'Informe rectificado revisado', :'ver')) like '%recibió producción después de abrir%', 'quien decide mirando la versión anterior no libera');
select pg_temp.verificar(pg_temp.falta(:'lg') like '%cubre la producción vigente%', 'y la muestra anterior ya no cubre el lote');
reset role;
-- Sacos de varios silos: todos los orígenes mandan, y una desviación abierta en uno también los frena.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos) values (:'har', 'P696-H', current_date - 1, 'granel', 'liberado', 'produccion', 8000) returning id as lh \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, unidades_producidas, kg_producidos, lote_origen_id) values (:'har', 'P696-S', current_date - 1, 'saco_50', 'en_analisis', 'produccion', 100, 5000, :'lh') returning id as ls \gset
insert into public.pruebas_rojo_fenol (lote_id, resultado, fotos, registrado_por) values (:'lh', 'revisar', '{}', :'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.falta(:'ls') like '%Desviaciones de proceso cerradas por Calidad (1 sin cerrar)%', 'una desviación abierta en el lote de silo frena a sus sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'ls', 'liberar', 'Todo conforme', public.calidad_lote_ficha(:'ls') ->> 'version')) like '%ubicación%Almacenes%', 'la nave no se le pide al analista: la registra Almacenes');
reset role; rollback to base;

-- ═════ Criterio 6 · Soya sin informe exigible
insert into public.productos (nombre, presentacion, control_fisico) values ('Soya 696', 'Sacos de 50 kg', true) returning id as soy \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values
  (:'soy', 'planta', 'Humedad 696', '%', 'numero', 9, 13, true, true, 1), (:'soy', 'planta', 'Impurezas 696', '%', 'numero', null, 1, true, true, 2), (:'soy', 'laboratorio', 'Grasa 696', '%', 'numero', 16, null, false, false, 3);
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, obligatorio, retiene, orden, clase_tamano) values (:'soy', 'planta', 'Grano C-1', '%', 'numero', true, false, 4, 'C-1');
select max(id::text) filter (where nombre like 'Gra%C-1') as p_c1, max(id::text) filter (where nombre like 'Hum%') as p_hum, max(id::text) filter (where nombre like 'Imp%') as p_imp from public.parametros_analisis where producto_id = :'soy' \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave, turno_id) values (:'soy', 'P696-C', current_date - 1, current_date + 60, 'saco_50', 'en_produccion', 'produccion', 100, 5000, 'Nave 1', :'turno') returning id as lc \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lc', 'produccion', 100, 5000);
select pg_temp.como(:'adm'); select public.fijar_control_produccion('calidad_operativa', true, 'Prueba 696') is not null;
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar((select cumple from public.requisitos_liberar(:'lc') where requisito like 'Informe externo: la plantilla autorizada no lo exige'), 'dice expresamente que el informe externo no se exige');
select pg_temp.lab(:'lc', jsonb_build_object('tipo', 'planta', 'laboratorio', null, 'numero_informe', null, 'archivos', '[]'::jsonb, 'valores', jsonb_build_object(:'p_hum', '11,4', :'p_imp', 0, :'p_c1', 96))) is not null;
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.falta(:'lc') is null, 'con su control de planta completo no le falta nada: el cero medido es dato y el calibre clasifica, no pide límite');
select public.calidad_dictaminar(:'lc', 'liberar', null, public.calidad_lote_ficha(:'lc') ->> 'version');
select pg_temp.verificar((select conforme and jsonb_array_length(respaldo -> 'resultados') = 3 from public.coa_versiones where lote_id = :'lc'), 'el certificado conforme lleva los resultados de planta que lo respaldan');
-- Selección de soya por punto y hora.
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', jsonb_build_object('tipo', 'seleccion', 'turno_id', :'turno', 'producto_id', :'soy', 'tomada_en', :'m1', 'punto', 'Salida de selección', 'evaluacion', 'conforme', 'valores', jsonb_build_object(:'p_imp', 1.4)))) like '%fuera de límite: Impurezas 696%', 'un valor fuera de límite no se declara conforme');
select pg_temp.proceso(jsonb_build_object('tipo', 'seleccion', 'turno_id', :'turno', 'producto_id', :'soy', 'tomada_en', :'m1', 'punto', 'Salida de selección', 'evaluacion', 'desviado', 'valores', jsonb_build_object(:'p_imp', '1,4'))) as sel \gset
select pg_temp.verificar(exists (select 1 from public.calidad_desviaciones where seleccion_id = :'sel' and descripcion like '%Impurezas 696%') and (select fuera_limite = '{Impurezas 696}' and limites -> 0 ->> 'maximo' = '1' from public.calidad_seleccion where id = :'sel'), 'la selección desviada abre su desviación y guarda el límite con que se evaluó');
reset role; rollback to base;

-- ═════ Auditoría 1 · Con el control apagado, ninguna vía anterior da conformidad sin respaldo
insert into public.productos (nombre, presentacion, producto_base_id, clase_tamano) values ('Harina gruesa 696', 'Sacos de 50 kg', :'har', 'C-1') returning id as har1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, turno_id) values (:'har', 'P696-A', current_date - 1, current_date + 60, 'granel', 'en_analisis', 'produccion', 10000, :'turno') returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'produccion', 10000);
insert into public.pruebas_rojo_fenol (lote_id, resultado, fotos) values (:'la', 'adecuado', '{}');
select pg_temp.verificar(not public.control_activo('calidad_operativa'), 'el control nuevo está apagado en esta parte');
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_analisis(%L, %L, %L)', :'la', 'laboratorio', '{"valores": {}}')) is not null, 'el formulario anterior tampoco guarda un análisis vacío');
select public.registrar_analisis(:'la', 'laboratorio', jsonb_build_object('valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1))) is not null;
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'la', 'liberar', 'Todo conforme')) like '%Para liberar falta%Informe externo con resultados y respaldo%', 'apagado: el dictamen anterior no libera con un informe sin número ni archivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_dictaminar(%L, %L, %L, %L)', :'la', 'liberar', 'Todo conforme', public.calidad_lote_ficha(:'la') ->> 'version')) like '%Para liberar falta%', 'apagado: el dictamen nuevo tampoco');
select pg_temp.verificar(pg_temp.error_de(format('select public.reclasificar_lote(%L, %L, %L, true, null)', :'la', :'har1', 'Todo conforme')) like '%Para liberar falta%', 'apagado: reclasificar y liberar en un paso tampoco');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.cambiar_estado_lote(uuid, text, text, boolean)', 'execute') is false, 'nadie cambia el estado llamando a la pieza interna');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_estado_lote(%L, %L, %L, true)', :'la', 'liberado', 'Paso interno')) like '%El lote no se libera: falta%', 'y ni una función interna lo libera sin respaldo');
-- Con el respaldo completo, la vía anterior sigue sirviendo; lo que faltó se decide con motivo escrito.
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.lab(:'la', jsonb_build_object('valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.1))) is not null;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null)', :'la', 'liberar')) like '%otivo%', 'apagado: sin límite aprobado o con controles omitidos pide el motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'la', 'liberar', 'Revisado con la bitácora del turno')) is null, 'apagado y con respaldo: la liberación de siempre funciona');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'la'), 'y el lote queda liberado');
-- Un resultado malo posterior le quita la conformidad.
select pg_temp.como(:'pro');
select public.registrar_analisis(:'la', 'laboratorio', jsonb_build_object('valores', jsonb_build_object(:'p_pro', 35, :'p_ure', 0.9))) is not null;
select pg_temp.verificar((select estado <> 'liberado' from public.lotes_producidos where id = :'la'), 'un resultado fuera de límite después de liberar le quita la conformidad');
reset role; rollback to base;

-- Sacos: heredan del silo solo si su lote de silo tiene respaldo y ningún requisito propio pendiente.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos) values (:'har', 'P696-G2', current_date - 1, 'granel', 'liberado', 'produccion', 8000) returning id as lh \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, unidades_producidas, kg_producidos, lote_origen_id, nave) values (:'har', 'P696-S2', current_date - 1, 'saco_50', 'en_analisis', 'produccion', 100, 5000, :'lh', 'Nave 1') returning id as ls \gset
savepoint sacos;
insert into public.pruebas_rojo_fenol (lote_id, resultado, fotos, registrado_por) values (:'ls', 'revisar', '{}', :'pro');
select public.sincronizar_sacos_silo(:'ls');
select pg_temp.verificar((select estado <> 'liberado' from public.lotes_producidos where id = :'ls'), 'los sacos con una desviación propia abierta no se liberan solos');
rollback to base;

-- ═════ Auditoría 2 · Una prueba «Adecuado» no levanta una retención (control apagado, vía anterior: solo para un lote sin turno con extrusoras)
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'har', 'P696-R', current_date - 1, current_date + 60, 'granel', 'en_analisis', 'produccion', 10000) returning id as lr \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lr', 'produccion', 10000);
set role authenticated; select pg_temp.como(:'cal');
select public.registrar_rojo_fenol(:'lr', 'crudo', '{}', null) is not null;
select public.registrar_rojo_fenol(:'lr', 'adecuado', '{}', null) is not null;
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'lr') and pg_temp.falta(:'lr') like '%sin cerrar%', '«Adecuado» queda anotado y el lote sigue retenido');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'lr', 'liberar', 'Ya salió adecuado')) like '42501%', 'apagado: la retención con desviación la resuelve Calidad, no quien liberaba antes');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'lr', 'liberar', 'Ya salió adecuado')) like '%Para liberar falta%Desviaciones de proceso cerradas por Calidad (1 sin cerrar)%', 'y Calidad tampoco libera sin cerrar antes la desviación');
select id as dr from public.calidad_desviaciones d where exists (select 1 from public.pruebas_rojo_fenol p where p.id = d.prueba_id and p.lote_id = :'lr') \gset
select public.calidad_cerrar_desviacion(:'dr', 'retenida', 'Se confirma la retención para reproceso');
select pg_temp.verificar(pg_temp.falta(:'lr') like '%Calidad confirmó la retención%', 'una retención confirmada solo sale por reproceso o rechazo');
reset role; rollback to base;

-- ═════ Auditoría 3 · La contramuestra es del mismo lote, equipo, turno y desviación
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, turno_id) values (:'har', 'P696-1', current_date - 1, current_date + 60, 'granel', 'en_produccion', 'produccion', 10000, :'turno') returning id as l1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, turno_id) values (:'har', 'P696-2', current_date - 1, current_date + 60, 'granel', 'en_produccion', 'produccion', 5000, :'turno') returning id as l2 \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'l1', 'produccion', 10000), (:'l2', 'produccion', 5000);
select id as dia from public.turnos_plantilla where hora_fin > hora_inicio limit 1 \gset
insert into public.lineas_planta (codigo, nombre) values ('prueba_otra', 'Otra 696') returning id as lin2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en) values (:'lin2', (now() at time zone 'America/La_Paz')::date - 2, :'dia', :'j1', '06:00', '14:00', now() - interval '2 days') returning id as otro \gset
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e1', 'lote_id', :'l1', 'resultado', 'revisar', 'tomada_en', :'m1')) as obs \gset
select id as d1 from public.calidad_desviaciones where prueba_id = :'obs' \gset
select jsonb_build_object('resultado', 'adecuado', 'tomada_en', :'m2', 'desviacion_id', :'d1') as contra \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || jsonb_build_object('lote_id', :'l2'))) like '%mismo lote que la prueba observada%', 'no se acepta de otro lote');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || jsonb_build_object('equipo_id', :'e2'))) like '%misma extrusora%', 'ni de otra extrusora');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || jsonb_build_object('turno_id', :'otro'))) like '%turno de la prueba observada%', 'ni anotada en otro turno');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || jsonb_build_object('tomada_en', :'m0'))) like '%después de la prueba observada%', 'ni tomada antes');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || '{"tipo": "seleccion"}')) like '%mismo control%', 'ni de otro control');
select pg_temp.proceso(:'contra'::jsonb) as c1 \gset
select pg_temp.verificar((select lote_id = :'l1' and equipo_id = :'e1' and turno_id = :'turno' from public.pruebas_rojo_fenol where id = :'c1'), 'sin elegir nada, toma lote, extrusora y turno de la observada');
-- Sin lote inicial.
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'resultado', 'crudo', 'tomada_en', :'m1')) as obs2 \gset
select id as d2 from public.calidad_desviaciones where prueba_id = :'obs2' \gset
select pg_temp.verificar(pg_temp.falta(:'l1') like '%Desviaciones de proceso cerradas por Calidad (2 sin cerrar)%' and pg_temp.falta(:'l2') like '%(1 sin cerrar)%', 'una observada sin lote frena a todos los lotes de su turno');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.proceso(%L)', :'contra'::jsonb || jsonb_build_object('desviacion_id', :'d2', 'lote_id', :'l2'))) like '%sin lote y vincúlelas juntas%', 'sin lote inicial, la contramuestra tampoco lo declara por su cuenta');
select pg_temp.proceso(:'contra'::jsonb || jsonb_build_object('desviacion_id', :'d2')) as c2 \gset
select public.calidad_seguir_desviacion(:'d2', '{"avisado_a": "Jefa de prueba", "accion": "Se subió la temperatura", "sin_evidencia": "Cámara averiada"}') is not null;
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cerrar_desviacion(%L, %L, %L)', :'d2', 'corregida', 'Contramuestra conforme')) like '%Vincule primero la muestra observada a su lote%', 'no se cierra mientras no se sepa el lote afectado');
select pg_temp.como(:'cal');
select public.calidad_vincular_muestras(:'l2', array[:'c2']::uuid[]) = 2;
select pg_temp.verificar((select count(*) = 2 from public.pruebas_rojo_fenol where id in (:'obs2', :'c2') and lote_id = :'l2') and (select estado = 'retenido' from public.lotes_producidos where id = :'l2'), 'observada y contramuestra se vinculan juntas y el «Crudo» retiene el lote');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_vincular_muestras(%L, array[%L]::uuid[])', :'l1', :'obs2')) like '%otro lote%', 'y ya no pasan a otro');
select pg_temp.como(:'sup');
select public.calidad_cerrar_desviacion(:'d2', 'corregida', 'Contramuestra conforme de la misma extrusora');
select pg_temp.verificar((select cerrada_en is not null from public.calidad_desviaciones where id = :'d2') and (select estado = 'retenido' from public.lotes_producidos where id = :'l2'), 'la cierra Calidad; el lote espera su dictamen');
reset role; rollback to base;

-- ═════ Auditoría 5 · Controles omitidos según la marcha declarada de cada extrusora
create function pg_temp.omitidos(p_turno uuid, p_equipo uuid) returns text language sql as $$ select string_agg(f.tipo || ':' || coalesce(f.minutos::text, '-') || ':' || coalesce(f.omitidos::text, '-'), ' ' order by f.desde) from public.calidad__faltantes_turno(p_turno) f where f.equipo_id = p_equipo $$;
select marcha_desde as ini, (fecha + 1 + time '06:00') at time zone 'America/La_Paz' as fin from public.turnos_planta where id = :'turno' \gset
insert into public.pruebas_rojo_fenol (turno_id, equipo_id, tomada_en, resultado, fotos, registrado_por) select :'turno', :'e1', :'ini'::timestamptz + make_interval(mins => m), 'adecuado', '{}', :'pro' from unnest(array[110, 220, 330, 440]) m;
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e1') is null, 'con una prueba dentro de cada 120 minutos no falta nada');
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e2') = 'omitido:470:3', 'la otra extrusora, sin pruebas en 7 h 50 min de marcha, tiene tres omitidos');
select id as mot from public.motivos_planta where tipo = 'parada' and nombre !~* 'el[eé]ctric' limit 1 \gset
savepoint marcha;
insert into public.eventos_turno (uid, turno_id, tipo, parada_tipo, minutos, motivo_id, parada_inicio, parada_fin, equipo_id) values (gen_random_uuid(), :'turno', 'parada', 'planificada', 300, :'mot', :'ini'::timestamptz + interval '1 hour', :'ini'::timestamptz + interval '6 hours', :'e2');
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e2') = 'omitido:170:1', 'la parada declarada se descuenta: 470 menos 300 minutos');
rollback to marcha;
insert into public.eventos_turno (uid, turno_id, tipo, parada_tipo, minutos, motivo_id) values (gen_random_uuid(), :'turno', 'parada', 'planificada', 300, :'mot');
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e2') = 'omitido:470:3' and (select max(paradas_sin_hora) = 300 from public.calidad__faltantes_turno(:'turno')), 'una parada sin hora no se supone: se informa aparte');
rollback to marcha;
-- Una muestra tardía cubre el hueco, pero no borra que faltó.
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'resultado', 'adecuado', 'tomada_en', :'ini'::timestamptz + make_interval(mins => m))) is not null from unnest(array[110, 220, 330, 440]) m;
reset role;
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e2') is null and exists (select 1 from public.calidad_faltantes where turno_id = :'turno' and equipo_id = :'e2' and minutos = 470 and cubierto_en is not null and revisado_en is null), 'lo anotado tarde no borra el faltante: queda para revisión');
rollback to marcha;
-- Turno que siguió trabajando después de una muestra tardía: quedan los dos registros y el mismo tramo no se cuenta dos veces.
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.proceso(jsonb_build_object('turno_id', :'turno', 'equipo_id', :'e2', 'resultado', 'adecuado', 'tomada_en', :'ini'::timestamptz + interval '110 minutes')) is not null;
reset role;
update public.calidad_faltantes set hasta = hasta - interval '1 hour', minutos = 410 where turno_id = :'turno' and equipo_id = :'e2';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, turno_id) values (:'har', 'P696-T', current_date - 1, current_date + 60, 'granel', 'en_analisis', 'produccion', 10000, :'turno') returning id as lt \gset
select pg_temp.verificar((select count(*) = 2 and sum(omitidos) = 5 from public.calidad__faltantes_lote(:'lt') f join public.equipos_planta e on e.nombre = f.equipo where e.id = :'e2')
  and pg_temp.falta(:'lt') like '%Extrusora B del % (3 omitidos)%', 'tramo que siguió creciendo: dos registros, tres omitidos');
rollback to marcha;
update public.turnos_planta set marcha_desde = null where id = :'turno';
select pg_temp.verificar(pg_temp.omitidos(:'turno', :'e2') = 'sin_horario:-:-', 'sin arranque declarado no se inventan minutos: se dice que falta la marcha');
reset role; rollback to base;

-- ═════ Auditoría 8 · Humedad en planta y soya sin informe, con el control apagado
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, obligatorio, retiene, orden) values (:'har', 'planta', 'Humedad', '%', 'numero', true, false, 0) returning id as p_hm \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'har', 'P696-V', current_date - 9, current_date + 60, 'granel', 'liberado', 'produccion', 8000) returning id as lv \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos, valores) values (:'lv', 'laboratorio', 'Laboratorio 696', 'INF-ANT', '{}', jsonb_build_object(:'p_hm', 6.5, :'p_ure', 0.1));
select pg_temp.verificar((select momento = 'planta' and valor = '6.5' from public.calidad__evaluacion(:'lv') where parametro_id = :'p_hm') and (select estado = 'liberado' from public.lotes_producidos where id = :'lv'), 'la humedad ya informada por el laboratorio conserva su valor y el lote no cambia');
select pg_temp.verificar(not exists (select 1 from public.parametros_analisis p join public.productos x on x.id = p.producto_id where x.control_rojo_fenol and p.momento = 'laboratorio' and p.activo and lower(btrim(p.nombre)) = 'humedad'), 'la humedad de harina no se pide al laboratorio');
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'har', 'P696-W', current_date - 1, current_date + 60, 'granel', 'en_analisis', 'produccion', 8000) returning id as lw \gset
select pg_temp.verificar(pg_temp.falta(:'lw') like '%Control de planta completo: falta Humedad%' and pg_temp.falta(:'lw') like '%Informe externo con resultados y respaldo: falta Proteína 696, Ureasa 696%', 'harina: humedad en planta; proteína y ureasa por el informe externo');
insert into public.productos (nombre, presentacion, control_fisico) values ('Soya apagada 696', 'Sacos de 50 kg', true) returning id as so2 \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values (:'so2', 'planta', 'Humedad 696', '%', 'numero', 9, 13, true, true, 1), (:'so2', 'laboratorio', 'Grasa 696', '%', 'numero', 16, null, false, false, 2);
select id as p_h2 from public.parametros_analisis where producto_id = :'so2' and momento = 'planta' \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave) values (:'so2', 'P696-Y', current_date - 1, current_date + 60, 'saco_50', 'en_analisis', 'produccion', 100, 5000, 'Nave 1') returning id as ly \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'ly', 'produccion', 100, 5000);
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.falta(:'ly') like '%Control de planta completo: falta Humedad 696%' and pg_temp.falta(:'ly') not like '%nforme%', 'soya: se pide su control de planta y ningún certificado');
select pg_temp.lab(:'ly', jsonb_build_object('tipo', 'planta', 'laboratorio', null, 'numero_informe', null, 'archivos', '[]'::jsonb, 'valores', jsonb_build_object(:'p_h2', 11))) is not null;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null)', :'ly', 'liberar')) is null, 'y se libera sin cargar un certificado vacío');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'ly'), 'la soya queda liberada');
reset role; rollback to base;

-- ═════ Auditoría 6 · Calidad no asigna la nave
insert into public.productos (nombre, presentacion, control_fisico) values ('Soya nave 696', 'Sacos de 50 kg', true) returning id as so3 \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values (:'so3', 'planta', 'Humedad 696', '%', 'numero', 9, 13, true, true, 1) returning id as p_h3 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos) values (:'so3', 'P696-N', current_date - 1, current_date + 60, 'saco_50', 'en_analisis', 'produccion', 100, 5000) returning id as ln \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'ln', 'produccion', 100, 5000);
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.lab(:'ln', jsonb_build_object('tipo', 'planta', 'laboratorio', null, 'numero_informe', null, 'archivos', '[]'::jsonb, 'valores', jsonb_build_object(:'p_h3', 11))) is not null;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null, %L)', :'ln', 'liberar', 'Nave 7')) like '%Falta la nave del lote: la registra Almacenes%' and (select nave is null and estado = 'en_analisis' from public.lotes_producidos where id = :'ln'), 'aunque un formulario anterior mande una nave, el dictamen no la escribe');
reset role; rollback to base;

-- ═════ Criterio 2 · Recepción sobre el registro de Báscula
insert into public.productos (nombre, tipo_material) values ('Grano 696', 'materia_prima') returning id as gra \gset
insert into public.proveedores (codigo, nombre) values ('P696', 'Proveedor 696') returning id as prv \gset
insert into public.silos (codigo, nombre) values ('P696', 'Silo 696') returning id as sil \gset
insert into public.recepciones_planta (silo_id, tipo, estado, fecha, entrada_en, proveedor_id, producto_id, placa, bruto_kg, humedad_pct, impurezas_pct, humedad_base, impurezas_base, olor, insectos_vivos, decision, decision_en, decision_momento)
  values (:'sil', 'materia_prima', 'en_planta', now(), now(), :'prv', :'gra', '696XYZ', 38000, 12, 0.5, 13, 1, 'normal', false, 'aceptada', now(), 'entrada') returning id as rec \gset
create function pg_temp.eval(p_id uuid, p jsonb) returns uuid language sql as $$ select public.calidad_evaluar_recepcion(p_id, jsonb_build_object('uid', gen_random_uuid(), 'tomada_en', now() - interval '3 minutes', 'humedad_pct', 12, 'impurezas_pct', 0.5) || p) $$;
grant execute on function pg_temp.eval(uuid, jsonb) to authenticated;
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"insectos_vivos": "false", "decision": "aceptar"}')) like '%olor%', 'el olor no se da por bueno');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"olor": "normal", "decision": "aceptar"}')) like '%insectos%', 'los insectos tampoco');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"olor": "normal", "insectos_vivos": "false"}')) like '%Elija qué hacer%', 'ni la decisión');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"olor": "moho", "insectos_vivos": "false", "decision": "aceptar", "cambio_motivo": "Nueva revisión"}')) like '%No se puede aceptar sin condición%', 'con moho no se acepta sin condición');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"olor": "moho", "insectos_vivos": "false", "decision": "rechazar", "motivo": "Olor a moho en la muestra", "cambio_motivo": "Nueva revisión"}')) like '42501%', 'cambiar la decisión sigue siendo de quien la autoriza');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'rec', '{"olor": "moho", "insectos_vivos": "false", "decision": "condicion", "motivo": "Olor leve a moho", "cambio_motivo": "Nueva revisión"}')) like '%medida%', 'con condición pide medida, responsable y seguimiento');
savepoint antes_decidir;
select pg_temp.eval(:'rec', '{"olor": "moho", "insectos_vivos": "false", "decision": "condicion", "motivo": "Olor leve a moho", "cambio_motivo": "Nueva revisión", "medida": "Descargar aparte", "responsable": "Encargada 696", "seguimiento": "Revisar en 24 horas"}') is not null;
select pg_temp.verificar((select decision = 'condicion' and olor = 'moho' and bruto_kg = 38000 from public.recepciones_planta where id = :'rec') and (select antes ->> 'olor' = 'normal' and despues ->> 'olor' = 'moho' from public.calidad_recepciones where recepcion_id = :'rec'), 'Báscula ve la condición, el peso no cambia y queda el antes y el después');
rollback to antes_decidir;
select pg_temp.eval(:'rec', '{"olor": "moho", "insectos_vivos": "true", "decision": "rechazar", "motivo": "Insectos vivos y moho", "cambio_motivo": "Nueva revisión"}') is not null;
select public.registrar_salida_recepcion(:'rec', '{"tara_kg": 14000, "ticket": "T696"}') is not null;
select pg_temp.verificar((select estado = 'rechazada' and lote_id is null and tara_kg is null and bruto_kg = 38000 from public.recepciones_planta where id = :'rec'), 'rechazado: Báscula ya no puede cerrarlo como descarga ni crea lote, y el peso no cambia');
reset role; rollback to base;

-- ═════ Auditoría 7 · Una sola evaluación: Báscula pesa y deja la muestra a Calidad
insert into public.productos (nombre, tipo_material) values ('Grano 696 B', 'materia_prima') returning id as gra \gset
insert into public.proveedores (codigo, nombre) values ('P696B', 'Proveedor 696 B') returning id as prv \gset
insert into public.proveedores_tipos (proveedor_id, tipo_id) select :'prv', id from public.tipos_proveedor where activo and recepcion = 'materia_prima' limit 1 on conflict do nothing;
insert into public.silos (codigo, nombre) values ('P696B', 'Silo 696 B') returning id as sil \gset
create function pg_temp.eval(p_id uuid, p jsonb) returns uuid language sql as $$ select public.calidad_evaluar_recepcion(p_id, jsonb_build_object('uid', gen_random_uuid(), 'tomada_en', now() - interval '1 minute', 'humedad_pct', 12, 'impurezas_pct', 0.5) || p) $$;
grant execute on function pg_temp.eval(uuid, jsonb) to authenticated;
set role authenticated; select pg_temp.como(:'alm');
select public.registrar_entrada_recepcion(jsonb_build_object('uid', gen_random_uuid(), 'proveedor_id', :'prv', 'producto_id', :'gra', 'silo_id', :'sil', 'placa', '696QWE', 'guia', 'G-696', 'ticket', 'T-696', 'bruto_kg', 38000, 'evalua_calidad', true)) as pend \gset
select pg_temp.verificar((select evalua_calidad and decision is null and humedad_pct is null and olor is null and bruto_kg = 38000 and estado = 'en_planta' from public.recepciones_planta where id = :'pend') and (select count(*) = 0 from public.recepciones_decisiones where recepcion_id = :'pend'), 'Báscula solo pesa: ni muestra ni decisión supuestas');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_salida_recepcion(%L, %L)', :'pend', '{"tara_kg": 14000, "ticket": "T696B"}')) like '%Falta la evaluación de Calidad%', 'sin la evaluación el camión no cierra su descarga');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.eval(%L, %L)', :'pend', '{"olor": "normal", "insectos_vivos": "false", "decision": "rechazar", "motivo": "Humedad muy alta"}')) like '42501%', 'rechazar sigue siendo de quien lo autoriza');
select pg_temp.eval(:'pend', '{"olor": "normal", "insectos_vivos": "false", "decision": "aceptar"}') is not null;
select pg_temp.verificar((select decision = 'aceptada' and decision_momento = 'entrada' and humedad_pct = 12 from public.recepciones_planta where id = :'pend') and (select count(*) = 1 from public.recepciones_decisiones where recepcion_id = :'pend'), 'Calidad evalúa y decide una vez, y Báscula ve esa misma decisión');
select public.registrar_salida_recepcion(:'pend', '{"tara_kg": 14000, "ticket": "T696B"}') is not null;
select pg_temp.verificar((select estado = 'cerrada' and lote_id is not null from public.recepciones_planta where id = :'pend') and (select count(*) = 1 from public.recepciones_decisiones where recepcion_id = :'pend'), 'la salida se registra sin volver a decidir');
reset role; rollback to base;

-- ═════ Criterio 8 · Nada de lo anterior cambió
select pg_temp.verificar((select count(*) || '/' || coalesce(sum(saldo_kg), 0) from public.lotes_producidos) = :'saldos', 'los lotes y saldos que había siguen iguales');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.calidad_desviaciones', 'insert') and not has_table_privilege('authenticated', 'public.coa_versiones', 'update'), 'nadie escribe directo en los registros de Calidad');
rollback;
