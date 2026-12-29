-- Nadie libera su propia producción aunque falte vincular un usuario, y el inventario inicial necesita respaldo de Calidad.
-- Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 694', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
update public.trabajadores set activo = false;
update public.jefes_turno set activo = false;
create function pg_temp.confirmar() returns void language plpgsql as $$ begin set constraints all immediate; set constraints all deferred; end $$;

-- Un turno con un jefe vinculado («cal») y una operaria sin usuario. Quien quiere liberar («pro») no tiene ficha.
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 694', 'x') returning id as j1 \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe suelto 694', 'x') returning id as j2 \gset
insert into public.trabajadores (nombre, usuario_id, jefe_turno_id, categoria, area) values ('Ficha Cal 694', :'cal', :'j1', 'supervisor', 'planta'), ('Ficha Suelto 694', null, :'j2', 'jefe_turno', 'planta');
insert into public.trabajadores (nombre, categoria, area) values ('Operaria 694', 'operario', 'planta') returning id as op \gset
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Log 694', :'log', 'otro', 'oficina') returning id as tlog \gset
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 694', :'sup', 'otro', 'planta') returning id as tsup \gset
insert into public.lineas_planta (codigo, nombre) values ('prueba_vinculo', 'Línea 694') returning id as linea \gset
select id as plantilla from public.turnos_plantilla where activo order by nombre limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id) values (:'linea', public.erp__hoy() - 1, :'plantilla', :'j1') returning id as turno \gset
insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, horas) values (:'turno', :'op', 'operador', 'presente', 12);
select pg_temp.confirmar();
set local session_replication_role = replica; update public.turnos_planta set jefe_cierre_id = :'j1', estado = 'cerrado', cerrado_en = now() where id = :'turno'; set local session_replication_role = origin;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave, turno_id)
  values (:'prod', 'P694-T', public.erp__hoy() - 1, public.erp__hoy() + 60, 'saco_50', 'en_analisis', 'produccion', 100, 5000, 'Nave 1', :'turno') returning id as lt \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lt', 'produccion', 100, 5000);
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'lt', 'laboratorio', 'Laboratorio 694', 'INF-694', '{}');
select format('select public.decidir_lote(%L, %L, null, %L)', :'lt', 'liberar', 'Todo conforme') as liberar \gset
select pg_temp.como(null);
savepoint base;

-- a) Sin ficha no se puede descartar que sea la persona sin usuario: no libera. Con ficha propia, sí.
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted no tiene ficha de Personal con su usuario, y en ese lote trabajaron 1 persona(s) sin usuario vinculado (lote P694-T). Puede hacerlo %Catálogos › Personal%', 'quien no tiene ficha no libera un lote donde trabajó alguien sin usuario');
select pg_temp.verificar((select motivo like 'no tiene ficha de Personal%' from public.calidad_mis_lotes(array[:'lt']::uuid[])), 'y la pantalla del lote se lo dice antes de intentarlo');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L)', :'lt', 'retener', 'Olor extraño en dos sacos')) is null, 'retener sí puede');
reset role; rollback to base; set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(:'liberar') is null, 'quien es ajeno e identificado no tropieza');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'lt'), 'quien está identificado y no participó sí libera, aunque la operaria no tenga usuario');
reset role; rollback to base;

-- b) Turno sin personal anotado: ni quien no tiene ficha ni quien trabaja en planta pueden probar que no estuvieron.
delete from public.turno_personal where turno_id = :'turno';
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted no tiene ficha de Personal con su usuario, y el turno del % no tiene anotado su personal%', 'sin ficha y sin personal anotado: no');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted trabaja en planta y el turno del % no tiene anotado su personal%', 'con ficha de planta y sin personal anotado: tampoco');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(:'liberar') is null, 'quien es de oficina sí');
reset role; rollback to base;

-- c) Jefe de turno sin ficha: su PIN puede ser de cualquiera. Con ficha y sin usuario, ya se sabe que es otra persona.
set local session_replication_role = replica; update public.turnos_planta set jefe_cierre_id = :'j2' where id = :'turno'; set local session_replication_role = origin;
set role authenticated; select pg_temp.como(:'log');
savepoint con_ficha;
select pg_temp.verificar(pg_temp.error_de(:'liberar') is null, 'jefe con ficha y sin usuario: libera otra persona identificada');
rollback to con_ficha; reset role;
update public.trabajadores set jefe_turno_id = null where jefe_turno_id = :'j2';
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(:'liberar') like '42501 Usted no se puede descartar como quien lo produjo, porque el PIN de jefe de turno «Jefe suelto 694»%', 'jefe sin ficha: no libera nadie que no tenga su propio PIN vinculado');
reset role; rollback to base;

-- d) Nadie cambia su propia vinculación para dejar de figurar.
update public.usuarios set perfiles = '{produccion}' where id = :'cal';
select pg_temp.como(:'cal');
select pg_temp.verificar(pg_temp.error_de(format('update public.trabajadores set usuario_id = null where usuario_id = %L', :'cal')) like '42501 La vinculación de su propio usuario%'
  and pg_temp.error_de(format('update public.trabajadores set jefe_turno_id = null where usuario_id = %L', :'cal')) like '42501 La vinculación%'
  and pg_temp.error_de(format('delete from public.trabajadores where usuario_id = %L', :'cal')) like '42501 Su propia ficha%', 'no se desvincula ni quita su PIN ni su ficha');
select pg_temp.verificar(pg_temp.error_de(format('update public.trabajadores set telefono = %L where usuario_id = %L', '70000000', :'cal')) is null, 'sus demás datos sí se editan');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.trabajadores (nombre, usuario_id) values (%L, %L)', 'Ficha nueva', :'pro')) like '42501 La vinculación%', 'ni se crea una ficha a su medida');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.trabajadores (nombre, usuario_id, categoria, area) values (%L, %L, %L, %L)', 'Ficha Pro 694', :'pro', 'otro', 'oficina')) is null, 'la crea otra persona');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(:'liberar') is null, 'y con su ficha ya puede liberar lo ajeno');
rollback to base;
insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, horas) values (:'turno', :'tsup', 'operador', 'presente', 12);
select pg_temp.confirmar(); select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('delete from public.turno_personal where trabajador_id = %L; set constraints all immediate', :'tsup')) like '42501 Usted figura en el personal de ese turno%', 'no se retira del personal de un turno entregado');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('delete from public.turno_personal where trabajador_id = %L; set constraints all immediate', :'tsup')) is null, 'lo corrige otra persona');
rollback to base;

-- e) Dictamen de HIS-EXT, parte retenida y excepción pasan por la misma puerta.
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad__exigir_ajeno(%L, %L)', :'lt', q)) like '42501 Usted no tiene ficha%', 'sin ficha tampoco: ' || q) from unnest(array['dictaminar', 'excepcion', 'liberar']) q;
rollback to base;

-- f) La lista de quién falta vincular, para el administrador y Gerencia.
select pg_temp.como(:'adm');
select public.calidad_activacion() -> 'revisiones' as rev \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'rev'::jsonb) x where x ->> 'texto' like 'Jefe(s) de turno sin ficha o sin usuario: Jefe suelto 694.%' and x ->> 'ok' = 'false')
  and exists (select 1 from jsonb_array_elements(:'rev'::jsonb) x where x ->> 'texto' like 'Usuario(s) que liberan o autorizan sin ficha%Persona Pro66%' and x ->> 'texto' not like '%Persona Log66%')
  and exists (select 1 from jsonb_array_elements(:'rev'::jsonb) x where x ->> 'texto' like 'Personal de planta sin usuario: Ficha Suelto 694, Operaria 694.%'), 'la comprobación previa nombra a los tres grupos sin vincular');
rollback to base;

select public.erp__hoy() - 40 as antes \gset
-- g) Inventario inicial: nace en análisis y lo libera Calidad, que no sea quien lo registró.
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'suplente', 'Prueba 694');
set role authenticated; select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'prod', 'codigo', 'P694-I', 'fecha_produccion', :'antes'::date, 'presentacion', 'saco_50', 'unidades', 10, 'inicial', true, 'nave', 'Nave 1')) as li \gset
reset role;
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'li', 'laboratorio', 'Laboratorio 694', 'INF-694-I', '{}');
select format('select public.decidir_lote(%L, %L, null, %L)', :'li', 'liberar', 'Informe conforme') as liberar_i \gset
select pg_temp.verificar((select estado = 'en_analisis' and saldo_kg = 500 from public.lotes_producidos where id = :'li'), 'el inventario inicial entra con su saldo y en análisis');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(:'liberar_i') like '42501 Usted registró ese inventario inicial%Puede hacerlo Persona Sup66 (suplente de Calidad)%', 'quien lo registró no lo libera');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(:'liberar_i') like '42501 Usted no está autorizado para Calidad, y el inventario inicial necesita su respaldo%', 'ni quien no es de Calidad');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(:'liberar_i') is null, 'una persona autorizada para Calidad no tropieza');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'li') and (select registrado_por = :'sup' from public.cambios_estado_lote where lote_id = :'li' and estado_nuevo = 'liberado'), 'Calidad sí, y queda anotado quién');
reset role; rollback to base;
insert into public.productos (nombre, tipo_material) values ('Aditivo 694', 'aditivo') returning id as adi \gset
insert into public.silos (codigo, nombre) values ('A694', 'Aditivos 694') returning id as sil \gset
select pg_temp.como(:'pro');
select public.registrar_lote_apertura(jsonb_build_object('producto_id', :'adi', 'silo_id', :'sil', 'kg', 800)) as la \gset
select pg_temp.verificar((select estado = 'en_analisis' and saldo_kg = 800 from public.lotes_producidos where id = :'la') and pg_temp.error_de(format('select public.decidir_lote(%L, %L, null, null)', :'la', 'liberar')) like '42501 Usted registró ese inventario inicial%', 'la apertura de materia prima o aditivos también espera a Calidad');
rollback;
