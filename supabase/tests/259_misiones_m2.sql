-- Misiones · Entrega M2: app del chofer confiable.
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
-- Ejecuta y deshace: 'FILAS:n' o el texto del error.
create function pg_temp.filas(sql text) returns text language plpgsql as $$
declare n int;
begin
  begin
    execute sql;
    get diagnostics n = row_count;
    raise exception 'FILAS:%', n;
  exception when others then
    return sqlerrm;
  end;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.filas(text),
  pg_temp.como(uuid), pg_temp.como_chofer(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm259@reynales.test') returning id as adm \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
insert into auth.users (is_anonymous) values (true) returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 259', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 259') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 259') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2590AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2590BBB') returning id as v2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba de la app 259') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod1 from public.crear_invitacion(:'a1') \gset
select codigo as cod2 from public.crear_invitacion(:'a2') \gset
reset role;
select version as vig from public.politicas_rastreo where vigente \gset

-- APP-4: «Iniciar viaje» repetido (se perdió la respuesta) responde «ok».
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod1', 'android-259') \g /dev/null
select public.aceptar_politica(:'a1', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a1', 'cargado', now() - interval '30 minutes') \g /dev/null
select pg_temp.verificar((public.marcar_etapa_chofer(:'a1', 'cargado') ->> 'repetida')::boolean, '«Iniciar viaje» repetido responde ok');
reset role;
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a1' and tipo = 'cambio_etapa' and etapa_nueva = 'cargado') = 1,
  'y no duplica el evento');
-- Se adelanta la salida para que entren puntos de hace 30 minutos.
update public.eventos set ocurrido_en = now() - interval '40 minutes' where asignacion_id = :'a1' and etapa_nueva = 'cargado';

-- APP-2: una señal vacía (sin puntos) mantiene el contacto y el estado del teléfono.
update public.asignaciones set tel_estado_en = null where id = :'a1';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb, jsonb_build_object('v', '0.2.0', 'bat', 55, 'gps', false)) as r0 \gset
reset role;
select pg_temp.verificar((:'r0'::jsonb ->> 'rastrear')::boolean and (:'r0'::jsonb ->> 'recibidas')::int = 0, 'la señal vacía se acepta');
select pg_temp.verificar((select tel_estado_en > now() - interval '1 minute' and tel_gps = false and tel_bateria = 55 from public.asignaciones where id = :'a1'),
  'y despacho ve que el GPS está apagado');

-- APP-3: teléfono con el reloj adelantado 1 hora: el punto se guarda con la hora corregida.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1',
  jsonb_build_array(jsonb_build_array(extract(epoch from now() + interval '1 hour - 20 minutes')::bigint, -1980500, -6395600, 0, 10, 0)),
  jsonb_build_object('v', '0.2.0', 'ahora', (extract(epoch from now() + interval '1 hour') * 1000)::bigint)) as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'nuevas')::int = 1 and abs((:'r1'::jsonb ->> 'desfase_s')::int + 3600) <= 2,
  'el punto «del futuro» se corrige con la diferencia del reloj');
select pg_temp.verificar((select max(capturado_en) from public.posiciones where asignacion_id = :'a1') between now() - interval '21 minutes' and now() - interval '19 minutes',
  'y queda con la hora real (hace 20 minutos)');

-- APP-6: un salto imposible se guarda marcado y no dispara la llegada automática.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones(:'a1',
  jsonb_build_array(jsonb_build_array(extract(epoch from now() - interval '19 minutes')::bigint, -1584020, -7002190, 80, 10, 0))) as r2 \gset
reset role;
select pg_temp.verificar((select simulada from public.posiciones where asignacion_id = :'a1' order by capturado_en desc limit 1),
  'el salto de 1.000 km en 1 minuto queda marcado como no confiable');
select pg_temp.verificar((select llegada_destino is null from public.asignaciones where id = :'a1'), 'y no marca la llegada a destino');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'salto_ubicacion'),
  'queda la incidencia del salto');

-- APP-7: emergencia guardada sin señal: llega con su hora real y no mueve el camión hacia atrás.
select ultima_senal as senal_antes from public.asignaciones where id = :'a1' \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.reportar_emergencia(:'a1', 'mecanica', -19.9, -64.0, 1800) \g /dev/null
select pg_temp.verificar((public.reportar_emergencia(:'a1', 'mecanica', -19.9, -64.0, 1795) ->> 'repetida')::boolean,
  'el reintento del mismo aviso no se duplica');
reset role;
select pg_temp.verificar((select ocurrido_en between now() - interval '31 minutes' and now() - interval '29 minutes'
                           and (detalle ->> 'enviada_tarde')::boolean
                            from public.eventos where asignacion_id = :'a1' and tipo = 'emergencia'),
  'la emergencia queda con la hora en que se pulsó');
select pg_temp.verificar((select ultima_senal = :'senal_antes'::timestamptz and emergencia_en > now() - interval '1 minute'
                            from public.asignaciones where id = :'a1'),
  'la alerta se ve ahora, pero el mapa no retrocede');
select pg_temp.verificar(to_regprocedure('public.reportar_emergencia(uuid,text,double precision,double precision)') is null,
  'queda una sola versión de reportar_emergencia');

-- APP-5: entrega guardada sin señal hace 10 minutos.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_entrega_chofer(:'a1',
  jsonb_build_object('recibido_por', 'Almacén Puno', 'completo', false, 'kg', 29000, 'novedad', 'sin_novedad', 'sin_guia', true, 'retraso_s', 600),
  now() - interval '10 minutes') \g /dev/null
reset role;
select pg_temp.verificar((select ocurrido_en between now() - interval '11 minutes' and now() - interval '9 minutes'
                            from public.eventos where asignacion_id = :'a1' and etapa_nueva = 'entregado'),
  'la entrega queda con la hora en que el chofer la confirmó');

-- APP-4: «Entregado» repetido después del cierre (código ya revocado) responde «ok»; otro teléfono no.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select pg_temp.verificar((public.marcar_etapa_chofer(:'a1', 'entregado') ->> 'repetida')::boolean, '«Entregado» repetido responde ok');
select pg_temp.verificar(pg_temp.error_de(format($$select public.marcar_etapa_chofer(%L, 'en_frontera')$$, :'a1')) like 'Sin acceso%',
  'pero no se puede cambiar a otra etapa');
reset role;
select pg_temp.como_chofer(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.marcar_etapa_chofer(%L, 'entregado')$$, :'a1')) like 'Sin acceso%',
  'otro teléfono no recibe «ok»');
reset role;

-- APP-3: después de la entrega se reciben los puntos guardados antes del cierre, no los de después.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones(:'a1', jsonb_build_array(
  jsonb_build_array(extract(epoch from now() - interval '12 minutes')::bigint, -1980900, -6395900, 0, 10, 0),
  jsonb_build_array(extract(epoch from now() - interval '1 minute')::bigint, -1980900, -6395900, 0, 10, 0))) as r3 \gset
reset role;
select pg_temp.verificar((:'r3'::jsonb ->> 'nuevas')::int = 1 and (:'r3'::jsonb ->> 'descartadas')::int = 1
  and not (:'r3'::jsonb ->> 'rastrear')::boolean, 'tras la entrega: entra el punto de antes del cierre y no el de después');
-- Entrega de hace 3 días (antes el límite era 48 h): se sigue recibiendo.
update public.eventos set ocurrido_en = ocurrido_en - interval '3 days' where asignacion_id = :'a1';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones(:'a1', jsonb_build_array(
  jsonb_build_array(extract(epoch from now() - interval '3 days 15 minutes')::bigint, -1981000, -6396000, 0, 10, 0))) as r4 \gset
reset role;
select pg_temp.verificar((:'r4'::jsonb ->> 'nuevas')::int = 1, 'a los 3 días de la entrega todavía se reciben los puntos');
update public.eventos set ocurrido_en = ocurrido_en - interval '5 days' where asignacion_id = :'a1';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones(:'a1', jsonb_build_array(
  jsonb_build_array(extract(epoch from now() - interval '8 days 16 minutes')::bigint, -1981000, -6396000, 0, 10, 0))) as r5 \gset
reset role;
select pg_temp.verificar((:'r5'::jsonb ->> 'recibidas')::int = 0, 'a los 8 días ya no');

-- APP-10 y APP-3: despacho cancela el viaje; el chofer recibe el motivo y sus puntos no se pierden.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod2', 'android-259') \g /dev/null
select public.aceptar_politica(:'a2', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'a2', 'cargado') \g /dev/null
reset role;
update public.eventos set ocurrido_en = now() - interval '30 minutes' where asignacion_id = :'a2' and etapa_nueva = 'cargado';
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_etapa_manual(:'a2', 'cancelado', 'El cliente suspendió el pedido') \g /dev/null
reset role;
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a2', jsonb_build_array(
  jsonb_build_array(extract(epoch from now() - interval '10 minutes')::bigint, -1980500, -6395600, 0, 10, 0)),
  jsonb_build_object('v', '0.2.0')) as r6 \gset
reset role;
select pg_temp.verificar((:'r6'::jsonb ->> 'nuevas')::int = 1 and not (:'r6'::jsonb ->> 'rastrear')::boolean,
  'viaje cancelado: el punto guardado sin señal se recibe y el GPS se apaga');
select pg_temp.verificar(:'r6'::jsonb #>> '{cierre,nota}' = 'El cliente suspendió el pedido' and :'r6'::jsonb #>> '{cierre,etapa}' = 'cancelado',
  'y la app recibe el motivo de la cancelación');

-- Las funciones auxiliares no se llaman desde fuera.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.telefono_del_viaje(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.aviso_cierre_viaje(uuid, public.etapa_envio)', 'execute')
  and not has_function_privilege('anon', 'public.reportar_emergencia(uuid, text, double precision, double precision, integer)', 'execute')
  and has_function_privilege('authenticated', 'public.reportar_emergencia(uuid, text, double precision, double precision, integer)', 'execute'),
  'permisos de las funciones');
