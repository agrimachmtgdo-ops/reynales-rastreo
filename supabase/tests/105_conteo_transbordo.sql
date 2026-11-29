-- Conteo en el transbordo: recepción del tramo anterior, conteo por camión, lotes y diferencias.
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
insert into auth.users (email) values ('adm105@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
insert into auth.users (email) values ('op105@elalto.test') returning id as op \gset
insert into auth.users (email) values ('op105b@elalto.test') returning id as op2 \gset

insert into public.clientes (razon_social, pais) values ('Cliente 105', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 105', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 105') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Transbordos 105') returning id as t2 \gset
insert into public.transportistas (razon_social) values ('Otra 105') returning id as t3 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 105') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1050ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1051ABC') returning id as v1b \gset

-- m1: un camión de fábrica que se divide en dos en El Alto. m2: pasa completo a un camión.
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dest', :'prod', 'F-105') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dest', :'prod', 'F-105B') returning id as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio) values (:'m1', 2, :'t2', 'Senkata');
insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio) values (:'m2', 2, :'t2', 'Senkata');
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m2', :'t1', :'c1', :'v1b') returning id as a2 \gset

select pg_temp.como(:'adm');
set role authenticated;
-- a1: 300 sacos del L105A (15.000 kg) y 280 del L105B (14.000 kg) = 29.000 kg.
select public.guardar_lote(:'a1', null, jsonb_build_object('producto_id', :'prod', 'lote', 'L105A', 'presentacion', 'saco_50', 'unidades', 300)) \g /dev/null
select public.guardar_lote(:'a1', null, jsonb_build_object('producto_id', :'prod', 'lote', 'L105B', 'presentacion', 'saco_50', 'unidades', 280)) \g /dev/null
select public.guardar_lote(:'a2', null, jsonb_build_object('producto_id', :'prod', 'lote', 'L105C', 'presentacion', 'saco_50', 'unidades', 580)) \g /dev/null
select public.registrar_operador('op105@elalto.test', 'Rosa Quispe', :'t2') \g /dev/null
select public.registrar_operador('op105b@elalto.test', 'Otro', :'t3') \g /dev/null
reset role;
select public.aplicar_etapa(:'a1', 'en_ruta', 'despacho') \g /dev/null
select public.aplicar_etapa(:'a2', 'en_ruta', 'despacho') \g /dev/null

-- ---------- El operador agrega sus camiones ----------
select pg_temp.como(:'op');
set role authenticated;
select public.operador_guardar_conductor('Chofer Alto 105', '+59172222222', '777105') as cond \gset
select public.operador_guardar_vehiculo('2050XYZ') as vb1 \gset
select public.operador_guardar_vehiculo('2051XYZ') as vb2 \gset
select public.operador_guardar_vehiculo('2052XYZ') as vb3 \gset
select asignacion_id as b1 from public.operador_agregar_camion(:'m1', :'cond', :'vb1', 15, 'PT-1') \gset
select asignacion_id as b2 from public.operador_agregar_camion(:'m1', :'cond', :'vb2', 14, 'PT-2') \gset
select asignacion_id as b3 from public.operador_agregar_camion(:'m2', :'cond', :'vb3', 29, 'PT-3') \gset

-- ---------- Recepción del camión de fábrica ----------
\set f1 :m1 '/transb-r1.jpg'
\set f2 :m1 '/transb-c1.jpg'
\set f3 :m1 '/transb-c2.jpg'
\set g1 :m2 '/transb-r2.jpg'
\set g2 :m2 '/transb-c3.jpg'
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_recepcion(%L, '{"presentacion":"saco_50","unidades":580}')$$, :'a1')) like 'Tome al menos una foto%', 'la recepción exige foto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_recepcion(%L, jsonb_build_object('presentacion','saco_50','unidades',580,'fotos',jsonb_build_array(%L)))$$, :'a1', :'m1' || '/entrega-x.jpg')) like 'Fotos no válidas%', 'las fotos deben ser del transbordo de esta misión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_recepcion(%L, jsonb_build_object('presentacion','saco_50','fotos',jsonb_build_array(%L)))$$, :'a1', :'f1')) like 'Escriba cuántos sacos%', 'en sacos exige la cantidad');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_recepcion(%L, jsonb_build_object('presentacion','saco_50','unidades',570,'fotos',jsonb_build_array(%L)))$$, :'a1', :'f1')) like '%marque la novedad «Faltante»%', 'recibir menos exige «Faltante»');
select public.operador_registrar_recepcion(:'a1', jsonb_build_object('presentacion', 'saco_50', 'unidades', 570, 'novedad', 'faltante',
  'nota', 'Faltaron 10 sacos', 'fotos', jsonb_build_array(:'f1'))) as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'kg_esperados')::numeric = 29000 and (:'r1'::jsonb ->> 'kg_recibidos')::numeric = 28500, 'recibe 570 sacos = 28.500 kg de 29.000');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_recepcion(%L, jsonb_build_object('presentacion','saco_50','unidades',580,'fotos',jsonb_build_array(%L)))$$, :'a1', :'f1')) like 'La recepción de este camión ya está registrada%', 'no se registra dos veces');
select public.operador_registrar_recepcion(:'a2', jsonb_build_object('presentacion', 'saco_50', 'unidades', 580, 'fotos', jsonb_build_array(:'g1'))) \g /dev/null
select pg_temp.verificar((select count(*) from public.recepciones_transbordo) = 0, 'el operador no lee la tabla directo');
reset role;
select pg_temp.verificar((select etapa = 'entregado' from public.asignaciones where id = :'a1'), 'el camión de fábrica queda entregado en el transbordo');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and etapa_nueva = 'entregado'
  and detalle ->> 'motivo' = 'recibido_en_transbordo'), 'el cambio a entregado dice «recibido en transbordo»');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia'
  and detalle ->> 'motivo' = 'diferencia_transbordo' and (detalle ->> 'diferencia_kg')::numeric = -500), 'queda incidencia con la diferencia (−500 kg)');
select pg_temp.verificar(not exists (select 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'diferencia_transbordo'), 'sin diferencia no hay incidencia');

-- ---------- Conteo de los camiones del tramo 2 ----------
select pg_temp.como(:'op2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_conteo(%L, jsonb_build_object('presentacion','saco_50','unidades',300,'fotos',jsonb_build_array(%L)))$$, :'b1', :'f2')) like 'Este camión no es de su empresa%', 'otra empresa no cuenta sus camiones');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_inspeccion_obligatoria(true) \g /dev/null
reset role;
select pg_temp.como(:'op');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_conteo(%L, jsonb_build_object('presentacion','saco_50','unidades',300,'fotos',jsonb_build_array(%L)))$$, :'b1', :'f2')) like 'La carga va en 2 camiones%', 'si la carga se divide, exige los lotes de cada camión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_conteo(%L, jsonb_build_object('presentacion','saco_50','unidades',300,'fotos',jsonb_build_array(%L),'lotes',jsonb_build_array(jsonb_build_object('producto_id',%L,'lote','L999','unidades',300))))$$, :'b1', :'f2', :'prod')) like 'El lote L999 no llegó%', 'no acepta un lote que no llegó');
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_conteo(%L, jsonb_build_object('presentacion','saco_50','unidades',300,'fotos',jsonb_build_array(%L),'lotes',jsonb_build_array(jsonb_build_object('producto_id',%L,'lote','l105a','unidades',301))))$$, :'b1', :'f2', :'prod')) like 'Del lote L105A llegaron 300%', 'no acepta más sacos de los que llegaron del lote');
select public.operador_registrar_conteo(:'b1', jsonb_build_object('presentacion', 'saco_50', 'unidades', 300, 'fotos', jsonb_build_array(:'f2'),
  'lotes', jsonb_build_array(jsonb_build_object('producto_id', :'prod', 'lote', 'l105a', 'unidades', 300)))) as k1 \gset
select pg_temp.verificar((:'k1'::jsonb ->> 'kg')::numeric = 15000 and (:'k1'::jsonb ->> 'lotes')::int = 1, 'cuenta 300 sacos = 15.000 kg con un lote (aunque la inspección esté encendida)');
select public.operador_registrar_conteo(:'b2', jsonb_build_object('presentacion', 'saco_50', 'unidades', 270, 'precinto', 'PT-2B', 'fotos', jsonb_build_array(:'f3'),
  'lotes', jsonb_build_array(jsonb_build_object('producto_id', :'prod', 'lote', 'L105B', 'unidades', 270)))) \g /dev/null
select public.operador_registrar_conteo(:'b3', jsonb_build_object('presentacion', 'saco_50', 'unidades', 580, 'fotos', jsonb_build_array(:'g2'))) as k3 \gset
select pg_temp.verificar((:'k3'::jsonb ->> 'lotes')::int = 1, 'si pasa completa a un camión, hereda los lotes sin escribirlos');
select public.operador_conteos(:'m1') as vista \gset
select pg_temp.verificar((select count(*) from jsonb_object_keys(:'vista'::jsonb -> 'conteos')) = 2 and (select count(*) from jsonb_object_keys(:'vista'::jsonb -> 'recepciones')) = 1
  and (:'vista'::jsonb -> 'esperado' -> :'a1' ->> 'kg')::numeric = 29000
  and jsonb_array_length(:'vista'::jsonb -> 'lotes_disponibles') = 2 and (:'vista'::jsonb ->> 'tolerancia_pct')::numeric = 0.5, 'la pantalla del operador trae recepciones, conteos y lotes');
select pg_temp.verificar(pg_temp.error_de(format('select public.operador_conteos(%L)', :'m1')) is null, 'el operador abre su carga');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_inspeccion_obligatoria(false) \g /dev/null
reset role;
select pg_temp.verificar((select toneladas_declaradas = 13.5 and precinto = 'PT-2B' from public.asignaciones where id = :'b2'), 'el conteo actualiza toneladas y precinto del camión');
select pg_temp.verificar((select count(*) = 1 and min(lote) = 'L105C' and sum(unidades) = 580 and bool_and(registrado_por is null)
  from public.cargas_lote where asignacion_id = :'b3'), 'los lotes heredados quedan en el camión');
select pg_temp.verificar((public.carga_esperada(:'b1') ->> 'kg')::numeric = 15000 and not (public.carga_esperada(:'b1') ->> 'estimado')::boolean,
  'lo que debe entregar el camión del tramo 2 sale del conteo (no estimado)');
select pg_temp.verificar(not exists (select 1 from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
  where a.mision_id = :'m1' and e.detalle ->> 'motivo' = 'diferencia_carga_transbordo'), '28.500 recibidos = 28.500 cargados: sin alerta');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'b1' and tipo = 'nota' and detalle ->> 'motivo' = 'conteo_transbordo'
  and detalle ->> 'operador' = 'Rosa Quispe'), 'el conteo queda en el historial con el nombre del operador');

-- Corrige el conteo del segundo camión: 240 sacos. Cargado 27.000 de 28.500 recibidos → alerta.
select pg_temp.como(:'op');
set role authenticated;
select public.operador_registrar_conteo(:'b2', jsonb_build_object('presentacion', 'saco_50', 'unidades', 240, 'fotos', jsonb_build_array(:'f3'),
  'lotes', jsonb_build_array(jsonb_build_object('producto_id', :'prod', 'lote', 'L105B', 'unidades', 240)))) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) = 1 and sum(unidades) = 240 from public.cargas_lote where asignacion_id = :'b2'), 'corregir reemplaza los lotes del camión');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'b2' and tipo = 'incidencia'
  and detalle ->> 'motivo' = 'diferencia_carga_transbordo' and (detalle ->> 'diferencia_kg')::numeric = -1500), 'cargar menos de lo recibido deja alerta (−1.500 kg)');

-- Ya salió: no se corrige.
select public.aplicar_etapa(:'b2', 'en_ruta', 'despacho') \g /dev/null
select pg_temp.como(:'op');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.operador_registrar_conteo(%L, jsonb_build_object('presentacion','saco_50','unidades',270,'fotos',jsonb_build_array(%L),'lotes',jsonb_build_array(jsonb_build_object('producto_id',%L,'lote','L105B','unidades',270))))$$, :'b2', :'f3', :'prod')) like 'El camión ya salió%', 'después de salir no se corrige el conteo');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_diferencia_tramo(%L, 2::smallint, %L)', :'m1', :'b2')) is not null, 'la revisión de diferencias es interna');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.conteos_transbordo where asignacion_id in (:'b1', :'b2', :'b3')) = 3, 'el personal lee los conteos');
select pg_temp.verificar(pg_temp.error_de(format('delete from public.conteos_transbordo where asignacion_id = %L', :'b1')) is not null
  or (select count(*) from public.conteos_transbordo where asignacion_id = :'b1') = 1, 'nadie borra conteos directo');
reset role;
