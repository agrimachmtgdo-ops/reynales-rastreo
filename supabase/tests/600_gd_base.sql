-- Gestión documental · GD-01. Datos ficticios. Pruebas T01 (mismo CUF), T02 (mismo número, dos sucursales) y T13 (accesos),
-- más versiones, bitácora, rectificación, vínculo único con Finanzas, hechos físicos y ausencia de efectos en otros módulos.
-- Todo dentro de una transacción que se deshace. La carga simultánea (T01) se prueba aparte, con dos sesiones: 601_gd_concurrencia.sh.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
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
update public.usuarios set activo = true, perfiles = '{porteria}' where id in (:'por', :'cex');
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
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('600-A', :'t1', '2026-06-14', 'USD', 6.96, 15000, true, '2026-07-14') returning id as fe1 \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('600-B', :'t1', '2026-06-14', 'USD', 6.96, 900, true, '2026-07-14') returning id as fe2 \gset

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
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_comercio_exterior_asignar(%L, true)', :'com')) like '42501%', 'nadie se asigna Comercio Exterior');
select public.gd_expediente_crear(jsonb_build_object('titulo', 'Exportación ficticia', 'unidad_id', :'pa', 'mercado', 'exportacion', 'cliente_id', :'c1', 'clave', '60000000-0000-4000-8000-000000000001')) as e1 \gset
select pg_temp.verificar(public.gd_expediente_crear(jsonb_build_object('titulo', 'Exportación ficticia', 'unidad_id', :'pa', 'clave', '60000000-0000-4000-8000-000000000001')) = :'e1', 'repetir el envío devuelve el mismo expediente');
select public.gd_expediente_crear(jsonb_build_object('titulo', 'Venta sin pedido ni cliente registrado', 'unidad_id', :'pa')) as e2 \gset
select pg_temp.verificar((select cliente_id is null and mercado = 'pendiente' from public.gd_expedientes where id = :'e2') and not exists (select 1 from public.gd_vinculos where expediente_id = :'e2'),
  'un expediente existe solo: sin cliente, pedido, misión ni registro financiero');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_expediente_crear('{"titulo":"Ajeno","unidad_id":"%s","cliente_id":"%s"}')$$, :'pa', :'c2')) like '42501%', 'comercial no abre expedientes de un cliente ajeno');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_comercio_exterior_asignar(:'cex', true);

-- 3 · El depósito no recibe nada sin un ensayo de restauración vigente -----------------------------------------------------------
reset role; select pg_temp.como(:'com'); set local role authenticated;
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'F1C71C10F1C71C10F1C71C10F1C71C10F1C71C10F1C71C1000000001', 'numero', '74', 'sucursal', 0, 'punto_venta', 0,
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
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'f1c71c10 f1c71c10f1c71c10f1c71c10f1c71c10f1c71c1000000001', 'numero', '74', 'total', 15000)) as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'repetida')::boolean and :'r2'::jsonb ->> 'id' = :'f1' and (select count(*) from public.gd_facturas where numero = '74') = 1, 'T01: el escaneo con el mismo CUF (minúsculas y espacios) no crea otra factura');
select pg_temp.archivo(:'d1', 'jpg') as r_esc \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_version_registrar(%L, %L, %L, 900, ''image/jpeg'', ''escaneo'')', :'d1', :'r_esc', pg_temp.sha('escaneo'))) like '%motivo%', 'T01: la segunda versión exige motivo');
select pg_temp.verificar((public.gd_version_registrar(:'d1', :'r_esc', pg_temp.sha('escaneo'), 900, 'image/jpeg', 'escaneo', 'escaneo.jpg', 'Copia firmada escaneada') ->> 'numero')::int = 2, 'T01: el escaneo queda como versión 2 de la misma factura');
select pg_temp.archivo(:'d1') as r_rep \gset
select pg_temp.verificar((public.gd_version_registrar(:'d1', :'r_rep', pg_temp.sha('original'), 1000, 'application/pdf', 'original_digital', null, 'Carga repetida') ->> 'repetida')::boolean
  and (select count(*) from public.gd_versiones where documento_id = :'d1') = 2, 'T01: el mismo archivo no crea una versión nueva');
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'F1C71C10F1C71C10F1C71C10F1C71C10F1C71C10F1C71C1000000001', 'numero', '74', 'total', 15500)) as r3 \gset
select pg_temp.verificar(:'r3'::jsonb -> 'distinto' = '["total"]' and (select total = 15000 from public.gd_facturas where id = :'f1')
  and exists (select 1 from public.gd_observaciones where factura_id = :'f1' and regla = 'mismo_cuf_datos_distintos'), 'T01: mismo CUF con otro total: se observa y no se pisa');

-- 5 · T02 · Número 74 en dos sucursales con CUF distintos --------------------------------------------------------------------------------
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'F1C71C10F1C71C10F1C71C10F1C71C10F1C71C10F1C71C1000000002', 'numero', '74', 'sucursal', 1, 'punto_venta', 0,
  'fecha_emision', '2026-06-14', 'moneda', 'USD', 'mercaderia', 900, 'total', 900)) as r4 \gset
select :'r4'::jsonb ->> 'id' as f2, :'r4'::jsonb ->> 'documento_id' as d2 \gset
select pg_temp.verificar(:'f2' <> :'f1' and (select count(*) from public.gd_facturas where numero = '74' and emisor_nit = '1000000600') = 2, 'T02: dos facturas separadas');
select pg_temp.verificar(not exists (select 1 from public.gd_observaciones where factura_id = :'f2'), 'T02: el número igual en otra sucursal no es sospechoso');
-- Sin CUF no hay unión automática.
select public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e1', 'emisor_nit', '1000000600', 'cuf', 'ilegible', 'numero', '74')) as r5 \gset
select :'r5'::jsonb ->> 'id' as f3 \gset
select pg_temp.verificar((:'r5'::jsonb ->> 'provisional')::boolean and (select string_agg(regla, ',' order by regla) from public.gd_observaciones where factura_id = :'f3') = 'factura_sin_cuf,numero_repetido', 'sin CUF utilizable queda provisional, con aviso, y no se une a ninguna');
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_factura_rectificar(%L, 1, '{"cuf":"F1C71C10F1C71C10F1C71C10F1C71C10F1C71C10F1C71C1000000001"}', 'Se leyó el original')$$, :'f3')) like '23505%', 'una provisional no toma el CUF de otra factura');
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
select public.gd_vincular(:'e1', 'mision', :'m1') as l_m1 \gset
select pg_temp.verificar(public.gd_vincular(:'e1', 'mision', :'m1') = :'l_m1', 'enlazar dos veces la misma misión deja un solo vínculo');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''mision'', %L)', :'e1', :'m2')) like '42501%', 'no se enlaza la misión de otro cliente');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_vincular(:'e1', 'factura_erp', :'fe1', :'f1') as l_f1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe2', :'f1')) like '23505%', 'una factura del SIN no se une a dos financieras');
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.archivo(:'d2') as r_f2 \gset
select public.gd_version_registrar(:'d2', :'r_f2', pg_temp.sha('f2'), 10, 'application/pdf', 'original_digital');
select public.gd_factura_validar(:'f2', 1);
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''factura_erp'', %L, %L)', :'e1', :'fe1', :'f2')) like '23505%', 'una factura financiera no se une a dos del SIN');
select public.gd_desvincular(:'l_f1', 'Se enlazó por error');
select public.gd_vincular(:'e1', 'factura_erp', :'fe1', :'f1') as l_f1b \gset
select pg_temp.verificar(:'l_f1b' <> :'l_f1' and (select count(*) from public.gd_vinculos where factura_id = :'f1') = 2, 'el vínculo quitado queda en el historial y se puede rehacer');
select public.gd_vincular(:'e1', 'factura_erp', :'fe2', :'f2');
select pg_temp.verificar(not exists (select 1 from public.gd_observaciones where regla = 'importe_distinto_finanzas'), 'los importes iguales no generan observación');

-- 8 · Hechos físicos por separado: el GPS no decide la salida --------------------------------------------------------------------------------------
select pg_temp.verificar((select string_agg(hecho || ':' || fecha || ':' || fuente, ' ' order by fecha, hecho) from public.gd_hechos(:'e1') where hecho <> 'facturacion')
  = 'carga:2026-06-15:almacen en_ruta:2026-06-15:geocerca porteria:2026-06-18:porteria', 'carga, GPS y portería conservan cada una su fecha y su fuente');
select pg_temp.verificar((select count(*) from public.gd_hechos(:'e1') where hecho = 'facturacion') = 2 and (select kg from public.gd_hechos(:'e1') where hecho = 'carga') = 28000, 'la facturación va aparte y la carga se lee del kardex una sola vez');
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
select pg_temp.verificar(public.gd_factura_registrar(jsonb_build_object('expediente_id', :'e3', 'emisor_nit', '1000000600', 'cuf', 'F1C71C10F1C71C10F1C71C10F1C71C10F1C71C10F1C71C1000000001', 'numero', '74')) - 'mensaje' = '{"id": null, "visible": false, "repetida": true}',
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
select pg_temp.verificar((select count(distinct tipo) from public.gd_eventos) = 12, 'la bitácora recibió sus doce tipos de hecho, incluidos extracción, ejecución y remisión');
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
