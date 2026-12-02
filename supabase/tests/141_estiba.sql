-- Almacén · Fase D2: estiba por saco (cuadrillas, tarifas, cuadrilla al cerrar, liquidación semanal).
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

insert into auth.users (email) values ('alm141@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log141@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('ger141@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('com141@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm141@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 141', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 141') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 141') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1410ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1411ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1412ABC') returning id as v3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-141') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v3') returning id as a3 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'a1', :'har', 'L141-A', 'saco_50', 300, 15000), (:'a1', :'har', 'L141-B', 'saco_50', 280, 14000),
       (:'a3', :'har', 'L141-C', 'saco_50', 100, 5000);
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg) values (:'a2', :'har', 'L141-G', 'granel', 26000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'a1', :'a2', :'a3']::uuid[]) x;

select pg_temp.verificar((select valor = 'false'::jsonb from public.configuracion where clave = 'estiba_cuadrilla_obligatoria'), 'cuadrilla opcional al inicio');

-- Cuadrillas (almacén las registra; comercial no)
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_cuadrilla(null, 'Cuadrilla X', 'Juan', null, true)$$) like '%Solo almacén%', 'comercial no registra cuadrillas');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.guardar_cuadrilla(null, 'Cuadrilla Mamani', 'Pedro Mamani', '+591 70000001', true) as q1 \gset
select public.guardar_cuadrilla(null, 'Cuadrilla Quispe', 'Luis Quispe', null, true) as q2 \gset
select public.guardar_cuadrilla(null, 'Cuadrilla Vieja', 'Ana Choque', null, false) as q3 \gset
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_cuadrilla(null, ' cuadrilla mamani ', 'Otro', null, true)$$) like '%Ya hay una cuadrilla%', 'nombre repetido se rechaza');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_cuadrilla(null, 'Cuadrilla Z', '', null, true)$$) like '%jefe%', 'el jefe es obligatorio');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_cuadrilla(null, 'Cuadrilla Z', 'Jefe Z', 'abc123', true)$$) like '%teléfono%', 'teléfono no válido');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_tarifa_estiba('saco_50', 0.5)$$) like '%Solo el administrador%', 'almacén no carga tarifas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.asignar_cuadrilla('%s', '%s')$$, :'a1', :'q3')) like '%inactiva%', 'cuadrilla inactiva no se elige');
reset role;

-- Tarifas (administrador)
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba('saco_50', 0.5);
select public.fijar_tarifa_estiba('big_bag_1200', 7);
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_tarifa_estiba('saco_50', -1)$$) like '%0 a 10.000%', 'tarifa en rango');
select public.fijar_estiba_obligatoria(false);
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.tarifas_estiba), 'almacén no ve las tarifas');
reset role;

-- Cierre con cuadrilla (a1, conteo 582: dos más que los lotes) y sin cuadrilla (a2, granel)
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_conteo_sacos(:'a1', 582, 0, null);
select public.asignar_cuadrilla(:'a1', :'q1');
select public.cerrar_carga(:'a1', '[{"numero":"S141-1"}]', 'MT-141-1');
select public.cerrar_carga(:'a2', '[{"numero":"S141-2"}]', 'MT-141-2');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'accion' = 'cuadrilla_asignada'), 'queda la nota de la cuadrilla');
select pg_temp.verificar((select count(*) = 0 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sin_cuadrilla'), 'con cuadrilla: sin alerta');
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'sin_cuadrilla'), 'sin cuadrilla: queda la alerta');
select pg_temp.verificar((select cantidad = 582 from public.unidades_estiba(:'a1') where presentacion = 'saco_50'), 'se pagan los sacos contados al cierre');
select pg_temp.verificar((select cantidad = 26 from public.unidades_estiba(:'a2') where presentacion = 'granel'), 'granel en toneladas');

-- Obligatoria: sin cuadrilla no se cierra
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_estiba_obligatoria(true);
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_conteo_sacos(:'a3', 100, 0, null);
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga('%s', '[{"numero":"S141-3"}]', 'MT-141-3')$$, :'a3')) like '%cuadrilla de estiba%', 'obligatoria: sin cuadrilla no se cierra');
select pg_temp.verificar((select fin_carga is null from public.asignaciones where id = :'a3'), 'el cierre frenado no queda a medias');
select public.asignar_cuadrilla(:'a3', :'q2');
select public.cerrar_carga(:'a3', '[{"numero":"S141-3"}]', 'MT-141-3');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_estiba_obligatoria(false);
reset role;

-- a1 y a2 pasan a la semana anterior (para poder pagarla); a3 queda en esta semana.
update public.asignaciones set fin_carga = fin_carga - interval '7 days' where id in (:'a1', :'a2');
select public.semana_estiba(fin_carga) as sem from public.asignaciones where id = :'a1' \gset
select public.semana_estiba(now()) as hoy_sem \gset
select pg_temp.verificar(extract(isodow from :'sem'::date) = 1, 'la semana empieza el lunes');

-- Liquidación (logística ve montos; almacén solo sacos)
select pg_temp.como(:'log');
set role authenticated;
select public.agregar_ajuste_estiba(:'sem', :'q1', 50, 'Carga nocturna') as aj1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, '')$$, :'sem', :'q1')) like '%motivo%', 'el ajuste lleva motivo');
select public.liquidacion_estiba(:'sem') as liq \gset
select pg_temp.verificar((select (c ->> 'monto')::numeric = 291 and (c ->> 'total')::numeric = 341 and (c ->> 'camiones')::int = 1
  from jsonb_array_elements(:'liq'::jsonb -> 'cuadrillas') c where c ->> 'nombre' = 'Cuadrilla Mamani'), '582 sacos × Bs 0,50 + ajuste 50 = 341');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'liq'::jsonb -> 'sin_cuadrilla') x where x ->> 'asignacion_id' = :'a2'), 'el camión sin cuadrilla aparece aparte');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'hoy_sem', :'q2')) like '%no terminó%', 'la semana en curso no se paga');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.liquidacion_estiba(:'sem') as liq_alm \gset
select pg_temp.verificar((select c ->> 'monto' is null and c ->> 'total' is null and (c -> 'unidades' ->> 'saco_50')::numeric = 582
  and (c -> 'detalle' -> 0 ->> 'monto') is null
  from jsonb_array_elements(:'liq_alm'::jsonb -> 'cuadrillas') c where c ->> 'nombre' = 'Cuadrilla Mamani'), 'almacén ve los sacos, no el dinero');
select pg_temp.verificar((:'liq_alm'::jsonb ->> 'tarifas') is null, 'almacén no recibe tarifas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'sem', :'q1')) like '%Solo administración%', 'almacén no paga');
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, 'Extra')$$, :'sem', :'q1')) like '%Solo administración%', 'almacén no ajusta');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.liquidacion_estiba('%s')$$, :'sem')) like '%Sin permiso%', 'comercial no ve la estiba');
reset role;

-- Pago (gerencia) y semana cerrada
select pg_temp.como(:'ger');
set role authenticated;
select public.pagar_estiba(:'sem', :'q1');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'sem', :'q1')) like '%ya está pagada%', 'no se paga dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, 'Extra')$$, :'sem', :'q1')) like '%ya se pagó%', 'semana pagada: sin ajustes nuevos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.quitar_ajuste_estiba('%s')$$, :'aj1')) like '%ya se pagó%', 'semana pagada: el ajuste no se quita');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.asignar_cuadrilla('%s', '%s')$$, :'a1', :'q2')) like '%ya se pagó%', 'semana pagada: la cuadrilla del camión no cambia');
select public.asignar_cuadrilla(:'a2', :'q2');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba('saco_50', 0.8);
select public.liquidacion_estiba(:'sem') as liq2 \gset
select pg_temp.verificar((select (c ->> 'total')::numeric = 341 and c ->> 'pagada_por' is not null
  from jsonb_array_elements(:'liq2'::jsonb -> 'cuadrillas') c where c ->> 'nombre' = 'Cuadrilla Mamani'), 'lo pagado no cambia si sube la tarifa');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'sem', :'q2')) like '%Falta la tarifa%', 'sin tarifa de granel no se paga');
select public.fijar_tarifa_estiba('granel', 3);
select public.pagar_estiba(:'sem', :'q2');
select pg_temp.verificar((select total_bs = 78 from public.pagos_estiba where semana = :'sem' and cuadrilla_id = :'q2'), '26 t a granel × Bs 3 = 78');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.liquidacion_estiba(:'sem') as liq3 \gset
select pg_temp.verificar((select bool_and(c ->> 'total' is null and c ->> 'tarifas' is null and c -> 'detalle' -> 0 ->> 'monto' is null and c ->> 'pagada_en' is not null)
  from jsonb_array_elements(:'liq3'::jsonb -> 'cuadrillas') c), 'almacén ve pagada, sin montos');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.liquidacion_estiba('%s')$$, :'sem')) is not null, 'anónimo no ejecuta');
reset role;
