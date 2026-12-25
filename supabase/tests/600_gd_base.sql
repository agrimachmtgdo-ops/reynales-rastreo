-- Gestión documental · GD-01. Datos ficticios. Pruebas T01 (mismo CUF), T02 (mismo número, dos sucursales) y T13 (accesos),
-- identidad fiscal (NIT + CUF comprobado), copia firmada que llega primero, anulación y sustitución, cotejo con Finanzas,
-- más versiones, bitácora, rectificación, vínculo único con Finanzas, hechos físicos y ausencia de efectos en otros módulos.
-- Todo dentro de una transacción que se deshace. La carga simultánea (T01) se prueba aparte, con dos sesiones: 601_gd_concurrencia.sh.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
-- Estas facturas se registran como si el QR y el texto ya hubieran coincidido (GD-03). El CUF sin contrastar se prueba en 604.
set local gd.cuf_lectura = 'coinciden';
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
-- Huella de TODAS las tablas que no son de este módulo (menos la configuración, donde vive el interruptor).
create function pg_temp.huella() returns text language plpgsql as $$
declare t regclass; h text; todo text := '';
begin
  for t in select c.oid::regclass from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and c.relname not like 'gd\_%' and c.relname not in ('configuracion', 'configuracion_modulos', 'spatial_ref_sys') order by c.oid::regclass::text loop
    execute format('select coalesce(md5(string_agg(x::text, ''|'' order by x::text)), '''') || count(*) from %s x', t) into h;
    todo := todo || t::text || '=' || h || ';';
  end loop;
  return todo;
end $$;
create function pg_temp.archivo(p_doc uuid, p_ext text default 'pdf') returns text language plpgsql as $$
declare r text := p_doc || '/' || gen_random_uuid() || '.' || p_ext;
begin
  insert into storage.objects (bucket_id, name) values ('gd', r); return r;
end $$;
create function pg_temp.sha(t text) returns text language sql as $$ select encode(sha256(convert_to(t, 'UTF8')), 'hex') $$;

-- CUF ficticio, armado con el algoritmo que publica el SIN (emisor inventado). Es una implementación aparte de la que se prueba.
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260614101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0) returns text language plpgsql as $$
declare b text := lpad(p_nit::text, 13, '0') || p_cuando || lpad(p_sucursal::text, 4, '0') || '11203' || lpad(p_numero::text, 10, '0') || lpad(p_punto::text, 4, '0'); m int; n numeric; r text := '';
begin
  select sum(substr(b, 54 - k, 1)::int * (array[2,3,4,5,6,7,8,9])[(k - 1) % 8 + 1]) % 11 into m from generate_series(1, 53) k;
  n := (b || case when m = 10 then 1 else m end)::numeric;
  while n > 0 loop r := upper(to_hex((n % 16)::int)) || r; n := div(n, 16); end loop;
  return r || p_control;
end $$;
create function pg_temp.registrar(p_exp uuid, p jsonb) returns jsonb language sql as $$ select public.gd_factura_registrar(jsonb_build_object('expediente_id', p_exp, 'emisor_nit', '1000000600') || p) $$;
create function pg_temp.abiertas(p_factura uuid) returns text language sql as $$ select coalesce(string_agg(regla, ',' order by regla collate "C"), '') from public.gd_observaciones where factura_id = p_factura and estado = 'abierta' $$;

-- 0 · Personas y datos ficticios -----------------------------------------------------------------------------------------
insert into auth.users (email) values ('gg600@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con600@reynales.test') returning id as con \gset
insert into auth.users (email) values ('com600@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro600@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm600@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('log600@reynales.test') returning id as log \gset
insert into auth.users (email) values ('por600@reynales.test') returning id as por \gset
insert into auth.users (email) values ('cex600@reynales.test') returning id as cex \gset
insert into auth.users (email) values ('conb600@reynales.test') returning id as conb \gset
insert into auth.users (email, is_anonymous) values (null, true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'conb');
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
-- El de Comercio Exterior se prueba con un perfil que no abre nada más: lo que vea aquí viene solo de este módulo.
-- Con el PR de Usuarios aplicado tiene su propio perfil (prueba 603); sin él, se le asigna con la lista del módulo.
select to_regprocedure('public.gd_comercio_exterior_asignar(uuid, boolean)') is not null as por_lista \gset
update public.usuarios set activo = true, perfiles = case when id = :'por' or :'por_lista' then '{porteria}' else '{comercio_exterior}' end::text[] where id in (:'por', :'cex');
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora'), (:'conb', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta A 600', 901) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Planta B 600', 902) returning id as pb \gset
insert into public.fin_usuario_unidades (usuario_id, unidad_id) values (:'conb', :'pb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente Uno 600', 'PE', :'com') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente Dos 600', 'BO', :'otro') returning id as c2 \gset
select tercero_id as t1 from public.clientes where id = :'c1' \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 600') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '600AAA') returning id as v1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 600') returning id as k1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c1', :'fab', :'dest') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c2', :'fab', :'dest') returning id as m2 \gset
set local session_replication_role = replica;  -- hechos ya ocurridos, cada uno con su fecha
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, salida_porteria, salida_porteria_autorizada)
values (:'m1', :'tr', :'k1', :'v1', 'en_ruta', 1, '2026-06-18 07:00-04', true) returning id as a1 \gset
insert into public.eventos (asignacion_id, tipo, etapa_nueva, origen, ocurrido_en) values (:'a1', 'cambio_etapa', 'en_ruta', 'geocerca', '2026-06-15 23:30-04');
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-600', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as l1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'l1', 'carga', -560, -28000, :'a1', '2026-06-15 14:00-04');
set local session_replication_role = origin;
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo, autorizacion) values ('0074', :'t1', '2026-06-14', 'USD', 6.96, 15000, true, '2026-07-14', pg_temp.cuf(74)) returning id as fe1 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo, autorizacion) values ('600-B', :'t1', '2026-06-14', 'USD', 6.96, 900, true, '2026-07-14', lower(pg_temp.cuf(74, 1))) returning id as fe2 \gset
-- Finanzas tiene otro código (fe3) u otro número y ningún código (fe4).
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo, autorizacion) values ('74', :'t1', '2026-06-14', 'USD', 6.96, 15000, true, '2026-07-14', pg_temp.cuf(74, 5)) returning id as fe3 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('75', :'t1', '2026-06-14', 'USD', 6.96, 15000, true, '2026-07-14') returning id as fe4 \gset
-- El mismo número, sin código, y dos registros iguales de la factura 90.
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('74', :'t1', '2026-06-14', 'USD', 6.96, 15000, true, '2026-07-14') returning id as fe5 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('90/26', :'t1', '2026-06-14', 'BOB', 1, 100, true, '2026-07-14') returning id as fe6 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('90', :'t1', '2026-06-14', 'BOB', 1, 100, true, '2026-07-14') returning id as fe7 \gset

select pg_temp.huella() as antes \gset

-- 1 · El módulo nace apagado -------------------------------------------------------------------------------------------
select pg_temp.verificar((select not activo from public.configuracion_modulos where modulo = 'gestion_documental'), 'el interruptor nace apagado');
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(not public.gd_activo() and pg_temp.error_de(format($$select public.gd_expediente_crear('{"titulo":"Prueba","unidad_id":"%s"}')$$, :'pa')) like '42501%apagada%', 'apagado: ni la Gerencia registra');
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('gd', gen_random_uuid() || '/' || gen_random_uuid() || '.pdf')$$) like '42501%', 'apagado: el depósito no recibe archivos');
reset role;
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';

-- 2 · Comercio Exterior lo asigna la Gerencia; los expedientes no exigen pedido, misión ni factura ---------------------------
select pg_temp.como(:'com'); set local role authenticated;
\if :por_lista
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_comercio_exterior_asignar(%L, true)', :'com')) like '42501%', 'nadie se asigna Comercio Exterior');
\endif
select public.gd_expediente_crear(jsonb_build_object('titulo', 'Exportación ficticia', 'unidad_id', :'pa', 'mercado', 'exportacion', 'cliente_id', :'c1', 'clave', '60000000-0000-4000-8000-000000000001')) as e1 \gset
select pg_temp.verificar(public.gd_expediente_crear(jsonb_build_object('titulo', 'Exportación ficticia', 'unidad_id', :'pa', 'clave', '60000000-0000-4000-8000-000000000001')) = :'e1', 'repetir el envío devuelve el mismo expediente');
select public.gd_expediente_crear(jsonb_build_object('titulo', 'Venta sin pedido ni cliente registrado', 'unidad_id', :'pa')) as e2 \gset
select pg_temp.verificar((select cliente_id is null and mercado = 'pendiente' from public.gd_expedientes where id = :'e2') and not exists (select 1 from public.gd_vinculos where expediente_id = :'e2'),
  'un expediente existe solo: sin cliente, pedido, misión ni registro financiero');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_expediente_crear('{"titulo":"Ajeno","unidad_id":"%s","cliente_id":"%s"}')$$, :'pa', :'c2')) like '42501%', 'comercial no abre expedientes de un cliente ajeno');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
\if :por_lista
select public.gd_comercio_exterior_asignar(:'cex', true);
\endif

-- 3 · El depósito no recibe nada sin un ensayo de restauración vigente -----------------------------------------------------------
reset role; select pg_temp.como(:'com'); set local role authenticated;
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', pg_temp.cuf(74), 'numero', '74', 'sucursal', 0, 'punto_venta', 0,
  'fecha_emision', '2026-06-14', 'moneda', 'USD', 'tipo_cambio', 6.96, 'mercaderia', 14000, 'flete_nacional', 600, 'flete_internacional', 400, 'total', 15000)) as r1 \gset
select :'r1'::jsonb ->> 'id' as f1, :'r1'::jsonb ->> 'documento_id' as d1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.archivo(%L)', :'d1')) like '42501%', 'sin ensayo de restauración el depósito no recibe originales');
select pg_temp.verificar(pg_temp.error_de($$select public.gd_respaldo_registrar('2026-06-01', 3, 'Responsable', 'Evidencia ficticia')$$) like '42501%', 'el ensayo solo lo registra el Gerente General');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date - 200, 3, 'Responsable ficticio', 'Ensayo ficticio de la prueba 600');
select pg_temp.verificar(not public.gd_respaldo_listo(), 'un ensayo de hace más de 180 días ya no vale');
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de la prueba 600');

-- 4 · T01 · Mismo CUF en original, escaneo y carga repetida --------------------------------------------------------------------------
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.archivo(:'d1') as r_orig \gset
select public.gd_version_registrar(:'d1', :'r_orig', pg_temp.sha('original'), 1000, 'application/pdf', 'original_digital', 'factura.pdf') as v_orig \gset
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', lower(left(pg_temp.cuf(74), 20)) || E'\n   ' || substr(pg_temp.cuf(74), 21, 20) || E'\r\n' || substr(pg_temp.cuf(74), 41), 'numero', '74', 'total', 15000)) as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'repetida')::boolean and :'r2'::jsonb ->> 'id' = :'f1' and (select count(*) from public.gd_facturas where numero = '74') = 1, 'T01: el escaneo con el mismo CUF (minúsculas, espacios y en tres renglones) no crea otra factura');
select pg_temp.archivo(:'d1', 'jpg') as r_esc \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_version_registrar(%L, %L, %L, 900, ''image/jpeg'', ''escaneo'')', :'d1', :'r_esc', pg_temp.sha('escaneo'))) like '%motivo%', 'T01: la segunda versión exige motivo');
select pg_temp.verificar((public.gd_version_registrar(:'d1', :'r_esc', pg_temp.sha('escaneo'), 900, 'image/jpeg', 'escaneo', 'escaneo.jpg', 'Copia firmada escaneada') ->> 'numero')::int = 2, 'T01: el escaneo queda como versión 2 de la misma factura');
select pg_temp.archivo(:'d1') as r_rep \gset
select pg_temp.verificar((public.gd_version_registrar(:'d1', :'r_rep', pg_temp.sha('original'), 1000, 'application/pdf', 'original_digital', null, 'Carga repetida') ->> 'repetida')::boolean
  and (select count(*) from public.gd_versiones where documento_id = :'d1') = 2, 'T01: el mismo archivo no crea una versión nueva');
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', pg_temp.cuf(74), 'numero', '74', 'total', 15500)) as r3 \gset
select pg_temp.verificar(:'r3'::jsonb -> 'distinto' = '["total"]' and (select total = 15000 from public.gd_facturas where id = :'f1')
  and exists (select 1 from public.gd_observaciones where factura_id = :'f1' and regla = 'mismo_cuf_datos_distintos'), 'T01: mismo CUF con otro total: se observa y no se pisa');

-- 5 · T02 · Número 74 en dos sucursales con CUF distintos --------------------------------------------------------------------------------
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', pg_temp.cuf(74, 1), 'numero', '74', 'sucursal', 1, 'punto_venta', 0,
  'fecha_emision', '2026-06-14', 'moneda', 'USD', 'mercaderia', 900, 'total', 900)) as r4 \gset
select :'r4'::jsonb ->> 'id' as f2, :'r4'::jsonb ->> 'documento_id' as d2 \gset
select pg_temp.verificar(:'f2' <> :'f1' and (select count(*) from public.gd_facturas where numero = '74' and emisor_nit = '1000000600') = 2, 'T02: dos facturas separadas');
select pg_temp.verificar(not exists (select 1 from public.gd_observaciones where factura_id = :'f2'), 'T02: el número igual en otra sucursal no es sospechoso');
-- Sin CUF no hay unión automática.
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'ilegible', 'numero', '74')) as r5 \gset
select :'r5'::jsonb ->> 'id' as f3 \gset
select pg_temp.verificar((:'r5'::jsonb ->> 'provisional')::boolean and pg_temp.abiertas(:'f3') = 'cuf_no_comprobado,numero_repetido', 'sin CUF utilizable queda provisional, con aviso, y no se une a ninguna');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_rectificar(%L, 1, %L, ''Se leyó el original'')', :'f3', jsonb_build_object('cuf', pg_temp.cuf(74)))) like '23505%', 'una provisional no toma el CUF de otra factura');
select public.gd_factura_descartar(:'f3', :'f1', 'Era la misma factura 74');
select pg_temp.verificar((select etapa = 'descartada' and sustituida_por = :'f1' from public.gd_facturas where id = :'f3'), 'la provisional repetida se descarta señalando a la correcta');

-- 6 · Validación, rectificación y edición simultánea ------------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_validar(%L, 1)', :'f2')) like '%archivo%', 'sin archivo no se valida');
select pg_temp.verificar(public.gd_factura_validar(:'f1', 1) = 2, 'comercial valida la factura completa');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 2, '{"comprador":"Otro"}', 'Corrección del nombre')$$, :'f1')) like '42501%', 'una factura validada no la rectifica comercial');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 1, '{"comprador":"Otro"}', 'Corrección del nombre')$$, :'f1')) like '40001%', 'con una revisión vieja no se pisa el cambio de otra persona');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 2, '{"etapa":"validada"}', 'Atajo indebido')$$, :'f1')) like '%no se rectifica aquí%', 'la etapa no se cambia por rectificación');
select public.gd_factura_rectificar(:'f1', 2, '{"comprador":"Comprador ficticio","total":15000}', 'Se completó el comprador');
select pg_temp.verificar((select etapa = 'registrada' and validado_por is null from public.gd_facturas where id = :'f1')
  and exists (select 1 from public.gd_eventos where factura_id = :'f1' and tipo = 'rectificacion' and antes -> 'comprador' = 'null' and despues ->> 'comprador' = 'Comprador ficticio' and detalle ->> 'motivo' = 'Se completó el comprador'),
  'rectificar quita la validación y guarda antes, después y motivo');
select public.gd_factura_validar(:'f1', 3);

-- 7 · Vínculo único con Finanzas ----------------------------------------------------------------------------------------------------------------
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe1', :'f1')) like '42501%', 'comercial no enlaza la factura financiera');
select public.gd_vincular(:'e1', 'mision', :'m1') ->> 'id' as l_m1 \gset
select pg_temp.verificar(public.gd_vincular(:'e1', 'mision', :'m1') ->> 'id' = :'l_m1', 'enlazar dos veces la misma misión deja un solo vínculo');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''mision'', %L)', :'e1', :'m2')) like '42501%', 'no se enlaza la misión de otro cliente');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_vincular(:'e1', 'factura_erp', :'fe1', :'f1') ->> 'id' as l_f1 \gset
-- Ajuste F: una inconsistencia de identidad impide enlazar y queda observada; no la cierra nadie a mano.
select public.gd_vincular(:'e1', 'factura_erp', :'fe3', :'f1') ->> 'vinculado' as paso1 \gset
select pg_temp.verificar(:'paso1' = 'false' and pg_temp.abiertas(:'f1') like '%identidad_distinta_finanzas%' and (select estado = 'rechazada' and not activo and quitado_motivo like 'Finanzas tiene otro código%' from public.gd_vinculos where destino_id = :'fe3'), 'Finanzas con otro CUF: el vínculo queda rechazado y observado');
select pg_temp.verificar(public.gd_vincular(:'e1', 'factura_erp', :'fe4', :'f1') ->> 'estado' = 'rechazada', 'sin CUF en Finanzas y con otro número: rechazada');
select pg_temp.verificar((select count(*) from public.gd_eventos where factura_id = :'f1' and tipo = 'inconsistencia') = 2 and (select count(*) from public.gd_vinculos where factura_id = :'f1' and activo) = 1, 'cada intento queda en la bitácora y el vínculo bueno sigue');
select id as oid from public.gd_observaciones where factura_id = :'f1' and regla = 'identidad_distinta_finanzas' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_observacion_resolver(%L, ''descartada'', ''Lo reviso y está bien'')', :'oid')) like '42501%a mano%', 'Contabilidad no cierra a mano una inconsistencia de identidad');
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.archivo(:'d2') as r_f2 \gset
select public.gd_version_registrar(:'d2', :'r_f2', pg_temp.sha('f2'), 10, 'application/pdf', 'original_digital');
select public.gd_factura_validar(:'f2', 1);
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(public.gd_vincular(:'e1', 'factura_erp', :'fe1', :'f2') ->> 'vinculado' = 'false', 'una factura financiera con el CUF de otra sucursal no se enlaza');
select public.gd_desvincular(:'l_f1', 'Se enlazó por error');
select public.gd_vincular(:'e1', 'factura_erp', :'fe1', :'f1') ->> 'id' as l_f1b \gset
select pg_temp.verificar(pg_temp.abiertas(:'f1') not like '%identidad_distinta%' and exists (select 1 from public.gd_observaciones where factura_id = :'f1' and regla = 'identidad_distinta_finanzas' and estado = 'resuelta' and detalle like 'Finanzas tiene otro%'), 'al enlazar la correcta la observación se cierra y sigue en el historial');
select pg_temp.verificar(:'l_f1b' <> :'l_f1' and (select string_agg(estado, ',' order by estado) from public.gd_vinculos where factura_id = :'f1') = 'anulada,provisional,rechazada,rechazada', 'el vínculo quitado queda anulado en el historial y se puede rehacer');
select public.gd_vincular(:'e1', 'factura_erp', :'fe2', :'f2');
select pg_temp.verificar(pg_temp.abiertas(:'f2') = 'numero_distinto_finanzas', 'con el mismo CUF, otro número en Finanzas solo se observa');
select pg_temp.verificar(not exists (select 1 from public.gd_observaciones where regla = 'importe_distinto_finanzas'), 'los importes iguales no generan observación');

-- 7 A · Los seis estados del vínculo y la vigencia ante el SIN ---------------------------------------------------------------------------------------
create function pg_temp.vinc(p_factura uuid) returns text language sql as $$ select estado || '/' || condicion_fiscal || '/' || fiscalmente_confirmada from public.gd_vinculacion((select expediente_id from public.gd_facturas where id = p_factura)) where factura_id = p_factura $$;
select pg_temp.verificar(pg_temp.vinc(:'f1') = 'provisional/pendiente_de_comprobacion/false', 'enlazada con el mismo CUF e importe: provisional, porque falta comprobarla ante el SIN');
select public.gd_vinculo_confirmar(:'l_f1b') as rc \gset
select pg_temp.verificar(:'rc'::jsonb ->> 'estado' = 'provisional' and :'rc'::jsonb -> 'pendientes' = '["Falta el respaldo de su vigencia ante el SIN."]', 'sin respaldo de vigencia no se confirma, y dice qué falta');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'e1', 'tipo', 'reporte_sin')) as evv \gset
select pg_temp.archivo(:'evv') as pevv \gset
select public.gd_version_registrar(:'evv', :'pevv', pg_temp.sha('vigencia'), 10, 'application/pdf', 'original_digital');
select public.gd_factura_estado_sin(:'f1', 4, 'vigente', 'Consulta al SIN', :'evv');
select pg_temp.verificar(pg_temp.vinc(:'f1') = 'provisional/confirmada/true', 'con su respaldo queda fiscalmente confirmada; el vínculo lo confirma una persona');
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vinculo_confirmar(%L)', :'l_f1b')) like '42501%' and pg_temp.error_de(format('select public.gd_vinculo_rechazar(%L, ''No corresponde'')', :'l_f1b')) like '42501%', 'comercial no confirma ni rechaza vínculos con Finanzas');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_vinculo_confirmar(:'l_f1b') ->> 'estado' as paso2 \gset
select pg_temp.verificar(:'paso2' = 'confirmada' and (select confirmado_por = :'con' and confirmado_en is not null from public.gd_vinculos where id = :'l_f1b'), 'Contabilidad confirma y queda quién y cuándo');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vinculo_rechazar(%L, ''Me arrepentí'')', :'l_f1b')) like '%se anula%', 'lo confirmado no se rechaza: se anula');
-- Si Finanzas cambia algo después, deja de figurar como confirmada aunque nadie haya vuelto a comparar. (Se deshace: aquí nadie cambia Finanzas.)
savepoint finanzas;
reset role; set local session_replication_role = replica; update public.erp_facturas set importe = importe + 1 where id = :'fe1'; set local session_replication_role = origin;
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select estado = 'observada' and cambio_en_finanzas from public.gd_vinculacion(:'e1') where factura_id = :'f1'), 'Finanzas cambió el importe: deja de figurar como confirmada');
select public.gd_vinculo_revisar(:'l_f1b') ->> 'estado' as paso3 \gset
select pg_temp.verificar(:'paso3' = 'observada' and pg_temp.abiertas(:'f1') like 'importe_distinto_finanzas,%' and (select confirmado_en is null from public.gd_vinculos where id = :'l_f1b'), 'al comparar de nuevo queda observada y pierde la confirmación');
reset role; set local session_replication_role = replica; update public.erp_facturas set importe = importe - 1, autorizacion = null where id = :'fe1'; set local session_replication_role = origin;
select pg_temp.como(:'con'); set local role authenticated;
select public.gd_vinculo_revisar(:'l_f1b') ->> 'estado' as paso4 \gset
select pg_temp.verificar(:'paso4' = 'provisional' and pg_temp.abiertas(:'f1') = 'mismo_cuf_datos_distintos', 'si vuelve a coincidir, la observación se cierra sola y hay que confirmarla otra vez');
select pg_temp.verificar((select 'Hay otra factura del SIN con el mismo número.' = any (dudas) from public.gd_vinculacion(:'e1') where factura_id = :'f1'), 'sin CUF en Finanzas y con el número repetido, lo advierte');
rollback to savepoint finanzas;
-- Sin CUF en Finanzas, moneda distinta, y un precio ministerial en el mismo expediente que no estorba.
reset role; insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('95', (select tercero_id from public.erp_facturas where id = :'fe1'), '2026-06-14', 'USD', 6.96, 1000, true, '2026-07-14') returning id as fe95 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('96', (select tercero_id from public.erp_facturas where id = :'fe1'), '2026-06-14', 'BOB', 1, 700, true, '2026-07-14') returning id as fe96 \gset
select pg_temp.huella() as antes \gset
select pg_temp.como(:'con'); set local role authenticated;
create function pg_temp.lista(p_exp uuid, p_n integer, p_moneda text, p_total numeric, p_evidencia uuid) returns uuid language plpgsql as $$
declare r jsonb := pg_temp.registrar(p_exp, jsonb_build_object('cuf', pg_temp.cuf(p_n), 'numero', p_n::text, 'moneda', p_moneda, 'total', p_total)); v_ruta text := pg_temp.archivo((r ->> 'documento_id')::uuid);
begin
  perform public.gd_version_registrar((r ->> 'documento_id')::uuid, v_ruta, pg_temp.sha('lista' || p_n), 10, 'application/pdf', 'original_digital');
  perform public.gd_factura_validar((r ->> 'id')::uuid, 1);
  if p_evidencia is not null then perform public.gd_factura_estado_sin((r ->> 'id')::uuid, 2, 'vigente', 'Consulta al SIN', p_evidencia); end if;
  return (r ->> 'id')::uuid;
end $$;
select pg_temp.lista(:'e1', 95, 'BOB', 6960, :'evv') as f95, pg_temp.lista(:'e1', 96, 'BOB', 700, :'evv') as f96 \gset
select pg_temp.verificar(pg_temp.vinc(:'f95') = 'pendiente/confirmada/true', 'validada y sin enlazar: pendiente de vinculación');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'e1', 'tipo', 'referencia_ministerial', 'numero', 'REF-FICTICIA', 'vigente_desde', '2026-01-01')) as dref \gset
select public.gd_vincular(:'e1', 'factura_erp', :'fe96', :'f96') as r96 \gset
select :'r96'::jsonb ->> 'id' as l96 \gset
select pg_temp.verificar(:'r96'::jsonb ->> 'estado' = 'provisional' and :'r96'::jsonb -> 'pendientes' = '[]' and :'r96'::jsonb -> 'inconsistencias' ->> 0 like 'Finanzas no tiene el CUF%' and pg_temp.abiertas(:'f96') = '',
  'sin CUF en Finanzas: solo provisional; el precio ministerial del expediente no crea ninguna diferencia');
select pg_temp.verificar(not exists (select 1 from pg_proc where proname in ('gd__cotejar', 'gd__vinculo_revisar', 'gd__vinculo_pendientes') and pronamespace = 'public'::regnamespace and regexp_replace(prosrc, '--[^\n]*', '', 'g') ~* 'ministerial|caipj'), 'la comparación no lee precios ministeriales');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vinculo_confirmar(%L)', :'l96')) like '%con qué documento%', 'sin CUF en Finanzas se confirma solo escribiendo con qué se comprobó');
select pg_temp.verificar(public.gd_vinculo_confirmar(:'l96', 'Comparada con el PDF original y la nota de entrega') ->> 'estado' = 'confirmada', 'con su comprobación, Contabilidad la confirma');
select public.gd_desvincular(:'l96', 'Se confirmó por error');
select pg_temp.verificar((select estado = 'anulada' and confirmado_en is not null and quitado_motivo = 'Se confirmó por error' from public.gd_vinculos where id = :'l96') and pg_temp.vinc(:'f96') like 'anulada/%', 'anulada: conserva quién la confirmó y por qué se deshizo');
select public.gd_vincular(:'e1', 'factura_erp', :'fe96', :'f96') ->> 'id' as l96b \gset
select public.gd_vinculo_rechazar(:'l96b', 'No era la misma venta');
select pg_temp.verificar(pg_temp.vinc(:'f96') like 'rechazada/%', 'Contabilidad rechaza una provisional con su motivo');
select public.gd_vincular(:'e1', 'factura_erp', :'fe95', :'f95') as r95 \gset
select :'r95'::jsonb ->> 'id' as l95 \gset
select pg_temp.verificar(:'r95'::jsonb ->> 'estado' = 'observada' and pg_temp.abiertas(:'f95') = 'importe_distinto_finanzas' and public.gd_vinculo_confirmar(:'l95', 'Comparada con el original') ->> 'estado' = 'observada', 'moneda o importe distintos: observada, y no se confirma');
select id as o95 from public.gd_observaciones where factura_id = :'f95' and estado = 'abierta' \gset
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_observacion_resolver(%L, ''resuelta'', ''Está bien así'')', :'o95')) like '42501%', 'comercial no resuelve esa diferencia');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_observacion_resolver(:'o95', 'resuelta', 'Finanzas la lleva en dólares al tipo de cambio de la factura');
select pg_temp.verificar(public.gd_vinculo_confirmar(:'l95', 'Comparada con el PDF original') ->> 'estado' = 'confirmada', 'resuelta por escrito la diferencia, se puede confirmar');
select public.gd_factura_rectificar(:'f95', 3, '{"total":6961}', 'Se leyó mal el total');
select pg_temp.verificar((select estado from public.gd_vinculos where id = :'l95') = 'observada' and pg_temp.abiertas(:'f95') = 'importe_distinto_finanzas', 'si la factura cambia, la resolución anterior ya no sirve');
select public.gd_factura_estado_sin(:'f95', 4, 'anulada', 'Anulada en el SIN', :'evv');
select pg_temp.verificar(pg_temp.vinc(:'f95') = 'observada/anulada/false', 'anulada en el SIN: el vínculo queda observado y sigue señalando la deuda');
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_vinculos set estado = ''confirmada'' where id = %L', :'l95')) like '42501%', 'nadie cambia el estado a mano');

-- 7 bis · Identidad fiscal: NIT del emisor + CUF comprobado ----------------------------------------------------------------------------------------
reset role;
select pg_temp.verificar(public.gd__cuf_leer('8727F63A15F8976591FDDE5B387C5D015A29E06A1A19E23EF34124CD') @> '{"nit":"123456789","fecha":"2019-01-13","sucursal":0,"numero":"1","punto_venta":0,"control":"A19E23EF34124CD"}', 'el CUF de ejemplo que publica el SIN se descifra completo');
select pg_temp.verificar((select bool_and(public.gd__cuf_leer(pg_temp.cuf(n, n % 7, '2026061410150012' || n % 10, 'A19E23EF34124CD', 12345 * (10 ^ (n % 9))::bigint, n % 4)) @> jsonb_build_object('nit', (12345 * (10 ^ (n % 9))::bigint)::text, 'numero', n::text, 'sucursal', n % 7, 'punto_venta', n % 4)) from generate_series(1, 200) n), 'doscientos CUF ficticios, con NIT de 5 a 13 cifras, se leen sin error');
select pg_temp.como(:'com'); set local role authenticated;
select count(*) as cuantas from public.gd_facturas where etapa = 'registrada' or etapa = 'validada' \gset
-- Cada lectura defectuosa de la factura 74 queda provisional: ninguna crea otra factura registrada.
create function pg_temp.mala(p_exp uuid, p jsonb) returns text language plpgsql as $$ declare r jsonb := pg_temp.registrar(p_exp, p); begin return case when (r ->> 'repetida')::boolean then 'repetida' when (r ->> 'provisional')::boolean then (select string_agg(x ->> 'regla', ',') from jsonb_array_elements(r -> 'inconsistencias') x) else 'REGISTRADA' end; end $$;
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', pg_temp.cuf(74), 'numero', '74', 'emisor_nit', '0001000000600')) = 'repetida', 'NIT con ceros a la izquierda: es la misma factura');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', pg_temp.cuf(74), 'numero', '74', 'emisor_nit', '1000000601')) = 'repetida', 'el mismo CUF con otro NIT no crea otra factura');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', replace(pg_temp.cuf(74), '0', 'O'), 'numero', '74')) = 'cuf_no_comprobado', 'letra O en lugar de cero: provisional');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', 'COD. AUTORIZACION: ' || pg_temp.cuf(74), 'numero', '74')) = 'cuf_no_comprobado', 'la etiqueta pegada al código: provisional');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', 'ESTONOESUNCUFPEROTIENEFORMA', 'numero', '74')) = 'cuf_no_comprobado', 'un texto con forma de código: provisional');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', overlay(pg_temp.cuf(74) placing case substr(pg_temp.cuf(74), 9, 1) when 'A' then 'B' else 'A' end from 9), 'numero', '74')) = 'cuf_no_comprobado', 'un carácter equivocado en los datos: provisional');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', left(pg_temp.cuf(74), -1) || 'E', 'numero', '74')) = 'posible_misma_factura', 'ajuste B: solo cambia el final del CUF: provisional, posible misma factura');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', pg_temp.cuf(76), 'numero', '67', 'fecha_emision', '2026-06-15', 'sucursal', 3)) = 'numero_distinto_cuf,fecha_distinta_cuf,sucursal_distinta_cuf', 'número, fecha y sucursal que contradicen el CUF: provisional con cada inconsistencia');
select pg_temp.verificar(pg_temp.mala(:'e1', jsonb_build_object('cuf', pg_temp.cuf(77, p_nit => 1000000999), 'numero', '77')) = 'nit_distinto_cuf', 'CUF de otro emisor: provisional');
select pg_temp.verificar((select count(*) from public.gd_facturas where etapa in ('registrada', 'validada')) = :cuantas and not exists (select 1 from public.gd_facturas where etapa = 'provisional' and cuf is not null), 'nueve lecturas defectuosas: ninguna factura registrada de más');
-- La validación manual es corregir el dato: la inconsistencia se cierra sola y queda en el historial.
select id as fm, documento_id as dm from public.gd_facturas where cuf_leido = pg_temp.cuf(76) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_validar(%L, 1)', :'fm')) like '%provisional%', 'una provisional no se valida');
select public.gd_factura_rectificar(:'fm', 1, '{"numero":"76","fecha_emision":"2026-06-14"}', 'Corregido con el original');
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'fm') = 'provisional' and pg_temp.abiertas(:'fm') = 'sucursal_distinta_cuf', 'corregida a medias sigue provisional, con lo que falta');
select public.gd_factura_rectificar(:'fm', 2, '{"sucursal":0}', 'Corregido con el original');
select pg_temp.verificar((select etapa = 'registrada' and cuf = pg_temp.cuf(76) and punto_venta = 0 from public.gd_facturas where id = :'fm') and pg_temp.abiertas(:'fm') = ''
  and (select count(*) from public.gd_observaciones where factura_id = :'fm' and gravedad = 'critica' and estado = 'resuelta') = 3, 'corregida del todo queda registrada y conserva sus tres inconsistencias en el historial');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 3, '{"numero":"99"}', 'Corrección equivocada')$$, :'fm')) like '%contradice el CUF%', 'una factura comprobada no admite un dato que contradiga su CUF');
-- Final del CUF incompleto: lo comprueba Contabilidad contra el original.
select pg_temp.registrar(:'e1', jsonb_build_object('cuf', left(pg_temp.cuf(78), -2), 'numero', '78', 'moneda', 'BOB', 'total', 5)) as r78 \gset
select :'r78'::jsonb ->> 'id' as f78, :'r78'::jsonb ->> 'documento_id' as d78 \gset
select pg_temp.archivo(:'d78') as p78 \gset
select public.gd_version_registrar(:'d78', :'p78', pg_temp.sha('f78'), 10, 'application/pdf', 'original_digital');
select pg_temp.verificar(pg_temp.abiertas(:'f78') = 'cuf_largo_inusual' and pg_temp.error_de(format('select public.gd_factura_validar(%L, 1)', :'f78')) like '%bloquean%', 'un CUF con el final corto no se valida');
select id as o78 from public.gd_observaciones where factura_id = :'f78' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_observacion_resolver(%L, ''resuelta'', ''Igual al original'')', :'o78')) like '42501%', 'comercial no la da por buena');

-- 7 ter · Ilegible por completo, copia firmada que llega primero y archivos juntos ------------------------------------------------------------------
select pg_temp.registrar(:'e1', '{"emisor_nit":"","numero":""}') as rf \gset
select :'rf'::jsonb ->> 'id' as ff, :'rf'::jsonb ->> 'documento_id' as df \gset
select pg_temp.verificar(pg_temp.abiertas(:'ff') = 'factura_sin_cuf,identidad_incompleta', 'ajuste D: sin NIT, número ni CUF se guarda como provisional');
select pg_temp.archivo(:'df', 'jpg') as pf \gset
select public.gd_version_registrar(:'df', :'pf', pg_temp.sha('firmada'), 900, 'image/jpeg', 'firmado', 'firmada.jpg');
select pg_temp.registrar(:'e1', jsonb_build_object('cuf', pg_temp.cuf(81), 'numero', '81', 'moneda', 'USD', 'total', 50)) as r81 \gset
select :'r81'::jsonb ->> 'id' as f81, :'r81'::jsonb ->> 'documento_id' as d81 \gset
select pg_temp.archivo(:'d81') as p81 \gset
select public.gd_version_registrar(:'d81', :'p81', pg_temp.sha('original81'), 900, 'application/pdf', 'original_digital');
select public.gd_factura_descartar(:'ff', :'f81', 'Es la copia firmada de la 81');
select pg_temp.verificar((select string_agg(variante, ',' order by variante) from public.gd_factura_archivos(:'f81')) = 'firmado,original_digital' and (select count(*) from public.gd_versiones where sha256 = pg_temp.sha('firmada')) = 1, 'ajuste C: la firmada que llegó antes se ve en su factura, sin volver a cargarla');
select pg_temp.verificar((select count(*) = 2 and bool_and(estado = 'descartada') from public.gd_observaciones where factura_id = :'ff'), 'lo observado en la descartada sigue en el historial');
select public.gd_factura_validar(:'f81', 1);

-- 7 quáter · Anulación y sustitución ---------------------------------------------------------------------------------------------------------------
select pg_temp.registrar(:'e1', jsonb_build_object('cuf', pg_temp.cuf(82, 0, '20260620090000000'), 'numero', '82', 'moneda', 'USD', 'total', 50)) ->> 'id' as f82 \gset
select pg_temp.registrar(:'e1', jsonb_build_object('cuf', pg_temp.cuf(90), 'numero', '90', 'moneda', 'BOB', 'total', 100)) as r90 \gset
select :'r90'::jsonb ->> 'id' as f90, :'r90'::jsonb ->> 'documento_id' as d90 \gset
select pg_temp.archivo(:'d90') as p90 \gset
select public.gd_version_registrar(:'d90', :'p90', pg_temp.sha('f90'), 10, 'application/pdf', 'original_digital');
select public.gd_factura_validar(:'f90', 1);
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_rectificar(%L, 2, ''{"estado_sin":"anulada"}'', ''Atajo indebido'')', :'f90')) like '42501%', 'el estado ante el SIN no se cambia por rectificación');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_rectificar(%L, 2, ''{"estado_sin":"anulada"}'', ''Atajo indebido'')', :'f90')) like '%no se rectifica aquí%', 'tampoco por Contabilidad');
select public.gd_observacion_resolver(:'o78', 'resuelta', 'Igual al original impreso');
select pg_temp.verificar(public.gd_factura_validar(:'f78', 1) = 2, 'comprobado por Contabilidad, el CUF con final corto se valida');
select pg_temp.verificar(public.gd_vincular(:'e1', 'factura_erp', :'fe6', :'f90') ->> 'vinculado' = 'true', 'sin CUF en Finanzas y con el número «90/26»: asociación provisional');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe7', :'f90')) like '23505%', 'una factura del SIN no se une a dos financieras');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 2, '{"numero":"91"}', 'Cambio con vínculo')$$, :'f90')) like '%quite antes el vínculo%', 'enlazada con Finanzas no se corrige su identidad');
select public.gd_factura_estado_sin(:'f90', 2, 'anulada', 'Anulada en el SIN', null, :'f82');
select pg_temp.verificar((select estado_sin = 'anulada' and cuf = pg_temp.cuf(90) and sustituida_por = :'f82' and etapa = 'registrada' from public.gd_facturas where id = :'f90')
  and pg_temp.abiertas(:'f90') = 'anulacion_sin_respaldo,anulada_con_vinculo' and (select estado from public.gd_vinculos where factura_id = :'f90' and activo) = 'observada', 'ajuste E: la anulada conserva CUF y vínculo, señala a la que la reemplaza y avisa a Contabilidad');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_validar(%L, 3)', :'f90')) like '%anulada%', 'una anulada no se valida');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 1, ''anulada'', ''Al revés'', null, %L)', :'f82', :'f90')) like '%al revés%', 'dos facturas no se reemplazan una a otra');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 3, ''vigente'', ''Volvió a estar vigente'')', :'f90')) like '%evidencia%', 'sin evidencia del SIN no vuelve a estar vigente');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 3, ''vigente'', ''Volvió a estar vigente'', %L)', :'f90', :'d90')) like '%reporte%', 'su propio archivo no es evidencia de vigencia');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'e1', 'tipo', 'reporte_sin')) as ev1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 3, ''vigente'', ''Volvió a estar vigente'', %L)', :'f90', :'ev1')) like '%archivo cargado%', 'un reporte sin archivo tampoco');
select pg_temp.archivo(:'ev1') as pev \gset
select public.gd_version_registrar(:'ev1', :'pev', pg_temp.sha('reporte'), 10, 'application/pdf', 'original_digital');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 3, ''vigente'', ''Volvió a estar vigente'', %L)', :'f90', :'ev1')) like '%la reemplaza%', 'con otra que la reemplaza y sigue en pie, no vuelve a estar vigente');
select public.gd_factura_estado_sin(:'f82', 1, 'anulada', 'También se anuló', :'ev1');
select public.gd_factura_estado_sin(:'f90', 3, 'vigente', 'El SIN revirtió la anulación', :'ev1');
select pg_temp.verificar((select estado_sin = 'vigente' and respaldo_id = :'ev1' and sustituida_por = :'f82' and etapa = 'registrada' from public.gd_facturas where id = :'f90')
  and (select count(*) from public.gd_eventos where factura_id = :'f90' and tipo = 'rectificacion' and despues ? 'estado_sin') = 2, 'con evidencia vuelve a estar vigente, hay que validarla de nuevo y la relación se conserva');
select public.gd_factura_estado_sin(:'f90', 4, 'anulada', 'Se anuló otra vez');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_estado_sin(%L, 5, ''vigente'', ''Volvió a estar vigente'', %L)', :'f90', :'ev1')) like '%ya se usó%', 'una evidencia anterior a la nueva anulación no sirve para revalidarla');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe7', :'f90')) like '%Valide antes%', 'una anulada no se enlaza con Finanzas');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_documento_anular(%L, ''Ya no sirve'')', :'ev1')) like '%respalda%', 'la evidencia en uso no se anula');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_descartar(%L, %L, ''Cargada por error'')', :'f82', :'f81')) like '%historial fiscal%', 'una anulada no se descarta');
-- Una registrada por error la descarta Contabilidad, señalando la correcta.
select public.gd_factura_descartar(:'fm', :'f81', 'Se cargó por error');
select pg_temp.verificar((select etapa = 'descartada' and sustituida_por = :'f81' from public.gd_facturas where id = :'fm') and pg_temp.registrar(:'e1', jsonb_build_object('cuf', pg_temp.cuf(76), 'numero', '76')) ->> 'id' = :'f81', 'la descartada señala a la correcta y su CUF lleva a ella');
-- Nada de esto se rodea desde el servidor.
reset role; select set_config('request.jwt.claims', '{}', true);
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_facturas set emisor_nit = ''1000000601'' where id = %L', :'f81')) like '23514%' and pg_temp.error_de(format('update public.gd_facturas set cuf = ''%s'' where id = %L', repeat('A1B2C3D4', 7), :'f81')) like '23514%', 'la tabla no admite un CUF que no se descifre o que sea de otro emisor');
select pg_temp.verificar(pg_temp.error_de('update public.gd_observaciones set detalle = ''Todo en orden''') like '55000%' and pg_temp.error_de('update public.gd_observaciones set estado = ''abierta'', resolucion = null where estado = ''resuelta''') like '55000%' and pg_temp.error_de('delete from public.gd_observaciones') like '55000%', 'el historial de inconsistencias no se reescribe ni se borra');
select pg_temp.como(:'con'); set local role authenticated;

-- 8 · Hechos físicos por separado: el GPS no decide la salida --------------------------------------------------------------------------------------
select pg_temp.verificar((select string_agg(hecho || ':' || fecha || ':' || fuente, ' ' order by fecha, hecho) from public.gd_hechos(:'e1') where hecho <> 'facturacion')
  = 'carga:2026-06-15:almacen en_ruta:2026-06-15:geocerca porteria:2026-06-18:porteria', 'carga, GPS y portería conservan cada una su fecha y su fuente');
select pg_temp.verificar((select count(*) = 2 from public.gd_hechos(:'e1') where hecho = 'facturacion' and referencia_id in (:'f1', :'f2')) and not exists (select 1 from public.gd_hechos(:'e1') h where h.hecho = 'facturacion' and h.referencia_id in (select id from public.gd_facturas where etapa in ('provisional', 'descartada') or estado_sin = 'anulada')) and (select kg from public.gd_hechos(:'e1') where hecho = 'carga') = 28000, 'la facturación va aparte, sin provisionales ni anuladas, y la carga se lee del kardex una sola vez');
select pg_temp.verificar(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name like 'gd\_%' and (column_name like '%salida%' or column_name like '%ministerial%')), 'ninguna tabla guarda una «salida definitiva» automática ni mezcla el precio ministerial');

-- 9 · T13 · Accesos -----------------------------------------------------------------------------------------------------------------------------------
select :'v_orig'::jsonb ->> 'id' as v1 \gset
-- Un documento reservado dentro del expediente, un certificado corporativo y uno de la empresa entera.
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'e1', 'tipo', 'otro', 'reservado', true)) as dres \gset
select public.gd_documento_crear('{"tipo":"certificado_origen"}') as dcorp \gset
select public.gd_documento_crear('{"tipo":"reporte_sin"}') as drep \gset
create function pg_temp.ve() returns text language sql as $$
  select (select count(*) from public.gd_expedientes) || '/' || (select count(*) from public.gd_documentos) || '/' || (select count(*) from public.gd_versiones) || '/' || (select count(*) from public.gd_facturas)
      || '/' || (select count(*) from public.gd_vinculos) || '/' || (select count(*) from public.gd_eventos) || '/' || (select count(*) from storage.objects where bucket_id = 'gd')
$$;
reset role;
-- Con el ID o la ruta directa en la mano tampoco se entra.
create function pg_temp.sin_acceso(p_quien uuid, p_nombre text, p_exp uuid, p_ver uuid, p_ruta text, p_doc uuid) returns void language plpgsql as $$
begin
  perform pg_temp.como(p_quien); set local role authenticated;
  perform pg_temp.verificar(pg_temp.ve() = '0/0/0/0/0/0/0', 'T13: ' || p_nombre || ' no ve expedientes, documentos, facturas, vínculos, bitácora ni archivos (' || pg_temp.ve() || ')');
  perform pg_temp.verificar(public.gd_version_abrir(p_ver) = '{"permitido": false}', 'T13: ' || p_nombre || ' no abre el archivo con su ID');
  perform pg_temp.verificar(not exists (select 1 from storage.objects where name = p_ruta), 'T13: ' || p_nombre || ' no lee el archivo con su ruta');
  perform pg_temp.verificar(pg_temp.error_de(format('select * from public.gd_hechos(%L)', p_exp)) like '42501%', 'T13: ' || p_nombre || ' no consulta los hechos del expediente');
  perform pg_temp.verificar(pg_temp.error_de(format('select pg_temp.archivo(%L)', p_doc)) like '42501%', 'T13: ' || p_nombre || ' no sube archivos al documento');
  perform pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_registrar(%L)', jsonb_build_object('expediente_id', p_exp, 'emisor_nit', '1000000600', 'numero', '1'))) like '42501%', 'T13: ' || p_nombre || ' no registra facturas');
  reset role;
end $$;
select pg_temp.sin_acceso(:'chofer', 'el chofer', :'e1', :'v1', :'r_orig', :'d1');
select pg_temp.sin_acceso(:'alm', 'almacén', :'e1', :'v1', :'r_orig', :'d1');
select pg_temp.sin_acceso(:'log', 'logística', :'e1', :'v1', :'r_orig', :'d1');
select pg_temp.sin_acceso(:'por', 'portería', :'e1', :'v1', :'r_orig', :'d1');
select pg_temp.verificar((select count(*) from public.gd_eventos where tipo = 'acceso_denegado' and version_id = :'v1' and actor in (:'chofer', :'alm', :'log', :'por')) = 4, 'T13: cada intento denegado queda en la bitácora');
-- El visitante con enlace de seguimiento entra sin sesión.
select set_config('request.jwt.claims', '{"role":"anon"}', true); set local role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.gd_expedientes') like '42501%' and pg_temp.error_de(format('select public.gd_version_abrir(%L)', :'v1')) like '42501%'
  and pg_temp.error_de(format('select public.gd_puede_leer(%L, null)', :'r_orig')) like '42501%', 'T13: el visitante con enlace no lee tablas ni llama funciones');
reset role;
select pg_temp.verificar((select count(*) = 2 and bool_and(roles = '{authenticated}') from pg_policies where schemaname = 'storage' and policyname like 'gd\_%')
  and not (select public from storage.buckets where id = 'gd'), 'T13: el depósito es privado y sus dos políticas son solo para usuarios con sesión (no hay de cambiar ni de borrar)');
-- Otro comercial (otro cliente): solo los certificados corporativos.
select pg_temp.como(:'otro'); set local role authenticated;
select pg_temp.verificar(pg_temp.ve() = '0/1/0/0/0/0/0' and (select id = :'dcorp' from public.gd_documentos), 'T13: el comercial de otro cliente ve solo el certificado corporativo (' || pg_temp.ve() || ')');
select pg_temp.verificar(public.gd_version_abrir(:'v1') = '{"permitido": false}', 'T13: no abre la factura de un cliente ajeno');
select public.gd_expediente_crear(jsonb_build_object('titulo', 'Expediente del otro', 'unidad_id', :'pb', 'mercado', 'nacional', 'cliente_id', :'c2')) as e3 \gset
select pg_temp.verificar(public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e3', 'emisor_nit', '1000000600', 'cuf', pg_temp.cuf(74), 'numero', '74')) - 'mensaje' = '{"id": null, "visible": false, "repetida": true}',
  'T13: si el CUF está en un expediente ajeno, no se duplica ni se revela dónde');
-- Planta B: su contadora ve lo de B y nada de A.
reset role; select pg_temp.como(:'conb'); set local role authenticated;
select pg_temp.verificar((select array_agg(id) from public.gd_expedientes) = array[:'e3'::uuid] and not exists (select 1 from public.gd_facturas) and not exists (select 1 from public.gd_documentos where id = :'drep') and public.gd_version_abrir(:'v1') = '{"permitido": false}', 'T13: la contadora de otra planta solo ve su planta');
-- Comercio Exterior: solo exportaciones asignadas, sin documentos reservados.
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar((select count(*) from public.gd_expedientes) = 0, 'T13: Comercio Exterior no ve una exportación que no se le asignó');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_expediente_crear('{"titulo":"Nacional","unidad_id":"%s","mercado":"nacional"}')$$, :'pa')) like '42501%', 'T13: Comercio Exterior no abre expedientes nacionales');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_expediente_cambiar(:'e1', 1, jsonb_build_object('responsable_id', :'cex'), 'Pasa a Comercio Exterior');
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar((select array_agg(id) from public.gd_expedientes) = array[:'e1'::uuid] and exists (select 1 from public.gd_versiones where id = :'v1') and not exists (select 1 from public.gd_documentos where id in (:'dres', :'drep')), 'T13: con la asignación ve esa exportación, sin los documentos reservados');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_validar(%L, 2)', :'f2')) like '42501%' and pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe2', :'f2')) like '42501%'
  and pg_temp.error_de(format($$select public.gd_expediente_cambiar(%L, 2, '{"mercado":"nacional"}', 'Cambio indebido')$$, :'e1')) like '42501%', 'T13: no valida facturas, no enlaza Finanzas ni cambia el mercado');
select pg_temp.verificar((select count(*) from public.misiones) = 0 and (select count(*) from public.erp_facturas) = 0 and (select count(*) from public.clientes) = 0, 'T13: Comercio Exterior no obtiene acceso a Logística, Finanzas ni clientes');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'e1', 'tipo', 'dex', 'numero', 'DEX-FICTICIA')) as ddex \gset
select pg_temp.archivo(:'ddex') as r_dex \gset
select pg_temp.verificar((public.gd_version_registrar(:'ddex', :'r_dex', pg_temp.sha('dex'), 55, 'application/pdf', 'original_digital') ->> 'numero')::int = 1, 'Comercio Exterior carga la DEX de su exportación');
-- Isabel (comercial) carga en el expediente sin ganar permisos de Logística.
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(not public.puede_editar() and pg_temp.error_de(format('insert into storage.objects (bucket_id, name) values (''documentos'', %L)', :'m1' || '/factura.pdf')) like '42501%', 'comercial carga en el expediente y sigue sin poder cargar en misiones');
-- Nadie escribe directo en las tablas ni en los archivos guardados, tampoco la Gerencia.
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('update public.gd_facturas set total = 1') like '42501%' and pg_temp.error_de('delete from public.gd_versiones') like '42501%' and pg_temp.error_de('insert into public.gd_eventos (tipo) values (''alta'')') like '42501%', 'nadie escribe directo en las tablas');
update storage.objects set name = name || 'x' where bucket_id = 'gd';
select public.gd_version_abrir(:'v1');
select pg_temp.verificar((select count(*) from storage.objects where bucket_id = 'gd' and name = :'r_orig') = 1 and (select count(*) from storage.objects where bucket_id = 'gd') = 1, 'se lee solo el archivo que se abrió, y su nombre no cambió');
select pg_temp.verificar(exists (select 1 from public.gd_eventos where tipo = 'apertura' and actor = :'gg' and version_id = :'v1'), 'la apertura queda en la bitácora');

-- 10 · Versiones, huellas y bitácora no se alteran, ni siquiera desde el servidor --------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_version_registrar(%L, %L, %L, 1000, ''application/pdf'', ''copia'', null, ''Archivo ajeno'')', :'d1', :'r_rep', pg_temp.sha('x'))) like '42501%', 'no se registra un archivo que subió otra persona');
reset role; select set_config('request.jwt.claims', '{}', true);
select pg_temp.verificar(pg_temp.error_de('update public.gd_versiones set sha256 = repeat(''0'', 64)') like '55000%' and pg_temp.error_de('delete from public.gd_versiones') like '55000%' and pg_temp.error_de('truncate public.gd_versiones cascade') is not null, 'una versión no se cambia ni se borra');
select pg_temp.verificar(pg_temp.error_de('update public.gd_eventos set actor = null') like '55000%' and pg_temp.error_de('delete from public.gd_eventos') like '55000%' and pg_temp.error_de('truncate public.gd_eventos') like '55000%', 'la bitácora no se cambia, no se borra ni se vacía');
select pg_temp.verificar(pg_temp.error_de('delete from public.gd_facturas') like '55000%' and pg_temp.error_de('delete from public.gd_expedientes') like '55000%', 'facturas y expedientes no se borran');
-- La trazabilidad que pide D2: cada tipo tiene su lugar en la bitácora, completo y sin poder alterarse.
insert into public.gd_eventos (tipo, version_id, factura_id, detalle) values
  ('extraccion', :'v1', :'f1', '{"motor":"texto_pdf","version_motor":"1","campos":[{"campo":"total","leido":"15.000,00","pagina":1}]}'),
  ('ejecucion', null, null, '{"proceso":"caipj_preparar","clave":"2026-06-Q1-r1","estado":"terminada"}'),
  ('remision', null, null, '{"periodo":"2026-06-Q1","revision":1,"canal":"ficticio","acuse":null}');
select pg_temp.verificar((select count(distinct tipo) from public.gd_eventos) = case when :'por_lista' then 13 else 12 end, 'la bitácora recibió todos sus tipos de hecho, incluidos extracción, ejecución y remisión');
select pg_temp.verificar((select count(*) from public.gd_manifiesto()) = (select count(*) from public.gd_versiones) and (select array_agg(ruta) from public.gd_archivos_sueltos()) = array[:'r_rep'], 'el manifiesto lista cada versión y el archivo repetido aparece como suelto');

-- 11 · Sin efectos en Finanzas ni en inventario ------------------------------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.huella() = :'antes', 'TODAS las tablas de los demás módulos (' || (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and relname not like 'gd\_%' and relname not in ('configuracion', 'configuracion_modulos', 'spatial_ref_sys')) || ') quedaron idénticas, fila por fila');
select pg_temp.verificar(not exists (select 1 from pg_constraint c where c.contype = 'f' and c.conrelid::regclass::text like 'gd\_%' and c.confrelid::regclass::text not like 'gd\_%' and c.confrelid::regclass::text not in ('usuarios', 'clientes', 'unidades_negocio')),
  'ninguna clave foránea hacia Finanzas, inventario, pedidos ni misiones');
select pg_temp.verificar(not exists (select 1 from pg_trigger t join pg_proc p on p.oid = t.tgfoid where p.proname like 'gd\_%' and t.tgrelid::regclass::text not like 'gd\_%'), 'ningún disparador sobre tablas de otro módulo');
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'gd\_%'
  and p.prosrc ~* '(insert into|update|delete from)\s+public\.(?!gd_|configuracion\s|configuracion$)'), 'ninguna función del módulo escribe fuera de sus tablas y su configuración');
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'gd\_%'
  and p.prosrc ~ 'public\.(erp_factura_|erp_cobro_|erp_pago_|vl_|vl__|registrar_|cargar_lote|quitar_lote|fin_apertura)[a-z_]*\('), 'ninguna función del módulo llama a emitir, cobrar, pagar o mover inventario');
-- Los otros módulos conservan su libertad: lo enlazado se puede cambiar y borrar como siempre.
set local session_replication_role = origin;
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'c1', 'PED-600', 'Prueba', 30, 'confirmado', :'dest', 'FCA', '2026-07-01') returning id as p1 \gset
insert into public.gd_vinculos (expediente_id, destino_tipo, destino_id) values (:'e1', 'pedido', :'p1');
delete from public.pedidos where id = :'p1';
select pg_temp.verificar(not exists (select 1 from public.pedidos where id = :'p1'), 'un pedido enlazado se borra como hoy: el enlace no lo retiene');
insert into auth.users (email) values ('baja600@reynales.test') returning id as baja \gset
insert into public.gd_versiones (documento_id, numero, variante, ruta, sha256, bytes, mime, subido_por) values (:'dcorp', 1, 'copia', 'ruta-600', pg_temp.sha('baja'), 1, 'application/pdf', :'baja');
delete from auth.users where id = :'baja';
delete from public.usuarios where id = :'baja';
select pg_temp.verificar(not exists (select 1 from public.usuarios where id = :'baja') and (select subido_por = :'baja' from public.gd_versiones where ruta = 'ruta-600'), 'dar de baja a un usuario sigue siendo posible y la versión conserva quién la subió');
rollback;
