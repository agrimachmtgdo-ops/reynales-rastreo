-- Estiba · PR 2: anticipo y pago en dos pasos, anticipos grandes por aprobar, lo disponible para anticipos,
-- nombre de la cuadrilla guardado en el recibo, pendientes de semanas anteriores, cuenta de la cuadrilla,
-- diferencias calculadas una vez por semana y reparto del relevo para la pantalla.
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
create function pg_temp.semana_de(p jsonb, s date) returns jsonb language sql as $$
  select x from jsonb_array_elements(p -> 'semanas') x where (x ->> 'semana')::date = s
$$;
create function pg_temp.pago(s date, q uuid) returns jsonb language sql as $$
  select c -> 'pago' from jsonb_array_elements(public.liquidacion_estiba(s) -> 'cuadrillas') c where (c ->> 'cuadrilla_id')::uuid = q
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.cua(jsonb, text),
  pg_temp.semana_de(jsonb, date), pg_temp.pago(date, uuid) to authenticated, anon;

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

insert into auth.users (email) values ('alm331@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger331@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('adm331@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 331', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 331') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 331') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3311ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3312ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3313ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '3314ABC') returning id as v4 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-331a') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-331b') returning id as m2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-331c') returning id as m3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura) values (:'cli', :'fab', :'dst', :'har', 'F-331d') returning id as m4 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as d1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as d2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m3', :'t1', :'c1', :'v3') returning id as d3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m4', :'t1', :'c1', :'v4') returning id as d4 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'d1', :'har', 'L331-A', 'saco_50', 600, 30000), (:'d2', :'har', 'L331-B', 'saco_50', 300, 15000),
       (:'d3', :'har', 'L331-C', 'saco_50', 400, 20000),
       (:'d4', :'har', 'L331-D', 'saco_50', 400, 20000), (:'d4', :'har', 'L331-E', 'saco_40', 200, 8000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'d1', :'d2', :'d3', :'d4']::uuid[]) x;
select public.semana_estiba(now()) - 14 as s1 \gset
select public.semana_estiba(now()) as s0 \gset

set role authenticated;
select public.guardar_cuadrilla(null, 'Externa 331', 'Robin', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Relevo 331', 'Pedro', null, true, 'externa') as qb \gset
select public.registrar_conteo_sacos(:'d1', 600, 0, null);
select public.asignar_cuadrilla(:'d1', :'qa');
select public.cerrar_carga(:'d1', '[{"numero":"S331-1"}]'::jsonb, 'MT-331-1');
select public.registrar_conteo_sacos(:'d2', 300, 0, null);
select public.cerrar_carga(:'d2', '[{"numero":"S331-2"}]'::jsonb, 'MT-331-2');
select public.registrar_conteo_sacos(:'d3', 400, 0, null);
select public.asignar_cuadrilla(:'d3', :'qa');
select public.cerrar_carga(:'d3', '[{"numero":"S331-3"}]'::jsonb, 'MT-331-3');
reset role;
-- d1 y d2: hace dos semanas (d2 sin cuadrilla). d3: esta semana, lunes a las 00:30 (ya pasó). d4: hace 300 días (relevo).
update public.asignaciones set fin_carga = ((:'s1'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id in (:'d1', :'d2');
update public.asignaciones set fin_carga = (:'s0'::date::timestamp + interval '30 minutes') at time zone 'America/La_Paz' where id = :'d3';
update public.asignaciones set sacos_contados = 600, cuadrilla_id = :'qa', cuadrilla_relevo_id = :'qb', sacos_antes_relevo = 301,
       fin_carga = now() - interval '300 days' where id = :'d4';
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'s1');
reset role;

-- ── M4 · El reparto del relevo que ve la pantalla es el de la base (igual que la prueba del panel) ──
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select jsonb_object_agg(x ->> 'presentacion', (x ->> 'cantidad')::numeric) from jsonb_array_elements(public.reparto_camion_estiba(:'d4')) x
                           where (x ->> 'cuadrilla_id')::uuid = :'qa') = '{"saco_50": 201, "saco_40": 100}'::jsonb
  and (select jsonb_object_agg(x ->> 'presentacion', (x ->> 'cantidad')::numeric) from jsonb_array_elements(public.reparto_camion_estiba(:'d4')) x
        where (x ->> 'cuadrilla_id')::uuid = :'qb') = '{"saco_50": 199, "saco_40": 100}'::jsonb,
  'reparto del relevo: 301 sacos a la primera en la proporción de los lotes, el resto a la segunda');

-- ── C1 · Pendiente de semanas anteriores ──────────────────────────────────────────────────
select pg_temp.verificar(jsonb_array_length(pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'sin_cuadrilla') = 1
  and pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'sin_cuadrilla' -> 0 ->> 'placa' = '3312ABC',
  'almacén ve el camión sin cuadrilla de hace dos semanas');
select pg_temp.verificar(jsonb_array_length(pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'por_cerrar') = 0
  and public.pendientes_estiba() -> 'por_firmar' = 'null'::jsonb, 'almacén no ve lo que falta cerrar ni los recibos (es dinero)');
select pg_temp.verificar(pg_temp.semana_de(public.pendientes_estiba(), :'s0') is null, 'la semana en curso no va en pendientes');
select pg_temp.verificar(pg_temp.error_de($$select public.disponible_anticipo_estiba(public.semana_estiba(now()), (select id from public.cuadrillas where nombre = 'Externa 331'))$$)
  like 'Solo gerencia o el administrador%', 'almacén no ve lo disponible para anticipos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'por_cerrar' -> 0 ->> 'nombre') = 'Externa 331'
  and (pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'por_cerrar' -> 0 ->> 'monto')::numeric = 420,
  'gerencia ve que Externa 331 tiene Bs 420 sin cerrar de hace dos semanas');

-- ── C3 · Anticipo grande por aprobar: traba el cierre de su semana ────────────────────────
select public.registrar_anticipo_estiba(:'qa', (:'s1'::date + 2), 1500, 'efectivo', null, 'Robin', '6482315 SC', null, null, true) ->> 'por_aprobar' as grande \gset
select pg_temp.verificar(:'grande'::boolean, 'un anticipo de Bs 1.500 (más de Bs 1.000) queda por aprobar');
select pg_temp.verificar((pg_temp.cua(public.liquidacion_estiba(:'s1'), 'Externa 331') ->> 'anticipos_bs')::numeric = 0,
  'el anticipo por aprobar todavía no se descuenta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s1', :'qa')) like 'Hay un anticipo por aprobar%',
  'con un anticipo por aprobar no se cierra la semana');
select id as a_grande from public.anticipos_estiba where semana = :'s1' and cuadrilla_id = :'qa' \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_anticipo_estiba('%s')$$, :'a_grande')) like 'Lo aprueba otra persona%',
  'quien registró el anticipo no lo aprueba');
select pg_temp.verificar(public.pendientes_estiba() -> 'anticipos_por_aprobar' -> 0 ->> 'puede_aprobar' = 'false',
  'en pendientes, el anticipo figura por aprobar y quien lo registró no puede aprobarlo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.subir_comprobante_estiba('anticipo', '%s', '%s/%s/x.jpg')$$, :'a_grande', :'s1', :'qa'))
  like '%por aprobar%', 'no se sube el comprobante de un anticipo por aprobar');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.rechazar_anticipo_estiba(:'a_grande', 'Monto muy alto para la semana');
select pg_temp.verificar((select anulado_en is not null and motivo_anulacion like 'Rechazado:%' from public.anticipos_estiba where id = :'a_grande'),
  'otra persona rechaza el anticipo grande: queda anulado con el motivo');
reset role;

-- ── I1 · Cerrar, aprobar y pagar sin comprobante; el comprobante se sube después ──────────
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.cerrar_estiba(:'s1', :'qa') is not null, 'resuelto el anticipo, gerencia cierra la semana');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.aprobar_estiba(:'s1', :'qa');
select (public.registrar_pago_estiba(:'s1', :'qa', current_date, 'efectivo', null, 'Robin', '6482315 SC', null, null)) ->> 'id' as pago \gset
select pg_temp.verificar((select comprobante is null and numero like 'EST-%' and cuadrilla_nombre = 'Externa 331' and cuadrilla_jefe = 'Robin'
                            from public.pagos_estiba where id = :'pago'),
  'el pago se registra sin comprobante (por firmar), con número y con el nombre y jefe del día');
select pg_temp.verificar(public.pendientes_estiba() -> 'por_firmar' @> format('[{"tipo": "pago", "id": "%s"}]', :'pago')::jsonb,
  'el pago queda en «recibos por firmar»');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(jsonb_array_length(pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'por_cerrar') = 0
  and jsonb_array_length(pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'por_pagar') = 0
  and jsonb_array_length(pg_temp.semana_de(public.pendientes_estiba(), :'s1') -> 'sin_cuadrilla') = 1,
  'pagada la cuadrilla, de esa semana solo queda pendiente el camión sin cuadrilla');
select pg_temp.verificar(pg_temp.error_de(format($$select public.subir_comprobante_estiba('pago', '%s', 'otra/ruta.jpg')$$, :'pago')) like 'Suba la foto%',
  'el comprobante debe estar subido en la carpeta de su semana y cuadrilla');
reset role;
insert into storage.objects (bucket_id, name) values ('estiba', :'s1' || '/' || :'qa' || '/pago-1.jpg'), ('estiba', :'s1' || '/' || :'qa' || '/pago-2.jpg');
select pg_temp.como(:'ger');
set role authenticated;
select public.subir_comprobante_estiba('pago', :'pago', :'s1' || '/' || :'qa' || '/pago-1.jpg');
select pg_temp.verificar((pg_temp.pago(:'s1', :'qa') ->> 'comprobante')::boolean
  and pg_temp.pago(:'s1', :'qa') ->> 'comprobante_subido_en' is not null, 'paso 2: gerencia sube la foto del recibo firmado');
select pg_temp.verificar(public.pendientes_estiba() -> 'por_firmar' = '[]'::jsonb, 'con la foto, ya no queda por firmar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.subir_comprobante_estiba('pago', '%s', '%s/%s/pago-2.jpg')$$, :'pago', :'s1', :'qa'))
  like '%solo el administrador%', 'cambiar un comprobante ya subido: solo el administrador');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.subir_comprobante_estiba('pago', :'pago', :'s1' || '/' || :'qa' || '/pago-2.jpg');
reset role;
select pg_temp.verificar((select comprobante like '%pago-2.jpg' from public.pagos_estiba where id = :'pago'), 'el administrador cambia el comprobante');

-- ── M3 · El recibo conserva el nombre del día aunque se renombre la cuadrilla ─────────────
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_cuadrilla(:'qa', 'Los Valientes 331', 'Robin Mamani', null, true, 'externa');
select pg_temp.verificar(pg_temp.pago(:'s1', :'qa') ->> 'cuadrilla_nombre' = 'Externa 331'
  and pg_temp.pago(:'s1', :'qa') ->> 'cuadrilla_jefe' = 'Robin', 'renombrada la cuadrilla, el pago guarda el nombre y el jefe del día');

-- ── M5 · Lo disponible para anticipos sale del acumulado de la semana ─────────────────────
-- Esta semana: 400 sacos × Bs 0,70 = Bs 280 acumulados; tope 80 % = Bs 224; la mitad = Bs 140.
select pg_temp.verificar((public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'acumulado')::numeric = 280
  and (public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'disponible')::numeric = 224
  and (public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'aprobar_desde')::numeric = 1000, 'disponible: 80 % de Bs 280 acumulados');
select public.agregar_ajuste_estiba(:'s0', :'qa', 30, 'Sacos rotos del lunes', 'sacos_rotos');
select pg_temp.verificar((public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'acumulado')::numeric = 250
  and (public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'disponible')::numeric = 200, 'un descuento baja lo disponible (Bs 250 → Bs 200)');
select (public.registrar_anticipo_estiba(:'qa', :'s0', 100, 'efectivo', null, 'Robin', '6482315 SC', null, null)) as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'por_aprobar')::boolean = false and :'r1'::jsonb ->> 'numero' like 'ANT-%',
  'anticipo de Bs 100 sin comprobante: tiene número y no necesita aprobación (no pasa la mitad de Bs 250)');
select pg_temp.verificar((select comprobante is null and cuadrilla_nombre = 'Los Valientes 331' from public.anticipos_estiba where id = (:'r1'::jsonb ->> 'id')::uuid),
  'el anticipo queda por firmar, con el nombre del día');
select pg_temp.verificar((public.disponible_anticipo_estiba(:'s0', :'qa') ->> 'disponible')::numeric = 100, 'después del anticipo quedan Bs 100 disponibles');
select (public.registrar_anticipo_estiba(:'qa', :'s0', 50, 'efectivo', null, 'Robin', '6482315 SC', null, null)) as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'por_aprobar')::boolean, 'con Bs 150 de anticipos (más de la mitad de Bs 250), el nuevo queda por aprobar');
select pg_temp.verificar((pg_temp.cua(public.liquidacion_estiba(:'s0'), 'Los Valientes 331') ->> 'anticipos_bs')::numeric = 100
  and pg_temp.cua(public.liquidacion_estiba(:'s0'), 'Los Valientes 331') -> 'anticipos' @> '[{"por_aprobar": true, "puede_aprobar": false}]',
  'la semana descuenta solo el aprobado; la tarjeta muestra el otro por aprobar');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_anticipo_estiba((select id from public.cuadrillas where nombre = 'Los Valientes 331'), public.semana_estiba(now()), 80, 'efectivo', null, 'Robin', '6482315 SC', null, null)$$)
  like 'TOPE:%', 'pasar el 80 % del acumulado pide confirmar');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.aprobar_anticipo_estiba((:'r2'::jsonb ->> 'id')::uuid);
select pg_temp.verificar((pg_temp.cua(public.liquidacion_estiba(:'s0'), 'Los Valientes 331') ->> 'anticipos_bs')::numeric = 150,
  'aprobado por otra persona, el anticipo se descuenta');
reset role;

-- ── M1 + I4 · Diferencias de semanas cerradas y cuenta de la cuadrilla ────────────────────
update public.asignaciones set sacos_contados = 610 where id = :'d1';
select pg_temp.verificar((select count(*) = 1 and sum(d.monto) = 7 and sum(d.monto) = sum(public.diferencia_linea_estiba(d.linea_id))
                            from public.diferencias_pendientes_estiba(:'qa', :'s0') d),
  'diferencia posterior al cierre: 10 sacos más × Bs 0,70 = Bs 7, igual que el cálculo línea por línea');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((public.cuenta_cuadrilla_estiba(:'qa') ->> 'diferencias')::numeric = 7
  and jsonb_array_length(public.cuenta_cuadrilla_estiba(:'qa') -> 'semanas_abiertas') = 1
  and (public.cuenta_cuadrilla_estiba(:'qa') -> 'semanas_abiertas' -> 0 ->> 'en_curso')::boolean
  and (public.cuenta_cuadrilla_estiba(:'qa') -> 'semanas_abiertas' -> 0 ->> 'anticipos')::numeric = 150,
  'cuenta de la cuadrilla: la semana en curso, sus anticipos y la diferencia que espera el próximo cierre');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cuenta_cuadrilla_estiba('%s')$$, :'qa')) like 'Solo gerencia o el administrador%',
  'almacén no ve la cuenta de la cuadrilla');
reset role;
update public.asignaciones set sacos_contados = 600 where id = :'d1';

-- ── Permisos ──────────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('anon', 'public.pendientes_estiba()', 'execute')
  and not has_function_privilege('anon', 'public.subir_comprobante_estiba(text, uuid, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.acumulado_estiba(date, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.anticipos_semana_estiba(date, uuid)', 'execute'),
  'anon no llega a las funciones nuevas y las internas no se llaman desde el panel');
