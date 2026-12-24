-- CAIPJ-02. Datos ficticios. Qué va en ventas nacionales, qué en exportaciones, qué queda fuera y qué falta validar; las quincenas; los dos precios por separado.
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
  for t in select c.oid::regclass from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and c.relname not like 'gd\_%' and c.relname not like 'caipj\_%' and c.relname not in ('configuracion', 'configuracion_modulos', 'spatial_ref_sys') order by c.oid::regclass::text loop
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
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260814101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0, p_tipo text default '11101') returns text language plpgsql as $$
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
insert into auth.users (email) values ('gg608@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con608@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ven608@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro608@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm608@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta 608', 904) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 608', 905) returning id as pb \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 608', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 608', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno 608', 'BO', :'otro') returning id as c3 \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'c1', 'PED-608', 'Prueba', 16.1, 'confirmado', :'dest', 'FCA', '2026-07-01') returning id as pe1 \gset
insert into public.transportistas (razon_social) values ('Trans 608') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '608AAA') returning id as ve1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 608') returning id as co1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c1', :'fab', :'dest') returning id as mi1 \gset
set local session_replication_role = replica;  -- hechos ya ocurridos
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, peso_bruto_kg, tara_kg) values (:'mi1', :'tr', :'co1', :'ve1', 'en_ruta', 1, 30500, 14500) returning id as ca1 \gset
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-608', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as lo1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'lo1', 'carga', -300, -15000, :'ca1', '2026-06-15 14:00-04');
set local session_replication_role = origin;
select id as pr1 from public.productos order by nombre limit 1 \gset
select id as pr2 from public.productos order by nombre offset 1 limit 1 \gset
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.huella() as antes \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional 608', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Exportación 608', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as x1 \gset

-- Una factura con sus renglones, ya en el expediente. Devuelve su id.
create function pg_temp.factura(p_exp uuid, p_n int, p_lin jsonb, p_mas jsonb default '{}', p_tipo text default '11101') returns uuid language plpgsql as $$
declare k text := pg_temp.cuf(p_n, p_tipo => p_tipo, p_cuando => replace(coalesce(p_mas ->> 'fecha_emision', '2026-06-14'), '-', '') || '101500123'); r jsonb; t numeric := (select sum((x ->> 'importe')::numeric) from jsonb_array_elements(p_lin) x) + coalesce((p_mas ->> 'flete_nacional')::numeric, 0) + coalesce((p_mas ->> 'flete_internacional')::numeric, 0) + coalesce((p_mas ->> 'otros_gastos')::numeric, 0);
begin r := pg_temp.leida(p_exp, jsonb_build_object('numero', p_n::text, 'fecha_emision', '2026-06-14', 'moneda', 'BOB', 'total', t) || p_mas, pg_temp.lee(k, k), jsonb_build_object('lineas', p_lin));
  perform public.gd_factura_detalle((r ->> 'id')::uuid, (r ->> 'revision')::int, jsonb_build_object('lineas', p_lin) || case when p_mas ? 'total_bob' then jsonb_build_object('total_bob', p_mas -> 'total_bob') else '{}' end); return (r ->> 'id')::uuid; end $$;
create function pg_temp.ren(p_fac uuid, n int default 1) returns jsonb language sql as $$ select to_jsonb(r) from public.gd__renglon(p_fac) r where r.renglon = n $$;
create function pg_temp.linea_id(p_fac uuid, n int default 1) returns uuid language sql as $$ select id from public.gd_factura_lineas where factura_id = p_fac and activo and renglon = n $$;
create function pg_temp.reglas(p_fac uuid) returns text language sql as $$ select coalesce(string_agg(renglon || ':' || regla, ' ' order by renglon, regla collate "C"), '') from public.gd_factura_alertas(p_fac) $$;

create function pg_temp.cla(q int default null, u uuid default null) returns jsonb language sql as $$ select public.caipj_clasificacion(2026, 6, q, u) $$;
create function pg_temp.fila(p_fac uuid, n int default 1) returns jsonb language sql as $$ select x from jsonb_array_elements(pg_temp.cla() -> 'ventas') x where x ->> 'factura_id' = p_fac::text and (x ->> 'renglon')::int = n $$;
create function pg_temp.prod(j jsonb, c text) returns jsonb language sql as $$ select x from jsonb_array_elements(j -> 'productos') x where x ->> 'codigo' = c $$;
set local role authenticated; select pg_temp.como(:'ven');
-- 1 · Facturas ficticias -------------------------------------------------------------------------------------------------------------
select pg_temp.factura(:'n1', 801, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA (Glycine max) 200 BOLSAS DE 50 KG', 10, 700, 7000, '{"unidad":"TONELADA"}'), pg_temp.linea('SOYA EN GRANO', 5, 400, 2000, '{"unidad":"TONELADA"}'), pg_temp.linea('SERVICIO DE SELECCION', 5, 20, 100, '{"clase":"servicio","unidad":"TONELADA"}'), pg_temp.linea('HARINA DE SOYA', 3, 700, 2100, '{"unidad":"TONELADA"}')), '{"fecha_emision":"2026-06-15"}') as f1 \gset
select pg_temp.factura(:'n1', 802, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 4, 700, 2800, '{"unidad":"TONELADA"}')), '{"fecha_emision":"2026-06-16"}') as f2 \gset
select pg_temp.factura(:'x1', 803, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 16, 500, 8000, '{"unidad":"TONELADA"}')), '{"fecha_emision":"2026-06-30","moneda":"USD","tipo_cambio":10,"total_bob":80000}', '11103') as f3 \gset
select pg_temp.factura(:'n1', 804, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 9, 700, 6300, '{"unidad":"TONELADA"}')), '{"fecha_emision":"2026-07-01"}') as f4 \gset
select pg_temp.verificar(pg_temp.error_de('select public.caipj_clasificacion(2026, 6)') like '42501%', 'Comercial no ve la clasificación completa');
-- 2 · Qué va en cada lista -----------------------------------------------------------------------------------------------------------
select pg_temp.como(:'con'); select pg_temp.cla() as c \gset
select pg_temp.verificar((select string_agg((x ->> 'numero') || '.' || (x ->> 'renglon') || ' ' || (x ->> 'lista'), ', ' order by x ->> 'numero', x ->> 'renglon') = '801.1 nacional, 801.2 excluida, 801.3 excluida, 801.4 por_validar, 802.1 nacional, 803.1 exportacion' from jsonb_array_elements(:'c'::jsonb -> 'ventas') x), 'cada renglón en su lista: la factura 804 es de julio y la harina sin apellido la valida una persona');
select pg_temp.verificar(pg_temp.fila(:'f1', 2) ->> 'por' like '%controles de grano%' and pg_temp.fila(:'f1', 3) ->> 'por' = 'Es un servicio', 'lo que queda fuera dice por qué');
select pg_temp.verificar((pg_temp.prod(pg_temp.cla(1), 'CAIPJ-HIS') #>> '{nacional,tm}')::numeric = 10 and (pg_temp.prod(pg_temp.cla(2), 'CAIPJ-HIS') #>> '{nacional,tm}')::numeric = 4 and (pg_temp.prod(pg_temp.cla(2), 'CAIPJ-HIS') #>> '{exportacion,tm}')::numeric = 16 and (pg_temp.prod(pg_temp.cla(1), 'CAIPJ-HIS') #>> '{exportacion,tm}')::numeric = 0, 'el 15 cierra la primera quincena, el 16 abre la segunda, y lo exportado va aparte');
select pg_temp.verificar((pg_temp.prod(:'c', 'CAIPJ-ACS') #>> '{nacional,tm}')::numeric = 0 and (pg_temp.prod(:'c', 'CAIPJ-EXP') #>> '{nacional,facturas}')::int = 0 and jsonb_array_length(:'c'::jsonb -> 'productos') = 3, 'aceite y expeller salen en cero: sin movimiento');
select pg_temp.verificar((select public.caipj_clasificacion(2028, 2, 2) ->> 'hasta') = '2028-02-29' and (select public.caipj_clasificacion(2027, 2, 2) ->> 'hasta') = '2027-02-28' and (select public.caipj_clasificacion(2026, 12, 2) ->> 'hasta') = '2026-12-31' and pg_temp.error_de('select public.caipj_clasificacion(2026, 13)') is not null and pg_temp.error_de('select public.caipj_clasificacion(2026, 6, 3)') is not null, 'febrero, bisiesto y meses de 31 días');
-- 3 · Dos precios que no se mezclan ----------------------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.fila(:'f1') -> 'falta' ? 'Precio de referencia autorizado' and pg_temp.fila(:'f1') ->> 'importe_referencia' is null and pg_temp.prod(:'c', 'CAIPJ-HIS') #> '{nacional,referencia}' = 'null' and not (:'c'::jsonb ->> 'completa')::boolean, 'sin precio de referencia autorizado no hay importe de formulario ni quincena completa');
select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-06-01","hasta":"2026-06-30","moneda":"USD","valor":100,"respaldo":"Comunicado ficticio"}') as q \gset
select pg_temp.como(:'gg'); select public.caipj_decidir('precio', :'q', 'aprobado');
select pg_temp.verificar(pg_temp.fila(:'f1') @> '{"precio_fiscal":700,"precio_fiscal_tm":700,"importe_fiscal":7000,"moneda":"BOB","precio_referencia":100,"moneda_referencia":"USD","importe_referencia":1000,"respaldo_referencia":"Comunicado ficticio","tm":10}', 'conviven lo facturado, Bs 700 por tonelada, y la referencia, USD 100 por tonelada');
select pg_temp.verificar(pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') -> 'nacional' @> '{"tm":14,"facturas":2,"fiscal":{"BOB":9800},"referencia":{"USD":1400}}', 'los totales tampoco se mezclan');
select pg_temp.verificar(pg_temp.fila(:'f3') ->> 'precio_referencia' is null and not (pg_temp.fila(:'f3') -> 'falta' ? 'Precio de referencia autorizado') and pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') -> 'exportacion' @> '{"tm":16,"facturas":1}' and not (pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') -> 'exportacion' ? 'referencia'), 'la exportación no lleva precio de referencia ni entra en la lista nacional');
reset role; select pg_temp.verificar((select precio = 700 and importe = 7000 from public.gd_factura_lineas where factura_id = :'f1' and renglon = 1 and activo) and (select total = 11200 and moneda = 'BOB' from public.gd_facturas where id = :'f1'), 'la factura queda como estaba');
-- 4 · Lo pendiente y las anuladas ----------------------------------------------------------------------------------------------------
set local role authenticated; select pg_temp.verificar(pg_temp.fila(:'f1', 4) -> 'falta' ? 'Decidir si va en el informe' and pg_temp.fila(:'f2') -> 'falta' ? 'Confirmar la factura ante el SIN' and (pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') #>> '{nacional,tm_confirmadas}')::numeric = 0, 'lo dudoso y lo no confirmado se ven, y lo confirmado se suma aparte');
reset role; set local session_replication_role = replica; update public.gd_facturas set estado_sin = 'anulada' where id = :'f2'; set local session_replication_role = origin;
set local role authenticated; select pg_temp.verificar(pg_temp.fila(:'f2') @> '{"lista":"excluida","por":"Factura anulada","falta":[]}' and (pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') #>> '{nacional,tm}')::numeric = 10, 'una anulada queda a la vista y no suma');
select pg_temp.verificar(jsonb_array_length(pg_temp.cla(null, :'pb') -> 'ventas') = 0 and jsonb_array_length(pg_temp.cla(null, :'pa') -> 'ventas') = 6, 'cada planta por separado');
select pg_temp.verificar(pg_temp.error_de('select * from public.caipj__ventas(''2026-06-01'', ''2026-06-30'', null)') like '42501%', 'lo interno no se llama desde la aplicación');
reset role; select pg_temp.verificar(pg_temp.huella() = :'antes', 'nada de esto cambió Finanzas, inventario, pedidos ni ningún otro módulo');
rollback;
