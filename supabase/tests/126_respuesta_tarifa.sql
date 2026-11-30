-- Respuesta del transportista con otra moneda o forma de cobro; se guarda lo pedido y la nota va aparte.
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

insert into auth.users (email) values ('adm126@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 126', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 126') returning id as t1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-126', 'producto', 'Maní',
  'toneladas', 58, 'entrega_hasta', '2026-12-31', 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select public.guardar_programa(:'ped', '[{"toneladas": 58, "entrega": "2026-12-10", "carga": "2026-12-07"}]'::jsonb) \g /dev/null
select public.confirmar_pedido(:'ped');
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.pedir_camiones(:'e1', :'t1', 2, null, 50, 'bolsa', 'BOB', 'Llevar lona') as s1 \gset
select pg_temp.verificar(
  pg_temp.error_de(format('select public.responder_solicitud(%L, 2, 1500, null, ''kilo'')', :'s1')) like 'La forma de cobro «kilo» no existe%',
  'no se acuerda una forma de cobro fuera del catálogo');
select pg_temp.verificar(
  pg_temp.error_de(format('select public.responder_solicitud(%L, 2, 1500, null, null, ''EUR'')', :'s1')) like 'La moneda es Bs o US$%',
  'la moneda es Bs o US$');
-- El transportista contraoferta: 1.500 Bs por tonelada en vez de 50 Bs por bolsa.
select public.responder_solicitud(:'s1', 2, 1500, 'Confirmó por teléfono', 'tonelada', 'BOB');
reset role;
select pg_temp.verificar(
  (select tarifa = 1500 and tarifa_tipo = 'tonelada' and moneda = 'BOB'
      and tarifa_pedida = 50 and tarifa_tipo_pedida = 'bolsa' and moneda_pedida = 'BOB'
   from public.solicitudes_camiones where id = :'s1'),
  'se guarda lo acordado y también lo que se pidió');
select pg_temp.verificar(
  (select nota = 'Llevar lona' and nota_respuesta = 'Confirmó por teléfono' from public.solicitudes_camiones where id = :'s1'),
  'la nota de la respuesta no reemplaza la nota del pedido');
select pg_temp.verificar(public.costo_solicitud(:'s1') = 87000, 'costo con lo acordado: 1.500 × 29 t × 2 camiones = 87.000 Bs');

-- Corregir la respuesta no cambia lo pedido original.
select pg_temp.como(:'adm');
set role authenticated;
select public.responder_solicitud(:'s1', 1, 30000, null, 'viaje', 'BOB');
reset role;
select pg_temp.verificar(
  (select tarifa = 30000 and tarifa_tipo = 'viaje' and tarifa_pedida = 50 and tarifa_tipo_pedida = 'bolsa'
      and nota_respuesta = 'Confirmó por teléfono'
   from public.solicitudes_camiones where id = :'s1'),
  'al corregir, lo pedido y la nota anterior se mantienen');
-- Sin forma de cobro ni moneda: se conservan las actuales (llamadas antiguas siguen funcionando).
select pg_temp.como(:'adm');
set role authenticated;
select public.responder_solicitud(:'s1', 1, 31000);
reset role;
select pg_temp.verificar((select tarifa = 31000 and tarifa_tipo = 'viaje' from public.solicitudes_camiones where id = :'s1'),
  'la llamada con solo el monto mantiene la forma de cobro');
