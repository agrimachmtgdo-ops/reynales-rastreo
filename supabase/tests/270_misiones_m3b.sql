-- Misiones · Entrega M3b: cambiar el chofer o pasar la carga a otro camión.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
create function pg_temp.punto(segundos_atras int) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_array(extract(epoch from now() - make_interval(secs => segundos_atras))::bigint, -1780000, -6320000, 40, 10, 0))
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.como_chofer(uuid), pg_temp.punto(int)
  to authenticated, anon;

insert into auth.users (email) values ('adm261@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com261@reynales.test') returning id as com \gset
insert into auth.users (is_anonymous) values (true) returning id as tel1 \gset
insert into auth.users (is_anonymous) values (true) returning id as tel2 \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais) values ('Cliente 261', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 261') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Auxilio 261') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer A 261') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer B 261') returning id as c2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t2', 'Chofer C 261') returning id as c3 \gset
insert into public.conductores (transportista_id, nombre) values (:'t2', 'Chofer D 261') returning id as c4 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2610AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '2610BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '2610CCC') returning id as v3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba 261') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba 261 B') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas, precinto)
  values (:'m1', :'t1', :'c1', :'v1', 29, 'PR-261') returning id as a1 \gset
-- Otro viaje en curso con el camión 2610CCC y el chofer D.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t2', :'c4', :'v3') returning id as b1 \gset
select public.aplicar_etapa(:'b1', 'en_ruta', 'despacho') \g /dev/null

select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod1 from public.crear_invitacion(:'a1') \gset
reset role;
select version as vig from public.politicas_rastreo where vigente \gset

-- El chofer A inicia el viaje y envía su ubicación.
select pg_temp.como_chofer(:'tel1');
set role authenticated;
select public.activar_invitacion(:'cod1', 'android-261a') \g /dev/null
select public.aceptar_politica(:'a1', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a1', 'cargado') \g /dev/null
reset role;
update public.eventos set ocurrido_en = now() - interval '2 hours' where asignacion_id = :'a1' and etapa_nueva = 'cargado';

-- Permisos y validaciones.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','chofer','conductor_id',%L,'motivo','Relevo de turno'))$$, :'a1', :'c2')) like 'Solo el administrador o logística%',
  'comercial no cambia el chofer');
select pg_temp.verificar(pg_temp.error_de('insert into public.cambios_camion (asignacion_id, tipo, etapa, motivo) values (gen_random_uuid(), ''chofer'', ''en_ruta'', ''prueba'')') is not null,
  'el historial de cambios no se escribe directo');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','chofer','conductor_id',%L,'motivo','x'))$$, :'a1', :'c2')) like 'Escriba el motivo%',
  'el cambio pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','chofer','conductor_id',%L,'motivo','Relevo de turno'))$$, :'a1', :'c1')) like 'Es el mismo chofer%',
  'no cambia por el mismo chofer');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','chofer','conductor_id',%L,'motivo','Relevo de turno'))$$, :'a1', :'c3')) like 'El chofer y el camión deben ser de la misma empresa%',
  'en un relevo el chofer es de la misma empresa');

-- LOG-3: relevo del chofer en ruta.
select public.cambiar_camion(:'a1', jsonb_build_object('tipo', 'chofer', 'conductor_id', :'c2', 'motivo', 'Relevo de turno en Caracollo')) \g /dev/null
reset role;
select pg_temp.verificar((select conductor_id = :'c2' and vehiculo_id = :'v1' and etapa = 'cargado' from public.asignaciones where id = :'a1'),
  'el viaje sigue igual con el chofer nuevo');
select pg_temp.verificar(not exists (select 1 from public.invitaciones_chofer where asignacion_id = :'a1' and not revocada),
  'el código del chofer anterior queda revocado');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'cambio_chofer'
  and detalle ->> 'choferes' = 'Chofer A 261 → Chofer B 261'), 'queda en el historial del camión');
select pg_temp.verificar((select count(*) = 1 from public.cambios_camion where asignacion_id = :'a1' and tipo = 'chofer' and conductor_antes = :'c1'),
  'y en la tabla de cambios');

-- El teléfono del chofer A envía lo que guardó antes del cambio, nada después, y recibe el aviso.
-- (La prueba corre en una sola transacción: se ordenan las horas a mano.)
update public.invitaciones_chofer set usado_en = now() - interval '3 hours' where asignacion_id = :'a1';
update public.cambios_camion set creado_en = now() - interval '10 minutes' where asignacion_id = :'a1';
select pg_temp.como_chofer(:'tel1');
set role authenticated;
select public.registrar_posiciones(:'a1', pg_temp.punto(1800) || pg_temp.punto(120)) as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'nuevas')::int = 1 and not (:'r1'::jsonb ->> 'rastrear')::boolean,
  'entra el punto de antes del cambio y no el de después; la app se detiene');
select pg_temp.verificar(:'r1'::jsonb #>> '{cierre,etapa}' = 'reemplazado' and :'r1'::jsonb #>> '{cierre,nota}' like 'Despacho cambió el chofer%',
  'la app del chofer anterior recibe el aviso');

-- El chofer B activa su código nuevo y sigue el viaje.
select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod2 from public.crear_invitacion(:'a1') \gset
reset role;
select pg_temp.como_chofer(:'tel2');
set role authenticated;
select public.activar_invitacion(:'cod2', 'android-261b') \g /dev/null
select public.aceptar_politica(:'a1', :'vig') \g /dev/null
select public.registrar_posiciones(:'a1', pg_temp.punto(30)) as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'nuevas')::int = 1 and (:'r2'::jsonb ->> 'rastrear')::boolean, 'el chofer nuevo sigue enviando la ubicación');

-- LOG-3: avería: la carga pasa a otro camión de otra empresa.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','camion','conductor_id',%L,'vehiculo_id',%L,'motivo','Avería de motor'))$$, :'a1', :'c3', :'v2')) like 'Escriba el número del precinto nuevo%',
  'con la carga cerrada pide el precinto nuevo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','camion','conductor_id',%L,'vehiculo_id',%L,'precinto_nuevo','PN-1','motivo','Avería de motor'))$$, :'a1', :'c3', :'v3')) like 'El camión 2610CCC ya está en la misión%',
  'no usa un camión que está en otro viaje');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','camion','conductor_id',%L,'vehiculo_id',%L,'precinto_nuevo','PN-1','motivo','Avería de motor'))$$, :'a1', :'c2', :'v2')) like 'El chofer y el camión deben ser de la misma empresa%',
  'el chofer y el camión nuevos son de la misma empresa');
select public.cambiar_camion(:'a1', jsonb_build_object('tipo', 'camion', 'conductor_id', :'c3', 'vehiculo_id', :'v2',
  'precinto_nuevo', 'PN-261', 'motivo', 'Avería de motor en Patacamaya')) \g /dev/null
reset role;
select pg_temp.verificar((select transportista_id = :'t2' and conductor_id = :'c3' and vehiculo_id = :'v2' and precinto = 'PN-261'
                            and toneladas_cargadas = 29 and etapa = 'cargado' from public.asignaciones where id = :'a1'),
  'la carga sigue en el mismo viaje con otro camión, empresa y precinto (toneladas sin cambio)');
select pg_temp.verificar(public.precintos_camion(:'a1') = array['PN-261'], 'al llegar se revisa el precinto nuevo');
select pg_temp.verificar((select count(*) = 1 from public.asignaciones where mision_id = :'m1'), 'no se crea ni se cancela otro camión');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'cambio_camion'
  and detalle ->> 'placa_antes' = '2610AAA' and detalle ->> 'placa_nueva' = '2610BBB'), 'queda el cambio de camión en el historial');

-- Un viaje cerrado no se cambia.
select public.aplicar_etapa(:'b1', 'cancelado', 'despacho') \g /dev/null
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_camion(%L, jsonb_build_object('tipo','chofer','conductor_id',%L,'motivo','Relevo de turno'))$$, :'b1', :'c3')) like 'Este viaje ya está cerrado%',
  'un viaje cancelado no se cambia');
reset role;
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cambio_del_telefono(uuid)', 'execute'), 'la búsqueda del cambio es interna');

select pg_temp.verificar(true, 'M3b: cambiar chofer y pasar la carga');
