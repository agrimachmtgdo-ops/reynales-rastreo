-- Gestión documental · GD-03 Rev. 8. Datos ficticios. Unidades, clases de renglón, correcciones operativas con sus siete estados, fletes una sola vez,
-- alertas con rangos autorizados, comparación con pedido, empaque, despacho y pesaje, permisos, historial, y que nada cambie en otros módulos.
-- Todo dentro de una transacción que se deshace.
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

-- CUF ficticio, armado con el algoritmo que publica el SIN (emisor inventado). Es una implementación aparte de la que se prueba.
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260614101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0, p_tipo text default '11101') returns text language plpgsql as $$
declare b text := lpad(p_nit::text, 13, '0') || p_cuando || lpad(p_sucursal::text, 4, '0') || p_tipo || lpad(p_numero::text, 10, '0') || lpad(p_punto::text, 4, '0'); m int; n numeric; r text := '';
begin
  select sum(substr(b, 54 - k, 1)::int * (array[2,3,4,5,6,7,8,9])[(k - 1) % 8 + 1]) % 11 into m from generate_series(1, 53) k;
  n := (b || case when m = 10 then 1 else m end)::numeric;
  while n > 0 loop r := upper(to_hex((n % 16)::int)) || r; n := div(n, 16); end loop;
  return r || p_control;
end $$;
create function pg_temp.lee(p_qr text, p_texto text default null, p_ocr text default null) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('metodo', m, 'motor', 'prueba 1', 'pagina', 1, 'cuf', c)) filter (where c is not null), '[]') from (values ('qr', p_qr), ('texto', p_texto), ('ocr', p_ocr)) x(m, c) $$;
create function pg_temp.leida(p_exp uuid, p jsonb, p_lec jsonb, p_arch jsonb default '{}') returns jsonb language sql as $$
  select public.gd_factura_registrar_leida(jsonb_build_object('expediente_id', p_exp, 'emisor_nit', '1000000600') || p, p_lec, jsonb_build_object('sha256', pg_temp.sha(p::text || p_lec::text), 'paginas', 1, 'detalle', '[{"n":1,"clase":"texto"}]'::jsonb) || p_arch) $$;
create function pg_temp.abiertas(p uuid) returns text language sql as $$ select coalesce(string_agg(regla || '/' || gravedad, ' ' order by regla collate "C", gravedad collate "C"), '') from public.gd_observaciones where factura_id = p and estado = 'abierta' $$;
create function pg_temp.rev(p uuid) returns integer language sql as $$ select revision from public.gd_facturas where id = p $$;
create function pg_temp.linea(p_desc text, p_cant numeric, p_precio numeric, p_importe numeric, p_mas jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('descripcion', p_desc, 'cantidad', p_cant, 'precio', p_precio, 'importe', p_importe, 'unidad', 'TONELADA') || p_mas $$;

-- 0 · Personas y datos ficticios ------------------------------------------------------------------------------------------
insert into auth.users (email) values ('gg606@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con606@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ven606@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro606@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm606@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta 606', 904) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 606', 905) returning id as pb \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 606', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 606', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno 606', 'BO', :'otro') returning id as c3 \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'c1', 'PED-606', 'Prueba', 16.1, 'confirmado', :'dest', 'FCA', '2026-07-01') returning id as pe1 \gset
insert into public.transportistas (razon_social) values ('Trans 606') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '606AAA') returning id as ve1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 606') returning id as co1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c1', :'fab', :'dest') returning id as mi1 \gset
set local session_replication_role = replica;  -- hechos ya ocurridos
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, peso_bruto_kg, tara_kg) values (:'mi1', :'tr', :'co1', :'ve1', 'en_ruta', 1, 30500, 14500) returning id as ca1 \gset
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-606', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as lo1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'lo1', 'carga', -300, -15000, :'ca1', '2026-06-15 14:00-04');
set local session_replication_role = origin;
select id as pr1 from public.productos order by nombre limit 1 \gset
select id as pr2 from public.productos order by nombre offset 1 limit 1 \gset
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.huella() as antes \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional 606', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Exportación 606', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as x1 \gset

-- Una factura con sus renglones, ya en el expediente. Devuelve su id.
create function pg_temp.factura(p_exp uuid, p_n int, p_lin jsonb, p_mas jsonb default '{}', p_tipo text default '11101') returns uuid language plpgsql as $$
declare k text := pg_temp.cuf(p_n, p_tipo => p_tipo); r jsonb; t numeric := (select sum((x ->> 'importe')::numeric) from jsonb_array_elements(p_lin) x) + coalesce((p_mas ->> 'flete_nacional')::numeric, 0) + coalesce((p_mas ->> 'flete_internacional')::numeric, 0) + coalesce((p_mas ->> 'otros_gastos')::numeric, 0);
begin r := pg_temp.leida(p_exp, jsonb_build_object('numero', p_n::text, 'fecha_emision', '2026-06-14', 'moneda', 'BOB', 'total', t) || p_mas, pg_temp.lee(k, k), jsonb_build_object('lineas', p_lin));
  perform public.gd_factura_detalle((r ->> 'id')::uuid, (r ->> 'revision')::int, jsonb_build_object('lineas', p_lin) || case when p_mas ? 'total_bob' then jsonb_build_object('total_bob', p_mas -> 'total_bob') else '{}' end); return (r ->> 'id')::uuid; end $$;
create function pg_temp.ren(p_fac uuid, n int default 1) returns jsonb language sql as $$ select to_jsonb(r) from public.gd__renglon(p_fac) r where r.renglon = n $$;
create function pg_temp.linea_id(p_fac uuid, n int default 1) returns uuid language sql as $$ select id from public.gd_factura_lineas where factura_id = p_fac and activo and renglon = n $$;
create function pg_temp.reglas(p_fac uuid) returns text language sql as $$ select coalesce(string_agg(renglon || ':' || regla, ' ' order by renglon, regla collate "C"), '') from public.gd_factura_alertas(p_fac) $$;

-- 1 · Unidades -----------------------------------------------------------------------------------------------------------------
reset role;
select pg_temp.verificar((select array_agg(public.gd__kg_unidad(u) order by n) = array[1000, 1, 0.001, null, null, null]::numeric[] from unnest(array['T.M.', 'Kilogramos', 'gramo', 'QUINTAL', 'BOLSA', 'LITRO']) with ordinality x(u, n)), 'tonelada, kilo y gramo son fijos; quintal, bolsa y litro, no');
select pg_temp.verificar((select string_agg(public.gd__unidad(u), ' ' order by n) = 'quintal quintal otra bolsa big_bag litro peso otra' from unnest(array['Quintales', 'qq.', 'QUINTAL METRICO', 'Sacos', 'big bag', 'LITRO', 'KG', 'UNIDAD']) with ordinality x(u, n)), 'cada unidad en su clase; el quintal métrico no es el quintal');
select pg_temp.verificar(public.gd__peso_escrito('QUINTAL 45,36 KG', '', 10) = 45.36 and public.gd__peso_escrito('Bolsa', 'Harina 240 bolsas de 25 kg', 240) = 25 and public.gd__peso_escrito('Bolsa', 'Harina 240 bolsas de 25 kg', 200) is null and public.gd__peso_escrito('TONELADA', 'Harina 240 bolsas de 50 kg', 12) is null, 'el peso escrito vale solo si es de la cantidad facturada');
select pg_temp.verificar(public.gd__denominacion('Harina  Integral de Soja (Glycine max) 240 bolsas de 50 kg') = 'HARINA INTEGRAL DE SOYA' and public.gd__denominacion('MANÍ-BLANCHEADO') = 'MANI BLANCHEADO', 'el nombre se compara sin acentos, puntuación, nombre científico ni presentación');

-- 2 · Parámetros: los propone cualquiera del módulo y los aprueba Gerencia -------------------------------------------------------
set local role authenticated; select pg_temp.como(:'ven');
select pg_temp.factura(:'n1', 601, jsonb_build_array(pg_temp.linea('MANI BLANCHEADO', 900, 11, 9900, jsonb_build_object('unidad', 'QUINTAL', 'producto_id', :'pr1')), pg_temp.linea('SERVICIO DE LIMPIEZA DE GRANO', 2, 50, 100, '{"clase":"servicio"}'))) as f1 \gset
select pg_temp.verificar(pg_temp.reglas(:'f1') = '1:conversion_pendiente 2:clase_por_confirmar', 'un quintal sin equivalencia queda pendiente y el servicio espera que confirmen su clase');
select public.gd_parametro_proponer(jsonb_build_object('tipo', 'unidad', 'texto', 'quintal', 'valor', 50, 'desde', '2026-01-01', 'respaldo', 'Memorándum ficticio 1')) as p1 \gset
select pg_temp.verificar(pg_temp.reglas(:'f1') like '1:conversion_pendiente%' and pg_temp.error_de(format('select public.gd_parametro_decidir(%L, ''aprobado'')', :'p1')) like '42501%', 'propuesto no rige, y Comercial no lo aprueba');
select pg_temp.verificar(pg_temp.error_de('select public.gd_parametro_proponer(''{"tipo":"unidad","texto":"quintal","valor":50}'')') like '%se respalda%' and pg_temp.error_de('select public.gd_parametro_proponer(''{"tipo":"unidad","texto":"litro","valor":0.92,"respaldo":"Ficha ficticia"}'')') like '%Faltan datos%' and pg_temp.error_de('select public.gd_parametro_proponer(''{"tipo":"precio","respaldo":"Ficha ficticia"}'')') like '%Faltan datos%', 'sin respaldo no se propone; una densidad es siempre de un producto');
select pg_temp.como(:'con'); select pg_temp.verificar(pg_temp.error_de(format('select public.gd_parametro_decidir(%L, ''aprobado'')', :'p1')) like '42501%', 'Contabilidad tampoco: aprueba Gerencia');
select pg_temp.como(:'gg'); select public.gd_parametro_decidir(:'p1', 'aprobado');
reset role;
select pg_temp.verificar(pg_temp.ren(:'f1') @> '{"factor":50,"kg":45000,"kg_por":"autorizada","kg_respaldo":"Memorándum ficticio 1","kg_fiscal":null}', 'aprobado, 900 quintales son 45.000 kg para uso operativo; la factura sigue sin kilos');
set local role authenticated;
select public.gd_parametro_proponer(jsonb_build_object('tipo', 'unidad', 'texto', 'quintal', 'producto_id', :'pr1', 'valor', 46, 'desde', '2026-06-01', 'hasta', '2026-06-30', 'respaldo', 'Memorándum ficticio 2')) as p2 \gset
select public.gd_parametro_decidir(:'p2', 'aprobado');
select public.gd_parametro_proponer(jsonb_build_object('tipo', 'unidad', 'texto', 'quintal', 'valor', 45, 'desde', '2026-05-01', 'respaldo', 'Memorándum ficticio 3')) as p3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_parametro_decidir(%L, ''aprobado'')', :'p3')) like '%Ya hay uno aprobado%' and pg_temp.error_de(format('select public.gd_parametro_decidir(%L, ''rechazado'')', :'p3')) like '%motivo%' and pg_temp.error_de(format('update public.gd_parametros set valor = 1 where id = %L', :'p1')) like '42501%', 'dos generales no rigen el mismo día, y nadie edita la tabla');
select public.gd_parametro_decidir(:'p3', 'rechazado', 'Es la misma unidad');
reset role;
select pg_temp.verificar((pg_temp.ren(:'f1') ->> 'factor')::numeric = 46, 'la del producto manda sobre la general, dentro de sus fechas');
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_parametros set valor = 1 where id = %L', :'p1')) like '55000%' and pg_temp.error_de(format('delete from public.gd_parametros where id = %L', :'p1')) is not null, 'ni el dueño de la base reescribe o borra un parámetro');
set local role authenticated; select public.gd_parametro_decidir(:'p2', 'retirado', 'Se reemplaza', '2026-06-20'); reset role;
select pg_temp.verificar((pg_temp.ren(:'f1') ->> 'factor')::numeric = 46 and (public.gd__parametro('unidad', 'quintal', :'pr1', '2026-06-25')).valor = 50, 'retirado con fecha final, sigue explicando lo de antes y deja de regir después');

-- 3 · Clases: el catálogo del ERP primero ---------------------------------------------------------------------------------------
select tipo_material::text as tm1 from public.productos where id = :'pr1' \gset
select pg_temp.verificar(pg_temp.ren(:'f1') ->> 'clase_por' = 'catalogo' and pg_temp.ren(:'f1') ->> 'clase' = case :'tm1' when 'materia_prima' then 'materia_prima' when 'subproducto' then 'subproducto' when 'merma' then 'subproducto' else 'terminado' end, 'la clase de un producto sale del catálogo del ERP');
select pg_temp.verificar(pg_temp.ren(:'f1', 2) @> '{"clase":"servicio_procesamiento","clase_por":"sugerida","kg":2000}', 'un servicio de limpieza se sugiere como procesamiento y conserva sus toneladas aparte');
set local role authenticated; select pg_temp.como(:'gg');
select public.gd_parametro_decidir(public.gd_parametro_proponer('{"tipo":"clase","texto":"Servicio de limpieza de grano","clase":"servicio_procesamiento","desde":"2026-01-01","respaldo":"Decisión ficticia de Gerencia"}'), 'aprobado');
select pg_temp.verificar(pg_temp.reglas(:'f1') = '', 'autorizada la clase, no queda nada por confirmar');

-- 4 · Corrección operativa ------------------------------------------------------------------------------------------------------
select pg_temp.como(:'otro'); reset role; select pg_temp.linea_id(:'f1') as l1 \gset
select to_jsonb(l) as antes_linea from public.gd_factura_lineas l where id = :'l1' \gset
set local role authenticated; select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_pedir(%L)', jsonb_build_object('linea_id', :'l1', 'kg', 900, 'motivo', 'Se facturó quintal y eran kilos', 'respaldo', 'Boleta ficticia'))) like '42501%', 'quien no ve el expediente no pide correcciones');
select pg_temp.como(:'ven');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_pedir(%L)', jsonb_build_object('linea_id', :'l1', 'kg', 0, 'motivo', 'Se facturó quintal y eran kilos', 'respaldo', 'Boleta ficticia'))) like '%kilos correctos%' and pg_temp.error_de(format('select public.gd_correccion_pedir(%L)', jsonb_build_object('linea_id', :'l1', 'kg', 900, 'motivo', 'error', 'respaldo', 'Boleta ficticia'))) like '%qué se escribió mal%' and pg_temp.error_de(format('select public.gd_correccion_pedir(%L)', jsonb_build_object('linea_id', :'l1', 'kg', 900, 'motivo', 'Se facturó quintal y eran kilos'))) like '%respalda%', 'sin kilos, motivo o respaldo no se pide');
select public.gd_correccion_pedir(jsonb_build_object('linea_id', :'l1', 'kg', 900, 'motivo', 'Se facturó quintal y eran kilos', 'respaldo', 'Boleta de pesaje ficticia', 'enviar', false)) as c1 \gset
select pg_temp.verificar((select estado = 'detectada' and fiscal @> '{"cantidad":900,"unidad":"QUINTAL"}' and leido ->> 'unidad' = 'QUINTAL' and solicitado_por = :'ven' from public.gd_correcciones where id = :'c1'), 'guarda por separado lo que dice la factura, lo que leyó el lector y quién la pidió');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_pedir(%L)', jsonb_build_object('linea_id', :'l1', 'kg', 800, 'motivo', 'Otra vez lo mismo', 'respaldo', 'Boleta ficticia'))) like '%ya tiene una corrección%' and pg_temp.error_de(format('select public.gd_correccion_paso(%L, 1, ''por_autorizar'')', :'c1')) like '42501%', 'una por renglón; Comercial no la revisa');
select public.gd_correccion_paso(:'c1', 1, 'por_revisar');
select pg_temp.como(:'con'); select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_paso(%L, 1, ''por_autorizar'')', :'c1')) like '40001%' and pg_temp.error_de(format('select public.gd_correccion_paso(%L, 2, ''aprobada'')', :'c1')) like '%no puede pasar%', 'exige la revisión que se tenía a la vista, y no se salta pasos');
select public.gd_correccion_paso(:'c1', 2, 'por_autorizar');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_paso(%L, 3, ''aprobada'')', :'c1')) like '42501%', 'Contabilidad la revisa y no la autoriza');
reset role; select pg_temp.verificar((pg_temp.ren(:'f1') ->> 'kg')::numeric = 41400, 'mientras no se autoriza, los informes no cambian');
set local role authenticated; select pg_temp.como(:'gg'); select public.gd_correccion_paso(:'c1', 3, 'aprobada');
reset role;
select pg_temp.verificar(pg_temp.ren(:'f1') @> '{"kg":900,"kg_por":"correccion","correccion":"aprobada","kg_respaldo":"Boleta de pesaje ficticia"}', 'autorizada por Gerencia, el renglón vale 900 kg para uso operativo');
select pg_temp.verificar((select to_jsonb(l) = :'antes_linea'::jsonb from public.gd_factura_lineas l where id = :'l1') and pg_temp.error_de(format('update public.gd_factura_lineas set cantidad = 1 where id = %L', :'l1')) is not null, 'el renglón fiscal quedó idéntico y sigue sin poder cambiarse');
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_correcciones set kg = 1 where id = %L', :'c1')) like '55000%' and pg_temp.error_de(format('delete from public.gd_correcciones where id = %L', :'c1')) is not null, 'la corrección tampoco se reescribe ni se borra');
set local role authenticated; select pg_temp.como(:'con'); select public.gd_correccion_paso(:'c1', 4, 'regularizacion_pendiente', 'Se pedirá la anulación y otra factura');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_correccion_paso(%L, 5, ''regularizada'')', :'c1')) like '%documento que prueba%' and pg_temp.error_de(format('select public.gd_correccion_paso(%L, 5, ''rechazada'', ''Me arrepentí'')', :'c1')) like '%no puede pasar%', 'la regularización fiscal se prueba con un documento');
reset role; insert into public.gd_documentos (expediente_id, tipo) values (:'n1', 'otro') returning id as d1 \gset
set local role authenticated; select public.gd_correccion_paso(:'c1', 5, 'regularizada', null, :'d1');
select pg_temp.verificar((select estado = 'regularizada' and autorizado_por = :'gg' and revisado_por = :'con' and regularizado_por = :'con' and regularizacion_id = :'d1' from public.gd_correcciones where id = :'c1'), 'queda quién revisó, quién autorizó y con qué se regularizó');
reset role; select pg_temp.verificar((select count(*) from public.gd_eventos where tabla = 'gd_correcciones' and registro_id = :'c1') = 6, 'el historial conserva el alta y los cinco pasos');

-- 5 · Ventas por clase, y el flete una sola vez -----------------------------------------------------------------------------------
set local role authenticated; select pg_temp.como(:'ven');
select pg_temp.factura(:'x1', 602, jsonb_build_array(pg_temp.linea('PRODUCTO A', 10, 100, 1000, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('PRODUCTO B', 5, 100, 500, jsonb_build_object('producto_id', :'pr2')), pg_temp.linea('PRODUCTO C', 1, 100, 100, jsonb_build_object('producto_id', :'pr2'))), '{"moneda":"USD","tipo_cambio":10,"flete_nacional":50,"flete_internacional":120,"otros_gastos":30,"total_bob":18000}', '11203') as f2 \gset
create function pg_temp.valida(p uuid) returns text language plpgsql as $$
declare d uuid := (select documento_id from public.gd_facturas where id = p);
begin if not exists (select 1 from public.gd_versiones where documento_id = d) then perform public.gd_version_registrar(d, pg_temp.archivo(d), pg_temp.sha(p::text), 10, 'application/pdf', 'original_digital', 'f.pdf', null); end if; return pg_temp.error_de(format('select public.gd_factura_validar(%L, %s)', p, pg_temp.rev(p))); end $$;
select pg_temp.verificar(pg_temp.valida(:'f1') is null and pg_temp.valida(:'f2') is null and pg_temp.error_de('select public.gd_ventas_por_clase(''2026-06-01'', ''2026-06-30'')') like '42501%', 'se validan las dos; Comercial no ve las ventas de toda la empresa');
select pg_temp.como(:'con'); select public.gd_ventas_por_clase('2026-06-01', '2026-06-30', :'pa') as v \gset
select pg_temp.verificar((select sum((x ->> 'kg_vendidos')::numeric) = 900 and sum((x ->> 'importe')::numeric) = 9900 from jsonb_array_elements(:'v'::jsonb -> 'clases') x where x ->> 'mercado' = 'nacional' and x ->> 'clase' !~ 'servicio'), 'el producto nacional suma 900 kg, los corregidos, y su importe fiscal no cambia');
select pg_temp.verificar((select x @> '{"importe":100,"kg_vendidos":null,"kg_procesados":2000}' from jsonb_array_elements(:'v'::jsonb -> 'clases') x where x ->> 'clase' = 'servicio_procesamiento'), 'el servicio suma ingreso, no volumen vendido, y lo procesado va aparte');
select pg_temp.verificar((select count(*) = 1 and bool_and(x @> '{"flete_nacional":50,"flete_internacional":120,"otros_gastos":30,"facturas":1,"moneda":"USD"}') from jsonb_array_elements(:'v'::jsonb -> 'gastos') x where x ->> 'mercado' = 'exportacion') and :'v'::jsonb ->> 'corregidos' = '1', 'con tres productos en la factura, el flete se cuenta una sola vez');

-- 6 · Alertas con rangos autorizados, y la factura contra las demás fuentes -------------------------------------------------------
select pg_temp.como(:'gg');
select public.gd_parametro_decidir(public.gd_parametro_proponer(jsonb_build_object('tipo', 'precio', 'producto_id', :'pr1', 'moneda', 'BOB', 'minimo', 20000, 'desde', '2026-01-01', 'respaldo', 'Lista ficticia de precios')), 'aprobado');
select public.gd_parametro_decidir(public.gd_parametro_proponer(jsonb_build_object('tipo', 'cantidad', 'producto_id', :'pr1', 'maximo', 8, 'desde', '2026-01-01', 'respaldo', 'Capacidad ficticia')), 'aprobado');
select public.gd_parametro_decidir(public.gd_parametro_proponer(jsonb_build_object('tipo', 'unidades', 'producto_id', :'pr1', 'texto', 'Tonelada, Kilogramo', 'desde', '2026-01-01', 'respaldo', 'Decisión ficticia')), 'aprobado');
select pg_temp.verificar(pg_temp.reglas(:'f1') = '1:precio_atipico 1:unidad_incompatible' and pg_temp.reglas(:'f2') = '1:cantidad_atipica', 'avisa del precio, la cantidad y la unidad fuera de lo autorizado; en otra moneda no compara el precio');
select pg_temp.verificar((select count(*) = 0 from public.gd_fuentes_comparar(:'x1')), 'sin pedido, empaque, despacho ni pesaje no hay con qué comparar');
reset role;
insert into public.gd_documentos (expediente_id, tipo) values (:'x1', 'lista_empaque') returning id as le1 \gset
set local role authenticated; select pg_temp.como(:'ven'); select public.gd_vincular(:'x1', 'pedido', :'pe1'); select public.gd_vincular(:'x1', 'mision', :'mi1'); select public.gd_documento_kilos(:'le1', 16000);
select pg_temp.verificar((select string_agg(fuente || ' ' || trim_scale(diferencia) || ' ' || alerta, ' · ') = 'pedido -100 true · lista_empaque 0 false · despacho 1000 true · pesaje 0 false' from public.gd_fuentes_comparar(:'x1')), 'sin tolerancia autorizada, cualquier diferencia con el pedido, el empaque, el despacho o el pesaje se avisa');
select pg_temp.verificar((select kg_neto = 16000 from public.gd_documentos where id = :'le1') and pg_temp.error_de(format('select public.gd_documento_kilos(%L, 5)', :'d1')) like '%lista de empaque%', 'el peso neto se anota solo en la lista de empaque');
select pg_temp.como(:'gg'); select public.gd_parametro_decidir(public.gd_parametro_proponer('{"tipo":"diferencia","valor":1,"desde":"2026-01-01","respaldo":"Decisión ficticia de Gerencia"}'), 'aprobado');
select pg_temp.verificar((select string_agg(fuente, ' ') filter (where alerta) = 'despacho' and min(porcentaje) filter (where fuente = 'pedido') = 0.621 from public.gd_fuentes_comparar(:'x1')), 'con el 1 % autorizado, 0,621 % ya no avisa y 6,7 % sí');

-- 7 · Permisos y vecinos ---------------------------------------------------------------------------------------------------------------
select pg_temp.como(:'alm'); select pg_temp.verificar(not exists (select 1 from public.gd_correcciones) and not exists (select 1 from public.gd_parametros) and pg_temp.error_de(format('select * from public.gd_factura_alertas(%L)', :'f1')) like '42501%' and pg_temp.error_de(format('select * from public.gd__renglon(%L)', :'f1')) like '42501%' and pg_temp.error_de('select public.gd_parametro_proponer(''{"tipo":"diferencia","valor":1,"respaldo":"Una nota"}'')') like '42501%', 'Almacén no ve ni escribe nada de esto, y las funciones internas no se llaman desde la aplicación');
select pg_temp.como(:'otro'); select pg_temp.verificar(not exists (select 1 from public.gd_correcciones) and pg_temp.error_de(format('select * from public.gd_fuentes_comparar(%L)', :'x1')) like '42501%' and pg_temp.error_de(format('select public.gd_correccion_paso(%L, 6, ''rechazada'', ''No es mía'')', :'c1')) like '42501%', 'otra cartera tampoco');
reset role;
select pg_temp.verificar(pg_temp.huella() = :'antes', 'nada de esto cambió Finanzas, inventario, pedidos ni ningún otro módulo');
rollback;
