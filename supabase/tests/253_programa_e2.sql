-- Programa · Entrega 2: tramo 2 en el Programa (A2), fecha de carga obligatoria al confirmar (A4)
-- y presentación que se mueve con la fecha de carga (A5).
\set QUIET on
\pset tuples_only on
\pset format unaligned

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
insert into auth.users (email) values ('adm252@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'] where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 252', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, tipo, pais, lat, lon) values ('El Alto 252', 'destino', 'BO', -16.50, -68.17) returning id as alto \gset
insert into public.transportistas (razon_social) values ('Trans Uno 252') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans Dos 252') returning id as t2 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-252', 'producto', 'Maní',
  'toneladas', 58, 'entrega_hasta', '2027-02-28', 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select public.confirmar_pedido(:'ped') \g /dev/null

-- ---------- A4: sin fecha de carga no se confirma ----------
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2027-02-10", "carga": "2027-02-06"}, {"toneladas": 29, "entrega": "2027-02-20"}]'::jsonb) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_programa(%L)', :'ped')) like 'Falta la fecha de carga en el envío 2%',
  'no se confirma el programa si un envío no tiene fecha de carga (dice cuál)');
select pg_temp.verificar((select count(*) from public.programa_envios where pedido_id = :'ped' and estado = 'planificado') = 2,
  'el error no confirma ningún envío a medias');
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2027-02-10", "carga": "2027-02-06"}, {"toneladas": 29, "entrega": "2027-02-20", "carga": "2027-02-16"}]'::jsonb) \g /dev/null
select pg_temp.verificar(public.confirmar_programa(:'ped') = 2, 'con las dos fechas de carga se confirma');
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset

-- ---------- A2: tramo 2 en el Programa ----------
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_requerimiento(:'e1', 1, '2027-02-05 18:00-04') \g /dev/null
select pg_temp.verificar((select not transbordo and t2_pedidos = 0 from public.resumen_programa(null, null, :'e1')),
  'sin pedido de camiones hacia El Alto, el envío no figura con transbordo');
select public.pedir_camiones(:'e1', :'t1', 1, '2027-02-05 18:00-04', null, 'viaje', 'BOB', null, 1::smallint, :'alto') as s1 \gset
select public.responder_solicitud(:'s1', 1) \g /dev/null
select pg_temp.verificar((select transbordo and t2_pedidos = 0 and t2_confirmados = 0 from public.resumen_programa(null, null, :'e1')),
  'con el tramo 1 hasta El Alto el envío figura con transbordo y sin camiones del tramo 2');
select public.pedir_camiones(:'e1', :'t2', 1, '2027-02-08 08:00-04', null, 'viaje', 'BOB', null, 2::smallint, null) as s2 \gset
select pg_temp.verificar((select t2_pedidos = 1 and t2_confirmados = 0 and t2_presentacion = '2027-02-08 08:00-04'::timestamptz from public.resumen_programa(null, null, :'e1')),
  'el tramo 2 pedido aparece con su presentación, aún sin confirmar');
select public.responder_solicitud(:'s2', 1) \g /dev/null
select pg_temp.verificar((select t2_confirmados = 1 and camiones_confirmados = 1 from public.resumen_programa(null, null, :'e1')),
  'el tramo 2 confirmado no se mezcla con el tramo 1');

-- ---------- A5: la presentación se mueve con la fecha de carga ----------
select pg_temp.verificar((select public.cambiar_fecha_carga(:'e1', '2027-02-08', 'produccion', null)) = array['Trans Uno 252'],
  'cambiar la fecha devuelve a qué transportista reenviar el mensaje');
select pg_temp.verificar((select presentacion = '2027-02-07 18:00-04'::timestamptz from public.programa_envios where id = :'e1'),
  'la presentación del envío se corre los mismos 2 días, a la misma hora (víspera 18:00)');
select pg_temp.verificar((select presentacion = '2027-02-07 18:00-04'::timestamptz from public.solicitudes_camiones where id = :'s1'),
  'la presentación del pedido de camiones del tramo 1 también se corre');
select pg_temp.verificar((select presentacion = '2027-02-08 08:00-04'::timestamptz from public.solicitudes_camiones where id = :'s2'),
  'la del tramo 2 (en El Alto) no se toca');
select pg_temp.verificar((select count(*) from public.cambios_compromiso where envio_id = :'e1' and tipo = 'carga') = 1, 'el cambio queda registrado con su causa');
reset role;
