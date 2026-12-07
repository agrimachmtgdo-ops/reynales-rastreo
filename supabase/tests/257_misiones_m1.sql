-- Misiones · Entrega M1: seguridad e integridad.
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

insert into auth.users (email) values ('adm257@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log257@reynales.test') returning id as log \gset
insert into auth.users (email) values ('coma257@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('comb257@reynales.test') returning id as comb \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'coma', :'comb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 257 A', 'PE', :'coma') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as prod from public.productos order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 257') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 257') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 257 B') returning id as c2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2570AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2570BBB') returning id as v2 \gset

-- LOG-5 y QA-14: «Nueva misión» pide el motivo y no duplica con la misma clave.
select gen_random_uuid() as clave \gset
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.crear_mision_completa(%L::jsonb, %L::jsonb)$$,
    jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod'),
    jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', :'v1'))) like '%fuera del Programa%',
  'sin motivo «fuera de programa» no se crea la misión manual');
select public.crear_mision_completa(
  jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod',
                     'fuera_programa_motivo', 'Muestra para cliente nuevo', 'clave_alta', :'clave'),
  jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', :'v1', 'toneladas_cargadas', 29)) as r1 \gset
select public.crear_mision_completa(
  jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod',
                     'fuera_programa_motivo', 'Muestra para cliente nuevo', 'clave_alta', :'clave'),
  jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', :'v1', 'toneladas_cargadas', 29)) as r2 \gset
reset role;
select (:'r1'::jsonb ->> 'id') as m1 \gset
select id as a1 from public.asignaciones where mision_id = :'m1' \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'id') = :'m1' and (:'r2'::jsonb ->> 'repetida')::boolean, 'el doble envío devuelve la misma misión');
select pg_temp.verificar((select count(*) from public.misiones where clave_alta = :'clave') = 1
  and (select count(*) from public.asignaciones where mision_id = :'m1') = 1, 'y no crea otra misión ni otro camión');
select pg_temp.verificar((select fuera_programa_motivo from public.misiones where id = :'m1') = 'Muestra para cliente nuevo', 'guarda el motivo');

-- QA-1: logística solo cambia los datos que el panel edita.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.filas(format($$update public.misiones set factura = 'F-257', notas = 'ok' where id = %L$$, :'m1')) = 'FILAS:1',
  'logística corrige factura y notas');
select pg_temp.verificar(pg_temp.filas(format($$update public.misiones set etapa = 'entregado' where id = %L$$, :'m1')) like '%permission denied%',
  'logística no cambia la etapa con un UPDATE directo');
select pg_temp.verificar(pg_temp.filas(format($$update public.misiones set cliente_id = cliente_id, envio_id = null where id = %L$$, :'m1')) like '%permission denied%',
  'ni el cliente ni el envío');
select pg_temp.verificar(pg_temp.filas(format($$update public.tramos set numero = 5 where mision_id = %L$$, :'m1')) like '%permission denied%',
  'en los tramos tampoco cambia el número');
select pg_temp.verificar(pg_temp.filas(format($$delete from public.misiones where id = %L$$, :'m1')) = 'FILAS:0',
  'una misión con camiones no se borra');
reset role;
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba de borrado') returning id as mvacia \gset
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.filas(format($$delete from public.misiones where id = %L$$, :'mvacia')) = 'FILAS:1',
  'una misión sin camiones sí se puede borrar');
reset role;

-- QA-3: el comercial ajeno no ve expediente, recorrido, ruta ni tablero; el dueño sí.
update public.asignaciones set etapa = 'en_ruta' where id = :'a1';
select pg_temp.como(:'comb');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.expediente_mision(%L)', :'m1')) = 'Sin permiso.', 'comercial ajeno: sin expediente');
select pg_temp.verificar(pg_temp.error_de(format('select public.recorrido_por_tramos(%L)', :'a1')) = 'Sin permiso.', 'comercial ajeno: sin recorrido');
select pg_temp.verificar(pg_temp.error_de(format('select public.ruta_mision(%L)', :'m1')) = 'Sin permiso.', 'comercial ajeno: sin ruta');
select pg_temp.verificar(position(:'m1' in public.rutas_en_curso()::text) = 0
  and position(:'a1' in public.rutas_en_curso()::text) = 0, 'comercial ajeno: el tablero no muestra el camión');
reset role;
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.expediente_mision(%L)', :'m1')) is null
  and pg_temp.error_de(format('select public.recorrido_por_tramos(%L)', :'a1')) is null
  and pg_temp.error_de(format('select public.ruta_mision(%L)', :'m1')) is null, 'el comercial dueño sí los ve');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.expediente_mision(%L)', :'m1')) is null, 'logística ve todo');
reset role;
update public.asignaciones set etapa = 'programado' where id = :'a1';

-- QA-7: cerrar o cancelar a mano pide el motivo.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_etapa_manual(%L, 'entregado')$$, :'a1')) like 'Escriba el motivo%',
  'entregar a mano sin motivo da error');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_etapa_manual(%L, 'cancelado', 'ok')$$, :'a1')) like 'Escriba el motivo%',
  'cancelar con un motivo de 2 letras tampoco');
select public.cambiar_etapa_manual(:'a1', 'en_ruta', null) \g /dev/null
reset role;
-- La salida quedó registrada ahora: la llegada no puede ser anterior (QA-8).
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_llegada_destino(%L, now() - interval '3 days')$$, :'a1')) like '%anterior a la salida%',
  'una llegada anterior a la salida se rechaza');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_llegada_destino(%L, now())$$, :'a1')) is null,
  'una llegada posterior se guarda');
select public.cambiar_etapa_manual(:'a1', 'entregado', 'Entregado sin señal, confirmado por teléfono') \g /dev/null
reset role;
select pg_temp.verificar((select etapa from public.misiones where id = :'m1') = 'entregado', 'la misión manual queda entregada');

-- QA-2: no se agregan camiones a una misión cerrada.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format(
  $$insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (%L, %L, %L, %L, 1)$$,
  :'m1', :'t1', :'c2', :'v2')) like 'La misión ya fue entregada%', 'una misión manual entregada no recibe camiones');
reset role;
select pg_temp.verificar((select etapa from public.misiones where id = :'m1') = 'entregado', 'y sigue entregada');
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba de cancelada') returning id as mcan \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'mcan', :'t1', :'c2', :'v2') returning id as acan \gset
select pg_temp.como(:'log');
set role authenticated;
select public.cambiar_etapa_manual(:'acan', 'cancelado', 'El cliente anuló el viaje') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format(
  $$insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (%L, %L, %L, %L, 1)$$,
  :'mcan', :'t1', :'c2', :'v2')) like 'La misión está cancelada%', 'una misión cancelada no recibe camiones');
reset role;

-- APP-1: una política nueva no corta el viaje en marcha; se pide al iniciar el siguiente.
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba de política') returning id as mpol \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'mpol', :'t1', :'c1', :'v1') returning id as apol \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'mpol', :'t1', :'c1', :'v2') returning id as apol2 \gset
select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod1 from public.crear_invitacion(:'apol') \gset
reset role;
select version as vig from public.politicas_rastreo where vigente \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod1', 'android-257') \g /dev/null
select public.aceptar_politica(:'apol', :'vig') \g /dev/null
select public.marcar_etapa_chofer(:'apol', 'cargado') \g /dev/null
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_politica_borrador('2027-01-v257', repeat('Texto de la política nueva. ', 20), array['Frase nueva.']) \g /dev/null
select public.publicar_politica('2027-01-v257') \g /dev/null
reset role;
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select pg_temp.verificar(not (public.mi_viaje() ->> 'requiere_consentimiento')::boolean, 'el viaje en marcha no pide la política nueva');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_posiciones(%L, %L::jsonb)$$, :'apol',
  jsonb_build_array(jsonb_build_array(extract(epoch from now())::bigint, -1980500, -6395600, 0, 10, 0)))) is null,
  'y sigue enviando su ubicación');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select codigo as cod2 from public.crear_invitacion(:'apol2') \gset
reset role;
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'cod2', 'android-257') \g /dev/null
select pg_temp.verificar((public.mi_viaje() ->> 'requiere_consentimiento')::boolean, 'el viaje siguiente (sin iniciar) pide la política nueva');
select pg_temp.verificar(pg_temp.error_de(format($$select public.marcar_etapa_chofer(%L, 'cargado')$$, :'apol2')) like 'Debe aceptar%',
  'y no se inicia sin aceptarla');
reset role;

-- Las funciones auxiliares no se llaman desde fuera.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.validar_mision_abierta(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.consentimiento_viaje(uuid, uuid)', 'execute'), 'funciones auxiliares cerradas');
