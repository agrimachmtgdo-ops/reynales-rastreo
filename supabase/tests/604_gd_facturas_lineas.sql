-- Gestión documental · GD-03. Datos ficticios. Comparación de lecturas (QR, texto y OCR), duplicados por CUF, detalle de la factura (importes,
-- productos, cantidades, unidades y moneda), nacional y exportación siempre separadas, permisos, historial, y que nada cambie en otros módulos.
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
insert into auth.users (email) values ('gg604@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con604@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ven604@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro604@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('alm604@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta 604', 904) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 604', 905) returning id as pb \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 604', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 604', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Ajeno 604', 'BO', :'otro') returning id as c3 \gset
select id as pr1 from public.productos order by nombre limit 1 \gset
select id as pr2 from public.productos order by nombre offset 1 limit 1 \gset
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.huella() as antes \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional 604', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Exportación 604', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as x1 \gset

-- 1 · Clase de factura según el CUF -------------------------------------------------------------------------------------------
reset role;
select pg_temp.verificar(public.gd__cuf_clase(public.gd__cuf_leer('8727F63A15F8976591FDDE5B387C5D015A29E06A1A19E23EF34124CD') ->> 'base') = '{"sector":1,"tipo_factura":1}', 'ejemplo oficial del SIN: compra y venta, con derecho a crédito fiscal');
select pg_temp.verificar(public.gd__cuf_clase(public.gd__cuf_leer(pg_temp.cuf(74, p_tipo => '11203')) ->> 'base') = '{"sector":3,"tipo_factura":2}' and public.gd__cuf_clase('ZZ') is null and public.gd__cuf_clase(null) is null, 'comercial de exportación, sin derecho a crédito fiscal; lo ilegible no se clasifica');

-- 2 · Comparar lecturas -------------------------------------------------------------------------------------------------------
select pg_temp.cuf(501) as k1 \gset
select pg_temp.cuf(502) as k2 \gset
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1', :'k1')) = jsonb_build_object('estado', 'coinciden', 'cuf', :'k1') and public.gd__lecturas_comparar(pg_temp.lee(:'k1', lower(:'k1'))) ->> 'estado' = 'coinciden', 'QR y texto iguales, aunque uno venga en minúsculas: coinciden');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1')) ->> 'estado' = 'solo_qr' and public.gd__lecturas_comparar(pg_temp.lee(null, :'k1')) ->> 'estado' = 'solo_texto' and public.gd__lecturas_comparar(pg_temp.lee(null, null, :'k1')) ->> 'estado' = 'solo_ocr' and public.gd__lecturas_comparar('[]') ->> 'estado' = 'ninguna', 'con una sola lectura se dice cuál; sin ninguna, también');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1', :'k2')) @> jsonb_build_object('estado', 'distintas', 'cuf', null, 'qr', :'k1', 'texto', :'k2') and public.gd__lecturas_comparar(pg_temp.lee(:'k1', left(:'k1', 50))) ->> 'estado' = 'distintas', 'si el QR y el texto difieren, aunque sea por un trozo, no se elige ninguno');
-- El verificador del CUF no cubre su final: un carácter perdido o cambiado ahí se descifra igual. Se prueba recortado en cada posición.
select length(:'k1') as largo \gset
select pg_temp.verificar((select bool_and(r ->> 'estado' in ('incompleto', 'ninguna') and (r ->> 'cuf' is null or not public.gd__cuf_integro(r ->> 'cuf'))) and count(*) filter (where r ->> 'estado' = 'incompleto') = 14 from generate_series(1, :largo - 1) n, public.gd__lecturas_comparar(pg_temp.lee(left(:'k1', n), left(:'k1', n))) r), 'recortado en cualquiera de sus posiciones nunca es íntegro, aunque el QR y el texto traigan el mismo recorte');
select pg_temp.verificar((select bool_and(r ->> 'estado' = 'distintas' and r ->> 'cuf' is null) from generate_series(:largo - 14, :largo) n, lateral (select overlay(:'k1' placing case substr(:'k1', n, 1) when '0' then '1' else '0' end from n) as malo) m, public.gd__lecturas_comparar(pg_temp.lee(:'k1', malo)) r), 'cambiar cualquiera de los 15 últimos caracteres: el QR y el texto no coinciden y no se elige ninguno');
select pg_temp.verificar((select bool_and(public.gd__cuf_leer(overlay(:'k1' placing case substr(:'k1', n, 1) when '0' then '1' else '0' end from n)) ->> 'base' is distinct from public.gd__cuf_leer(:'k1') ->> 'base') from generate_series(1, :largo - 15) n), 'cambiar cualquiera de los anteriores nunca da la misma factura');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1', left(:'k1', :largo - 1))) @> '{"estado":"distintas","solo_final":true,"cuf":null}' and public.gd__lecturas_comparar(pg_temp.lee(left(:'k1', :largo - 1))) ->> 'estado' = 'incompleto' and public.gd__lecturas_comparar(pg_temp.lee(:'k1' || 'A', :'k1' || 'A')) ->> 'estado' = 'incompleto', 'si falta o sobra un carácter en una sola lectura, se dice que es la misma factura con otro final');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1', null, left(:'k1', :largo - 1) || '7')) = jsonb_build_object('estado', 'solo_qr', 'cuf', :'k1') and public.gd__lecturas_comparar(pg_temp.lee(:'k1', null, :'k1')) ->> 'estado' = 'coinciden' and public.gd__lecturas_comparar(pg_temp.lee(left(:'k1', :largo - 1), null, :'k1')) ->> 'estado' = 'distintas' and public.gd__lecturas_comparar(pg_temp.lee(left(:'k1', :largo - 1), null, 'ILEGIBLE')) ->> 'estado' = 'incompleto', 'el OCR confirma si es idéntico; si confunde una letra del final no cuenta, y ante un QR incompleto sí discute');
select pg_temp.verificar(public.gd__lecturas_comparar(jsonb_build_array(jsonb_build_object('metodo', 'qr', 'cuf', :'k1', 'nit', '1000000600', 'numero', '0501'))) ->> 'estado' = 'solo_qr' and public.gd__lecturas_comparar(jsonb_build_array(jsonb_build_object('metodo', 'qr', 'cuf', :'k1', 'nit', '1000000601', 'numero', '501'))) ->> 'estado' = 'qr_contradice' and public.gd__lecturas_comparar(jsonb_build_array(jsonb_build_object('metodo', 'qr', 'cuf', :'k1', 'nit', '1000000600', 'numero', '502'), jsonb_build_object('metodo', 'texto', 'cuf', :'k1'))) @> '{"estado":"qr_contradice","cuf":null}', 'un QR cuyo NIT o número no son los de su CUF no se acepta');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(null, :'k1') || pg_temp.lee(null, :'k2')) ->> 'estado' = 'varias' and public.gd__lecturas_comparar(pg_temp.lee(:'k1', :'k1') || pg_temp.lee(null, :'k2')) ->> 'estado' = 'varias' and public.gd__lecturas_comparar(pg_temp.lee(null, :'k1') || pg_temp.lee(null, left(:'k1', :largo - 2))) @> '{"estado":"distintas","solo_final":true}', 'dos facturas en el texto: varias, aunque el QR sea de una; la misma con dos finales no se elige');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1', null, overlay(:'k1' placing case substr(:'k1', 12, 1) when 'B' then '8' else 'B' end from 12))) ->> 'estado' = 'solo_qr' and public.gd__lecturas_comparar(pg_temp.lee(null, null, 'XYZ')) ->> 'estado' = 'ninguna' and public.gd__lecturas_comparar(pg_temp.lee(:'k1', null, :'k2')) ->> 'estado' = 'distintas', 'un OCR que no se descifra no cuenta como lectura; uno que se descifra y difiere, sí');
select pg_temp.verificar(public.gd__lecturas_comparar(pg_temp.lee(:'k1') || pg_temp.lee(:'k2')) ->> 'estado' = 'varias', 'un archivo con QR de dos facturas no se resuelve solo');

-- 3 · Registrar con sus lecturas ----------------------------------------------------------------------------------------------
select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.verificar((select r @> '{"estado":"coinciden","mercado":"nacional","mercado_expediente":"nacional"}' and r #>> '{lectura,numero}' = '501' and r #>> '{lectura,nit}' = '1000000600' and not r ? 'repetida' from public.gd_factura_comprobar(:'n1', pg_temp.lee(:'k1', :'k1')) r), 'antes de registrar dice qué factura es, de qué mercado y que es nueva');
select pg_temp.leida(:'n1', jsonb_build_object('cuf', :'k1', 'numero', '501', 'moneda', 'BOB', 'total', 12000), pg_temp.lee(:'k1', :'k1')) as r1 \gset
select :'r1'::jsonb ->> 'id' as f1 \gset
select pg_temp.verificar((select etapa = 'registrada' and cuf = :'k1' and sector = 1 from public.gd_facturas where id = :'f1') and pg_temp.abiertas(:'f1') = '', 'dos lecturas iguales: registrada con su CUF comprobado y sin observaciones');
select pg_temp.verificar((select r #>> '{repetida,visible}' = 'true' and r #>> '{repetida,id}' = :'f1' from public.gd_factura_comprobar(:'n1', pg_temp.lee(null, :'k1')) r) and (select (r ->> 'repetida')::boolean and r ->> 'id' = :'f1' from pg_temp.leida(:'n1', jsonb_build_object('numero', '501'), pg_temp.lee(:'k1')) r), 'la misma factura leída otra vez se reconoce antes y al registrar, y no crea otra');
select pg_temp.verificar((select array_agg(r #>> '{repetida,identica}' order by n) = '{true,false,false,false}' and bool_and(r #>> '{repetida,id}' = :'f1') from unnest(array[pg_temp.lee(:'k1', :'k1'), pg_temp.lee(left(:'k1', -1) || case right(:'k1', 1) when '7' then '8' else '7' end), pg_temp.lee(left(:'k1', -1)), pg_temp.lee(:'k1', left(:'k1', -1))]) with ordinality l(x, n), lateral (select public.gd_factura_comprobar(:'n1', l.x) as r) z), 'solo el CUF completo e idéntico es la misma factura; con otro final, recortado o con una discrepancia, es una posible coincidencia');
select pg_temp.leida(:'n1', jsonb_build_object('cuf', :'k2', 'numero', '502', 'moneda', 'BOB', 'total', 100), pg_temp.lee(:'k2')) ->> 'id' as f2 \gset
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'f2') = 'registrada' and pg_temp.abiertas(:'f2') = 'cuf_sin_contrastar/bloquea', 'solo QR (firmada y escaneada): se registra, pero sin segunda lectura su CUF bloquea la validación');
select pg_temp.cuf(503) as k3 \gset
select pg_temp.cuf(504) as k4 \gset
select pg_temp.leida(:'n1', jsonb_build_object('cuf', :'k3', 'numero', '503', 'moneda', 'BOB', 'total', 100), pg_temp.lee(:'k3', :'k4')) ->> 'id' as f3 \gset
select pg_temp.verificar((select etapa = 'provisional' and cuf is null from public.gd_facturas where id = :'f3') and pg_temp.abiertas(:'f3') = 'factura_sin_cuf/critica lecturas_distintas/critica', 'QR y texto distintos: provisional aunque la persona elija uno, con los dos valores a la vista');
select pg_temp.verificar((select (r ->> 'repetida')::boolean and r ->> 'id' = :'f1' from pg_temp.leida(:'n1', jsonb_build_object('numero', '501'), pg_temp.lee(:'k1', :'k4')) r), 'si uno de los dos valores es de una factura que ya está, es esa: no se crea otra');
select pg_temp.cuf(505) as k5 \gset
select pg_temp.leida(:'n1', jsonb_build_object('cuf', :'k5', 'numero', '505', 'moneda', 'BOB', 'total', 100), '[]') ->> 'id' as f5 \gset
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'f5') = 'registrada' and pg_temp.abiertas(:'f5') = 'cuf_sin_contrastar/bloquea', 'sin lectura, el CUF escrito a mano pasa el algoritmo, pero bloquea hasta compararlo con el original');
select pg_temp.leida(:'n1', jsonb_build_object('cuf', pg_temp.cuf(507), 'numero', '507', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(506))) ->> 'id' as f6 \gset
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'f6') = 'provisional' and pg_temp.abiertas(:'f6') like '%lecturas_distintas/critica%', 'escribir un CUF distinto del que se lee en el archivo no lo impone: queda provisional');
select pg_temp.leida(:'n1', jsonb_build_object('numero', '508', 'moneda', 'BOB', 'total', 100), '[]') ->> 'id' as f8 \gset
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'f8') = 'provisional' and pg_temp.abiertas(:'f8') = 'factura_sin_cuf/critica', 'sin CUF sigue provisional');
reset role;
select pg_temp.verificar((select count(*) = 2 and bool_and(detalle ->> 'resultado' = 'coinciden' and detalle ->> 'motor' = 'prueba 1' and length(detalle ->> 'archivo') = 64) and array_agg(detalle ->> 'metodo' order by detalle ->> 'metodo') = '{qr,texto}' from public.gd_eventos where factura_id = :'f1' and tipo = 'extraccion' and detalle ->> 'resultado' = 'coinciden'), 'cada lectura queda en la bitácora: método, motor, página, valor y huella del archivo');
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_eventos set detalle = ''{}'' where factura_id = %L', :'f1')) is not null, 'y no se puede alterar');
-- Integridad del CUF y duplicados, ya registrando.
select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.cuf(510) as k10 \gset
select pg_temp.leida(:'n1', jsonb_build_object('numero', '510', 'moneda', 'BOB', 'total', 100), pg_temp.lee(left(:'k10', -1), left(:'k10', -1))) as r10 \gset
select :'r10'::jsonb ->> 'id' as f10 \gset
select pg_temp.verificar(pg_temp.abiertas(:'f10') = 'cuf_largo_inusual/bloquea' and (:'r10'::jsonb ->> 'por_contrastar')::boolean, 'un CUF recortado igual en el QR y en el texto se registra, pero bloquea la validación');
select pg_temp.verificar((select (r ->> 'repetida')::boolean and r ->> 'id' = :'f10' from pg_temp.leida(:'n1', jsonb_build_object('numero', '510', 'moneda', 'BOB', 'total', 100), pg_temp.lee(:'k10', :'k10')) r) and pg_temp.abiertas(:'f10') = 'cuf_final_distinto/bloquea cuf_largo_inusual/bloquea', 'cuando llega el CUF completo no se crea otra factura: queda dicho en la que ya está');
select public.gd_factura_rectificar(:'f10', pg_temp.rev(:'f10'), jsonb_build_object('cuf', :'k10'), 'Se completa el CUF con el original');
select pg_temp.verificar((select cuf from public.gd_facturas where id = :'f10') = :'k10' and pg_temp.abiertas(:'f10') = 'cuf_sin_contrastar/bloquea', 'al completarlo a mano se cierran esas dos y queda pendiente de contrastar');
select pg_temp.verificar((select (r ->> 'repetida')::boolean and r ->> 'id' = :'f1' from pg_temp.leida(:'n1', jsonb_build_object('numero', '501', 'total', 12000), pg_temp.lee(left(:'k1', -1) || '7')) r) and pg_temp.abiertas(:'f1') = 'cuf_final_distinto/bloquea', 'la misma factura con el último carácter cambiado no se duplica: se avisa en la registrada');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_observacion_resolver((select id from public.gd_observaciones where factura_id = :'f1' and estado = 'abierta'), 'resuelta', 'El original dice lo registrado');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.leida(:'n1', jsonb_build_object('numero', '511', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(511), left(pg_temp.cuf(511), -1))) ->> 'id' as f11 \gset
select pg_temp.verificar((select etapa = 'provisional' and cuf is null from public.gd_facturas where id = :'f11') and exists (select 1 from public.gd_observaciones where factura_id = :'f11' and regla = 'lecturas_distintas' and gravedad = 'critica' and detalle like '%recortada o alterada%'), 'QR completo y texto recortado: provisional, y dice que solo cambia el final');
select pg_temp.leida(:'n1', jsonb_build_object('numero', '512', 'moneda', 'BOB', 'total', 100), jsonb_build_array(jsonb_build_object('metodo', 'qr', 'cuf', pg_temp.cuf(512), 'nit', '1000000600', 'numero', '999'))) ->> 'id' as f12 \gset
select pg_temp.verificar((select etapa = 'provisional' and cuf is null from public.gd_facturas where id = :'f12') and exists (select 1 from public.gd_observaciones where factura_id = :'f12' and detalle like 'El QR se contradice%'), 'un QR que se contradice deja la factura provisional');
select pg_temp.leida(:'n1', '{"numero":"513","moneda":"BOB","total":100}', '[]', jsonb_build_object('sha256', pg_temp.sha('archivo 513'))) ->> 'id' as f13 \gset
select pg_temp.verificar((select (r ->> 'repetida')::boolean and r ->> 'id' = :'f13' from pg_temp.leida(:'n1', '{"numero":"999"}', '[]', jsonb_build_object('sha256', pg_temp.sha('archivo 513'))) r), 'el mismo archivo sin CUF legible tampoco se registra dos veces');
select pg_temp.leida(:'n1', jsonb_build_object('numero', '514', 'emisor_nit', '1000000999', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(514), pg_temp.cuf(514))) ->> 'id' as f14 \gset
select pg_temp.verificar((select etapa from public.gd_facturas where id = :'f14') = 'provisional' and (select (r ->> 'repetida')::boolean and r ->> 'id' = :'f14' from pg_temp.leida(:'n1', jsonb_build_object('numero', '514'), pg_temp.lee(pg_temp.cuf(514))) r) and (select r #>> '{repetida,id}' = :'f14' from public.gd_factura_comprobar(:'n1', pg_temp.lee(left(pg_temp.cuf(514), -1))) r), 'una provisional que ya leyó ese CUF también cuenta: se corrige esa, no se crea otra');
-- Lectura parcial.
select pg_temp.leida(:'n1', jsonb_build_object('numero', '515', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(515), pg_temp.cuf(515)), '{"paginas":4,"detalle":[{"n":1,"clase":"texto"},{"n":2,"clase":"escaneada"},{"n":3,"clase":"en_blanco"},{"n":4,"clase":"omitida"}]}') as r15 \gset
select :'r15'::jsonb ->> 'id' as f15 \gset
select pg_temp.verificar((:'r15'::jsonb ->> 'parcial')::boolean and pg_temp.abiertas(:'f15') = 'lectura_parcial/bloquea' and exists (select 1 from public.gd_observaciones where factura_id = :'f15' and detalle like '%4 páginas y no se pudo leer la 4.%'), 'si una página no se leyó, la lectura es parcial, dice cuál y bloquea la validación');
select pg_temp.leida(:'n1', jsonb_build_object('numero', '516', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(516), pg_temp.cuf(516)), '{"paginas":3,"detalle":[{"n":1,"clase":"texto"}]}') ->> 'id' as f16 \gset
select pg_temp.leida(:'n1', jsonb_build_object('numero', '517', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(517), pg_temp.cuf(517)), '{"paginas":3,"detalle":[{"n":1,"clase":"texto"},{"n":2,"clase":"escaneada"},{"n":3,"clase":"en_blanco"}]}') ->> 'id' as f17 \gset
select pg_temp.verificar(pg_temp.abiertas(:'f16') = 'lectura_parcial/bloquea' and pg_temp.abiertas(:'f17') = '' and pg_temp.error_de(format('select pg_temp.leida(%L, ''{"numero":"518"}'', ''[]'', ''{"paginas":null}'')', :'n1')) like '%cuántas páginas%', 'la página que la pantalla calla también falta; las en blanco no; y sin decir cuántas son no se registra');
reset role;
select pg_temp.verificar((select detalle -> 'sin_leer' = '[4]' and (detalle ->> 'paginas')::int = 4 from public.gd_eventos where factura_id = :'f15' and tipo = 'extraccion' and detalle ->> 'metodo' = 'archivo'), 'la bitácora guarda qué páginas se leyeron, cómo, y cuáles no');
select pg_temp.como(:'otro'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Del otro 604', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c3')) as o1 \gset
select pg_temp.verificar((select r -> 'repetida' = '{"visible": false}' from public.gd_factura_comprobar(:'o1', pg_temp.lee(:'k1', :'k1')) r) and pg_temp.error_de(format('select public.gd_factura_comprobar(%L, ''[]'')', :'n1')) like '42501%', 'a quien no ve la original solo se le dice que ya existe, y no consulta expedientes ajenos');
select pg_temp.verificar(not exists (select 1 from public.gd_factura_lineas) and pg_temp.error_de(format('select public.gd_factura_detalle(%L, 1, ''{"lineas":[]}'')', :'f1')) like '42501%', 'ni ve ni escribe el detalle de otra cartera');

-- 4 · Detalle de una venta nacional -------------------------------------------------------------------------------------------
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_detalle(%L, 1, ''{"lineas":[]}'')', :'f1')) like '%entre 1 y 200%' and pg_temp.error_de(format('insert into public.gd_factura_lineas (factura_id, juego, renglon, clase, descripcion, cantidad, precio, importe) values (%L, 1, 1, ''producto'', ''x'', 1, 1, 1)', :'f1')) like '42501%', 'el detalle no va vacío ni se escribe directo en la tabla');
select public.gd_factura_detalle(:'f1', pg_temp.rev(:'f1'), jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 40, 300, 12000, '{"codigo":"PT-011"}')))) as d1 \gset
select pg_temp.verificar((select kg = 40000 and kg_unidad = 1000 from public.gd_factura_lineas where factura_id = :'f1' and activo) and pg_temp.abiertas(:'f1') = 'producto_sin_relacionar/importante' and (select total_bob from public.gd_facturas where id = :'f1') = 12000, '40 toneladas son 40.000 kg; falta decir qué producto del ERP es');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_detalle(%L, %s, %L)', :'f1', pg_temp.rev(:'f1'), jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('HARINA', 40, 300, 12000))))) like '%motivo del cambio%' and pg_temp.error_de(format('select public.gd_factura_detalle(%L, 1, %L, ''Cambio de prueba'')', :'f1', jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('HARINA', 40, 300, 12000))))) like '40001%', 'cambiarlo exige motivo y la revisión que se tenía a la vista');
select public.gd_factura_detalle(:'f1', pg_temp.rev(:'f1'), jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 40, 300, 12000, jsonb_build_object('codigo', 'PT-011', 'producto_id', :'pr1')))), 'Se relaciona con el producto');
select pg_temp.verificar(pg_temp.abiertas(:'f1') = '' and (select count(*) from public.gd_factura_lineas where factura_id = :'f1') = 2 and (select count(*) from public.gd_factura_lineas where factura_id = :'f1' and activo) = 1, 'relacionado el producto, la observación se cierra sola y el detalle anterior se conserva');
select pg_temp.verificar(public.gd_factura_sugerir('[{"codigo":"PT-011","descripcion":"Harina integral de soya","unidad":"Tonelada"},{"codigo":"PT-011","descripcion":"Harina de otra cosa","unidad":"Tonelada"}]') = jsonb_build_array(jsonb_build_object('producto_id', :'pr1', 'clase', 'producto', 'kg_unidad', 1000), null), 'la próxima vez sugiere el mismo producto; un nombre parecido no basta');
create function pg_temp.prueba(p_fac uuid, p_lin jsonb, p jsonb default '{}') returns text language plpgsql as $$
begin perform public.gd_factura_detalle(p_fac, pg_temp.rev(p_fac), p || jsonb_build_object('lineas', p_lin), 'Caso de prueba'); return pg_temp.abiertas(p_fac); end $$;
select pg_temp.verificar(pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 11000, jsonb_build_object('producto_id', :'pr1')))) = 'detalle_no_suma/bloquea renglon_no_cuadra/bloquea', 'un renglón mal multiplicado y una suma que no da el total: bloquean');
select pg_temp.verificar(pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 299.99, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'KILOGRAMO')))) = 'renglon_no_cuadra/bloquea' and pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40000, 0.30, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'KILOGRAMO')))) = '' and pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 37000, 0.30, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'KILOGRAMO')))) = 'renglon_no_cuadra/bloquea' and pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 36923, 0.33, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'KILOGRAMO')))) = 'renglon_no_cuadra/importante', 'una diferencia que cabe en el redondeo del precio impreso avisa; una mayor bloquea');
select pg_temp.verificar(pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 800, 15, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'BOLSA')))) = 'unidad_sin_kilos/importante' and pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 800, 15, 12000, jsonb_build_object('producto_id', :'pr1', 'unidad', 'BOLSA', 'kg_unidad', 50)))) = '', 'una bolsa no tiene kilos hasta que alguien dice cuántos: entonces cuadra');
select pg_temp.verificar((select kg from public.gd_factura_lineas where factura_id = :'f1' and activo) = 40000, '800 bolsas de 50 kg son 40.000 kg');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prueba(%L, %L)', :'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000, '{"kg_unidad":100}')))) like '%tonelada tiene 1000%', 'no se acepta que una tonelada pese otra cosa');
select pg_temp.verificar(pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 11990, jsonb_build_object('producto_id', :'pr1', 'descuento', 10)), pg_temp.linea('Flete a planta', 1, 10, 10, '{"clase":"servicio","unidad":"UNIDAD (SERVICIOS)"}'))) = '', 'descuento por renglón y flete como servicio: suma');
select pg_temp.verificar((select kg is null and producto_id is null from public.gd_factura_lineas where factura_id = :'f1' and activo and clase = 'servicio'), 'el flete no pesa ni es producto');
select pg_temp.verificar(pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000, jsonb_build_object('producto_id', :'pr1'))), '{"total_bob":13000}') = 'cambio_no_cuadra/bloquea' and pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000, jsonb_build_object('producto_id', :'pr1'))), '{"total_bob":12000}') = '', 'en bolivianos los dos totales deben ser el mismo');
-- Las cuentas se repiten aunque el cambio venga de otro lado: una rectificación, o el expediente que cambia de mercado.
select pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000, jsonb_build_object('producto_id', :'pr1'))), '{"total_bob":12000}');
select public.gd_factura_rectificar(:'f1', pg_temp.rev(:'f1'), '{"total":12500}', 'Total mal escrito');
select pg_temp.verificar(pg_temp.abiertas(:'f1') like '%detalle_no_suma/bloquea%', 'rectificar el total repite las cuentas y bloquea');
select public.gd_factura_rectificar(:'f1', pg_temp.rev(:'f1'), '{"total":12000}', 'Total corregido');
select pg_temp.verificar(pg_temp.abiertas(:'f1') = '', 'al corregirlo, la observación se cierra sola');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_detalle(%L, %s, %L, ''Producto inventado'')', :'f1', pg_temp.rev(:'f1'), jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000, '{"producto_id":"00000000-0000-4000-8000-0000000000ff"}'))))) like '%no está en el catálogo%', 'un producto que no existe no se acepta');
select public.gd_expediente_cambiar(:'n1', (select revision from public.gd_expedientes where id = :'n1'), '{"mercado":"exportacion"}', 'Cambio de prueba');
select pg_temp.verificar(pg_temp.abiertas(:'f1') like '%mercado_distinto/bloquea%', 'si el expediente pasa a exportación, su factura de venta nacional bloquea');
select public.gd_expediente_cambiar(:'n1', (select revision from public.gd_expedientes where id = :'n1'), '{"mercado":"nacional"}', 'Vuelve a nacional');
select pg_temp.verificar(pg_temp.abiertas(:'f1') = '', 'y al volver a nacional se cierra sola');
reset role;
select pg_temp.verificar(public.gd__kg_unidad('QUINTAL') is null and public.gd__kg_unidad('Tonelada métrica') = 1000 and public.gd__kg_unidad('Kgs.') = 1, 'kilogramo y tonelada se reconocen; el quintal se pregunta');
select pg_temp.verificar(pg_temp.error_de(format('update public.gd_factura_lineas set importe = 1 where factura_id = %L', :'f1')) like '%no se cambia ni se borra%' and pg_temp.error_de('delete from public.gd_factura_lineas') like '%no se cambia ni se borra%' and pg_temp.error_de(format('update public.gd_factura_lineas set activo = true where factura_id = %L', :'f1')) like '%no se cambia ni se borra%' and pg_temp.error_de('truncate public.gd_factura_lineas') is not null, 'ni siquiera desde el servidor se cambia, borra o revive un detalle guardado');

-- 5 · Exportación -------------------------------------------------------------------------------------------------------------
select pg_temp.cuf(74, p_tipo => '11203') as kx \gset
select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.leida(:'x1', jsonb_build_object('cuf', :'kx', 'numero', '74', 'moneda', 'USD', 'tipo_cambio', 11.91, 'mercaderia', 31320, 'flete_internacional', 1450, 'total', 32770), pg_temp.lee(:'kx', :'kx')) ->> 'id' as fx \gset
select pg_temp.verificar((select etapa = 'registrada' and sector = 3 from public.gd_facturas where id = :'fx') and pg_temp.abiertas(:'fx') = '', 'factura comercial de exportación en un expediente de exportación');
select pg_temp.verificar(pg_temp.prueba(:'fx', jsonb_build_array(pg_temp.linea('SOYA EN GRANO', 58, 540, 31320, jsonb_build_object('producto_id', :'pr2'))), '{"total_bob":390290.70,"incoterm":"CPT"}') = '', 'mercadería, flete y total en dólares cuadran, y el total en bolivianos con el tipo de cambio');
select pg_temp.verificar((select kg from public.gd_factura_lineas where factura_id = :'fx' and activo) = 58000, '58 toneladas exportadas son 58.000 kg');
select pg_temp.verificar(pg_temp.prueba(:'fx', jsonb_build_array(pg_temp.linea('SOYA EN GRANO', 58, 540, 31320, jsonb_build_object('producto_id', :'pr2'))), '{"total_bob":388440}') = 'cambio_no_cuadra/bloquea' and pg_temp.prueba(:'fx', jsonb_build_array(pg_temp.linea('SOYA EN GRANO', 57, 540, 30780, jsonb_build_object('producto_id', :'pr2'))), '{"total_bob":390290.70}') = 'detalle_no_suma/bloquea' and pg_temp.prueba(:'fx', jsonb_build_array(pg_temp.linea('SOYA EN GRANO', 58, 540, 31320, jsonb_build_object('producto_id', :'pr2'))), '{"total_bob":390290.70}') = '', 'otro tipo de cambio o una tonelada de menos se detectan');
select pg_temp.cuf(75, p_tipo => '11203') as ky \gset
select pg_temp.leida(:'n1', jsonb_build_object('cuf', :'ky', 'numero', '75', 'moneda', 'USD', 'total', 100), pg_temp.lee(:'ky', :'ky')) ->> 'id' as fy \gset
select pg_temp.leida(:'x1', jsonb_build_object('cuf', pg_temp.cuf(76), 'numero', '76', 'moneda', 'BOB', 'total', 100), pg_temp.lee(pg_temp.cuf(76), pg_temp.cuf(76))) ->> 'id' as fz \gset
select pg_temp.verificar(pg_temp.abiertas(:'fy') = 'mercado_distinto/bloquea' and pg_temp.abiertas(:'fz') = 'mercado_distinto/bloquea', 'una de exportación en una venta nacional, o al revés, bloquea');
select pg_temp.leida(:'x1', jsonb_build_object('cuf', pg_temp.cuf(77, p_tipo => '11204'), 'numero', '77', 'moneda', 'USD', 'total', 100), pg_temp.lee(pg_temp.cuf(77, p_tipo => '11204'), pg_temp.cuf(77, p_tipo => '11204'))) ->> 'id' as fw \gset
select pg_temp.verificar(pg_temp.abiertas(:'fw') = 'sector_por_definir/importante', 'otra clase de factura no se clasifica sola');

-- 6 · Validar -----------------------------------------------------------------------------------------------------------------
create function pg_temp.valida(p uuid) returns text language plpgsql as $$
declare d uuid := (select documento_id from public.gd_facturas where id = p);
begin if not exists (select 1 from public.gd_versiones where documento_id = d) then perform public.gd_version_registrar(d, pg_temp.archivo(d), pg_temp.sha(p::text), 10, 'application/pdf', 'original_digital', 'f.pdf', null); end if; return pg_temp.error_de(format('select public.gd_factura_validar(%L, %s)', p, pg_temp.rev(p))); end $$;
select pg_temp.verificar(pg_temp.valida(:'fy') like '%observaciones que bloquean%' and pg_temp.valida(:'f3') like '%Solo se valida una factura registrada%', 'no se valida con el mercado equivocado ni con lecturas que se contradicen');
select pg_temp.prueba(:'f1', jsonb_build_array(pg_temp.linea('HARINA INTEGRAL DE SOYA', 40, 300, 12000, jsonb_build_object('codigo', 'PT-011', 'producto_id', :'pr1'))));
select pg_temp.verificar(pg_temp.valida(:'f1') is null and pg_temp.valida(:'fx') is null, 'cuadradas, Comercial las valida');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_detalle(%L, %s, %L, ''Quiero cambiar'')', :'f1', pg_temp.rev(:'f1'), jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('H', 40, 300, 12000))))) like '42501%', 'validada, Comercial ya no cambia el detalle');
select pg_temp.verificar(pg_temp.error_de('select public.gd_ventas_facturadas(''2026-06-01'', ''2026-06-30'')') like '42501%', 'Comercial no ve las ventas facturadas de toda la empresa');

-- 7 · Ventas facturadas: nacional y exportación nunca se mezclan ---------------------------------------------------------------
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_ventas_facturadas('2026-06-01', '2026-06-30', :'pa') as v \gset
select pg_temp.verificar((select v #> '{nacional,confirmadas}' = '0' and v #> '{nacional,pendientes_sin}' = '1' and (v ->> 'provisional')::boolean and (v #> '{nacional,productos}') = jsonb_build_array(jsonb_build_object('producto_id', :'pr1', 'producto', (select nombre from public.gd_productos() where id = :'pr1'), 'confirmado', '{"kg":0,"importes":{},"facturas":0}'::jsonb, 'pendiente', '{"kg":40000,"importes":{"BOB":12000},"facturas":1}'::jsonb)) from (select :'v'::jsonb as v) x), 'ventas nacionales: solo la nacional, y sus 40.000 kg y Bs 12.000 figuran como pendientes ante el SIN, no como confirmados');
select pg_temp.verificar((select v #>> '{exportacion,pendientes_sin}' = '1' and v #>> '{exportacion,productos,0,producto_id}' = :'pr2' and (v #>> '{exportacion,productos,0,pendiente,kg}')::numeric = 58000 and (v #>> '{exportacion,productos,0,pendiente,importes,USD}')::numeric = 31320 and v #> '{exportacion,gastos}' = '{"confirmado":{},"pendiente":{"USD":1450}}' and v #> '{exportacion,paises}' = '[{"pais":"PE","pendiente_kg":58000,"confirmado_kg":0}]' from (select :'v'::jsonb as v) x), 'exportaciones: aparte, 58.000 kg a Perú, con el flete separado de la mercadería');
select pg_temp.verificar((select jsonb_array_length(v -> 'utilizacion') = 2 and (select sum((u #>> '{exportacion,pendiente_kg}')::numeric) = 58000 and sum((u #>> '{nacional,pendiente_kg}')::numeric) = 40000 and sum((u #>> '{exportacion,confirmado_kg}')::numeric + (u #>> '{nacional,confirmado_kg}')::numeric) = 0 from jsonb_array_elements(v -> 'utilizacion') u) from (select :'v'::jsonb as v) x), 'la utilización recibe los kilos de cada lado, por producto: las exportaciones entran ahí y solo ahí');
select pg_temp.verificar((select jsonb_array_length(v -> 'pendientes') = 16 and (select m.motivos from jsonb_array_elements(v -> 'pendientes') p, lateral (select p ->> 'motivos' as motivos) m where p ->> 'factura_id' = :'fy') like '%no dicen el mismo mercado%' and (select p ->> 'motivos' from jsonb_array_elements(v -> 'pendientes') p where p ->> 'factura_id' = :'fw') like '%otra clase de factura%' from (select :'v'::jsonb as v) x), 'lo que no se puede contar queda aparte con su motivo: ni nacional ni exportación');
-- Aunque Contabilidad cierre a mano la observación, la factura de exportación no entra como venta nacional.
select public.gd_observacion_resolver((select id from public.gd_observaciones where factura_id = :'fy' and estado = 'abierta'), 'resuelta', 'Se acepta para la prueba');
select pg_temp.prueba(:'fy', jsonb_build_array(pg_temp.linea('SOYA', 1, 100, 100, jsonb_build_object('producto_id', :'pr1'))), '{"total_bob":696}');
select pg_temp.verificar(pg_temp.valida(:'fy') is null, 'Contabilidad puede validarla: es una factura cierta');
select pg_temp.verificar((select v #>> '{nacional,pendientes_sin}' = '1' and v #>> '{exportacion,pendientes_sin}' = '1' and v::text like '%no dicen el mismo mercado%' from public.gd_ventas_facturadas('2026-06-01', '2026-06-30', :'pa') v), 'aun validada y con la observación cerrada a mano, una de exportación no se cuenta como nacional');
select public.gd_factura_estado_sin(:'f1', pg_temp.rev(:'f1'), 'anulada', 'Anulada según la consulta');
select pg_temp.verificar((select v #>> '{nacional,pendientes_sin}' = '0' and v #> '{nacional,productos}' = '[]' and v::text not like '%' || :'f1' || '%' from public.gd_ventas_facturadas('2026-06-01', '2026-06-30', :'pa') v), 'una anulada deja de contar en todos lados');
select pg_temp.verificar((select v #>> '{exportacion,pendientes_sin}' = '0' and jsonb_array_length(v -> 'pendientes') = 7 from public.gd_ventas_facturadas('2026-07-01', '2026-07-31', :'pa') v) and pg_temp.error_de('select public.gd_ventas_facturadas(''2026-01-01'', ''2028-01-01'')') like '%400 días%', 'fuera del período no aparece; la que no tiene fecha se sigue avisando');
-- El mismo producto vendido aquí y afuera, con flete como renglón, en otra planta y con lo que todavía no se puede contar (agosto).
reset role;
select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional en otra planta 604', 'unidad_id', :'pb', 'mercado', 'nacional', 'cliente_id', :'c2')) as n2 \gset
create function pg_temp.agosto(p_exp uuid, p_num int, p_tipo text, p jsonb, p_lin jsonb) returns uuid language plpgsql as $$
declare k text := pg_temp.cuf(p_num, p_cuando => '20260814101500123', p_tipo => p_tipo); f uuid;
begin f := (pg_temp.leida(p_exp, jsonb_build_object('cuf', k, 'numero', p_num::text, 'fecha_emision', '2026-08-14') || (p - 'total_bob'), pg_temp.lee(k, k)) ->> 'id')::uuid;
  perform public.gd_factura_detalle(f, 1, jsonb_build_object('lineas', p_lin, 'total_bob', p -> 'total_bob')); return f; end $$;
select pg_temp.agosto(:'n1', 201, '11101', '{"moneda":"BOB","total":12500}', jsonb_build_array(pg_temp.linea('HARINA', 40, 300, 12000, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('Flete a planta', 1, 500, 500, '{"clase":"servicio"}'))) as a1 \gset
select pg_temp.agosto(:'x1', 202, '11203', '{"moneda":"USD","tipo_cambio":10,"total":2000,"total_bob":20000}', jsonb_build_array(pg_temp.linea('HARINA', 10, 200, 2000, jsonb_build_object('producto_id', :'pr1')))) as a2 \gset
select pg_temp.agosto(:'n2', 203, '11101', '{"moneda":"BOB","total":300}', jsonb_build_array(pg_temp.linea('HARINA', 1, 300, 300, jsonb_build_object('producto_id', :'pr1')))) as a3 \gset
select pg_temp.agosto(:'n1', 204, '11101', '{"moneda":"BOB","total":700}', jsonb_build_array(pg_temp.linea('HARINA', 7, 100, 700, jsonb_build_object('producto_id', :'pr1', 'unidad', 'BOLSA')))) as a4 \gset
select pg_temp.agosto(:'n1', 205, '11101', '{"moneda":"BOB","total":900}', jsonb_build_array(pg_temp.linea('HARINA', 3, 300, 900, jsonb_build_object('producto_id', :'pr1')))) as a5 \gset
select pg_temp.agosto(:'x1', 206, '11203', '{"moneda":"USD","mercaderia":2000,"flete_internacional":100,"total":2050}', jsonb_build_array(pg_temp.linea('HARINA', 10, 195, 1950, jsonb_build_object('producto_id', :'pr1')))) as a6 \gset
select pg_temp.verificar(pg_temp.abiertas(:'a6') = 'cambio_sin_comprobar/importante detalle_no_suma/bloquea', 'la mercadería mal sumada bloquea aunque el total cuadre, y sin tipo de cambio se avisa');
select pg_temp.verificar(pg_temp.valida(:'a1') is null and pg_temp.valida(:'a2') is null and pg_temp.valida(:'a3') is null and pg_temp.valida(:'a4') is null, 'se validan cuatro; la quinta queda sin validar');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_factura_registrar_leida(%L, ''[]'', ''{}'')', jsonb_build_object('expediente_id', :'n1', 'numero', '9'))) like '%huella%', 'sin la huella del archivo no se registra como leída');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.gd_ventas_facturadas('2026-08-01', '2026-08-31', :'pa') as v \gset
select pg_temp.verificar((select (v #>> '{nacional,productos,0,pendiente,kg}')::numeric = 40000 and v #> '{nacional,productos,0,pendiente,importes}' = '{"BOB":12000}' and jsonb_array_length(v #> '{nacional,productos}') = 1 and (v #>> '{exportacion,productos,0,pendiente,kg}')::numeric = 10000 and v #> '{exportacion,productos,0,pendiente,importes}' = '{"USD":2000}'
  and v #> '{utilizacion,0,nacional}' = '{"pendiente_kg":40000,"confirmado_kg":0}' and v #> '{utilizacion,0,exportacion}' = '{"pendiente_kg":10000,"confirmado_kg":0}' from (select :'v'::jsonb as v) x), 'el mismo producto en ambos mercados: cada importe y cada kilo en su lado, sin el flete ni la otra planta; la utilización los muestra uno al lado del otro');
select pg_temp.verificar((select string_agg(p ->> 'numero' || ' ' || (p ->> 'motivos'), ' ' order by p ->> 'numero') = '204 ["Hay renglones sin kilos"] 205 ["Falta validarla"] 206 ["Falta validarla", "Tiene una observación que bloquea"]' from jsonb_array_elements(:'v'::jsonb -> 'pendientes') p where p ->> 'numero' like '20_'), 'sin kilos o sin validar no se cuenta, y dice por qué');
-- Confirmar ante el SIN una nacional y ninguna exportación: cada kilo cambia de columna y el agente CAIPJ solo ve la confirmada.
select pg_temp.verificar((select v -> 'mercado_nacional' = '[]' and v -> 'exportaciones' = '[]' and v #> '{utilizacion,productos}' = '[]' and v -> 'precio_fiscal' = '[]' and v -> 'completo' = 'false' and v -> 'no_incluidas' = '{"sin_contar":10,"pendientes_sin":2}' from public.gd_ventas_confirmadas('2026-08-01', '2026-08-31', :'pa') v), 'sin nada confirmado ante el SIN, el agente CAIPJ no recibe ni un kilo, y sabe cuántas faltan');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'n1', 'tipo', 'reporte_sin', 'numero', 'EV-201')) as ev \gset
select public.gd_version_registrar(:'ev', pg_temp.archivo(:'ev'), pg_temp.sha('ev201'), 10, 'application/pdf', 'original_digital', 'e.pdf', null);
select public.gd_factura_estado_sin(:'a1', pg_temp.rev(:'a1'), 'vigente', 'Consulta del SIN', :'ev');
select pg_temp.leida(:'n1', jsonb_build_object('cuf', k, 'numero', '207', 'moneda', 'BOB', 'total', 1500), pg_temp.lee(k, k)) ->> 'id' as a7 from pg_temp.cuf(207, p_cuando => '20260814101500123') k \gset
select public.gd_factura_detalle(:'a7', 1, jsonb_build_object('lineas', jsonb_build_array(pg_temp.linea('HARINA', 5, 300, 1500, jsonb_build_object('producto_id', :'pr1')))));
select pg_temp.verificar(pg_temp.valida(:'a7') is null, 'otra nacional validada, todavía sin comprobar ante el SIN');
select public.gd_ventas_facturadas('2026-08-01', '2026-08-31', :'pa') as v \gset
select pg_temp.verificar((select v #> '{nacional,productos,0,confirmado}' = '{"kg":40000,"importes":{"BOB":12000},"facturas":1}' and v #> '{nacional,productos,0,pendiente}' = '{"kg":5000,"importes":{"BOB":1500},"facturas":1}' and v #> '{nacional,confirmadas}' = '1' and v #> '{nacional,pendientes_sin}' = '1' and v #> '{exportacion,confirmadas}' = '0' and v #> '{utilizacion,0,nacional}' = '{"pendiente_kg":5000,"confirmado_kg":40000}' and (v ->> 'provisional')::boolean from (select :'v'::jsonb as v) x), 'con una confirmada y otra pendiente, los kilos y los importes de cada una van en su columna');
select public.gd_ventas_confirmadas('2026-08-01', '2026-08-31', :'pa') as v \gset
select pg_temp.verificar((select v -> 'mercado_nacional' = jsonb_build_array(jsonb_build_object('producto_id', :'pr1', 'producto', (select nombre from public.gd_productos() where id = :'pr1'), 'moneda', 'BOB', 'kg', 40000, 'importe_fiscal', 12000, 'facturas', 1)) and v -> 'exportaciones' = '[]' and v #> '{utilizacion,productos,0,nacional_kg}' = '40000' and v #> '{utilizacion,productos,0,exportacion_kg}' = '0' and v #>> '{precio_fiscal,0,por_kg}' = '0.300000' and not (v ->> 'completo')::boolean from (select :'v'::jsonb as v) x), 'el agente CAIPJ recibe solo la confirmada: 40.000 kg, Bs 12.000 y su precio fiscal por kilo');
select pg_temp.verificar((select v #>> '{utilizacion,estado}' = 'formula_por_definir' and not v::text ~ 'porcentaje|total_kg' and v -> 'precio_ministerial' = '{"estado":"por_definir","valores":[]}' from (select :'v'::jsonb as v) x), 'la fórmula de utilización y el precio ministerial dicen que faltan: no se suponen');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'x1', 'tipo', 'reporte_sin', 'numero', 'EV-202')) as ev2 \gset
select public.gd_version_registrar(:'ev2', pg_temp.archivo(:'ev2'), pg_temp.sha('ev202'), 10, 'application/pdf', 'original_digital', 'e.pdf', null);
select public.gd_factura_estado_sin(:'a2', pg_temp.rev(:'a2'), 'vigente', 'Consulta del SIN', :'ev2');
select pg_temp.verificar((select v #> '{exportaciones,0,kg}' = '10000' and v #>> '{exportaciones,0,pais}' = 'PE' and v #> '{mercado_nacional,0,kg}' = '40000' and jsonb_array_length(v -> 'precio_fiscal') = 2 and (select array_agg(x ->> 'moneda' order by x ->> 'moneda') from jsonb_array_elements(v -> 'precio_fiscal') x) = '{BOB,USD}' and v #> '{utilizacion,productos,0,exportacion_kg}' = '10000' from public.gd_ventas_confirmadas('2026-08-01', '2026-08-31', :'pa') v), 'confirmada una exportación, va en su lista y con su precio en dólares: nunca como venta nacional');
reset role;
insert into public.gd_observaciones (expediente_id, factura_id, regla, gravedad, detalle) values (:'x1', :'a2', 'prueba', 'bloquea', 'Aparece una duda después de validarla');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select v -> 'exportaciones' = '[]' and v #> '{mercado_nacional,0,kg}' = '40000' from public.gd_ventas_confirmadas('2026-08-01', '2026-08-31', :'pa') v) and public.gd_ventas_facturadas('2026-08-01', '2026-08-31', :'pa')::text like '%Tiene una observación que bloquea%', 'si después aparece una duda que bloquea, deja de contarse aunque estuviera confirmada');
select pg_temp.verificar((select (v ->> 'completo')::boolean from public.gd_ventas_confirmadas('2025-01-01', '2025-01-31', :'pb') v), 'un período sin facturas por confirmar se dice completo');

-- 8 · Conciliar con el reporte de ventas del SIN (agosto, filas ficticias) -----------------------------------------------------
create function pg_temp.fila(p_num int, p_importe numeric, p_estado text default 'V', p_cuf text default null, p_kg numeric default null, p_tipo text default '11101', p_mas jsonb default '{}', p_dia text default '20260814') returns jsonb language sql as $$
  select jsonb_build_object('autorizacion', coalesce(p_cuf, pg_temp.cuf(p_num, p_cuando => p_dia || '101500123', p_tipo => p_tipo)), 'numero', p_num::text, 'fecha', to_char(p_dia::date, 'YYYY-MM-DD'), 'importe', p_importe, 'estado', p_estado, 'kg', p_kg) || p_mas $$;
create function pg_temp.concilia(p jsonb, p_desde date default '2026-08-01', p_hasta date default '2026-08-31') returns jsonb language sql as $$ select public.gd_sin_comparar('1000000600', p_desde, p_hasta, p) $$;
create function pg_temp.filas(p jsonb) returns setof jsonb language sql as $$ select f || jsonb_build_object('hoja', h ->> 'desde') from jsonb_array_elements(p -> 'hojas') h, jsonb_array_elements(h -> 'filas') f $$;
create function pg_temp.halla(p jsonb, p_num text) returns text language sql as $$ select string_agg(k, ' ' order by k collate "C") from pg_temp.filas(pg_temp.concilia(p)) f, jsonb_array_elements_text(f -> 'hallazgos') k where f ->> 'numero' = p_num $$;
select pg_temp.verificar((select f ->> 'situacion' = 'conciliada' and f ->> 'factura_id' = :'a1' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500)))) f where f ->> 'numero' = '201'), 'por NIT y CUF: igual importe, vigente en ambos: conciliada');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(299, 100)), '299') = 'falta_en_sistema' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500)), '203') = 'falta_en_sin', 'la que está solo en el SIN y la que está solo aquí');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500), pg_temp.fila(201, 12500)), '201') = 'duplicada_en_reporte duplicada_en_reporte', 'la misma factura dos veces en el reporte');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, 'A')), '201') = 'anulada_en_sin', 'anulada en el SIN y vigente aquí; no compara importes de una anulada');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500.02)), '201') = 'importe_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(202, 20000, p_tipo => '11203')), '202') is null and pg_temp.halla(jsonb_build_array(pg_temp.fila(202, 2000, p_tipo => '11203')), '202') = 'importe_distinto', 'los importes se comparan en bolivianos, también los de una exportación');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_kg => 40000)), '201') is null and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_kg => 39000)), '201') = 'cantidad_distinta' and pg_temp.halla(jsonb_build_array(pg_temp.fila(204, 700, p_kg => 1)), '204') = 'cantidad_sin_comparar', 'las cantidades se comparan si la fuente las trae');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_cuf => left(pg_temp.cuf(201, p_cuando => '20260814101500123'), -1))), '201') = 'cuf_final_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_cuf => '123')), '201') = 'cuf_ilegible falta_en_sin' and pg_temp.halla(jsonb_build_array(pg_temp.fila(298, 1, p_cuf => pg_temp.cuf(298, p_cuando => '20260814101500123', p_nit => 2000000700))), '298') = 'otro_emisor', 'un CUF recortado en el reporte encuentra su factura y lo dice; uno ilegible o de otro emisor no se empareja');
select pg_temp.verificar((select v -> 'trae_cantidades' = 'false' and (v #>> '{hojas,0,cuentas,conciliadas}')::int = 1 and v -> 'es_evidencia' = 'false' from pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500))) v) and pg_temp.error_de('select public.gd_sin_comparar(''x'', ''2026-08-01'', ''2026-08-31'', ''[]'')') like '%NIT%', 'el resumen cuenta cada caso y dice si el reporte trae cantidades');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.leida(:'n1', '{"numero":"297","fecha_emision":"2026-08-14","moneda":"BOB","total":50}', '[]') ->> 'id' as a97 \gset
select pg_temp.verificar(pg_temp.error_de('select public.gd_ventas_confirmadas(''2026-08-01'', ''2026-08-31'')') like '42501%' and pg_temp.error_de('select public.gd_sin_comparar(''1000000600'', ''2026-08-01'', ''2026-08-31'', ''[]'')') like '42501%', 'Comercial no ve la vista del agente CAIPJ ni concilia con el SIN');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select f ->> 'puede_ser' = :'a97' and f -> 'hallazgos' = '["falta_en_sistema"]' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(297, 50)))) f where f ? 'fila') and pg_temp.halla('[]', '297') = 'sin_cuf_en_sistema', 'una de aquí sin CUF con el mismo número y fecha se sugiere, pero no se concilia');
-- Período y quincenas: un mes completo da dos hojas que nunca se mezclan, y otra con lo que no se pudo ubicar.
select pg_temp.verificar((select string_agg(coalesce(h ->> 'desde', '-') || '/' || coalesce(h ->> 'hasta', '-'), ' ') = '2026-08-01/2026-08-15 2026-08-16/2026-08-31 -/-' from jsonb_array_elements(pg_temp.concilia('[]') -> 'hojas') h)
  and (select string_agg(coalesce(h ->> 'desde', '-') || '/' || coalesce(h ->> 'hasta', '-'), ' ') = '2026-02-16/2026-02-28 -/-' from jsonb_array_elements(pg_temp.concilia('[]', '2026-02-16', '2026-02-28') -> 'hojas') h)
  and not exists (select 1 from (values ('2026-08-01'::date, '2026-08-20'::date), ('2026-08-02', '2026-08-31'), ('2026-08-16', '2026-09-15'), ('2026-08-01', '2026-09-30'), ('2026-08-16', '2026-08-30'), (null, null)) x(a, b) where coalesce(pg_temp.error_de(format('select pg_temp.concilia(''[]'', %L, %L)', a, b)), '') not like '%mes completo o una de sus quincenas%'), 'se elige un mes o una quincena; el mes se parte solo en dos');
select pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500), pg_temp.fila(281, 10, p_dia => '20260815'), pg_temp.fila(282, 20, p_dia => '20260816'), pg_temp.fila(283, 30, p_dia => '20260831'), pg_temp.fila(284, 40, p_dia => '20260901'), pg_temp.fila(285, 50, p_dia => '20260731'), pg_temp.fila(286, 60, p_mas => '{"fecha":"2026-08-32"}'), pg_temp.fila(288, 80, p_dia => '20260803', p_mas => '{"fecha":"2026-08-04"}'), pg_temp.fila(287, 70, p_mas => '{"fecha":"2026-08-20"}'))) as mes \gset
select pg_temp.verificar((select string_agg(f ->> 'numero' || coalesce('=' || (f ->> 'hoja'), ''), ' ' order by f ->> 'numero') = '201=2026-08-01 281=2026-08-01 282=2026-08-16 283=2026-08-16 284 285 286 287 288=2026-08-01' from pg_temp.filas(:'mes') f where f ? 'fila')
  and (select string_agg((f ->> 'numero') || ':' || (f #>> '{hallazgos,0}'), ' ' order by f ->> 'numero') = '284:fuera_de_periodo 285:fuera_de_periodo 286:fecha_ilegible 287:quincena_dudosa' from pg_temp.filas(:'mes') f where f ? 'fila' and not f ? 'hoja' or f ->> 'hoja' is null and f ? 'fila'), 'el 15 y el 16 van a quincenas distintas; lo de otro mes, sin fecha o con otra quincena según su CUF no entra en ninguna');
select pg_temp.verificar((select sum((h #>> '{cuentas,del_reporte}')::int) = 9 and string_agg(h #>> '{cuentas,del_reporte}', ' ') = '3 2 4' from jsonb_array_elements(:'mes'::jsonb -> 'hojas') h) and (select f ->> 'hallazgos' like '%fuera_de_periodo%' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500)), '2026-08-16', '2026-08-31')) f where f ->> 'numero' = '201'), 'ninguna fila se pierde ni se cuenta dos veces, y un mes cargado para una sola quincena avisa las de la otra');
select pg_temp.verificar((select count(*) = 0 from pg_temp.filas(pg_temp.concilia('[]', '2026-08-16', '2026-08-31')) f where f ->> 'numero' in ('201', '202', '203')) and pg_temp.halla('[]', '201') = 'falta_en_sin', 'las de aquí también van solo a la quincena de su fecha');
-- Fecha y número: SIN, CUF y sistema.
select pg_temp.verificar((select f ->> 'hallazgos' = '["fecha_distinta"]' and f ->> 'fecha_sin' = '2026-08-13' and f ->> 'fecha_cuf' = '2026-08-14' and f ->> 'fecha_aqui' = '2026-08-14' and f ->> 'situacion' = 'por_revisar' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500, p_mas => '{"fecha":"2026-08-13"}')))) f where f ? 'fila'), 'un día de diferencia entre el SIN y el CUF se observa, con las tres fechas a la vista');
select pg_temp.verificar((select f ->> 'hallazgos' = '["falta_en_sistema", "fecha_distinta"]' from pg_temp.filas(:'mes') f where f ->> 'numero' = '288'), 'también en una que no está aquí');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_mas => '{"numero":"0201"}')), '201') is null and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_mas => '{"numero":"210"}')), '201') = 'numero_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_mas => '{"numero":""}')), '201') = 'numero_sin_comparar' and pg_temp.halla(jsonb_build_array(pg_temp.fila(299, 1, p_mas => '{"numero":"298"}')), '298') = 'falta_en_sistema numero_distinto', 'los ceros a la izquierda no importan; otro número se observa, también en una que no está aquí');
reset role; update public.gd_facturas set fecha_emision = '2026-08-17', numero = '2010' where id = :'a1'; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select f ->> 'hallazgos' = '["fecha_distinta", "numero_distinto"]' and f ->> 'hoja' = '2026-08-01' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(201, 12500)))) f where f ->> 'factura_id' = :'a1') and (select f ->> 'hoja' is null and f ->> 'hallazgos' = '["falta_en_sin", "fecha_distinta"]' from pg_temp.filas(pg_temp.concilia('[]')) f where f ->> 'factura_id' = :'a1') and not exists (select 1 from pg_temp.filas(pg_temp.concilia('[]', '2026-09-01', '2026-09-30')) f where f ->> 'factura_id' = :'a1'), 'si la distinta es la de aquí también se observa; sin reporte que la ubique, no entra en ninguna quincena');
reset role; update public.gd_facturas set fecha_emision = '2026-08-14', numero = '201' where id = :'a1'; select pg_temp.como(:'con'); set local role authenticated;
-- Estados: solo los del catálogo.
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, ' válida ')), '201') is null and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, 'ANULADA')), '201') = 'anulada_en_sin'
  and not exists (select 1 from unnest(array['', ' ', 'X', 'VIGENTE', 'NO VALIDA', 'V A', '1']) e where pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, e)), '201') is distinct from 'estado_por_revisar') and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500) - 'estado'), '201') = 'estado_por_revisar'
  and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, 'C')), '201') = 'estado_por_decidir' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, 'Libre consignación')), '201') = 'estado_por_decidir', 'un estado vacío o desconocido nunca concilia; contingencia y libre consignación se reconocen y las decide Contabilidad');
reset role; select pg_temp.verificar(public.gd__sin_fecha('2026-02-31') is null and public.gd__sin_fecha('2028-02-29') = '2028-02-29' and public.gd__sin_fecha('14/08/2026') is null and public.gd__sin_cifra('1,5') is null and public.gd__sin_cifra('-3.10') = -3.1, 'una fecha imposible o una cifra con coma no se interpretan'); select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select count(*) = 4 and bool_and(trato in ('vigente', 'anulada', 'decidir')) from public.gd_estados_fiscales()), 'el catálogo tiene los cuatro estados que publica el SIN');
-- Importes: desde un centavo, y aparte lo que explica el redondeo.
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500.01)), '201') = 'importe_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12499.99)), '201') = 'importe_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(201, 12500, p_mas => '{"importe":"12.500,00"}')), '201') = 'importe_sin_comparar', 'un centavo que ninguna cuenta explica es una diferencia; una cifra ilegible no se compara');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.agosto(:'n1', 307, '11101', '{"moneda":"BOB","total":10.01}', jsonb_build_array(pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1')))) as a7r \gset
select pg_temp.agosto(:'x1', 308, '11203', '{"moneda":"USD","tipo_cambio":6.965,"total":1000.33,"total_bob":6967.29}', jsonb_build_array(pg_temp.linea('HARINA', 1, 1000.33, 1000.33, jsonb_build_object('producto_id', :'pr1')))) as a8r \gset
select pg_temp.verificar(pg_temp.abiertas(:'a7r') = 'diferencia_redondeo/aviso' and pg_temp.abiertas(:'a8r') = 'diferencia_redondeo/aviso', 'en la factura, un centavo que explica el redondeo por renglón o al convertir se avisa y no bloquea');
select pg_temp.verificar(pg_temp.prueba(:'a7r', jsonb_build_array(pg_temp.linea('HARINA', 1, 5, 5, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('HARINA', 1, 5, 5, jsonb_build_object('producto_id', :'pr1')))) = 'detalle_no_suma/bloquea' and pg_temp.prueba(:'a7r', jsonb_build_array(pg_temp.linea('HARINA', 1, 10, 10.01, jsonb_build_object('producto_id', :'pr1')))) = 'diferencia_redondeo/aviso', 'un centavo que ninguna cuenta explica bloquea');
select pg_temp.prueba(:'a7r', jsonb_build_array(pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('HARINA', 1, 3.335, 3.34, jsonb_build_object('producto_id', :'pr1'))));
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(307, 10.02)), '307') = 'importe_redondeo' and pg_temp.halla(jsonb_build_array(pg_temp.fila(307, 10.03)), '307') = 'importe_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(307, 10.05)), '307') = 'importe_distinto' and pg_temp.halla(jsonb_build_array(pg_temp.fila(308, 6967.30, p_tipo => '11203')), '308') = 'importe_redondeo' and pg_temp.halla(jsonb_build_array(pg_temp.fila(308, 6967.31, p_tipo => '11203')), '308') = 'importe_distinto'
  and (select f ->> 'situacion' = 'redondeo' and (f ->> 'diferencia')::numeric = -0.01 from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(307, 10.02)))) f where f ->> 'numero' = '307') and (select h #>> '{cuentas,redondeo}' = '1' and h #>> '{cuentas,conciliadas}' = '1' from jsonb_array_elements(pg_temp.concilia(jsonb_build_array(pg_temp.fila(307, 10.02), pg_temp.fila(201, 12500))) -> 'hojas') h where h ->> 'desde' = '2026-08-01'), 'el centavo que sale de redondear por renglón va aparte: ni conciliada ni diferencia; uno más ya no se explica');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(307, 10.02, 'X')), '307') = 'estado_por_revisar importe_redondeo' and (select f ->> 'situacion' = 'por_revisar' from pg_temp.filas(pg_temp.concilia(jsonb_build_array(pg_temp.fila(307, 10.02, 'X')))) f where f ->> 'numero' = '307'), 'el redondeo no tapa otra observación');
select pg_temp.verificar(pg_temp.halla(jsonb_build_array(pg_temp.fila(299, 1, p_cuf => left(pg_temp.cuf(299, p_cuando => '20260814101500123'), -2))), '299') = 'cuf_incompleto falta_en_sistema', 'un CUF del reporte con otro largo se señala aunque no haya con qué compararlo');
select pg_temp.verificar((select estado_sin = 'vigente' from public.gd_facturas where id = :'a1') and (select estado_sin = 'por_confirmar' from public.gd_facturas where id = :'a7'), 'comparar no cambia nada: ni da por vigente ni anula');

select pg_temp.prueba(:'a1', jsonb_build_array(pg_temp.linea('HARINA', 40, 300, 12000, jsonb_build_object('producto_id', :'pr1')), pg_temp.linea('Flete', 1, 500, 500, '{"clase":"servicio"}')));
select pg_temp.verificar((select etapa = 'registrada' from public.gd_facturas where id = :'a1'), 'si Contabilidad cambia el detalle de una validada, hay que validarla otra vez');
reset role; select pg_temp.como(:'alm'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.gd_ventas_facturadas(''2026-06-01'', ''2026-06-30'')') like '42501%' and pg_temp.error_de('select public.gd_factura_sugerir(''[]'')') like '42501%' and not exists (select 1 from public.gd_factura_lineas), 'Almacén no ve detalle, sugerencias ni ventas');
reset role;
select pg_temp.verificar(pg_temp.huella() = :'antes', 'leer, registrar y validar no cambió Finanzas, inventario, pedidos ni ningún otro módulo');
rollback;
