-- Estiba · control y pagos (PR 1): permiso de dinero, cierre sin trabas por camiones sin cuadrilla,
-- tipo de cuadrilla con historial, cierre de carga atómico, «por revisar» solo con cambios de pago y alarmas.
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
create function pg_temp.cua(liq jsonb, nombre text) returns jsonb language sql as $$
  select c from jsonb_array_elements(liq -> 'cuadrillas') c where c ->> 'nombre' = nombre
$$;
create function pg_temp.alarma(p_tipo text, p_ref text) returns text language sql as $$
  select string_agg(coalesce(f.titulo, '') || ' | ' || coalesce(f.detalle, ''), ' // ') from public.alarmas_fuentes(true) f where f.tipo = p_tipo and f.ref_id = p_ref
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.cua(jsonb, text),
  pg_temp.alarma(text, text) to authenticated, anon;

-- Aísla esta prueba de los datos que dejaron las anteriores en la misma base local.
delete from public.pagos_estiba;
delete from public.anticipos_estiba;
update public.liquidaciones_estiba set saldo_llevado_a = null;
delete from public.diferencias_estiba;
delete from public.liquidaciones_estiba;
delete from public.historial_liquidacion_estiba;
delete from public.ajustes_estiba;
delete from public.trabajos_camion;
delete from public.tarifas_estiba_vigencia;
update public.asignaciones set fin_carga = fin_carga - interval '400 days' where fin_carga is not null;

insert into auth.users (email) values ('alm328@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log328@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('ger328@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('adm328@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 328', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 328') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 328') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3281ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3282ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3283ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3284ABC') returning id as v4 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-328a') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-328b') returning id as m2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-328c') returning id as m3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-328d') returning id as m4 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as d1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as d2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m3', :'t1', :'c1', :'v3') returning id as d3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m4', :'t1', :'c1', :'v4') returning id as d4 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'d1', :'har', 'L328-A', 'saco_50', 600, 30000), (:'d2', :'har', 'L328-B', 'saco_50', 400, 20000),
       (:'d3', :'har', 'L328-C', 'saco_40', 500, 20000), (:'d4', :'har', 'L328-D', 'saco_50', 580, 29000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'d1', :'d2', :'d3', :'d4']::uuid[]) x;
select public.semana_estiba(now()) - 14 as s1 \gset
select public.semana_estiba(now()) - 7 as s2 \gset

set role authenticated;
select public.guardar_cuadrilla(null, 'Externa 328', 'Robin', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Otra 328', 'Pedro', null, true, 'externa') as qb \gset
select pg_temp.verificar((select count(*) = 2 from public.cuadrillas_tipo_historial where cuadrilla_id in (:'qa', :'qb') and vigente_desde = '2000-01-01'),
  'cuadrilla nueva: su tipo queda en el historial desde siempre');
select public.registrar_conteo_sacos(:'d1', 600, 0, null);
select public.asignar_cuadrilla(:'d1', :'qa');
select public.cerrar_carga(:'d1', '[{"numero":"S328-1"}]'::jsonb, 'MT-328-1');
select public.registrar_conteo_sacos(:'d2', 400, 0, null);
select public.cerrar_carga(:'d2', '[{"numero":"S328-2"}]'::jsonb, 'MT-328-2');
select public.registrar_conteo_sacos(:'d3', 500, 0, null);
select public.asignar_cuadrilla(:'d3', :'qa');
select public.cerrar_carga(:'d3', '[{"numero":"S328-3"}]'::jsonb, 'MT-328-3');
reset role;
update public.asignaciones set fin_carga = ((:'s1'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id in (:'d1', :'d2');
update public.asignaciones set fin_carga = ((:'s2'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'d3';
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'s1');
reset role;

-- ── C3 · Dinero solo para gerencia y el administrador ─────────────────────────────────────
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(not public.puede_dinero_estiba(), 'logística no maneja el dinero de la estiba');
select pg_temp.verificar(public.puede_ver_costos(), 'logística sigue viendo el costo del flete');
select pg_temp.verificar((public.liquidacion_estiba(:'s1') ->> 've_montos')::boolean = false
  and pg_temp.cua(public.liquidacion_estiba(:'s1'), 'Externa 328') ->> 'total' is null
  and (pg_temp.cua(public.liquidacion_estiba(:'s1'), 'Externa 328') ->> 'camiones')::int = 1, 'logística ve camiones y sacos, sin montos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s1', :'qa')) like 'Solo gerencia o el administrador%', 'logística no cierra la semana');
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, 'Extra del sábado', 'extra')$$, :'s1', :'qa')) like 'Solo gerencia o el administrador%', 'logística no ajusta');
select pg_temp.verificar((select count(*) = 0 from public.tarifas_estiba_vigencia), 'logística no lee las tarifas');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_anticipo_estiba('%s', '%s', 100, 'efectivo', null, 'Robin', '6482315 SC', null, null)$$, :'qa', :'s1')) like 'Solo gerencia o el administrador%', 'almacén no registra anticipos');
reset role;

-- ── C1 · Alarmas: semana terminada sin cerrar y camiones sin cuadrilla ────────────────────
select pg_temp.verificar(pg_temp.alarma('estiba_semana_sin_cerrar', :'s1') like '%Externa 328%', 'alarma: la semana terminada con una cuadrilla externa sin cerrar');
select pg_temp.verificar(pg_temp.alarma('estiba_sin_cuadrilla', :'s1') like '%3282ABC%', 'alarma: camión con la carga cerrada sin cuadrilla');
select pg_temp.verificar(pg_temp.alarma('estiba_semana_sin_cerrar', public.semana_estiba(now())::text) is null, 'la semana en curso no da alarma de cierre');

-- ── C2 · El camión sin cuadrilla no traba el cierre de las demás ──────────────────────────
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.cerrar_estiba(:'s1', :'qa') is not null, 'gerencia cierra la semana de Externa aunque haya un camión sin cuadrilla');
reset role;
select pg_temp.verificar(pg_temp.alarma('estiba_semana_sin_cerrar', :'s1') is null, 'cerrada la cuadrilla, la alarma de cierre se va');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.asignar_cuadrilla('%s', '%s')$$, :'d2', :'qa')) like '%ya está cerrada%', 'asignar el camión a una cuadrilla ya cerrada pide reabrir');
select public.asignar_cuadrilla(:'d2', :'qb');
reset role;
select pg_temp.verificar(pg_temp.alarma('estiba_sin_cuadrilla', :'s1') is null, 'con cuadrilla asignada, la alarma de sin cuadrilla se va');
select pg_temp.verificar(pg_temp.alarma('estiba_semana_sin_cerrar', :'s1') like '%Otra 328%', 'la cuadrilla recién asignada queda pendiente de cierre');

-- ── I5 · Falta la tarifa de una presentación cargada ──────────────────────────────────────
select pg_temp.verificar(pg_temp.alarma('estiba_sin_tarifa', 'saco_40') like '%saco de 40 kg%1 camión cargado%', 'alarma: saco de 40 kg cargado sin tarifa');
select pg_temp.verificar(pg_temp.alarma('estiba_sin_tarifa', 'saco_50') is null, 'el saco de 50 kg tiene tarifa: sin alarma');

-- ── I3 · «Por revisar» solo si cambia lo que se paga ──────────────────────────────────────
update public.asignaciones set etapa = 'en_ruta' where id = :'d1';
select pg_temp.verificar((select not revisar from public.lineas_estiba where asignacion_id = :'d1'), 'cambiar la etapa no marca la línea por revisar');
update public.cargas_lote set lote_producido_id = null where asignacion_id = :'d1';
select pg_temp.verificar((select not revisar from public.lineas_estiba where asignacion_id = :'d1'), 'tocar el lote sin cambiar sacos no marca la línea');
update public.asignaciones set sacos_contados = 610 where id = :'d1';
select pg_temp.verificar((select revisar from public.lineas_estiba where asignacion_id = :'d1'), 'cambiar los sacos sí la marca');
select pg_temp.verificar(pg_temp.alarma('estiba_diferencias', :'qa' || ':' || :'s1') like '%1 camión con diferencia%', 'alarma de diferencia con monto distinto de cero');
update public.asignaciones set sacos_contados = 600 where id = :'d1';
select pg_temp.verificar(pg_temp.alarma('estiba_diferencias', :'qa' || ':' || :'s1') is null, 'si la diferencia vuelve a cero, no hay alarma');

-- ── C4 · El tipo de la cuadrilla: solo con permiso de dinero y desde el día del cambio ────
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_cuadrilla('%s', 'Otra 328', 'Pedro', null, true, 'planta')$$, :'qb')) like 'Solo gerencia o el administrador cambian%', 'almacén no cambia el tipo');
select pg_temp.verificar(public.guardar_cuadrilla(:'qb', 'Otra 328', 'Pedro Q.', null, true, 'externa') = :'qb'::uuid, 'almacén sí corrige el nombre del jefe');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select (pg_temp.cua(public.liquidacion_estiba(:'s1'), 'Otra 328') ->> 'total')::numeric as antes_b \gset
select public.guardar_cuadrilla(:'qb', 'Otra 328', 'Pedro Q.', null, true, 'planta');
select pg_temp.verificar((pg_temp.cua(public.liquidacion_estiba(:'s1'), 'Otra 328') ->> 'total')::numeric = :'antes_b'::numeric and :'antes_b'::numeric = 280,
  'pasar a planta hoy no cambia lo cargado antes (400 × 0,70 = Bs 280)');
select pg_temp.verificar((select tipo = 'planta' and anterior = 'externa' and cambiado_por = :'adm'::uuid and vigente_desde = public.fecha_estiba(now())
                            from public.cuadrillas_tipo_historial where cuadrilla_id = :'qb' and anterior is not null), 'el cambio queda en el historial con quién y desde cuándo');
select pg_temp.verificar(public.cerrar_estiba(:'s1', :'qb') is not null, 'la semana anterior al cambio se cierra con el tipo que tenía');
select public.guardar_cuadrilla(:'qb', 'Otra 328', 'Pedro Q.', null, true, 'externa');
reset role;

-- ── I2 · Cierre de carga atómico ──────────────────────────────────────────────────────────
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga_estiba('%s', '{"contados": 580, "rotos": 0}', '%s', true, null, '[]', '[]', null)$$, :'d4', :'qa')) like '%precinto%',
  'un error en los precintos no deja nada guardado');
reset role;
select pg_temp.verificar((select sacos_contados is null and cuadrilla_id is null and fin_carga is null from public.asignaciones where id = :'d4'),
  'ni el conteo ni la cuadrilla quedaron a medias');
select pg_temp.como(:'alm');
set role authenticated;
select public.cerrar_carga_estiba(:'d4', '{"contados": 580, "rotos": 1, "lote_repuesto": "L328-D"}', :'qa', true, null, '[]', '[{"numero":"S328-4"}]', 'MT-328-4');
reset role;
select pg_temp.verificar((select sacos_contados = 580 and cuadrilla_id = :'qa'::uuid and fin_carga is not null and precinto = 'S328-4'
                            from public.asignaciones where id = :'d4'), 'cierre completo en una sola llamada');
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga_estiba('%s', null, null, false, null, null, '[{"numero":"S328-4"}]', 'MT-328-4')$$, :'d4')) is null,
  'corregir solo los precintos no toca la estiba');
reset role;
select pg_temp.como(null);
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_carga_estiba('%s', null, null, false, null, null, '[{"numero":"S328-9"}]', null)$$, :'d4')) is not null,
  'sin sesión no se cierra la carga');
reset role;
