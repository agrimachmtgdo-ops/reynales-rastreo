-- App de choferes A3: «Cómo llegar» (punto del destino o del transbordo) y radio de llegada.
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

insert into public.clientes (razon_social, pais) values ('Cliente 120', 'PE') returning id as cli \gset
select id as dest, extensions.st_y(punto::extensions.geometry) as dlat from public.ubicaciones where nombre = 'Puno' \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 120') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 120') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1200ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-120') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

-- Sin transbordo: el punto del destino.
select public.resumen_viaje(:'a1') as r1 \gset
select pg_temp.verificar((:'r1'::jsonb -> 'llegar' ->> 'lat')::float = :dlat and :'r1'::jsonb -> 'llegar' ->> 'texto' like 'Puno%'
  and (:'r1'::jsonb ->> 'llegada_m')::int = 2000, 'sin transbordo lleva al destino, con radio de 2 km');

-- Con transbordo solo con texto: «Cómo llegar» busca el texto y no hay coordenadas.
insert into public.tramos (mision_id, numero, lugar_inicio) values (:'m1', 2, 'Playa de transbordo Senkata') returning id as tr2 \gset
select public.resumen_viaje(:'a1') as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'transbordo')::boolean and :'r2'::jsonb -> 'llegar' ->> 'lat' is null
  and :'r2'::jsonb -> 'llegar' ->> 'texto' = 'Playa de transbordo Senkata, Bolivia', 'transbordo con texto: busca el lugar, sin coordenadas');

-- Con el punto del catálogo elegido: coordenadas del transbordo.
update public.tramos set ubicacion_id = :'lpz' where id = :'tr2';
select public.resumen_viaje(:'a1') as r3 \gset
select pg_temp.verificar((:'r3'::jsonb -> 'llegar' ->> 'lat')::float = (select extensions.st_y(punto::extensions.geometry) from public.ubicaciones where id = :'lpz')
  and :'r3'::jsonb -> 'llegar' ->> 'texto' like 'La Paz%', 'transbordo con punto del catálogo: lleva a ese punto');
select pg_temp.verificar(:'r3'::jsonb ->> 'destino' like 'Transbordo:%' and :'r3'::jsonb ? 'politica', 'el resto del resumen no cambia');

-- Si se borra la ubicación del catálogo, el tramo queda solo con el texto.
update public.tramos set ubicacion_id = null where id = :'tr2';
select pg_temp.verificar((public.resumen_viaje(:'a1') -> 'llegar' ->> 'lat') is null, 'sin punto vuelve a usar el texto');
