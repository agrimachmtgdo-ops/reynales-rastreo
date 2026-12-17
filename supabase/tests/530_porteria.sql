-- Camión sin registro en planta (caso 6273PFK) · E2: Portería. Perfil del guardia (va solo y no lee el panel),
-- semáforo, entrada y salida, salida sin autorización con motivo y alarma urgente, y «Salió» en la barra de etapas.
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
insert into auth.users (email) values ('log530@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro530@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com530@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua530@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm530@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 530', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 530' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 530', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 530', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 530') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 530') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '530PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '530ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 530', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-530', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación (como el 6273PFK): presentación hace 5 h, creada hace 4 h.
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 2, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds')
  returning id as s1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v1', :'s1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v2', :'s1') returning id as a2 \gset


-- El administrador da el perfil «Portería» al guardia: va solo.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.guardar_personal(%L, 'Guardia 530', '{porteria,almacen}'::text[], true)$$, :'gua')), '-') like 'El perfil «Portería» va solo%',
  'el perfil Portería no se combina con otros');
select public.guardar_personal(:'gua', 'Guardia 530', '{porteria}'::text[], true);
reset role;
select pg_temp.verificar((select perfiles = '{porteria}' from public.usuarios where id = :'gua'), 'el guardia queda solo con Portería');

-- El guardia no es «personal»: no lee misiones ni etapas; sí usa portería.
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar(not public.es_personal() and public.usa_porteria(), 'el guardia no es personal pero usa portería');
select pg_temp.verificar((select count(*) from public.misiones) = 0, 'el guardia no lee misiones');
select pg_temp.verificar((select count(*) from public.etapas_camion(array[:'a1'::uuid])) = 0, 'el guardia no lee la barra de etapas');
select pg_temp.verificar((select count(*) from public.porteria_camiones(null) where asignacion_id in (:'a1', :'a2')) = 2,
  've los dos camiones con presentación de hoy');
select pg_temp.verificar((select not puede_salir and faltantes = array['Llegada a planta', 'Inspección', 'Lotes cargados', 'Ticket de balanza', 'Precinto', 'Cierre de carga']
                            from public.porteria_camiones('530-pfk') where asignacion_id = :'a1'),
  'busca por placa (sin guion ni mayúsculas) y muestra en rojo todo lo que falta');

-- Entrada en portería.
select public.registrar_llegada(:'a1');
select pg_temp.verificar((select llegada is not null and not ('Llegada a planta' = any(faltantes)) from public.porteria_camiones(null) where asignacion_id = :'a1'),
  'el guardia marca la entrada');

-- Salida sin carga cerrada: pide motivo; con motivo se registra igual, no autorizada.
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'El camión no tiene la carga cerrada%',
  'sin carga cerrada y sin motivo: no registra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.porteria_marcar_salida(%L, 'corto')$$, :'a1')) like 'El camión no tiene la carga cerrada%',
  'motivo de menos de 10 letras: no registra');
select pg_temp.verificar(not public.porteria_marcar_salida(:'a1', 'El chofer no esperó al almacén'), 'con motivo se registra igual (no autorizada)');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'La salida de este camión ya está marcada%',
  'no se marca dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L)', :'a1')) like '%ya salió por portería%',
  'después de salir no se cambia la llegada');
reset role;
select pg_temp.verificar((select salida_porteria_autorizada = false and salida_porteria_por = :'gua'::uuid from public.asignaciones where id = :'a1'),
  'queda quién la marcó y que no estaba autorizada');
select pg_temp.verificar((select titulo like '%530PFK%' and detalle like '%Guardia 530%El chofer no esperó%' from public.alarmas_fuentes(false)
                            where tipo = 'salida_sin_autorizacion' and ref_id = :'a1'),
  'alarma urgente con placa, quién y el motivo');
select pg_temp.verificar((select nivel = 'urgente' and cierre = 'manual' and perfiles @> '{gerencia,logistica,almacen}' from public.alarma_tipos where tipo = 'salida_sin_autorizacion'),
  'la alarma es urgente, para gerencia, logística y almacén, y se cierra a mano');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo in ('carga_sin_cerrar', 'camion_sin_llegada') and ref_id = :'a1'),
  'el camión que salió ya no cuenta como «sin llegada» ni «carga sin cerrar»');

-- La barra de etapas muestra «Salió» con la salida de portería.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select salida_en is not null and salida_origen = 'porteria_sin_autorizacion' and salida_por = 'Guardia 530'
                            from public.etapas_camion(array[:'a1'::uuid])),
  'la barra toma la salida de portería, sin autorización');

-- Salida autorizada: carga cerrada (o liberada).
reset role;
update public.asignaciones set llegada_fabrica = now() - interval '2 hours', liberado_en = now(), liberado_motivo = 'Prueba 530 liberado' where id = :'a2';
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select puede_salir and faltantes = '{}' from public.porteria_camiones(null) where asignacion_id = :'a2'), 'liberado: en verde');
select pg_temp.verificar(public.porteria_marcar_salida(:'a2'), 'salida autorizada sin motivo');
reset role;
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'salida_sin_autorizacion' and ref_id = :'a2'), 'autorizada: sin alarma');

-- Comercial no usa portería.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.porteria_camiones(null)') like 'Esta pantalla es de portería%', 'comercial no usa portería');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select * from public.porteria_camiones(null)') is not null, 'sin sesión no usa portería');
reset role;
rollback;

select 'ok - 530_porteria';
