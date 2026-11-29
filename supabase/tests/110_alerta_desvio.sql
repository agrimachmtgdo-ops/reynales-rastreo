-- Alerta de desvío (corredor de 10 km) y de detención larga fuera de un lugar conocido.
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
create function pg_temp.punto(lat double precision, lon double precision) returns extensions.geography language sql as $$
  select extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography $$;
create function pg_temp.alertas(asig uuid, motivo text) returns bigint language sql as $$
  select count(*) from public.eventos where asignacion_id = asig and tipo = 'incidencia' and detalle ->> 'motivo' = motivo $$;
grant execute on function pg_temp.punto(double precision, double precision), pg_temp.alertas(uuid, text) to authenticated;

insert into auth.users (email) values ('log110@reynales.test') returning id as log \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as areq from public.ubicaciones where nombre = 'Arequipa' \gset
select id as scz from public.ubicaciones where nombre = 'Santa Cruz de la Sierra' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 110', 'BO') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 110') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 110') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1100ABC') returning id as v1 \gset

-- Ruta aprobada Fábrica → La Paz (por Cochabamba) y un borrador Fábrica → Puno.
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Fábrica → La Paz 110', :'fab', :'lpz', '{}',
  '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496]]', 850000, 50000, 'driving-hgv') as r_lpz \gset
select public.aprobar_ruta(:'r_lpz');
select public.guardar_ruta('Fábrica → Arequipa 110 (borrador)', :'fab', :'areq', '{}',
  '[[-63.956,-19.805],[-66.157,-17.389],[-70.022,-15.840]]', 1300000, 80000, 'driving-hgv') as r_borr \gset
select pg_temp.verificar(pg_temp.error_de($$select public.fuera_de_corredor(gen_random_uuid(), pg_temp.punto(-18, -65))$$) is not null,
  'el personal no llama directamente a las funciones internas de la alerta');
reset role;

create function pg_temp.camion(dest uuid, factura text) returns uuid language plpgsql as $$
declare m uuid; a uuid;
begin
  insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values ((select id from public.clientes where razon_social = 'Cliente 110'),
          (select id from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1), dest, factura) returning id into m;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (m, (select id from public.transportistas where razon_social = 'Trans 110'),
          (select id from public.conductores where nombre = 'Chofer 110'),
          (select id from public.vehiculos where placa = '1100ABC')) returning id into a;
  perform public.aplicar_etapa(a, 'en_ruta', 'despacho', now() - interval '10 hours');
  return a;
end $$;
create function pg_temp.pos(asig uuid, hace_min integer, lat double precision, lon double precision, simulada boolean default false)
returns void language sql as $$
  insert into public.posiciones (asignacion_id, capturado_en, punto, simulada)
  values (asig, now() - make_interval(mins => hace_min), pg_temp.punto(lat, lon), simulada) $$;

-- ---------------------------------------------------------------------------
-- 1. Con ruta aprobada. Punto medio de Fábrica → Cochabamba: (-18.597, -65.0565).
-- ---------------------------------------------------------------------------
select pg_temp.camion(:'lpz', 'F-110-1') as a1 \gset
select pg_temp.pos(:'a1', 300, -18.597, -65.0565);
select pg_temp.pos(:'a1', 295, -18.597 + 0.045, -65.0565);   -- ≈ 5 km: dentro del corredor
select pg_temp.verificar((select desvio_desde is null from public.asignaciones where id = :'a1') and pg_temp.alertas(:'a1', 'desvio_ruta') = 0,
  'sobre la ruta o a 5 km no hay alerta');
select pg_temp.pos(:'a1', 290, -18.597, -64.55);              -- ≈ 35 km fuera
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 0, 'una sola ubicación fuera del corredor no alerta');
select pg_temp.pos(:'a1', 285, -18.597, -64.56, true);         -- simulada: no cuenta
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 0, 'una ubicación simulada no cuenta');
select pg_temp.pos(:'a1', 280, -18.60, -64.55);
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 1, 'dos ubicaciones seguidas fuera del corredor dejan una alerta');
select pg_temp.verificar((select desvio_desde between now() - interval '291 minutes' and now() - interval '289 minutes' from public.asignaciones where id = :'a1'),
  'el desvío cuenta desde la primera ubicación fuera');
select pg_temp.verificar((select (detalle ->> 'base') = 'ruta' and (detalle ->> 'km')::numeric > 10 and detalle ->> 'ruta' = 'Fábrica → La Paz 110'
                            from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'desvio_ruta'),
  'la alerta dice la ruta y a cuántos km está');
select pg_temp.pos(:'a1', 275, -18.61, -64.55);
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 1, 'mientras sigue fuera no se repite la alerta');
-- Una ubicación vieja que llega tarde (sin señal) no cambia nada.
select pg_temp.pos(:'a1', 400, -18.597, -65.0565);
select pg_temp.verificar((select desvio_desde is not null from public.asignaciones where id = :'a1'), 'una ubicación que llega tarde no cierra el desvío');
select pg_temp.pos(:'a1', 270, -18.597, -65.0565);
select pg_temp.verificar((select desvio_desde is null from public.asignaciones where id = :'a1')
                         and (select count(*) from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'volvio_a_ruta') = 1,
  'al volver al corredor se cierra el desvío y queda una nota');
-- Dentro de una ubicación del catálogo (Patacamaya, fuera de la ruta de prueba) no alerta.
select pg_temp.pos(:'a1', 265, -17.2370, -67.9220);
select pg_temp.pos(:'a1', 260, -17.2375, -67.9225);
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 1, 'dentro de una ubicación del catálogo no alerta');
-- Desvío abierto y entrega: se cierra solo.
select pg_temp.pos(:'a1', 250, -18.597, -64.55);
select pg_temp.pos(:'a1', 245, -18.60, -64.55);
select pg_temp.verificar(pg_temp.alertas(:'a1', 'desvio_ruta') = 2, 'una nueva salida del corredor deja otra alerta');
select public.aplicar_etapa(:'a1', 'entregado', 'despacho', now() - interval '1 minute') \g /dev/null
select pg_temp.verificar((select desvio_desde is null from public.asignaciones where id = :'a1'), 'al entregar se cierra el desvío abierto');

-- Ruta con el trazado vencido: no sirve de referencia.
select pg_temp.camion(:'lpz', 'F-110-1B') as a1b \gset
update public.rutas set trazado_vencido = true where id = :'r_lpz';
select pg_temp.verificar(public.fuera_de_corredor(:'a1b', pg_temp.punto(-18.597, -64.55)) is null, 'una ruta con el trazado vencido no se usa');
update public.rutas set trazado_vencido = false where id = :'r_lpz';
select pg_temp.verificar((public.fuera_de_corredor(:'a1b', pg_temp.punto(-18.597, -64.55)) ->> 'fuera')::boolean, 'la ruta vigente sí se usa');

-- ---------------------------------------------------------------------------
-- 2. Solo un borrador y sin viajes anteriores: no alerta.
-- ---------------------------------------------------------------------------
select pg_temp.camion(:'areq', 'F-110-2') as a2 \gset
select pg_temp.pos(:'a2', 200, -18.597, -64.0);
select pg_temp.pos(:'a2', 190, -18.60, -64.0);
select pg_temp.verificar(pg_temp.alertas(:'a2', 'desvio_ruta') = 0 and public.fuera_de_corredor(:'a2', pg_temp.punto(-18.6, -64.0)) is null,
  'una ruta en borrador no sirve de referencia');

-- ---------------------------------------------------------------------------
-- 3. Corredor aprendido (Fábrica → Santa Cruz, sin ruta aprobada).
-- ---------------------------------------------------------------------------
create function pg_temp.viaje_hecho(factura text) returns void language plpgsql as $$
declare a uuid; i integer;
begin
  a := pg_temp.camion((select id from public.ubicaciones where nombre = 'Santa Cruz de la Sierra'), factura);
  for i in 0..4 loop  -- de la fábrica hacia Santa Cruz, en línea recta
    perform pg_temp.pos(a, 500 - i * 10, -19.805 + i * 0.4044, -63.956 + i * 0.1935);
  end loop;
  perform public.aplicar_etapa(a, 'entregado', 'despacho', now() - interval '400 minutes');
end $$;
select pg_temp.viaje_hecho('F-110-V1');
select pg_temp.viaje_hecho('F-110-V2');
select pg_temp.camion(:'scz', 'F-110-3') as a3 \gset
select pg_temp.verificar(public.fuera_de_corredor(:'a3', pg_temp.punto(-18.8, -64.9)) is null, 'con 2 viajes anteriores todavía no hay corredor');
select pg_temp.viaje_hecho('F-110-V3');
select pg_temp.verificar(not (public.fuera_de_corredor(:'a3', pg_temp.punto(-18.99, -63.57)) ->> 'fuera')::boolean,
  'con 3 viajes, un punto cerca de los recorridos anteriores está dentro');
select pg_temp.pos(:'a3', 100, -18.8, -64.9);   -- ≈ 100 km al oeste
select pg_temp.pos(:'a3', 90, -18.81, -64.9);
select pg_temp.verificar(pg_temp.alertas(:'a3', 'desvio_ruta') = 1
                         and (select detalle ->> 'base' from public.eventos where asignacion_id = :'a3' and detalle ->> 'motivo' = 'desvio_ruta') = 'viajes',
  'fuera del corredor aprendido alerta');

-- ---------------------------------------------------------------------------
-- 4. Detención larga fuera de un lugar conocido.
-- ---------------------------------------------------------------------------
select pg_temp.camion(:'lpz', 'F-110-4') as a4 \gset
select pg_temp.pos(:'a4', 400, -18.9, -64.7);
select pg_temp.pos(:'a4', 300, -18.597, -65.0565);
select pg_temp.pos(:'a4', 240, -18.5972, -65.0566);
select pg_temp.pos(:'a4', 150, -18.5971, -65.0563);
select pg_temp.verificar(pg_temp.alertas(:'a4', 'detencion_larga') = 0, '2,5 horas parado todavía no alerta');
select pg_temp.pos(:'a4', 110, -18.597, -65.0565);
select pg_temp.verificar(pg_temp.alertas(:'a4', 'detencion_larga') = 1, 'más de 3 horas parado fuera de un lugar conocido alerta');
select pg_temp.verificar((select (detalle ->> 'minutos')::integer between 185 and 195 from public.eventos where asignacion_id = :'a4' and detalle ->> 'motivo' = 'detencion_larga'),
  'la alerta dice cuánto tiempo lleva parado');
select pg_temp.pos(:'a4', 60, -18.597, -65.0565);
select pg_temp.verificar(pg_temp.alertas(:'a4', 'detencion_larga') = 1, 'la misma detención no se repite');
-- Parado en Cochabamba (ubicación del catálogo): no alerta.
select pg_temp.camion(:'lpz', 'F-110-5') as a5 \gset
select pg_temp.pos(:'a5', 400, -17.3895, -66.1568);
select pg_temp.pos(:'a5', 100, -17.3896, -66.1569);
select pg_temp.verificar(pg_temp.alertas(:'a5', 'detencion_larga') = 0, 'parado en una ubicación del catálogo no alerta');

\echo '✔ 110_alerta_desvio'
