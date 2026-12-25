-- CAIPJ-01. Datos ficticios. Los tres productos, sus correspondencias con el ERP y con los nombres de factura, los precios de referencia con vigencia y
-- respaldo, quién propone y quién aprueba, y que nada cambie en otros módulos.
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
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260714101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0, p_tipo text default '11101') returns text language plpgsql as $$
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
insert into auth.users (email) values ('gg607@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con607@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ven607@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro607@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm607@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta 607', 904) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 607', 905) returning id as pb \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 607', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 607', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno 607', 'BO', :'otro') returning id as c3 \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'c1', 'PED-607', 'Prueba', 16.1, 'confirmado', :'dest', 'FCA', '2026-07-01') returning id as pe1 \gset
insert into public.transportistas (razon_social) values ('Trans 607') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '607AAA') returning id as ve1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 607') returning id as co1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'c1', :'fab', :'dest') returning id as mi1 \gset
set local session_replication_role = replica;  -- hechos ya ocurridos
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, peso_bruto_kg, tara_kg) values (:'mi1', :'tr', :'co1', :'ve1', 'en_ruta', 1, 30500, 14500) returning id as ca1 \gset
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-607', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as lo1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'lo1', 'carga', -300, -15000, :'ca1', '2026-06-15 14:00-04');
set local session_replication_role = origin;
select id as pr1 from public.productos order by nombre limit 1 \gset
select id as pr2 from public.productos order by nombre offset 1 limit 1 \gset
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.huella() as antes \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional 607', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Exportación 607', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as x1 \gset

create function pg_temp.es(p_texto text, p_prod uuid default null, p_clase text default null) returns text language sql as $$ select situacion || '/' || coalesce(codigo, '') from public.caipj__identificar(p_texto, p_prod, p_clase) $$;
reset role;

-- 1 · Tres productos y ninguno más ------------------------------------------------------------------------------------------------
select pg_temp.verificar((select string_agg(codigo || ' ' || sigla, ', ' order by orden) = 'CAIPJ-HIS HIS, CAIPJ-ACS ACS, CAIPJ-EXP HES' from public.caipj_productos) and pg_temp.error_de($q$insert into public.caipj_productos values ('CAIPJ-MAN', 'Maní', 'M', '0', 4)$q$) is not null and pg_temp.error_de($q$update public.caipj_productos set nombre = 'x'$q$) is not null, 'el informe lleva tres productos, y la lista no se cambia');

-- 2 · Cómo se reconocen los nombres -------------------------------------------------------------------------------------------------
select pg_temp.verificar((select bool_and(pg_temp.es(t) = 'incluido/CAIPJ-HIS') from unnest(array['Harina integral de soja', 'HARINA INTEGRAL DE SOYA (GLYCINE MAX) 240 BOLSAS DE 50 KG', 'Harina de soya integral extrusada', 'Harina integral extrusada de soya', 'HIS', 'HIS-EXT']) t) and (select bool_and(pg_temp.es(t) = 'incluido/CAIPJ-ACS') from unnest(array['Aceite crudo de soja', 'ACEITE DE SOYA']) t) and (select bool_and(pg_temp.es(t) = 'incluido/CAIPJ-EXP') from unnest(array['Expeller de soja', 'Expeller de soya por prensado mecánico']) t), 'los nombres que autorizó Gerencia se reconocen, con «soya» o «soja» y con su presentación');
select pg_temp.verificar((select bool_and(pg_temp.es(t) = 'por_validar/') from unnest(array['Harina de soya', 'Harina integral', 'Aceite refinado de soya', 'Expeller', 'Torta de soya', 'Harina integral de soya fina', 'Aceite crudo', 'Cascarilla de soya']) t), 'lo que podría ser uno de los tres lo valida una persona');
select pg_temp.verificar((select bool_and(pg_temp.es(t) = 'excluido/') from unnest(array['Soya en grano', 'Maní blancheado', 'Aceite de maní', 'Expeller de maní', 'Harina de maíz', 'Poroto mungo', 'Sésamo', 'Descarte de maní']) t) and pg_temp.es('Harina integral de soya', null, 'servicio_procesamiento') = 'excluido/' and (select por like '%controles de grano%' from public.caipj__identificar('Soya en grano', null)), 'grano, maní, otros productos y servicios quedan fuera, con su motivo');

-- 3 · Enlazar con el catálogo del ERP -------------------------------------------------------------------------------------------------
set local role authenticated; select pg_temp.como(:'ven');
select public.caipj_correspondencia_proponer(jsonb_build_object('producto_id', :'pr1', 'codigo', 'CAIPJ-HIS', 'respaldo', 'Ficha técnica ficticia')) as e1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''correspondencia'', %L, ''aprobado'')', :'e1')) like '42501%' and pg_temp.error_de($q$select public.caipj_correspondencia_proponer('{"texto":"Maní","codigo":"CAIPJ-MAN","respaldo":"Una nota"}')$q$) like '%solo lleva%' and pg_temp.error_de($q$select public.caipj_correspondencia_proponer('{"codigo":"CAIPJ-HIS","respaldo":"Una nota"}')$q$) like '%uno de los dos%' and pg_temp.error_de($q$select public.caipj_correspondencia_proponer('{"texto":"Harina X","codigo":"CAIPJ-HIS"}')$q$) like '%respalda%', 'Comercial propone y no aprueba; no hay un cuarto producto ni enlaces sin respaldo');
reset role; select pg_temp.verificar(pg_temp.es('Un nombre cualquiera', :'pr1') = 'excluido/', 'propuesto, todavía no rige');
set local role authenticated; select pg_temp.como(:'con'); select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''correspondencia'', %L, ''aprobado'')', :'e1')) like '42501%', 'Contabilidad tampoco aprueba');
select pg_temp.como(:'gg'); select public.caipj_decidir('correspondencia', :'e1', 'aprobado');
reset role; select pg_temp.verificar(pg_temp.es('Un nombre cualquiera', :'pr1') = 'incluido/CAIPJ-HIS' and pg_temp.es('Aceite de soya', :'pr1') = 'por_validar/' and pg_temp.es('Harina integral de soya', :'pr1') = 'incluido/CAIPJ-HIS', 'manda el producto del ERP; si el nombre de la factura dice otro de los tres, no se elige');
set local role authenticated; select public.caipj_correspondencia_proponer(jsonb_build_object('producto_id', :'pr1', 'codigo', 'CAIPJ-ACS', 'respaldo', 'Ficha técnica ficticia')) as e2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''correspondencia'', %L, ''aprobado'')', :'e2')) like '%Ya hay una correspondencia%', 'un producto del ERP corresponde a uno solo');
select public.caipj_decidir('correspondencia', public.caipj_correspondencia_proponer('{"texto":"Harina de soya fina","respaldo":"Decisión ficticia: viene de otro proceso"}'), 'aprobado');
reset role; select pg_temp.verificar(pg_temp.es('Harina de soja fina') = 'excluido/', 'Gerencia puede decidir que un nombre dudoso queda fuera');

-- 4 · Precios de referencia -----------------------------------------------------------------------------------------------------------
select pg_temp.verificar(not exists (select 1 from public.caipj_precios) and not exists (select 1 from public.caipj__precio('CAIPJ-HIS', '2026-06-20')), 'el sistema no trae ningún precio escrito');
set local role authenticated; select pg_temp.como(:'con');
select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-06-01","hasta":"2026-06-30","moneda":"USD","valor":500,"respaldo":"Comunicado ficticio 1"}') as q1 \gset
select pg_temp.verificar(pg_temp.error_de($q$select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-06-01","hasta":"2026-06-30","moneda":"USD","valor":500}')$q$) like '%Ministerio%' and pg_temp.error_de($q$select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-12-16","hasta":"2027-01-15","moneda":"USD","valor":500,"respaldo":"Comunicado ficticio"}')$q$) like '%misma gestión%' and pg_temp.error_de($q$select public.caipj_precio_proponer('{"codigo":"SOYA","desde":"2026-06-01","hasta":"2026-06-30","moneda":"USD","valor":500,"respaldo":"Comunicado ficticio"}')$q$) like '%Revise%', 'exige respaldo, un producto del informe y una vigencia dentro de la gestión');
reset role; select pg_temp.verificar(not exists (select 1 from public.caipj__precio('CAIPJ-HIS', '2026-06-20')), 'sin aprobar no rige');
set local role authenticated; select pg_temp.como(:'gg'); select public.caipj_decidir('precio', :'q1', 'aprobado');
select public.caipj_precio_proponer('{"codigo":"CAIPJ-HIS","desde":"2026-06-16","hasta":"2026-07-15","moneda":"USD","unidad":"KG","valor":0.51,"respaldo":"Comunicado ficticio 2"}') as q2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.caipj_decidir(''precio'', %L, ''aprobado'')', :'q2')) like '%Ya hay un precio%', 'dos precios no rigen el mismo día');
select public.caipj_decidir('precio', :'q1', 'retirado', 'Cambió desde la segunda quincena', '2026-06-15'); select public.caipj_decidir('precio', :'q2', 'aprobado');
reset role; select pg_temp.verificar((select valor_tm = 500 and precio_id = :'q1' from public.caipj__precio('CAIPJ-HIS', '2026-06-15')) and (select valor_tm = 510 and moneda = 'USD' from public.caipj__precio('CAIPJ-HIS', '2026-06-16')) and not exists (select 1 from public.caipj__precio('CAIPJ-HIS', '2026-05-31')) and not exists (select 1 from public.caipj__precio('CAIPJ-ACS', '2026-06-16')) and not exists (select 1 from public.caipj__precio('CAIPJ-HIS', '2026-06-16', 'exportacion')), 'cada día con el suyo: el anterior se conserva, y ninguno pasa a otro producto, fecha u operación');
select pg_temp.verificar(pg_temp.error_de(format('update public.caipj_precios set valor = 1 where id = %L', :'q2')) like '55000%' and pg_temp.error_de(format('update public.caipj_precios set hasta = ''2026-12-31'' where id = %L', :'q2')) like '55000%' and pg_temp.error_de(format('delete from public.caipj_precios where id = %L', :'q1')) is not null, 'un precio aprobado no se reescribe, no se alarga ni se borra');
set local role authenticated; select public.caipj_decidir('precio', :'q2', 'retirado', 'Se cargó por error'); reset role;
select pg_temp.verificar(not exists (select 1 from public.caipj__precio('CAIPJ-HIS', '2026-06-20')) and (select count(*) = 6 from public.gd_eventos where tabla = 'caipj_precios' and registro_id in (:'q1', :'q2')), 'el que nunca debió regir deja de usarse, y todo queda en el historial');

-- 5 · Permisos y vecinos ----------------------------------------------------------------------------------------------------------------
set local role authenticated; select pg_temp.como(:'alm'); select pg_temp.verificar(not exists (select 1 from public.caipj_productos) and not exists (select 1 from public.caipj_precios) and pg_temp.error_de($q$select public.caipj_precio_proponer('{}')$q$) like '42501%' and pg_temp.error_de($q$select * from public.caipj__precio('CAIPJ-HIS', current_date)$q$) like '42501%', 'Almacén no ve el catálogo, y lo interno no se llama desde la aplicación');
reset role; select pg_temp.verificar(pg_temp.huella() = :'antes', 'nada de esto cambió Finanzas, inventario, pedidos ni ningún otro módulo');
rollback;
