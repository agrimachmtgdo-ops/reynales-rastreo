-- Camión sin registro en planta (caso 6273PFK) · E3: salida a mano solo logística o administrador con motivo,
-- registro tardío (regularizar) con constancia y el interruptor de la app del chofer antes de cerrar la carga.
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
insert into auth.users (email) values ('log532@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro532@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com532@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua532@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm532@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 532', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 532' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 532', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 532', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 532') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 532') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '532PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '532ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 532', :'dest', 'CPT', 'confirmado', 87, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 87, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-532', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación (como el 6273PFK): presentación hace 5 h, creada hace 4 h.
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 2, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds')
  returning id as s1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v1', :'s1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v2', :'s1') returning id as a2 \gset



-- 1. Salida a mano: comercial no; logística sí, con motivo de 10 letras.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_etapa_manual(%L, 'en_ruta', 'salió con el chofer')$$, :'a1')) is not null,
  'comercial no marca la salida a mano');
reset role;
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 532 liberado' where id = :'a1';
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.cambiar_etapa_manual(%L, 'en_ruta', 'confirmo')$$, :'a1')), '-')
  like 'Escriba por qué marca la salida a mano%', 'logística: «confirmo» no alcanza como motivo');
select public.cambiar_etapa_manual(:'a1', 'en_ruta', 'El chofer salió sin activar la app') \g /dev/null
reset role;
select pg_temp.verificar((select etapa = 'en_ruta' from public.asignaciones where id = :'a1'), 'logística con motivo: sale a mano');

-- 2. Registro tardío.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.regularizar_camion(%L, 'cargó y salió sin registro')$$, :'a2')), '-')
  like 'Solo almacén, logística o el administrador%', 'comercial no regulariza');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.regularizar_camion(%L, 'corto')$$, :'a2')), '-') like 'Escriba qué pasó%', 'el motivo es obligatorio');
select public.regularizar_camion(:'a2', 'Cargó y salió sin registro el 16/12');
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.regularizar_camion(%L, 'otra vez lo mismo')$$, :'a2')), '-') like 'Este camión ya está en regularización%', 'una sola vez');
select pg_temp.verificar((select registro_tardio_en is not null and registro_tardio_por = 'Lucía Log' and registro_tardio_motivo like 'Cargó y salió%'
                            from public.etapas_camion(array[:'a2'::uuid])), 'la barra recibe quién y por qué');
reset role;
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a2' and tipo = 'incidencia' and detalle ->> 'motivo' = 'registro_tardio'),
  'queda en el historial del camión');

-- 3. Interruptor de la app del chofer (apagado por defecto).
select pg_temp.verificar((select valor = 'false'::jsonb from public.configuracion where clave = 'app_chofer_obligatoria'), 'arranca apagado');
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a3 \gset
update public.asignaciones set fin_carga = now() where id = :'a3';
select pg_temp.verificar((select fin_carga is not null from public.asignaciones where id = :'a3'), 'apagado: se cierra sin la app');
update public.asignaciones set fin_carga = null where id = :'a3';
update public.configuracion set valor = 'true'::jsonb where clave = 'app_chofer_obligatoria';
select pg_temp.verificar(coalesce(pg_temp.error_de(format('update public.asignaciones set fin_carga = now() where id = %L', :'a3')), '-')
  like 'El chofer todavía no activó la app%', 'encendido: sin la app no se cierra');
update public.asignaciones set tel_estado_en = now() where id = :'a3';
update public.asignaciones set fin_carga = now() where id = :'a3';
select pg_temp.verificar((select fin_carga is not null from public.asignaciones where id = :'a3'), 'encendido: con la app activa se cierra');
update public.asignaciones set fin_carga = now() where id = :'a2';
select pg_temp.verificar((select fin_carga is not null from public.asignaciones where id = :'a2'), 'encendido: el camión regularizado se cierra sin la app');
rollback;

select 'ok - 532_registro_tardio';
