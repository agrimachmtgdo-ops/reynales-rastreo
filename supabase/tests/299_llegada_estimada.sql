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

-- C6 · Datos de llegada estimada en una sola consulta: mismos km que ruta_mision y quién ve qué.
insert into auth.users (email) values ('log299@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ope299@reynales.test') returning id as ope \gset
insert into auth.users (email) values ('cho299@reynales.test') returning id as cho \gset
insert into auth.users (email) values ('nadie299@reynales.test') returning id as nadie \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 299', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 299') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Transbordo 299') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 299') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2990ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2991ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2992ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '2993ABC') returning id as v4 \gset
insert into public.operadores_transbordo (user_id, transportista_id, nombre) values (:'ope', :'t2', 'Operador 299');

\set l_fab_lpz '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496]]'
\set l_fab_puno '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496],[-69.039,-16.566],[-70.022,-15.840]]'
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Fábrica → Puno 299', :'fab', :'puno', '{}', :'l_fab_puno', 1400000, 80000, 'google-drive') as r_puno \gset
select public.aprobar_ruta(:'r_puno');
select public.guardar_ruta('Fábrica → La Paz 299', :'fab', :'lpz', '{}', :'l_fab_lpz', 850000, 50000, 'google-drive') as r_lpz \gset
select public.aprobar_ruta(:'r_lpz');
reset role;

-- m1 directo a Puno: a1 en Cochabamba con señal; a2 programado sin señal.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-299') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
update public.asignaciones set etapa = 'en_ruta', ultima_lat = -17.389, ultima_lon = -66.157, ultima_senal = now() - interval '5 minutes' where id = :'a1';
insert into public.invitaciones_chofer (asignacion_id, conductor_id, codigo, vence_en, usado_por, usado_en)
values (:'a1', :'c1', 'C299A1', now() + interval '1 day', :'cho', now());
-- m2 con transbordo en La Paz: b1 (tramo 1, va al transbordo) y b2 (tramo 2, de la empresa del operador).
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-299B') returning id as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id, punto_inicio)
values (:'m2', 2, :'t2', extensions.st_setsrid(extensions.st_makepoint(-68.15, -16.50), 4326)::extensions.geography);
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v3') returning id as b1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m2', :'t2', :'c1', :'v4', 2) returning id as b2 \gset
update public.asignaciones set etapa = 'en_ruta', ultima_lat = -17.389, ultima_lon = -66.157, ultima_senal = now() where id = :'b1';

-- Personal: mismos km que la ficha (ruta_mision), intermedio y velocidades del destino final.
select pg_temp.como(:'log');
set role authenticated;
select public.llegada_estimada_datos(array[:'m1', :'m2']::uuid[]) as d \gset
select public.ruta_mision(:'m1') as r1 \gset
select public.ruta_mision(:'m2') as r2 \gset
select pg_temp.verificar((select (c ->> 'restante_km')::numeric = (x ->> 'restante_km')::numeric and not (c ->> 'intermedio')::boolean
                            from jsonb_array_elements(:'d'::jsonb -> 'camiones') c, jsonb_array_elements(:'r1'::jsonb -> 'avance') x
                           where c ->> 'asignacion_id' = :'a1' and x ->> 'asignacion_id' = :'a1'),
  'km que faltan por la ruta: los mismos que la ficha de la misión');
select pg_temp.verificar((select (c ->> 'restante_km')::numeric = (x ->> 'restante_km')::numeric and (c ->> 'intermedio')::boolean
                            from jsonb_array_elements(:'d'::jsonb -> 'camiones') c, jsonb_array_elements(:'r2'::jsonb -> 'avance') x
                           where c ->> 'asignacion_id' = :'b1' and x ->> 'asignacion_id' = :'b1'),
  'el camión que va al transbordo: km hasta el transbordo e intermedio');
select pg_temp.verificar((select c -> 'restante_km' = 'null'::jsonb from jsonb_array_elements(:'d'::jsonb -> 'camiones') c where c ->> 'asignacion_id' = :'a2'),
  'sin señal no hay km por la ruta');
select pg_temp.verificar((:'d'::jsonb -> 'eta' -> :'puno' ->> 'base') = 'fijo' and (select count(*) from jsonb_object_keys(:'d'::jsonb -> 'eta')) = 1,
  'una sola vez las velocidades del destino (fijas: aún no hay viajes)');
select pg_temp.verificar((select (c ->> 'destino_pais') = 'PE' and (c ->> 'destino_lat') is not null and not (c ->> 'bloqueado')::boolean
                            from jsonb_array_elements(:'d'::jsonb -> 'camiones') c where c ->> 'asignacion_id' = :'a1'),
  'trae país y punto del destino');
select pg_temp.verificar((select (c ->> 'lat') is not null and (c ->> 'linea_km')::numeric > 0
                            from jsonb_array_elements(:'d'::jsonb -> 'camiones') c where c ->> 'asignacion_id' = :'a1'),
  'el personal ve la posición y la línea recta ×1,25 al destino');
select pg_temp.verificar((select c -> 'linea_km' = 'null'::jsonb from jsonb_array_elements(:'d'::jsonb -> 'camiones') c where c ->> 'asignacion_id' = :'b1'),
  'hasta el transbordo no hay línea recta (el lugar del transbordo varía)');
select pg_temp.verificar((select bool_and(c -> 'restante_km' = 'null'::jsonb)
                            from jsonb_array_elements(public.llegada_estimada_datos(array[:'m1']::uuid[], false) -> 'camiones') c),
  'sin medir la ruta (tablero) no calcula km');
reset role;

-- Operador de transbordo: su tramo y el que le llega; no otras misiones.
select pg_temp.como(:'ope');
set role authenticated;
select pg_temp.verificar((select array_agg(c ->> 'asignacion_id' order by c ->> 'asignacion_id')
                            from jsonb_array_elements(public.llegada_estimada_datos() -> 'camiones') c)
                         = (select array_agg(x order by x) from unnest(array[:'b1', :'b2']) x),
  'el operador ve los camiones que le llegan y los suyos, nada más');
select pg_temp.verificar((select bool_and(c -> 'lat' = 'null'::jsonb and c -> 'lon' = 'null'::jsonb)
                            from jsonb_array_elements(public.llegada_estimada_datos() -> 'camiones') c),
  'el operador no recibe las coordenadas de los camiones (son de otra transportista)');
select pg_temp.verificar((select (c ->> 'restante_km') is not null and (c ->> 'ultima_senal') is not null
                            from jsonb_array_elements(public.llegada_estimada_datos() -> 'camiones') c where c ->> 'asignacion_id' = :'b1'),
  'el operador igual tiene con qué estimar: km por la ruta (calculados en la base) y hora de la señal');
reset role;

-- Chofer: solo su viaje.
select pg_temp.como(:'cho');
set role authenticated;
select pg_temp.verificar((select array_agg(c ->> 'asignacion_id') from jsonb_array_elements(public.llegada_estimada_datos() -> 'camiones') c) = array[:'a1'],
  'el chofer ve solo su viaje');
select pg_temp.verificar((select (c ->> 'lat') is not null from jsonb_array_elements(public.llegada_estimada_datos() -> 'camiones') c),
  'el chofer recibe la posición de su propio camión');
reset role;

-- Sin perfil: nada. Público: sin permiso.
select pg_temp.como(:'nadie');
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.llegada_estimada_datos() -> 'camiones') = 0, 'una cuenta sin perfil no ve camiones');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.llegada_estimada_datos(uuid[],boolean)', 'execute'), 'el público no puede llamarla');
