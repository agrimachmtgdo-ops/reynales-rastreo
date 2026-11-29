-- Entrega 6: llegada estimada con viajes reales y OTIF por hora para clientes con ventana.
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

insert into auth.users (email) values ('adm114@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger114@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
select (now() at time zone 'America/La_Paz')::date as hoy \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino 114', 'CL', 'destino', -16.0, -69.0) returning id as dest \gset
insert into public.clientes (razon_social, pais) values ('Cliente 114', 'CL') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 114') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 114') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1140ABC') returning id as v1 \gset

-- ---------------------------------------------------------------------------
-- Ventana de recepción del cliente
-- ---------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de(format($$update public.clientes set ventana_desde = '12:00', ventana_hasta = '08:00' where id = %L$$, :'cli')) is not null,
  'la ventana debe abrir antes de cerrar');
select pg_temp.verificar(pg_temp.error_de(format($$update public.clientes set ventana_desde = '08:00' where id = %L$$, :'cli')) is not null,
  'la ventana lleva las dos horas');
update public.clientes set ventana_desde = '08:00', ventana_hasta = '12:00' where id = :'cli';

-- ---------------------------------------------------------------------------
-- Llegada estimada con viajes anteriores
-- Cada viaje sale a ~111 km en línea recta del destino (≈139 km por carretera).
-- ---------------------------------------------------------------------------
create function pg_temp.viaje(p_dest uuid, p_sale timestamptz, p_horas numeric, p_frontera_min integer) returns uuid
language plpgsql as $$
declare m uuid; a uuid;
begin
  insert into public.misiones (cliente_id, origen_id, destino_id)
  values ((select id from public.clientes where razon_social = 'Cliente 114'), (select id from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1), p_dest)
  returning id into m;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (m, (select id from public.transportistas where razon_social = 'Trans 114'), (select id from public.conductores where nombre = 'Chofer 114'),
          (select id from public.vehiculos where placa = '1140ABC')) returning id into a;
  perform public.aplicar_etapa(a, 'en_ruta', 'despacho', p_sale);
  insert into public.posiciones (asignacion_id, capturado_en, punto, simulada)
  values (a, p_sale + interval '1 minute', extensions.st_setsrid(extensions.st_makepoint(-69.0, -17.0), 4326)::extensions.geography, false);
  if p_frontera_min is not null then
    perform public.aplicar_etapa(a, 'en_frontera', 'despacho', p_sale + interval '1 hour');
    perform public.aplicar_etapa(a, 'cruzo_frontera', 'despacho', p_sale + interval '1 hour' + make_interval(mins => p_frontera_min));
  end if;
  perform public.aplicar_etapa(a, 'entregado', 'despacho',
    p_sale + make_interval(secs => (p_horas * 3600)::int) + make_interval(mins => coalesce(p_frontera_min, 0)));
  return a;
end $$;

select pg_temp.viaje(:'dest', now() - interval '20 days', 3, 60) \g /dev/null
select pg_temp.viaje(:'dest', now() - interval '15 days', 3.5, 120) \g /dev/null
select pg_temp.como(:'adm');
set role authenticated;
select public.parametros_eta(:'dest') as p \gset
reset role;
select pg_temp.verificar((:'p'::jsonb ->> 'base') = 'fijo' and (:'p'::jsonb ->> 'vel_rapida')::numeric = 55 and (:'p'::jsonb ->> 'vel_lenta')::numeric = 35
                         and (:'p'::jsonb ->> 'frontera_p50_min') is null,
  'con menos de 3 viajes se usan las velocidades fijas');

select pg_temp.viaje(:'dest', now() - interval '10 days', 4, 180) \g /dev/null
-- Un viaje de hace más de 180 días no cuenta.
select pg_temp.viaje(:'dest', now() - interval '200 days', 1, null) \g /dev/null
select pg_temp.como(:'adm');
set role authenticated;
select public.parametros_eta(:'dest') as p \gset
reset role;
select pg_temp.verificar((:'p'::jsonb ->> 'base') = 'viajes' and (:'p'::jsonb ->> 'viajes')::int = 3,
  'con 3 viajes entregados se usa la velocidad real (sin los viajes viejos)');
select pg_temp.verificar((:'p'::jsonb ->> 'vel_rapida')::numeric between 40 and 50 and (:'p'::jsonb ->> 'vel_lenta')::numeric between 30 and 40
                         and (:'p'::jsonb ->> 'vel_rapida')::numeric > (:'p'::jsonb ->> 'vel_lenta')::numeric,
  'la velocidad descuenta la espera en frontera (≈35 a 46 km/h)');
select pg_temp.verificar((:'p'::jsonb ->> 'frontera_p50_min')::int = 120 and (:'p'::jsonb ->> 'frontera_p80_min')::int = 156,
  'espera habitual en frontera: mediana 2 h y 80 % de los viajes 2 h 36 min');

-- Enlace del cliente
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'fab', :'dest') returning id as m5 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m5', :'t1', :'c1', :'v1') returning id as a5 \gset
select public.aplicar_etapa(:'a5', 'en_ruta', 'despacho', now() - interval '1 hour') \g /dev/null
select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'m5') as token \gset
reset role;
set role anon;
select pg_temp.verificar((public.seguimiento_eta_publico(:'token') ->> 'base') = 'viajes', 'el enlace del cliente recibe la llegada estimada');
select pg_temp.verificar(public.seguimiento_eta_publico(repeat('0', 32)) is null, 'un enlace inexistente no recibe nada');
select pg_temp.verificar(pg_temp.error_de(format('select public.parametros_eta(%L)', :'dest')) is not null, 'el público no consulta los parámetros directamente');
reset role;

-- ---------------------------------------------------------------------------
-- OTIF por hora (cliente con ventana 08:00–12:00, hora de Chile; tolerancia 60 min)
-- ---------------------------------------------------------------------------
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-114', 'producto', 'Maní',
  'toneladas', 87, 'entrega_hasta', (:'hoy'::date + 60)::text, 'destino_id', :'dest', 'incoterm', 'CPT')) as pa \gset
select public.guardar_programa(:'pa', (select jsonb_agg(jsonb_build_object('toneladas', 29, 'entrega', (:'hoy'::date + 30)::text)) from generate_series(1, 3))) \g /dev/null
select public.confirmar_pedido(:'pa') \g /dev/null
select public.confirmar_programa(:'pa') \g /dev/null
reset role;
update public.programa_envios set entrega_comprometida = :'hoy'::date - (6 + numero), entrega_vigente = :'hoy'::date - (6 + numero) where pedido_id = :'pa';
select id as e1 from public.programa_envios where pedido_id = :'pa' and numero = 1 \gset
select id as e2 from public.programa_envios where pedido_id = :'pa' and numero = 2 \gset
select id as e3 from public.programa_envios where pedido_id = :'pa' and numero = 3 \gset

create function pg_temp.despachar(p_envio uuid, p_llega timestamptz) returns uuid
language plpgsql as $$
declare m uuid; a uuid;
begin
  insert into public.misiones (cliente_id, origen_id, destino_id, envio_id)
  values ((select id from public.clientes where razon_social = 'Cliente 114'), (select id from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1),
          (select id from public.ubicaciones where nombre = 'Destino 114'), p_envio) returning id into m;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas)
  values (m, (select id from public.transportistas where razon_social = 'Trans 114'), (select id from public.conductores where nombre = 'Chofer 114'),
          (select id from public.vehiculos where placa = '1140ABC'), 29) returning id into a;
  perform public.aplicar_etapa(a, 'en_ruta', 'despacho', p_llega - interval '2 days');
  perform public.aplicar_etapa(a, 'entregado', 'despacho', p_llega);
  return a;
end $$;
-- E1 (día -7) llega 11:00: a tiempo. E2 (día -8) llega 12:30: dentro de la tolerancia.
-- E3 (día -9) se entrega 14:00 pero llegó al destino 13:30: 90 min tarde (por día estaría a tiempo).
select pg_temp.despachar(:'e1', ((:'hoy'::date - 7) + time '11:00') at time zone 'America/Santiago') \g /dev/null
select pg_temp.despachar(:'e2', ((:'hoy'::date - 8) + time '12:30') at time zone 'America/Santiago') \g /dev/null
select pg_temp.despachar(:'e3', ((:'hoy'::date - 9) + time '14:00') at time zone 'America/Santiago') as a3 \gset
update public.asignaciones set llegada_destino = ((:'hoy'::date - 9) + time '13:30') at time zone 'America/Santiago' where id = :'a3';

select pg_temp.como(:'ger');
set role authenticated;
select public.reporte_cumplimiento(:'hoy'::date - 30, :'hoy'::date + 30) as rep \gset
reset role;
create temp table filas as
  select (x ->> 'envio_id')::uuid as envio_id, (x ->> 'por_hora')::boolean as por_hora, (x ->> 'a_tiempo')::boolean as a_tiempo,
         (x ->> 'minutos_atraso')::int as minutos, x ->> 'ventana' as ventana, (x ->> 'limite')::timestamptz as limite,
         (x ->> 'dias_atraso')::int as dias
    from jsonb_array_elements((:'rep'::jsonb) -> 'envios') x;
select pg_temp.verificar((select por_hora and a_tiempo and minutos = 0 and ventana = '08:00–12:00' from filas where envio_id = :'e1'),
  'E1: llegó dentro de la ventana');
select pg_temp.verificar((select limite = ((:'hoy'::date - 7) + time '12:00') at time zone 'America/Santiago' from filas where envio_id = :'e1'),
  'el cierre de la ventana es en la hora local del destino');
select pg_temp.verificar((select por_hora and a_tiempo and minutos = 30 from filas where envio_id = :'e2'),
  'E2: 30 min después del cierre, dentro de la tolerancia de puntualidad');
select pg_temp.verificar((select por_hora and not a_tiempo and minutos = 90 and dias = 0 from filas where envio_id = :'e3'),
  'E3: la llegada al destino 90 min después del cierre no es a tiempo, aunque sea el mismo día');
select pg_temp.verificar((select count(*) from filas where not por_hora) > 0 and (select bool_and(minutos is null) from filas where not por_hora),
  'los clientes sin ventana se siguen midiendo por día');

\echo '✔ 114_eta_ventana'
