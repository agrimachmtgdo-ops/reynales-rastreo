-- Plan Maestro 1.0 · F0-B · Seguimiento de camiones: situación de cada camión, contacto humano, responsable y próxima
-- verificación, seguimiento manual, escalamiento configurable y alarmas sin duplicar (pruebas T09 y T11 del plan).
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
-- Situación y tipos de alarma de un camión.
create function pg_temp.sit(a uuid) returns text language sql as $$ select situacion from public.seguimiento_base() where asignacion_id = a $$;
create function pg_temp.tipos(a uuid) returns text language sql as $$
  select coalesce(string_agg(tipo, ',' order by tipo), '') from public.alarmas_fuentes(true)
   where ref_id = a::text and (tipo like 'seguimiento%' or tipo like 'camion_sin_%' or tipo like 'sin_contacto%') and tipo <> 'camion_sin_llegada'
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('log565@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger565@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com565@reynales.test') returning id as com \gset
insert into auth.users (email) values ('adm565@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía 565', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Gerente 565', perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, nombre = 'Comercial 565', perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('com2-565@reynales.test') returning id as com2 \gset
update public.usuarios set activo = true, nombre = 'Comercial B 565', perfiles = '{comercial}' where id = :'com2';
update public.usuarios set activo = true, nombre = 'Admin 565', perfiles = '{administrador}' where id = :'adm';

insert into public.clientes (razon_social, pais) values ('Cliente 565', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 565') returning id as t1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'dest', 'F-565') returning id as m1 \gset

-- Cinco camiones en viaje: sin app, app sin posición, señal perdida, en línea y recién asignado sin app.
create temp table camiones (clave text primary key, id uuid) on commit drop;
do $$
declare k text; v uuid; c uuid; a uuid;
begin
  foreach k in array array['SINAPP', 'SINGPS', 'PERDIDO', 'LINEA', 'NUEVO'] loop
    insert into public.vehiculos (transportista_id, placa) select id, '565' || k from public.transportistas where razon_social = 'Trans 565' returning id into v;
    insert into public.conductores (transportista_id, nombre) select id, 'Chofer ' || k from public.transportistas where razon_social = 'Trans 565' returning id into c;
    insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
      select m.id, t.id, c, v from public.misiones m, public.transportistas t where m.factura = 'F-565' and t.razon_social = 'Trans 565' returning id into a;
    insert into camiones values (k, a);
  end loop;
end $$;
select id as sinapp from camiones where clave = 'SINAPP' \gset
select id as singps from camiones where clave = 'SINGPS' \gset
select id as perdido from camiones where clave = 'PERDIDO' \gset
select id as linea from camiones where clave = 'LINEA' \gset
select id as nuevo from camiones where clave = 'NUEVO' \gset
set local session_replication_role = replica; -- etapas y horas directas: aquí no se prueba la salida de planta
update public.asignaciones set etapa = 'en_ruta', salida_porteria = now() - interval '3 hours', salida_porteria_autorizada = true where id in (select id from camiones);
update public.asignaciones set salida_porteria = now() - interval '10 minutes' where id = :'nuevo';
update public.asignaciones set tel_estado_en = now() - interval '5 minutes' where id = :'singps';
update public.asignaciones set ultima_senal = now() - interval '5 hours' where id = :'perdido';
update public.asignaciones set salida_porteria = now() - interval '6 hours' where id = :'perdido';
update public.asignaciones set ultima_senal = now() - interval '2 minutes' where id = :'linea';
set local session_replication_role = origin;

-- 1. Situaciones distintas y excluyentes.
select pg_temp.verificar(pg_temp.sit(:'sinapp') = 'sin_app' and pg_temp.sit(:'singps') = 'sin_gps' and pg_temp.sit(:'perdido') = 'sin_senal'
  and pg_temp.sit(:'linea') = 'en_linea' and pg_temp.sit(:'nuevo') = 'sin_app', 'distingue sin app, sin primera posición, señal perdida y en línea');
select pg_temp.verificar((select count(*) from public.seguimiento_base() where asignacion_id in (select id from camiones)) = 5, 'una sola fila por camión');
select pg_temp.verificar(pg_temp.tipos(:'sinapp') = 'camion_sin_app', 'el que nunca vinculó abre solo «sin la aplicación»');
select pg_temp.verificar(pg_temp.tipos(:'singps') = 'camion_sin_gps', 'el vinculado sin posición abre solo «sin primera posición»');
select pg_temp.verificar(pg_temp.tipos(:'perdido') not like '%camion_sin_%', 'la señal perdida no abre «sin app» ni «sin posición»');
select pg_temp.verificar(pg_temp.tipos(:'linea') = '' and pg_temp.tipos(:'nuevo') = '', 'en línea o recién salido: sin alarma');

-- 2. Contacto humano: valida, guarda, nombra responsable y no toca la señal.
select pg_temp.como(:'com');
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_registrar_contacto(%L, now(), 'llamada_chofer', null, 'en_camino', null, null, null)$$, :'sinapp'))
  like 'Solo logística%', 'comercial no registra contactos');
reset role;
select pg_temp.como(:'log');
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.seguimiento_contactos (asignacion_id, contactado_en, fuente, resultado, registrado_por) values (%L, now(), 'otro', 'llego', %L)$$, :'sinapp', :'log'))
  like '%permission denied%', 'nadie escribe la tabla directamente');
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_registrar_contacto(%L, now() + interval '2 hours', 'llamada_chofer', null, 'en_camino', null, null, null)$$, :'sinapp'))
  like '%no puede ser futura%', 'no acepta un contacto futuro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_registrar_contacto(%L, now(), 'llamada_chofer', null, 'con_problema', null, ' ', null)$$, :'sinapp'))
  like '%Explique en la nota%', 'un problema exige nota');
select public.seguimiento_registrar_contacto(:'sinapp', now() - interval '20 minutes', 'llamada_chofer', 'Chofer SINAPP', 'en_camino', 'Villa Montes', 'Sigue a Tarija', now() + interval '3 hours') as c1 \gset
select public.seguimiento_registrar_contacto(:'sinapp', now() - interval '20 minutes', 'llamada_chofer', 'Chofer SINAPP', 'en_camino', 'Villa Montes', 'Sigue a Tarija', now() + interval '3 hours') as c1b \gset
select pg_temp.verificar(:'c1' = :'c1b', 'un doble toque no duplica el contacto');
select pg_temp.verificar((select situacion = 'sin_app' and responsable = 'Lucía 565' and ultimo_contacto is not null and ultima_posicion is null
    and ultima_comunicacion is null and proxima_verificacion > now() and not verificacion_vencida
  from public.seguimiento_camiones(:'m1') where asignacion_id = :'sinapp'), 'la llamada confirma el contacto, fija responsable y no restablece el GPS');
reset role;
select pg_temp.verificar((select ultima_senal is null and tel_estado_en is null from public.asignaciones where id = :'sinapp'), 'la asignación no cambió');

-- 3. Seguimiento manual: motivo y verificación obligatorios; sustituye las alarmas de aplicación.
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_manual(%L, true, 'corto', now() + interval '2 hours')$$, :'sinapp')) like '%mínimo 10%', 'el manual pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_manual(%L, true, 'Teléfono sin Android', null)$$, :'sinapp')) like '%próxima verificación%', 'el manual pide verificación');
select public.seguimiento_manual(:'sinapp', true, 'Teléfono sin Android', now() + interval '2 hours');
select public.seguimiento_manual(:'perdido', true, 'Teléfono robado en ruta', now() + interval '2 hours');
reset role;
select pg_temp.verificar(pg_temp.sit(:'sinapp') = 'manual' and pg_temp.tipos(:'sinapp') = '', 'manual con verificación al día: sin alarma');
select pg_temp.verificar(pg_temp.tipos(:'perdido') = '', 'el manual también calla «sin contacto»');

-- 4. Verificación vencida: una alarma, a logística; se cierra al registrar el contacto siguiente.
update public.seguimiento_camion set proxima_verificacion = now() - interval '10 minutes' where asignacion_id = :'sinapp';
select pg_temp.verificar(pg_temp.tipos(:'sinapp') = 'seguimiento_por_verificar', 'la verificación vencida avisa');
select public.alarmas_sincronizar(true) \gset
select public.alarmas_sincronizar(true) \gset
select pg_temp.verificar((select count(*) from public.alarmas where tipo = 'seguimiento_por_verificar' and ref_id = :'sinapp' and estado <> 'resuelta') = 1, 'dos revisiones seguidas dejan una sola alarma');
set local role authenticated;
select public.seguimiento_registrar_contacto(:'sinapp', now(), 'whatsapp_chofer', null, 'detenido', 'Entre Ríos', null, null) \gset
reset role;
select public.alarmas_sincronizar(true) \gset
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'seguimiento_por_verificar' and ref_id = :'sinapp' and estado <> 'resuelta'), 'el contacto nuevo la cierra');
select pg_temp.verificar((select count(*) from public.seguimiento_contactos where asignacion_id = :'sinapp') = 2, 'la historia conserva los dos contactos');

-- 5. Escalamiento configurable a gerencia; «no respondió» no cuenta como noticia.
select pg_temp.como(:'log');
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_plazos_seguimiento(60, 60, 4, 2)') like 'Solo el administrador%', 'solo el administrador cambia los plazos');
select public.seguimiento_registrar_contacto(:'singps', now(), 'llamada_chofer', null, 'sin_respuesta', null, null, null) \gset
reset role;
select pg_temp.como(:'adm');
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_plazos_seguimiento(5, 60, 4, 2)') like '%15 a 1440%', 'los plazos tienen límites');
select public.fijar_plazos_seguimiento(60, 60, 4, 2);
reset role;
set local session_replication_role = replica;
update public.asignaciones set tel_estado_en = now() - interval '3 hours', salida_porteria = now() - interval '4 hours' where id = :'singps';
set local session_replication_role = origin;
select pg_temp.verificar(pg_temp.tipos(:'singps') = 'seguimiento_escalado,sin_contacto_aviso', 'pasado el plazo sube a gerencia aunque se haya llamado sin respuesta; «sin posición» no repite a «sin contacto»');
select pg_temp.verificar((select nivel = 'escalada' and perfiles = '{gerencia}' from public.alarma_tipos where tipo = 'seguimiento_escalado'), 'el escalamiento es de gerencia');

-- 6. Responsable y anulación.
select pg_temp.como(:'log');
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_asignar(%L, %L, now() + interval '1 hour')$$, :'singps', :'com')) like '%responsable activo de logística%', 'comercial no puede ser responsable');
select public.seguimiento_asignar(:'singps', :'adm', now() + interval '1 hour');
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_anular_contacto(%L, 'mal')$$, :'c1')) like '%mínimo 10%', 'anular pide motivo');
select public.seguimiento_anular_contacto(:'c1', 'Se registró en otro camión');
select pg_temp.verificar((select count(*) = 2 and bool_and(registro = 'Lucía 565' and es_mio) and count(anulado_en) = 1 from public.seguimiento_contactos_mision(:'m1') where asignacion_id = :'sinapp'), 'la lista muestra quién registró y conserva el anulado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.seguimiento_anular_contacto(%L, 'Se registró en otro camión')$$, :'c1')) like '%ya está anulado%', 'no se anula dos veces');
select public.seguimiento_manual(:'sinapp', false, null, null);
reset role;
select pg_temp.verificar((select anulado_en is not null and nota = 'Sigue a Tarija' from public.seguimiento_contactos where id = :'c1'), 'el contacto anulado se conserva');
select pg_temp.verificar((select string_agg(accion, ',' order by id) from public.seguimiento_historial where asignacion_id = :'sinapp') = 'contacto,manual,contacto,contacto_anulado,automatico', 'la historia guarda cada paso en orden');

-- 7. Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.seguimiento_camiones(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.seguimiento_base()', 'execute')
  and not has_function_privilege('authenticated', 'public.seguimiento_alarmas_fuentes(boolean)', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_fuentes(boolean)', 'execute')
  and not has_table_privilege('authenticated', 'public.seguimiento_contactos', 'update')
  and not has_table_privilege('anon', 'public.seguimiento_contactos', 'select'), 'permisos: internas cerradas, historia sin edición y nada para anon');
-- Un cliente sin comercial lo ven todos; con otro comercial asignado, deja de verse.
select pg_temp.como(:'adm');
update public.clientes set comercial_id = :'com2' where id = :'cli';
select pg_temp.como(:'com');
set local role authenticated;
select pg_temp.verificar((select count(*) from public.seguimiento_camiones(:'m1')) = 0 and (select count(*) from public.seguimiento_contactos) = 0, 'comercial no ve camiones de clientes ajenos');
reset role;
rollback;
