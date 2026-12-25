-- CAIPJ-03. Datos ficticios. Los seis estados del precio de referencia, la discrepancia que bloquea la aprobación y los cuatro estados de las existencias.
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
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260914101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0, p_tipo text default '11101') returns text language plpgsql as $$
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
insert into auth.users (email) values ('gg609@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con609@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ven609@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro609@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm609@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta 609', 904) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 609', 905) returning id as pb \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 609', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 609', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno 609', 'BO', :'otro') returning id as c3 \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'c1', 'PED-609', 'Prueba', 16.1, 'confirmado', :'dest', 'FCA', '2026-07-01') returning id as pe1 \gset
insert into public.transportistas (razon_social) values ('Trans 609') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '609AAA') returning id as ve1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 609') returning id as co1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c1', :'fab', :'dest') returning id as mi1 \gset
set local session_replication_role = replica;  -- hechos ya ocurridos
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, peso_bruto_kg, tara_kg) values (:'mi1', :'tr', :'co1', :'ve1', 'en_ruta', 1, 30500, 14500) returning id as ca1 \gset
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-609', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as lo1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'lo1', 'carga', -300, -15000, :'ca1', '2026-06-15 14:00-04');
set local session_replication_role = origin;
select id as pr1 from public.productos order by nombre limit 1 \gset
select id as pr2 from public.productos order by nombre offset 1 limit 1 \gset
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.huella() as antes \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional 609', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Exportación 609', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as x1 \gset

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
-- Quién más es Contabilidad y Gerencia: hace falta una segunda persona para que nadie apruebe lo que validó.
create function pg_temp.pre(p jsonb default '{}') returns uuid language sql as $$ select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-06-01","hasta":"2026-06-30","moneda":"USD","valor":100}'::jsonb || p) $$;
create function pg_temp.est(p uuid) returns text language sql as $$ select estado from public.caipj_precios where id = p $$;
select pg_temp.factura(:'n1', 801, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 10, 700, 7000)), '{"fecha_emision":"2026-06-15"}') as f1 \gset
select pg_temp.factura(:'n1', 802, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 2, 100, 200)), '{"fecha_emision":"2026-06-16","moneda":"USD","tipo_cambio":10,"total_bob":2000}') as f2 \gset
select pg_temp.factura(:'x1', 803, jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 16, 500, 8000)), '{"fecha_emision":"2026-06-20","moneda":"USD","tipo_cambio":10,"total_bob":80000}', '11103') as f3 \gset

-- 1 · El precio de referencia, paso por paso -----------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de('select pg_temp.pre(''{"estado":"verbal"}'')') like '%quién lo comunicó%' and pg_temp.error_de('select pg_temp.pre()') like '%disposición%' and pg_temp.error_de('select pg_temp.pre(''{"estado":"aprobado","respaldo":"Nota ficticia"}'')') is not null, 'una instrucción verbal dice quién la dio, un respaldo dice cuál es y nadie carga un precio ya aprobado');
select pg_temp.pre('{"estado":"verbal","fuente":"Comunicación verbal ficticia del 1 de junio","documento_id":null,"respaldo":"Esto no es un documento"}') as q \gset
select pg_temp.verificar((select estado = 'verbal' and respaldo is null and fuente like 'Comunicación%' from public.caipj_precios where id = :'q'), 'la instrucción verbal queda registrada y sin respaldo: no se la hace pasar por documento');
select pg_temp.verificar(pg_temp.error_de('select pg_temp.pre(''{"estado":"historica","fuente":"Informe ficticio anterior"}'')') like '%Ya hay un precio%', 'un solo precio vivo por producto y fecha');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''respaldado'', ''Nota ficticia 1'')', :'q')) like '42501%', 'Comercial propone, no hace avanzar');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.fila(:'f1') @> '{"precio_fiscal":700,"moneda":"BOB","importe_fiscal":7000,"precio_referencia":100,"importe_referencia":1000,"estado_referencia":"verbal"}' and (pg_temp.fila(:'f1') -> 'falta')::text like '%instrucción verbal pendiente de respaldo%', 'con la instrucción verbal ya se puede comparar en un borrador, y dice que no está aprobada');
select pg_temp.verificar((pg_temp.prod(pg_temp.cla(), 'CAIPJ-HIS') #>> '{nacional,referencia_aprobada}') = 'false' and not (pg_temp.cla() ->> 'completa')::boolean and jsonb_array_length(pg_temp.cla() -> 'bloqueos') = 2, 'la quincena queda sin completar, con sus dos bloqueos a la vista');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''validado'')', :'q')) is not null and pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''respaldado'', '''')', :'q')) like '%qué documento%', 'sin documento no se valida');
select public.caipj_precio_paso(:'q', 'respaldado', 'Nota ficticia 12/2026');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''aprobado'')', :'q')) is not null, 'no se salta a Contabilidad');
select public.caipj_precio_paso(:'q', 'validado');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''aprobado'')', :'q')) like '42501%', 'Contabilidad no aprueba');
select pg_temp.como(:'gg'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''precio'', %L, ''aprobado'')', :'q')) like '%paso por paso%', 'el camino anterior, de un solo paso, quedó cerrado');
select public.caipj_precio_paso(:'q', 'aprobado');
select pg_temp.verificar((select estado = 'aprobado' and respaldo = 'Nota ficticia 12/2026' and fuente like 'Comunicación%' and num_nonnulls(respaldado_por, validado_por, decidido_por) = 3 and validado_por <> decidido_por from public.caipj_precios where id = :'q'), 'aprobado por Gerencia, con el origen verbal, el documento y quién hizo cada paso');
reset role; select pg_temp.verificar(pg_temp.error_de(format('update public.caipj_precios set valor = 1 where id = %L', :'q')) like '55000%' and pg_temp.error_de(format('update public.caipj_precios set respaldo = ''Otra nota'' where id = %L', :'q')) like '55000%' and pg_temp.error_de(format('delete from public.caipj_precios where id = %L', :'q')) is not null, 'ni el valor ni el respaldo se reescriben, y no se borra');
set local role authenticated; select pg_temp.pre('{"codigo":"CAIPJ-ACS","estado":"respaldado","respaldo":"Nota ficticia de aceite"}') as q2 \gset
select pg_temp.verificar(coalesce(pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''validado'')', :'q2')) like '42501%', pg_temp.error_de(format('select public.caipj_precio_paso(%L, ''aprobado'')', :'q2')) like '%persona distinta%'), 'una misma persona no valida y aprueba');

-- 2 · La discrepancia bloquea aunque el precio esté aprobado ---------------------------------------------------------------------------
select pg_temp.verificar((pg_temp.fila(:'f1') -> 'falta')::text like '%Resolver qué precio se declara%' and (pg_temp.fila(:'f2') -> 'falta')::text not like '%Resolver qué precio%' and (pg_temp.fila(:'f3') -> 'falta')::text not like '%precio%', 'bloquea donde la factura y la referencia no coinciden; donde coinciden, o en exportación, no');
select pg_temp.verificar(pg_temp.error_de('select public.caipj_criterio_proponer(''{"precio":"referencia","desde":"2026-06-01","hasta":"2026-12-31","respaldo":""}'')') like '%documento%' and pg_temp.error_de('select public.caipj_criterio_proponer(''{"precio":"otro","desde":"2026-06-01","hasta":"2026-12-31","respaldo":"Nota ficticia"}'')') is not null, 'se resuelve con un documento y entre dos opciones');
select public.caipj_criterio_proponer('{"precio":"referencia","desde":"2026-06-01","hasta":"2026-12-31","respaldo":"Respuesta ficticia del organismo"}') as k \gset
select pg_temp.verificar((pg_temp.fila(:'f1') -> 'falta')::text like '%Resolver qué precio%', 'propuesta no alcanza');
select pg_temp.como(:'con'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''criterio'', %L, ''aprobado'')', :'k')) like '42501%', 'la decisión es de Gerencia');
select pg_temp.como(:'gg'); select public.caipj_decidir('criterio', :'k', 'aprobado');
select pg_temp.verificar(pg_temp.fila(:'f1') @> '{"precio_que_va":"referencia","precio_fiscal":700,"importe_fiscal":7000,"estado_referencia":"aprobado"}' and (pg_temp.fila(:'f1') -> 'falta')::text not like '%precio%' and jsonb_array_length(pg_temp.cla() -> 'bloqueos') = 0, 'resuelta, el bloqueo se levanta y el precio de la factura sigue intacto');
select public.caipj_criterio_proponer('{"codigo":"CAIPJ-HIS","precio":"fiscal","desde":"2026-08-01","hasta":"2026-08-31","respaldo":"Otra respuesta ficticia"}') as k2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''criterio'', %L, ''aprobado'')', :'k2')) like '%Ya hay una decisión%', 'dos decisiones no rigen a la vez');
select public.caipj_decidir('criterio', :'k', 'retirado', 'Se retira por error ficticio');
select pg_temp.verificar((pg_temp.fila(:'f1') -> 'falta')::text like '%Resolver qué precio%', 'retirada, vuelve el bloqueo');
-- Sustituir: lo que rigió sigue explicando sus días y lo demás queda sin precio.
select public.caipj_precio_paso(:'q', 'sustituido', 'Lo reemplaza otra nota ficticia', null, '2026-06-15');
select pg_temp.verificar(pg_temp.fila(:'f1') ->> 'precio_referencia' = '100' or (pg_temp.fila(:'f1') ->> 'precio_referencia')::numeric = 100, 'un precio sustituido con fecha explica los días en que rigió');
select pg_temp.verificar(pg_temp.fila(:'f2') ->> 'precio_referencia' is null and pg_temp.fila(:'f2') -> 'falta' ? 'Precio de referencia', 'y después de esa fecha no hay precio');
reset role; select pg_temp.verificar((select precio = 700 and importe = 7000 from public.gd_factura_lineas where factura_id = :'f1' and activo) and (select total = 7000 from public.gd_facturas where id = :'f1'), 'la factura queda como estaba');

-- 3 · Existencias ----------------------------------------------------------------------------------------------------------------------
create function pg_temp.dec(p_cod text, p_tm numeric, p jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('codigo', p_cod, 'gestion', 2026, 'tm', p_tm, 'fecha', '2025-11-30', 'respaldo', 'Informe ficticio de noviembre') || p $$;
create function pg_temp.con(p_cod text, p_tm numeric, p jsonb default '{}') returns jsonb language sql as $$ select jsonb_build_object('codigo', p_cod, 'gestion', 2026, 'tm', p_tm, 'fecha', '2025-12-28', 'contado_por', 'Persona ficticia', 'respaldo', 'Planilla ficticia 1') || p $$;
set local role authenticated; select pg_temp.como(:'ven'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_declarar(pg_temp.dec(''CAIPJ-ACS'', 24, ''{"unidad_id":"%s"}''))', :'pa')) like '42501%' and not exists (select 1 from public.caipj_existencias), 'Comercial no registra existencias');
select pg_temp.como(:'con'); select public.caipj_existencia_declarar(pg_temp.dec('CAIPJ-ACS', 24, jsonb_build_object('unidad_id', :'pa'))) as e1 \gset
select public.caipj_existencia_declarar(pg_temp.dec('CAIPJ-EXP', 90, jsonb_build_object('unidad_id', :'pa'))) as e2 \gset
reset role; select pg_temp.verificar((select estado = 'declarada' from public.caipj_existencias where id = :'e1') and public.caipj__inicial('CAIPJ-ACS', :'pa', 2026) is null, 'un saldo declarado no abre la gestión: no hay saldo inicial, ni cero ni el declarado');
set local role authenticated; select pg_temp.como(:'gg'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[]'', true)', :'e1')) like '%conteo físico%', 'sin conteo no se concilia');
select pg_temp.como(:'con'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_contar(pg_temp.con(''CAIPJ-ACS'', 24, ''{"unidad_id":"%s","contado_por":""}''))', :'pa')) is not null and pg_temp.error_de(format('select public.caipj_existencia_contar(pg_temp.con(''CAIPJ-ACS'', 24, ''{"unidad_id":"%s","fecha":"2026-01-02"}''))', :'pa')) is not null, 'el conteo dice quién contó y es anterior a la gestión que se abre');
select public.caipj_existencia_contar(pg_temp.con('CAIPJ-ACS', 20, jsonb_build_object('unidad_id', :'pa')));
select public.caipj_existencia_contar(pg_temp.con('CAIPJ-EXP', 90, jsonb_build_object('unidad_id', :'pa')));
select public.caipj_existencia_contar(pg_temp.con('GRANO', 300, jsonb_build_object('unidad_id', :'pa'))) as e3 \gset
select pg_temp.verificar((select string_agg(codigo || ' ' || estado, ', ' order by codigo) from public.caipj_existencias) = 'CAIPJ-ACS diferencia, CAIPJ-EXP verificada, GRANO verificada', 'si lo contado no es lo declarado queda la diferencia pendiente; el grano se cuenta sin declaración previa');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[]'', true)', :'e2')) like '42501%', 'Contabilidad cuenta y Gerencia concilia');
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[]'', true)', :'e1')) like '%Explique la diferencia%' and pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[]'', false)', :'e2')) like '%confirme que no hubo%', 'la diferencia se explica, y la falta de movimientos se confirma');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[{"fecha":"2025-12-27","concepto":"Venta","tm":-1,"respaldo":"Factura ficticia"}]'', false)', :'e2')) like '%entre el conteo%' and pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[{"fecha":"2025-12-29","concepto":"Venta","tm":-91,"respaldo":"Factura ficticia"}]'', false)', :'e2')) like '%negativo%', 'los movimientos van del conteo al 31 de diciembre y no dejan saldo negativo');
select pg_temp.verificar(public.caipj_existencia_conciliar(:'e1', '[{"fecha":"2025-12-29","concepto":"Producción","tm":5,"respaldo":"Parte ficticio 7"},{"fecha":"2025-12-31","concepto":"Venta","tm":-3,"respaldo":"Factura ficticia 9"}]', false, 'Merma ficticia no registrada') = 22, 'el saldo conciliado es lo contado más los movimientos hasta el cierre: 20 + 5 - 3');
reset role; select pg_temp.verificar(public.caipj__inicial('CAIPJ-ACS', :'pa', 2026) = 22 and public.caipj__inicial('CAIPJ-ACS', :'pb', 2026) is null and public.caipj__inicial('CAIPJ-EXP', :'pa', 2026) is null, 'solo el conciliado abre la gestión, y solo en su planta');
select pg_temp.verificar((select declarada_tm = 24 and fisica_tm = 20 and conciliada_tm = 22 and jsonb_array_length(movimientos) = 2 from public.caipj_existencias where id = :'e1') and pg_temp.error_de(format('update public.caipj_existencias set conciliada_tm = 1 where id = %L', :'e1')) like '55000%' and pg_temp.error_de(format('update public.caipj_existencias set declarada_tm = 1 where id = %L', :'e2')) like '55000%', 'los tres valores se conservan y no se reescriben');
set local role authenticated; select pg_temp.como(:'gg');
select public.caipj_existencia_contar(pg_temp.con('CAIPJ-HIS', 50, jsonb_build_object('unidad_id', :'pa', 'gestion', extract(year from now())::int + 2, 'fecha', current_date - 1))) as e4 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_existencia_conciliar(%L, ''[]'', true)', :'e4')) like '%31 de diciembre%', 'antes del cierre del año no se concilia');
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj__inicial(''GRANO'', %L, 2026)', :'pa')) like '42501%', 'lo interno no se llama desde la aplicación');
reset role; select pg_temp.verificar(pg_temp.huella() = :'antes', 'nada de esto cambió Finanzas, inventario, pedidos ni ningún otro módulo');
rollback;
