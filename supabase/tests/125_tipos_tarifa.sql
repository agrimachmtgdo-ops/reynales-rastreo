-- Pedir camiones T2: formas de cobro configurables (viaje, tonelada, bolsa, qq) y tarifario por ruta.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated;

insert into auth.users (email) values ('adm125@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com125@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.clientes (razon_social, pais) values ('Cliente 125', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
insert into public.transportistas (razon_social) values ('Trans 125') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 125') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1250AAA') returning id as v1 \gset

-- ---------- Catálogo ----------
select pg_temp.verificar((select count(*) from public.tipos_tarifa where clave in ('viaje', 'tonelada', 'bolsa', 'qq') and activo) = 4,
  'el catálogo trae viaje, tonelada, bolsa y quintal');
select pg_temp.verificar(public.unidades_por_tonelada('viaje') is null and public.unidades_por_tonelada('tonelada') = 1
  and public.unidades_por_tonelada('bolsa') = 20 and round(public.unidades_por_tonelada('qq'), 3) = 21.739,
  'unidades por tonelada: viaje por camión, 1 t, 20 bolsas de 50 kg, 21,74 qq de 46 kg');

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_tipo_tarifa(null, ''bolsa'', 40)') like 'Solo el administrador o logística%',
  'el comercial no cambia las formas de cobro');
select pg_temp.verificar((select count(*) from public.tarifas_ruta) = 0, 'el comercial no ve el tarifario');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_tipo_tarifa(null, 'bolsa', 40) as b40 \gset
select pg_temp.verificar(pg_temp.error_de('select public.guardar_tipo_tarifa(null, ''bolsa'', 40)') is not null,
  'no se repite la misma forma de cobro');
select pg_temp.verificar(pg_temp.error_de('select public.guardar_tipo_tarifa(''viaje'', ''viaje'', null, false)') like '«Viaje» es la forma de cobro base%',
  'viaje no se desactiva');

-- ---------- Pedido por bolsa y costo ----------
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-125', 'producto', 'Maní',
  'toneladas', 29, 'entrega_hasta', '2026-12-31', 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2026-12-10", "carga": "2026-12-07"}]'::jsonb) \g /dev/null
select public.confirmar_pedido(:'ped');
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, null, 5, ''kilo'')', :'e1', :'t1')) like 'Elija una forma de cobro activa%',
  'no se pide con una forma de cobro que no está en el catálogo');
select public.pedir_camiones(:'e1', :'t1', 1, null, 5, 'bolsa', 'BOB') as s1 \gset
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_tramo => 1::smallint, p_hasta => %L)', :'e1', :'t1', :'lpz')) like 'Este envío ya tiene camiones pedidos directo a Puno%',
  'con pedidos directos, el aviso dice que van directo al destino final');
select public.responder_solicitud(:'s1', 1);
reset role;
select pg_temp.verificar(public.costo_solicitud(:'s1') = 2900,
  'por bolsa sin pesar: 5 Bs × 29 t × 20 bolsas = 2.900 Bs');

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_mision_envio(:'e1', :'fab') as m1 \gset
select public.agregar_camion_solicitud(:'s1', :'c1', :'v1') as a1 \gset
reset role;
update public.asignaciones set toneladas_cargadas = 28 where id = :'a1';
select pg_temp.verificar(public.costo_solicitud(:'s1') = 2800, 'por bolsa con peso de balanza: 5 × 28 t × 20 = 2.800 Bs');
select pg_temp.verificar((select costo_bs = 2800 from public.costos_camiones(6.96) where asignacion_id = :'a1'),
  'el costo por camión de los reportes usa la forma de cobro del catálogo');

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_tipo_tarifa(''bolsa'', ''bolsa'', 45)') like 'Esta forma de cobro ya se usó%',
  'una forma de cobro ya usada no cambia sus kg');
select public.guardar_tipo_tarifa('bolsa', 'bolsa', 50, false) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_costo_viaje(%L, 100, ''bolsa'')', :'a1')) like 'Elija una forma de cobro activa%',
  'una forma de cobro desactivada no se usa en costos nuevos');
select public.fijar_costo_viaje(:'a1', 60, 'qq', 'BOB');
reset role;
select pg_temp.verificar((select round(costo_bs, 2) = 36521.74 from public.costos_camiones(6.96) where asignacion_id = :'a1'),
  'costo directo por quintal: 60 Bs × 28 t × 1.000 / 46 kg = 36.521,74 Bs');

-- ---------- Tarifario y aviso ----------
select pg_temp.como(:'adm');
set role authenticated;
insert into public.tarifas_ruta (transportista_id, origen_id, hasta_id, tarifa, tarifa_tipo, moneda)
values (:'t1', :'fab', :'puno', 1500, 'viaje', 'BOB');
select public.fijar_tarifa_alerta_pct(15);
select pg_temp.verificar(pg_temp.error_de('select public.fijar_tarifa_alerta_pct(-1)') like 'El porcentaje debe estar%',
  'el porcentaje del aviso tiene un rango válido');
reset role;
select pg_temp.verificar((select (valor #>> '{}')::numeric = 15 from public.configuracion where clave = 'tarifa_alerta_pct'),
  'logística o el administrador fijan el porcentaje del aviso de tarifa alta');
select pg_temp.verificar(pg_temp.error_de(format(
  'insert into public.tarifas_ruta (hasta_id, origen_id, tarifa, tarifa_tipo) values (%L, %L, 10, ''viaje'')', :'puno', :'puno')) is not null,
  'el tarifario no acepta origen igual al destino');
