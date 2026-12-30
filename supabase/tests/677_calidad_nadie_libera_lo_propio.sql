-- Cuarta ronda · Nadie libera su propia producción, por ningún camino y con cualquier cargo; y los avisos antes de designar titular y suplente.
-- Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 677', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
update public.exi_politica set calidad_obligatoria = true, proteger_reservas = false;

-- Un turno con jefe de apertura (administrador), jefe de cierre (titular), personal (gerente) y un ausente (suplente); el lote lo registró «Pro66».
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe apertura 677', 'x'), ('Jefe cierre 677', 'x'), ('Jefe firma 677', 'x');
select max(id::text) filter (where nombre like '%apertura 677') as j1, max(id::text) filter (where nombre like '%cierre 677') as j2, max(id::text) filter (where nombre like '%firma 677') as j3 from public.jefes_turno \gset
insert into public.trabajadores (nombre, usuario_id, jefe_turno_id) values ('Trabajador 677 A', :'adm', :'j1'), ('Trabajador 677 C', :'cal', :'j2'), ('Trabajador 677 F', :'log', :'j3');
insert into public.trabajadores (nombre, usuario_id) values ('Trabajador 677 G', :'ger') returning id as tg \gset
insert into public.trabajadores (nombre, usuario_id) values ('Trabajador 677 S', :'sup') returning id as ts \gset
insert into public.lineas_planta (codigo, nombre) values ('prueba_calidad', 'Línea 677') returning id as linea \gset
select id as plantilla from public.turnos_plantilla where activo order by nombre limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id) values (:'linea', public.erp__hoy() - 1, :'plantilla', :'j1') returning id as turno \gset
insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, horas) values (:'turno', :'tg', 'operador', 'presente', 12), (:'turno', :'ts', 'operador', 'falto', 0);
set local session_replication_role = replica; update public.turnos_planta set jefe_cierre_id = :'j2', estado = 'cerrado', cerrado_en = now() where id = :'turno'; set local session_replication_role = origin;
create function pg_temp.producido(p_codigo text, p_prod uuid, p_turno uuid, p_quien uuid) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave, turno_id, registrado_por)
    values (p_prod, p_codigo, public.erp__hoy() - 1, public.erp__hoy() + 60, 'saco_50', 'en_analisis', 'produccion', 100, 5000, 'Nave 1', p_turno, p_quien) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, registrado_por) values (v, 'produccion', 100, 5000, p_quien);
  insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (v, 'laboratorio', 'Laboratorio 677', 'INF-677', '{}');
  return v;
end $$;
select public.erp__hoy() - 1 as ayer \gset
select pg_temp.producido('P677-T', :'prod', :'turno', :'pro') as lt \gset
select format('select public.decidir_lote(%L, %L, null, %L)', :'lt', 'liberar', 'Todo conforme') as liberar \gset
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'cal', 'titular', 'Prueba 677'), (:'sup', 'suplente', 'Prueba 677');
select pg_temp.como(null);
savepoint base;

-- a) Liberar: ni quien registró, ni los jefes, ni el personal, sea cual sea su cargo.
set role authenticated;
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted registró su producción o envasado (lote P677-T): nadie libera su propia producción. Puede hacerlo Persona Sup66 (suplente de Calidad)%', 'quien lo registró no lo libera y se le dice quién sí');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted fue jefe del turno que lo produjo%', 'ni el jefe de apertura, aunque sea administrador');
select pg_temp.como(:'cal');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted fue jefe del turno que lo produjo%', 'ni el jefe de cierre, aunque sea el titular de Calidad');
select pg_temp.verificar((select motivo = 'fue jefe del turno que lo produjo' and quien like 'Persona Sup66 (suplente de Calidad)%' from public.calidad_mis_lotes(array[:'lt', :'lib']::uuid[])) and (select count(*) = 1 from public.calidad_mis_lotes(array[:'lt', :'lib']::uuid[])), 'la pantalla lo sabe antes de pulsar');
reset role;
update public.usuarios set perfiles = '{gerencia,produccion}' where id = :'ger';
set role authenticated; select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted figura en el personal del turno que lo produjo%', 'ni quien trabajó en el turno, aunque sea el gerente general');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'lt', 'retener', 'Olor extraño en dos sacos')) is null, 'retener lo propio sí se puede: nunca deja más libre un lote');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(:'liberar') is null, 'el suplente, que faltó ese día, sí puede');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'lt'), 'y el lote queda liberado');
reset role; rollback to base;

-- b) Quien firmó o registró el envasado que alimenta el lote.
insert into public.silos (codigo, nombre) values ('S677', 'Silo 677') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, registrado_por) values (:'prod', 'P677-E', public.erp__hoy(), public.erp__hoy() + 60, 'saco_50', 'en_analisis', 'produccion', 10, 500, :'gua') returning id as le \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'le', 'laboratorio', 'Laboratorio 677', 'INF-677', '{}');
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, jefe_id, registrado_por) values (gen_random_uuid(), :'silo', :'linea', :'prod', 'saco_50', 10, 500, now(), :'j3', :'alm') returning id as env1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, registrado_por) values (:'le', 'produccion', 10, 500, :'env1', :'gua');
select format('select public.decidir_lote(%L, %L, null, %L)', :'le', 'liberar', 'Todo conforme') as liberar_e \gset
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(:'liberar_e') like '42501 Usted firmó su producción o envasado%', 'quien firmó el envasado con su PIN no lo libera');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(:'liberar_e') like '42501 Usted registró su producción o envasado%', 'ni quien lo registró');
reset role; savepoint envasado;
update public.envasados_silo set anulado_en = now(), anulado_por = :'alm', motivo_anulacion = 'Prueba 677' where id = :'env1';
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) = 0 from public.calidad_mis_lotes(array[:'le']::uuid[])), 'un envasado anulado no lo inhabilita');
reset role; rollback to envasado;
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(:'liberar_e') is null, 'otra persona sí lo libera');
reset role; rollback to base;

-- c) Reclasificar y liberar en un paso, y liberar una parte retenida.
insert into public.productos (nombre, presentacion, producto_base_id, clase_tamano) values ('Harina gruesa 677', 'Sacos de 50 kg', :'prod', 'C-1') returning id as pg \gset
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.reclasificar_lote(%L, %L, %L, true, null)', :'lt', :'pg', 'Cambio de producto 677')) like '%nadie libera su propia producción%', 'reclasificar no es un atajo para liberar');
reset role;
update public.lotes_producidos set estado = 'liberado' where id = :'lt';
insert into public.exi_retenciones (lote_id, origen, kg, motivo) values (:'lt', 'calidad', 500, 'Parte en duda 677') returning id as r1 \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_retencion_decidir(%L, %L, 10, %L)', :'r1', 'liberar', 'Revisado y conforme')) like '42501 Usted registró su producción%', 'ni para liberar una parte retenida');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_retencion_decidir(%L, %L, 10, %L)', :'r1', 'liberar', 'Revisado y conforme')) is null, 'otra persona libera la parte');
reset role; rollback to base;

-- d) La excepción de Gerencia.
-- Otras pruebas dejan sus propios gerentes: aquí solo cuentan los de esta.
set local session_replication_role = replica;
update public.usuarios set activo = false where id not in (:'ger', :'geb') and ('gerencia' = any (perfiles) or id in (select usuario_id from public.erp_cargos where cargo = 'gerente_general'));
set local session_replication_role = origin;
set role authenticated; select pg_temp.como(:'alm');
select public.calidad_excepcion_pedir(:'a1', null, :'lt', 'Falta solo la firma del dictamen') as x1 \gset
select jsonb_build_object('motivo', 'Análisis conforme, falta la firma', 'condiciones', 'Entrega en destino único', 'referencia', 'Acta de prueba 677', 'vence_en', now() + interval '10 hours') as datos \gset
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'datos')) like '42501 Usted figura en el personal%nadie autoriza una excepción para su propia producción. Puede hacerlo Persona Geb66%', 'el gerente que trabajó en el turno no autoriza la excepción de ese lote');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'datos')) like '42501 La excepción la decide Gerencia%', 'administrar el sistema no alcanza para autorizar');
reset role; savepoint cargo_gg;
insert into public.erp_cargos (usuario_id, cargo) values (:'adm', 'gerente_general');
set role authenticated; select pg_temp.como(:'adm');
select pg_temp.verificar(public.calidad__decide_excepcion() and pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'datos')) like '42501 Usted fue jefe%', 'el Gerente General decide, pero tampoco la de su propia producción');
reset role; rollback to cargo_gg; set role authenticated;
select pg_temp.como(:'geb');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'datos')) is null, 'otra persona de Gerencia sí');
reset role; rollback to base;

-- e) Inventario inicial: nace liberado, no sirve para dar de alta lo propio.
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_lote_producido(%L)', jsonb_build_object('producto_id', :'prod', 'codigo', 'P677-I', 'fecha_produccion', :'ayer'::date, 'presentacion', 'saco_50', 'unidades', 10, 'inicial', true, 'nave', 'Nave 1'))) like '42501 Usted trabajó en la producción de ese producto%', 'no se da de alta como inventario inicial la producción propia');
reset role; rollback to base;

-- f) Prueba de rojo fenol de quien produjo: levanta la retención, no libera.
update public.productos set control_rojo_fenol = true where id = :'prod';
update public.lotes_producidos set estado = 'liberado' where id = :'lt';
create function pg_temp.fenol(p_lote uuid, p_quien uuid, p_cruda uuid) returns text language plpgsql as $$
begin
  perform pg_temp.como(p_cruda); perform public.registrar_rojo_fenol(p_lote, 'crudo', '{}', null);
  update public.pruebas_rojo_fenol set creado_en = creado_en - interval '1 hour' where lote_id = p_lote;
  update public.cambios_estado_lote set creado_en = creado_en - interval '1 hour' where lote_id = p_lote;
  perform pg_temp.como(p_quien); perform public.registrar_rojo_fenol(p_lote, 'adecuado', '{}', null);
  return (select estado from public.lotes_producidos where id = p_lote);
end $$;
savepoint fenol;
select pg_temp.verificar(pg_temp.fenol(:'lt', :'pro', :'sup') = 'en_analisis', 'su prueba «Adecuado» deja el lote en análisis, no liberado');
rollback to fenol;
select pg_temp.verificar(pg_temp.fenol(:'lt', :'sup', :'pro') = 'liberado', 'la de otra persona lo devuelve a como estaba');
rollback to base;

-- Los sacos heredan el dictamen del silo, salvo que lo haya dado quien los envasó.
insert into public.silos (codigo, nombre) values ('S677', 'Silo 677') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, silo_id, registrado_por) values (:'prod', 'P677-SILO', public.erp__hoy(), public.erp__hoy() + 60, 'granel', 'en_analisis', 'produccion', 5000, :'silo', :'pro') returning id as ls \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave, registrado_por) values (:'prod', 'P677-SACOS', public.erp__hoy(), public.erp__hoy() + 60, 'saco_50', 'en_analisis', 'produccion', 10, 500, 'Nave 1', :'alm') returning id as lsa \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'ls', 'laboratorio', 'Laboratorio 677', 'INF-677', '{}');
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, registrado_por, detalle) values (gen_random_uuid(), :'silo', :'linea', :'prod', 'saco_50', 10, 500, now(), :'alm', jsonb_build_object('partes', jsonb_build_array(jsonb_build_object('lote_id', :'lsa', 'origen_id', :'ls')))) returning id as env1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, registrado_por) values (:'lsa', 'produccion', 10, 500, :'env1', :'alm');
savepoint silo;
set role authenticated; select pg_temp.como(:'sup'); select public.decidir_lote(:'ls', 'liberar', null, 'Todo conforme') \g /dev/null
select pg_temp.verificar((select count(*) = 2 from public.lotes_producidos where id in (:'ls', :'lsa') and estado = 'liberado'), 'otra persona libera el silo y sus sacos quedan liberados');
reset role; rollback to silo;
set role authenticated; select pg_temp.como(:'alm'); select public.decidir_lote(:'ls', 'liberar', null, 'Todo conforme') \g /dev/null
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'ls') and (select estado = 'en_analisis' from public.lotes_producidos where id = :'lsa'), 'si lo libera quien envasó, los sacos esperan a otra persona');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null, %L)', :'lsa', 'liberar', 'Todo conforme')) like '42501 Usted registró su producción%', 'y quien produjo el granel tampoco libera los sacos que salieron de él');
reset role; rollback to base;

-- HIS-EXT: el dictamen lo da Calidad, pero no la persona que trabajó en ese lote.
insert into public.silos (codigo, nombre) values ('H677', 'Silo HIS 677') returning id as sh \gset
insert into public.motivos_planta (tipo, nombre, destino, silo_id, producto_id) values ('merma', 'Rechazo 677', 'his_ext', :'sh', :'prod');
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos, silo_id, clase, turno_id) values (:'prod', 'P677-HIS', public.erp__hoy() - 1, public.erp__hoy() + 60, 'granel', 'en_analisis', 'produccion', 500, :'sh', 'subproducto', :'turno') returning id as lh \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'lh', 'laboratorio', 'Laboratorio 677', 'INF-677', '{}');
set role authenticated; select pg_temp.como(:'cal');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_dictaminar(%L, gen_random_uuid(), %L, %L)', :'lh', 'apto', 'Revisado y conforme')) like '42501 Usted fue jefe%nadie dictamina su propia producción%Persona Sup66%', 'el titular que fue jefe del turno no dictamina su HIS-EXT');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_dictaminar(%L, gen_random_uuid(), %L, %L)', :'lh', 'apto', 'Revisado y conforme')) is null, 'el suplente sí');
reset role; rollback to base;

-- g) Los dictámenes anteriores no se tocan.
set local session_replication_role = replica;
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, registrado_por) values (:'lt', 'en_analisis', 'liberado', 'Dictamen anterior 677', false, :'pro');
update public.lotes_producidos set estado = 'liberado' where id = :'lt';
set local session_replication_role = origin;
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(public.cargar_lote_producido(:'a1', :'lt', 10) is not null, 'un lote que su productor liberó antes de la regla sigue liberado y se carga');
reset role; rollback to base;

-- h) Antes de designar: qué falta y qué conflicto habría. No escribe nada.
create temp table antes on commit drop as select id, perfiles, rol, activo from public.usuarios;
set role authenticated; select pg_temp.como(:'adm');
select pg_temp.verificar((select avisos::text like '%Está registrado como jefe de turno%' and avisos::text not like '%Le falta el perfil%' from public.calidad_candidatos() where id = :'cal')
  and (select avisos::text like '%Le falta el perfil de Producción, Almacén o Logística%' and avisos::text like '%Figuró en el personal de 1 turno%' from public.calidad_candidatos() where id = :'ger')
  and (select avisos::text like '%por dictaminar en los que trabajó%' from public.calidad_candidatos() where id = :'pro')
  and (select avisos::text like '%No tiene ficha de Personal%' from public.calidad_candidatos() where id = :'alm')
  and (select avisos = '[]' from public.calidad_candidatos() where id = :'sup'), 'avisa el perfil que falta, el jefe de turno, el personal y quien registró producción');
select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) = 0 from public.calidad_candidatos()), 'solo Gerencia y el administrador ven los candidatos');
select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.calidad_mis_lotes(array[%L]::uuid[])', :'lt')) like '42501%', 'Portería no consulta la producción de los lotes');
reset role;
select pg_temp.verificar(not exists (select 1 from public.usuarios u join antes a using (id) where (u.perfiles, u.rol, u.activo) is distinct from (a.perfiles, a.rol, a.activo)), 'mirar los candidatos no cambia ningún permiso');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (%L, %L, %L)', :'cal', 'suplente', 'Prueba 677')) is not null, 'titular y suplente no pueden ser la misma persona');
rollback;
