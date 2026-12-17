-- Camión sin registro en planta (caso 6273PFK) · E1: llegada a planta por producción (con quién la marcó),
-- datos de la barra de etapas y alarmas de camión atascado (sin llegada, carga sin cerrar, revisión de las 20:00).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('log529@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro529@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com529@reynales.test') returning id as com \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';

insert into public.clientes (razon_social, pais) values ('Cliente 529', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 529', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 529') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 529') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '529PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '529ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 529', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-529', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación (como el 6273PFK): presentación hace 5 h, creada hace 4 h.
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 2, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds')
  returning id as s1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v1', :'s1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v2', :'s1') returning id as a2 \gset

-- Alarma «sin llegada»: presentación vencida hace más de 3 h, nadie marcó la llegada.
select pg_temp.verificar((select count(*) from public.alarmas_fuentes(false) where tipo = 'camion_sin_llegada' and ref_id in (:'a1', :'a2')) = 2,
  'presentación vencida hace 5 h sin llegada: alarma para los dos camiones');
select pg_temp.verificar((select enlace = '/almacen/' || :'a1' and titulo like '%529PFK%' from public.alarmas_fuentes(false) where tipo = 'camion_sin_llegada' and ref_id = :'a1'),
  'la alarma lleva a la ficha del camión en Almacén y nombra la placa');
select pg_temp.verificar((select perfiles @> '{logistica,almacen}' and nivel = 'decidir' from public.alarma_tipos where tipo = 'camion_sin_llegada'),
  'la ven logística y almacén');
update public.configuracion set valor = '6'::jsonb where clave = 'camion_sin_llegada_h';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'camion_sin_llegada' and ref_id = :'a1'),
  'el plazo se cambia en configuración (6 h: todavía no avisa)');
update public.configuracion set valor = '3'::jsonb where clave = 'camion_sin_llegada_h';

-- Producción marca la llegada (antes solo almacén, logística o administrador); queda quién la marcó.
select pg_temp.como(:'pro');
set role authenticated;
select public.registrar_llegada(:'a1', now() - interval '9 hours');
reset role;
select pg_temp.verificar((select llegada_fabrica_por = :'pro'::uuid and llegada_fabrica is not null from public.asignaciones where id = :'a1'),
  'producción marca la llegada y queda quién la marcó');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L)', :'a2')) like 'Solo logística, almacén, producción%',
  'comercial no marca llegadas');
reset role;
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'camion_sin_llegada' and ref_id = :'a1'),
  'con la llegada marcada se cierra «sin llegada»');

-- Llegó hace 9 h y no cerró la carga: alarma para almacén y logística; a gerencia todavía no (24 h).
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(false) where tipo = 'carga_sin_cerrar' and ref_id = :'a1'),
  '9 h en planta sin cerrar la carga: alarma');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'carga_sin_cerrar_gerencia' and ref_id = :'a1'),
  'a gerencia recién pasadas 24 h');
update public.configuracion set valor = '8'::jsonb where clave = 'carga_sin_cerrar_gerencia_h';
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(false) where tipo = 'carga_sin_cerrar_gerencia' and ref_id = :'a1'),
  'el plazo de gerencia también se cambia en configuración');
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Cargó y salió sin registro (prueba)' where id = :'a1';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo like 'carga_sin_cerrar%' and ref_id = :'a1'),
  'liberado por el administrador: se cierran las dos');

-- Datos de la barra de etapas: todo el personal (almacén y producción no leen solicitudes), sin montos.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.solicitudes_camiones') is not null
  or (select count(*) from public.solicitudes_camiones) = 0, 'producción no lee las solicitudes directamente');
select pg_temp.verificar((select solicitud_en < now() - interval '3 hours' and presentacion < solicitud_en and respondida_en - solicitud_en < interval '2 minutes'
                                 and con_tarifa and solicitud_estado = 'confirmado' and solicitud_por = 'Lucía Log'
                                 and llegada_por = 'Pedro Prod' and liberado_en is not null and tramo = 1 and etapa = 'programado'
                            from public.etapas_camion(array[:'a1'::uuid])),
  'etapas_camion devuelve pedido, respuesta, tarifa (sin monto), llegada y quién');
select pg_temp.verificar((select count(*) from public.etapas_camion(array[:'a1'::uuid, :'a2'::uuid])) = 2, 'una fila por camión');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select * from public.etapas_camion(array[%L::uuid])', :'a1')) is not null, 'un visitante sin sesión no lee etapas');
reset role;
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.despacho_alarmas_fuentes(boolean)', 'execute'), 'la fuente de alarmas es interna');

-- Salida: primer «en ruta» con su origen.
insert into public.eventos (asignacion_id, tipo, etapa_nueva, origen, registrado_por, ocurrido_en)
  values (:'a1', 'cambio_etapa', 'en_ruta', 'despacho', :'log', now() - interval '1 hour');
select pg_temp.verificar((select salida_origen = 'despacho' and salida_por = 'Lucía Log' from public.etapas_camion(array[:'a1'::uuid])),
  'la salida a mano dice quién la marcó');
rollback;

select 'ok - 529_etapas_camion';
