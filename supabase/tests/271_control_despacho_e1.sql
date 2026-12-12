-- Control de despacho · Entrega 1: solicitud automática (regla 6), envío completo y «Dividir envío» (regla 3).
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

-- ---------- Datos ----------
select public.hoy_la_paz() as hoy \gset
insert into auth.users (email) values ('adm266@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'] where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 266', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 266 A') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 266 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 266 A1', '26601', '+59170026601') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 266 A2', '26602', '+59170026602') returning id as c2 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 266 A3', '26603', '+59170026603') returning id as c3 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 266 A4', '26604', '+59170026604') returning id as c4 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '266AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '266BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '266CCC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '266DDD') returning id as v4 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-266', 'producto', 'Harina',
  'toneladas', 174, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT', 'presentacion', 'saco_50')) as ped \gset
select public.guardar_programa(:'ped', jsonb_build_array(
  jsonb_build_object('toneladas', 145, 'carga', (:'hoy'::date + 1)::text, 'entrega', (:'hoy'::date + 5)::text),
  jsonb_build_object('toneladas', 29, 'carga', (:'hoy'::date + 3)::text, 'entrega', (:'hoy'::date + 7)::text))) \g /dev/null
select public.confirmar_pedido(:'ped', 'OC-266') \g /dev/null
select public.confirmar_programa(:'ped') \g /dev/null
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset
select id as e2 from public.programa_envios where pedido_id = :'ped' and numero = 2 \gset
select public.guardar_requerimiento(:'e1', 2, null) \g /dev/null
select public.pedir_camiones(:'e1', :'t1', 2) as s1 \gset
select public.responder_solicitud(:'s1', 2) \g /dev/null
select public.crear_mision_envio(:'e1', :'fab') as m1 \gset

-- ---------- Regla 6: el camión se une solo a su solicitud ----------
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo)
values (:'m1', :'t1', :'c1', :'v1', 1) returning id as a1 \gset
select pg_temp.verificar((select solicitud_id from public.asignaciones where id = :'a1') = :'s1'::uuid,
  'un camión agregado desde la misión toma la solicitud confirmada de su transportista');
select public.agregar_camion_solicitud(:'s1', :'c2', :'v2') as a2 \gset
select pg_temp.verificar((select solicitud_id from public.asignaciones where id = :'a2') = :'s1'::uuid,
  'agregar desde la solicitud sigue funcionando (firma de 3 datos)');

-- ---------- Regla 3: envío completo ----------
select pg_temp.verificar(pg_temp.error_de(format(
  'insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (%L, %L, %L, %L, 1)',
  :'m1', :'t1', :'c3', :'v3')) like 'ENVIO_COMPLETO: el envío 1 ya tiene sus 2 camiones%',
  'un envío completo no recibe otro camión sin elegir');
select pg_temp.verificar((select count(*) = 1 from public.envios_con_cupo(:'e1') where envio_id = :'e2'::uuid),
  'el envío 2 del mismo pedido aparece con cupo');
select pg_temp.verificar(pg_temp.error_de(format('select public.agregar_camion_extra(%L, %L, %L, %L, %L)',
  :'m1', :'t1', :'c3', :'v3', '')) like 'Escriba la causa%',
  '«agregar igual» pide la causa');
select public.agregar_camion_extra(:'m1', :'t1', :'c3', :'v3', 'El cliente pidió un camión más') as a3 \gset
select pg_temp.verificar((select camiones_necesarios from public.programa_envios where id = :'e1') = 3,
  'con causa se agrega y el envío pasa a 3 camiones');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a3' and detalle ->> 'accion' = 'camion_extra'),
  'la causa queda en el historial del camión');
select pg_temp.verificar((select solicitud_id from public.asignaciones where id = :'a3') is null,
  'el camión de más queda sin pedido (sin tarifa)');
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_camion_solicitud(%L, %L)', :'a3', :'s1'))
  like 'Ese pedido ya tiene sus 2 camiones%', 'no se une a un pedido lleno');
select pg_temp.verificar(pg_temp.error_de(format(
  'insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (%L, %L, %L, %L, 1)',
  :'m1', :'t1', :'c4', :'v4')) like 'ENVIO_COMPLETO:%',
  'la marca de «agregar igual» no deja pasar un camión siguiente sin causa');

-- Pasar una solicitud (sin camiones) a otro envío del pedido.
select public.pedir_camiones(:'e1', :'t2', 1) as s2 \gset
select public.pasar_solicitud_a_envio(:'s2', :'e2') \g /dev/null
select pg_temp.verificar((select envio_id from public.solicitudes_camiones where id = :'s2') = :'e2'::uuid,
  'una solicitud sin camiones pasa al envío 2');
select pg_temp.verificar(pg_temp.error_de(format('select public.pasar_solicitud_a_envio(%L, %L)', :'s1', :'e2'))
  like 'Ese pedido ya tiene camiones%', 'una solicitud con camiones no se pasa');

-- ---------- Regla 3: dividir envío ----------
select pg_temp.verificar(pg_temp.error_de(format('select public.dividir_envio(%L, %L::date, %L::date, %L)',
  :'e1', (:'hoy'::date + 1), (:'hoy'::date + 5), 'transporte')) like 'El envío tiene 3 camión(es) sin cargar%',
  'no se divide con camiones sin cargar');
select public.registrar_balanza(:'a1', 'TK-266-1', null, null, 29.1) \g /dev/null
select public.registrar_balanza(:'a2', 'TK-266-2', null, null, 28.9) \g /dev/null
reset role;
update public.asignaciones set fin_carga = now() where id in (:'a1', :'a2');
select public.aplicar_etapa(:'a3', 'cancelado', 'despacho', now(), '{"motivo":"prueba 266"}'::jsonb) \g /dev/null
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.dividir_envio(%L, %L::date, %L::date, %L)',
  :'e1', (:'hoy'::date - 1), (:'hoy'::date + 5), 'transporte')) like '%ya pasó%',
  'la carga del envío nuevo no puede estar en el pasado');
select pg_temp.verificar(pg_temp.error_de(format('select public.dividir_envio(%L, %L::date, %L::date, %L)',
  :'e1', (:'hoy'::date + 1), (:'hoy'::date + 30), 'transporte')) like 'FUERA_DE_PLAZO:%',
  'después de la fecha límite pide la causa');
select public.dividir_envio(:'e1', (:'hoy'::date + 1), (:'hoy'::date + 5), 'transporte', 'Faltaron camiones') as e3 \gset
reset role;
select pg_temp.verificar((select toneladas = 58.00 and camiones_necesarios = 2 from public.programa_envios where id = :'e1'),
  'el envío 1 queda con lo cargado: 58 t y 2 camiones');
select pg_temp.verificar((select tonelaje_objetivo from public.misiones where id = :'m1') = 58.00, 'su misión también');
select pg_temp.verificar((select numero = 3 and toneladas = 87.00 and camiones_necesarios = 3 and estado = 'pendiente'
                            and fecha_carga_planificada = :'hoy'::date + 1 and entrega_comprometida = :'hoy'::date + 5
                            and fuera_plazo_causa is null
                            from public.programa_envios where id = :'e3'),
  'el saldo (87 t, 3 camiones) pasa a un envío 3 confirmado');
select pg_temp.verificar(exists (select 1 from public.cambios_compromiso where envio_id = :'e1' and toneladas_nueva = 58
                                    and causa = 'transporte' and nota like 'Envío dividido: cargó 2 de 3%'),
  'el historial registra la división con su causa');
select pg_temp.verificar(public.toneladas_programadas(:'ped') = 174, 'el pedido sigue sumando 174 t');

-- ---------- Regla 6: unir a su pedido un camión que entró sin pedido ----------
select pg_temp.como(:'adm');
set role authenticated;
select public.crear_mision_envio(:'e3', :'fab') as m3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo)
values (:'m3', :'t1', :'c4', :'v4', 1) returning id as a4 \gset
select pg_temp.verificar((select solicitud_id from public.asignaciones where id = :'a4') is null,
  'sin pedido del transportista en ese envío, el camión queda sin tarifa');
select public.pedir_camiones(:'e3', :'t1', 1) as s3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_camion_solicitud(%L, %L)', :'a4', :'s3'))
  like '%aún no está confirmado%', 'no se une a un pedido sin confirmar');
select public.responder_solicitud(:'s3', 1) \g /dev/null
select public.unir_camion_solicitud(:'a4', :'s3') \g /dev/null
select pg_temp.verificar((select solicitud_id from public.asignaciones where id = :'a4') = :'s3'::uuid,
  'confirmado el pedido, el camión se une a él y toma su tarifa');
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_camion_solicitud(%L, %L)', :'a4', :'s3'))
  like 'El camión ya está unido%', 'no se une dos veces');
reset role;

-- ---------- Permisos ----------
select pg_temp.verificar(not has_function_privilege('anon', 'public.dividir_envio(uuid,date,date,text,text)', 'execute')
  and not has_function_privilege('anon', 'public.envios_con_cupo(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.unir_camion_solicitud(uuid,uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.ampliar_envio_un_camion(uuid,text)', 'execute')
  and not has_function_privilege('authenticated', 'public.cupo_envio(uuid)', 'execute'),
  'anon sin acceso; las funciones internas no se llaman desde el panel');

rollback;
