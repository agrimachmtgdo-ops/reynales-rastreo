-- Gestión documental · GD-02. Datos ficticios. Recorre una venta nacional y una exportación completas, cada paso con la persona a la
-- que le corresponde: Comercial, Comercio Exterior, Contabilidad, Almacén y Gerencia. Comprueba requisitos,
-- excepciones, certificados corporativos, observaciones, avisos, bandeja, historial, panel y permisos, y que nada cambie en otros módulos.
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
create function pg_temp.cuf(p_numero bigint, p_sucursal int default 0, p_cuando text default '20260614101500123', p_control text default 'A19E23EF34124CD', p_nit bigint default 1000000600, p_punto int default 0) returns text language plpgsql as $$
declare b text := lpad(p_nit::text, 13, '0') || p_cuando || lpad(p_sucursal::text, 4, '0') || '11101' || lpad(p_numero::text, 10, '0') || lpad(p_punto::text, 4, '0'); m int; n numeric; r text := '';
begin
  select sum(substr(b, 54 - k, 1)::int * (array[2,3,4,5,6,7,8,9])[(k - 1) % 8 + 1]) % 11 into m from generate_series(1, 53) k;
  n := (b || case when m = 10 then 1 else m end)::numeric;
  while n > 0 loop r := upper(to_hex((n % 16)::int)) || r; n := div(n, 16); end loop;
  return r || p_control;
end $$;
create function pg_temp.registrar(p_exp uuid, p jsonb) returns jsonb language sql as $$ select public.gd_factura_registrar(jsonb_build_object('expediente_id', p_exp, 'emisor_nit', '1000000600') || p) $$;
create function pg_temp.abiertas(p_factura uuid) returns text language sql as $$ select coalesce(string_agg(regla, ',' order by regla collate "C"), '') from public.gd_observaciones where factura_id = p_factura and estado = 'abierta' $$;
create function pg_temp.req(p_exp uuid) returns text language sql as $$ select string_agg(tipo || '=' || estado, ' ' order by orden, tipo) from public.gd_requisitos_estado(p_exp) where obligatorio $$;
create function pg_temp.carga(p_doc uuid, p_que text, p_variante text default 'original_digital', p_motivo text default null) returns void language plpgsql as $$
begin perform public.gd_version_registrar(p_doc, pg_temp.archivo(p_doc), pg_temp.sha(p_que), 10, 'application/pdf', p_variante, p_que || '.pdf', p_motivo); end $$;
create function pg_temp.docu(p_exp uuid, p_tipo text, p_numero text) returns uuid language plpgsql as $$
declare d uuid := public.gd_documento_crear(jsonb_build_object('expediente_id', p_exp, 'tipo', p_tipo, 'numero', p_numero)); begin perform pg_temp.carga(d, p_tipo || p_numero); return d; end $$;
create function pg_temp.avisos() returns text language sql as $$ select coalesce(string_agg(clase || ':' || veces, ' ' order by clase), '') from public.gd_avisos where visto_en is null $$;

-- 0 · Personas y datos ficticios ------------------------------------------------------------------------------------------
insert into auth.users (email) values ('gg602@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('contaba602@reynales.test') returning id as con \gset
insert into auth.users (email) values ('contab602@reynales.test') returning id as conb \gset
insert into auth.users (email) values ('comercial602@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('otro602@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('comex602@reynales.test') returning id as cex \gset
insert into auth.users (email) values ('alm602@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('log602@reynales.test') returning id as log \gset
insert into auth.users (email) values ('adm602@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Gerencia', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Contadora A', perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, nombre = 'Contadora B', perfiles = '{tesoreria}' where id = :'conb';
update public.usuarios set activo = true, nombre = 'Vendedora', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Otro comercial', perfiles = '{comercial}' where id = :'otro';
update public.usuarios set activo = true, nombre = 'Comex', perfiles = '{porteria}' where id = :'cex';  -- perfil que no abre otros módulos: lo que ve sale de este
update public.usuarios set activo = true, nombre = 'Almacén', perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, nombre = 'Logística', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Administrador', perfiles = '{administrador}' where id = :'adm';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora'), (:'conb', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.unidades_negocio (nombre, orden) values ('Planta A 602', 901) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Planta B 602', 902) returning id as pb \gset
insert into public.fin_usuario_unidades (usuario_id, unidad_id) values (:'conb', :'pb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Molinos Ficticios 602', 'PE', :'ven') returning id as c1 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Balanceados Inventados 602', 'BO', :'ven') returning id as c2 \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente ajeno 602', 'BO', :'otro') returning id as c3 \gset
select tercero_id as t2 from public.clientes where id = :'c2' \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 602') returning id as tr \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '602AAA') returning id as v1 \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 602') returning id as k1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, codigo) values (:'c1', :'fab', :'dest', 'MSN-FICTI602') returning id as m1 \gset
set local session_replication_role = replica;
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, salida_porteria, salida_porteria_autorizada)
values (:'m1', :'tr', :'k1', :'v1', 'en_ruta', 1, '2026-06-18 07:00-04', true) returning id as a1 \gset
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-602', 30000, 600, 0, 0, '2026-06-01', '2026-12-01', 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as l1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id, creado_en) values (:'l1', 'carga', -560, -28000, :'a1', '2026-06-17 14:00-04');
set local session_replication_role = origin;
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('101', :'t2', '2026-06-14', 'BOB', 1, 5000, true, '2026-07-14') returning id as fe1 \gset
select pg_temp.huella() as antes \gset

-- 1 · Apagado, y encendido con el respaldo ensayado ---------------------------------------------------------------------------
select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.verificar((public.gd_yo() ->> 'activo')::boolean is false and pg_temp.error_de('select public.gd_bandeja()') like '42501%' and pg_temp.error_de(format('select public.gd_expediente_abrir(%L)', jsonb_build_object('titulo', 'Prueba', 'unidad_id', :'pa'))) like '42501%', 'con el módulo apagado no hay bandeja ni expedientes');
reset role; update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_comercio_exterior_asignar(:'cex', true);
select pg_temp.verificar((select array_agg(nombre) = '{Comex}' from public.gd_comercio_exterior() where asignado), 'la Gerencia asigna a una persona a Comercio Exterior');
select pg_temp.verificar((select count(*) from public.gd_requisitos where expediente_id is null) = 14, 'la Gerencia ve las reglas iniciales de requisitos');

-- 2 · Venta nacional completa ------------------------------------------------------------------------------------------------------
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Harina para Balanceados', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c2')) as n1 \gset
select pg_temp.verificar((select pais = 'BO' and responsable_id = :'ven' from public.gd_expedientes where id = :'n1') and pg_temp.req(:'n1') = 'factura_sin=falta reporte_sin=falta', 'Comercial abre una venta nacional sin pedido, misión ni factura previa, y ve qué falta');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_expediente_abrir(%L)', jsonb_build_object('titulo', 'De otro', 'unidad_id', :'pa', 'mercado', 'nacional', 'cliente_id', :'c3'))) like '42501%', 'no abre expedientes de un cliente ajeno');
select pg_temp.registrar(:'n1', jsonb_build_object('cuf', pg_temp.cuf(101), 'numero', '101', 'moneda', 'BOB', 'total', 5000)) as rf \gset
select :'rf'::jsonb ->> 'id' as f1, :'rf'::jsonb ->> 'documento_id' as df1 \gset
select pg_temp.verificar(pg_temp.req(:'n1') like 'factura_sin=observado%', 'factura registrada sin archivo: no cubre el requisito');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.carga(%L, ''f101'')', :'df1')) like '42501%', 'sin ensayo de restauración el depósito sigue rechazando originales, también desde GD-02');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_respaldo_registrar((now() at time zone 'America/La_Paz')::date, 3, 'Responsable ficticio', 'Ensayo ficticio de restauración');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.carga(:'df1', 'f101');
select pg_temp.carga(:'df1', 'f101-firmada', 'firmado', 'Copia firmada por el cliente');
select pg_temp.verificar(pg_temp.req(:'n1') like 'factura_sin=por_validar%', 'con su archivo, falta validarla');
select public.gd_factura_validar(:'f1', 1);
select pg_temp.verificar(pg_temp.req(:'n1') = 'factura_sin=cubierto reporte_sin=falta' and pg_temp.error_de(format($$select public.gd_expediente_cambiar(%L, 1, '{"estado":"completo"}', 'Ya está listo')$$, :'n1')) like '%Documentos obligatorios sin cubrir: 1%', 'no se da por completo sin comprobar la factura ante el SIN');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.avisos() = 'factura:1', 'Contabilidad recibe el aviso de la factura validada');
select pg_temp.docu(:'n1', 'reporte_sin', 'CONSULTA-1') as sin1 \gset
select public.gd_factura_estado_sin(:'f1', 2, 'vigente', 'Consulta al SIN', :'sin1');
select pg_temp.verificar((select id = :'fe1' and texto = 'N.º 101' and detalle like '% · BOB 5.000,00' from public.gd_enlazables(:'n1', 'factura_erp')), 'Contabilidad elige entre las facturas de Finanzas de ese cliente');
select public.gd_vincular(:'n1', 'factura_erp', :'fe1', :'f1') as v1j \gset
select public.gd_vinculo_confirmar((:'v1j'::jsonb ->> 'id')::uuid, 'Comparada con el PDF original') ->> 'estado' as c1e \gset
select pg_temp.verificar(:'v1j'::jsonb ->> 'estado' = 'provisional' and :'c1e' = 'confirmada', 'Contabilidad comprueba la vigencia, enlaza con Finanzas y confirma');
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.verificar(pg_temp.req(:'n1') = 'factura_sin=cubierto reporte_sin=cubierto' and not exists (select 1 from public.gd_documentos where id = :'sin1'), 'Comercial ve el requisito cubierto, sin ver el reporte reservado');
select pg_temp.verificar((select texto is null and tipo = 'factura_erp' from public.gd_enlaces(:'n1')), 'y sabe que está enlazada con Finanzas, sin ver el número de allí');
select public.gd_expediente_cambiar(:'n1', 1, '{"estado":"completo"}', 'Documentación completa');
select pg_temp.verificar((select estado from public.gd_expedientes where id = :'n1') = 'completo' and pg_temp.error_de(format($$select public.gd_expediente_cambiar(%L, 2, '{"estado":"cerrado"}', 'Terminado')$$, :'n1')) like '42501%', 'con todo cubierto Comercial lo completa; cerrarlo es de Contabilidad o Gerencia');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_expediente_cambiar(:'n1', 2, '{"estado":"cerrado"}', 'Revisado por Gerencia');
select pg_temp.verificar((select estado from public.gd_expedientes where id = :'n1') = 'cerrado', 'la Gerencia lo cierra');

-- 3 · Exportación completa ---------------------------------------------------------------------------------------------------------
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Harina a Perú', 'unidad_id', :'pa', 'mercado', 'exportacion', 'pais', 'co', 'cliente_id', :'c1')) as x1 \gset
select pg_temp.verificar(pg_temp.req(:'x1') = 'factura_sin=falta lista_empaque=falta certificado_origen=falta dex=falta reporte_sin=falta', 'una exportación pide sus propios documentos');
select public.gd_expediente_destino(:'x1', 1, 'pe', 'El destino correcto es Perú');
select pg_temp.verificar(pg_temp.req(:'x1') like '%certificado_origen=falta fitosanitario=falta dex=falta%', 'al corregir el destino a Perú se pide también el fitosanitario');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_requisito_ajustar((select id from public.gd_requisitos where expediente_id = %L and tipo = ''dex''), %L)', :'x1', jsonb_build_object('responsable_id', :'cex'))) like '%no puede ver este expediente%', 'no se asigna un documento a quien no puede ver el expediente');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_expediente_cambiar(%L, 2, %L, ''Lo lleva Logística'')', :'x1', jsonb_build_object('responsable_id', :'log'))) like '%no puede ver%', 'ni el expediente a quien no participa del módulo');
select public.gd_expediente_cambiar(:'x1', 2, jsonb_build_object('responsable_id', :'cex'), 'Pasa a Comercio Exterior');
select pg_temp.verificar((select count(*) = 1 and bool_and(id = :'m1') from public.gd_enlazables(:'x1', 'mision')) and not exists (select 1 from public.gd_enlazables(:'x1', 'factura_erp')) and not exists (select 1 from public.gd_enlazables(:'n1', 'mision')), 'solo se ofrece enlazar lo del cliente del expediente; las facturas de Finanzas, no a comercial');
select public.gd_vincular(:'x1', 'mision', :'m1');
select pg_temp.registrar(:'x1', jsonb_build_object('cuf', pg_temp.cuf(102), 'numero', '102', 'moneda', 'USD', 'total', 9000)) as rx \gset
select :'rx'::jsonb ->> 'id' as f2, :'rx'::jsonb ->> 'documento_id' as df2 \gset
select pg_temp.carga(:'df2', 'f102'); select public.gd_factura_validar(:'f2', 1);
select pg_temp.docu(:'x1', 'lista_empaque', 'LE-1');
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar(pg_temp.avisos() = 'asignacion:1 documento:2 factura:1', 'Comercio Exterior recibe la asignación y los avisos juntos: dos archivos, un solo aviso');
select pg_temp.verificar((public.gd_bandeja('{"vista":"mias"}') ->> 'total')::int = 1 and (public.gd_bandeja('{}') ->> 'total')::int = 1, 'en su bandeja está solo la exportación que se le asignó');
select pg_temp.verificar(public.gd_avisos_vistos() = 3 and pg_temp.avisos() = '', 'al verlos, los avisos quedan leídos');
select pg_temp.docu(:'x1', 'dex', 'DEX-FICTICIA-1') as dx \gset
select pg_temp.docu(:'x1', 'fitosanitario', 'FITO-1');
-- Certificado corporativo reutilizable.
select public.gd_documento_crear(jsonb_build_object('tipo', 'certificado_origen', 'numero', 'CO-2026', 'vigente_desde', '2026-01-01', 'vigente_hasta', ((now() at time zone 'America/La_Paz')::date + 20))) as cor \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_vincular(%L, ''documento_corporativo'', %L)', :'x1', :'cor')) like '%no tiene archivo%', 'un certificado sin archivo no se usa');
select pg_temp.carga(:'cor', 'cor-v1');
select public.gd_vincular(:'x1', 'documento_corporativo', :'cor') ->> 'id' as lcor \gset
select version_id as ver1 from public.gd_vinculos where id = :'lcor' \gset
select pg_temp.carga(:'cor', 'cor-v2', 'original_digital', 'Renovación del certificado');
select pg_temp.verificar((select v.numero = 1 from public.gd_vinculos l join public.gd_versiones v on v.id = l.version_id where l.id = :'lcor'), 'renovar el certificado no cambia la versión usada en este expediente');
select pg_temp.verificar(pg_temp.req(:'x1') = 'factura_sin=cubierto lista_empaque=cubierto certificado_origen=cubierto fitosanitario=cubierto dex=cubierto reporte_sin=falta', 'Comercio Exterior completa los documentos de exportación; el certificado corporativo también cubre');
savepoint venc;
reset role; update public.gd_documentos set vigente_hasta = '2026-02-01' where id = :'cor'; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar(pg_temp.req(:'x1') like '%certificado_origen=vencido%', 'un certificado vencido no cubre');
rollback to savepoint venc;
select pg_temp.verificar((select string_agg(tipo || ':' || texto, ' ' order by tipo) from public.gd_enlaces(:'x1')) = 'documento_corporativo:certificado_origen mision:MSN-FICTI602' and (select jsonb_array_length(public.gd_yo() -> 'plantas') >= 2), 'Comercio Exterior ve por su nombre lo enlazado, sin entrar a Misiones, y las plantas donde puede abrir');
-- Observación con responsable y vencimiento.
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_observacion_crear(%L)', jsonb_build_object('expediente_id', :'x1', 'detalle', 'Falta el sello', 'responsable_id', :'otro'))) like '%no puede ver%', 'no se asigna una observación a un comercial ajeno');
select public.gd_observacion_crear(jsonb_build_object('expediente_id', :'x1', 'documento_id', :'dx', 'gravedad', 'bloquea', 'detalle', 'El peso de la DEX no coincide con la lista de empaque', 'responsable_id', :'ven', 'vence', '2026-06-20')) as ob \gset
select public.gd_observacion_crear(jsonb_build_object('expediente_id', :'x1', 'detalle', 'Confirmar el paso de frontera'));
reset role; select pg_temp.como(:'ven'); set local role authenticated;
select pg_temp.verificar(pg_temp.avisos() like '%observacion:1%' and (public.gd_bandeja('{"vista":"mias"}') -> 'filas' -> 0 ->> 'graves')::int = 1, 'Comercial recibe la observación y la ve primero en sus pendientes');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_observacion_resolver(%L, ''resuelta'', ''Corregido'')', :'ob')) like '42501%', 'lo que bloquea no lo cierra ella');
select public.gd_observacion_asignar(:'ob', :'con', '2026-06-25');
-- Excepciones.
select id as rd from public.gd_requisitos where expediente_id = :'x1' and tipo = 'dex' \gset
select id as rs from public.gd_requisitos where expediente_id = :'x1' and tipo = 'reporte_sin' \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_requisito_ajustar(%L, '{"no_aplica":"No hace falta"}')$$, :'rd')) like '42501%', 'comercial no exceptúa un documento obligatorio');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.gd_requisito_ajustar(%L, '{"no_aplica":"No hace falta"}')$$, :'rs')) like '42501%Gerencia%', 'la comprobación ante el SIN no la exceptúa Contabilidad');
select public.gd_observacion_resolver(:'ob', 'resuelta', 'Se comparó con la balanza: coincide');
select pg_temp.docu(:'x1', 'reporte_sin', 'CONSULTA-2') as sin2 \gset
select public.gd_factura_estado_sin(:'f2', 2, 'vigente', 'Consulta al SIN', :'sin2');
select pg_temp.verificar(public.gd_expediente_faltantes(:'x1') = '{}', 'la exportación queda sin faltantes');
select public.gd_expediente_cambiar(:'x1', 3, '{"estado":"cerrado"}', 'Exportación completa');

-- 4 · Reglas de requisitos -----------------------------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de($$select public.gd_requisito_regla('exportacion', 'CL', 'fitosanitario', 'comercio_exterior', true)$$) like '42501%', 'las reglas no las cambia Contabilidad');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_requisito_regla('exportacion', 'CL', 'fitosanitario', 'comercio_exterior', true);
select public.gd_requisito_regla('exportacion', null, 'dex', 'comercio_exterior', false);
select pg_temp.verificar((select obligatorio from public.gd_requisitos where id = :'rd'), 'cambiar una regla no altera los expedientes ya abiertos');
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Harina a Chile', 'unidad_id', :'pb', 'mercado', 'exportacion', 'pais', 'CL', 'cliente_id', :'c1')) as x2 \gset
select pg_temp.verificar(pg_temp.req(:'x2') = 'factura_sin=falta lista_empaque=falta certificado_origen=falta fitosanitario=falta reporte_sin=falta', 'los expedientes nuevos toman la regla nueva');
select public.gd_requisito_ajustar((select id from public.gd_requisitos where expediente_id = :'x2' and tipo = 'fitosanitario'), '{"no_aplica":"Producto tratado: el destino no lo exige"}');
select pg_temp.verificar(pg_temp.req(:'x2') like '%fitosanitario=no_aplica%' and (select no_aplica_por = :'gg' from public.gd_requisitos where expediente_id = :'x2' and tipo = 'fitosanitario'), 'la excepción guarda motivo y autor');
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Por clasificar', 'unidad_id', :'pa')) as s1 \gset
select pg_temp.verificar(pg_temp.req(:'s1') is null and public.gd_expediente_faltantes(:'s1') = '{"Falta definir si es nacional o de exportación."}', 'sin mercado definido no se da por completo');
select public.gd_expediente_cambiar(:'s1', 1, '{"mercado":"nacional"}', 'Es una venta local');
select pg_temp.verificar(pg_temp.req(:'s1') = 'factura_sin=falta reporte_sin=falta', 'al clasificarlo aparecen sus requisitos');

savepoint guia;
select public.gd_requisito_regla('nacional', null, 'guia', 'almacen', false, false);
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Sin guía', 'unidad_id', :'pa', 'mercado', 'nacional')) as s2 \gset
select pg_temp.verificar(not exists (select 1 from public.gd_requisitos_estado(:'s2') where tipo = 'guia') and exists (select 1 from public.gd_requisitos_estado(:'n1') where tipo = 'guia'), 'un documento que ya no se pide no aparece en los nuevos y sigue en los anteriores');
rollback to savepoint guia;

-- 4b · Vigencia de los certificados a la fecha de la operación. El camión de esta misión salió por portería el 18/06/2026 --------------------
savepoint vigencia;
create function pg_temp.dmy(d date) returns text language sql as $$ select to_char(d, 'DD/MM/YYYY') $$;
create function pg_temp.hoy() returns date language sql as $$ select (now() at time zone 'America/La_Paz')::date $$;
create function pg_temp.est(p_exp uuid, p_tipo text default 'certificado_origen') returns text language sql as $$ select concat_ws(' | ', estado, detalle, alerta, evaluado_por || ' ' || pg_temp.dmy(evaluado)) from public.gd_requisitos_estado(p_exp) where tipo = p_tipo $$;
create function pg_temp.cert(p_exp uuid, p_desde date, p_hasta date, p_tipo text default 'certificado_origen') returns uuid language plpgsql as $$
declare d uuid := public.gd_documento_crear(jsonb_build_object('expediente_id', p_exp, 'tipo', p_tipo, 'numero', 'V-' || left(gen_random_uuid()::text, 8), 'vigente_desde', p_desde, 'vigente_hasta', p_hasta)); begin perform pg_temp.carga(d, d::text); return d; end $$;
create function pg_temp.abre(p_titulo text) returns uuid language sql as $$ select public.gd_expediente_abrir(jsonb_build_object('titulo', p_titulo, 'unidad_id', (select unidad_id from public.gd_expedientes where titulo = 'Harina a Perú'), 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', (select cliente_id from public.gd_expedientes where titulo = 'Harina a Perú'))) $$;
select pg_temp.abre('Vigencia: con salida') as h1 \gset
select public.gd_vincular(:'h1', 'mision', :'m1');
savepoint caso;
select pg_temp.cert(:'h1', '2026-01-01', '2026-12-31');
select pg_temp.verificar(pg_temp.est(:'h1') = 'cubierto | ' || case when pg_temp.hoy() > '2026-12-31' then 'Venció el 31/12/2026. Era válido en la fecha de la operación. | ' else '' end || 'salida 18/06/2026', 'certificado vigente el día de la salida: cubre');
rollback to savepoint caso;
select pg_temp.cert(:'h1', '2025-06-01', '2026-06-17');
select pg_temp.verificar(pg_temp.est(:'h1') = 'vencido | Venció el 17/06/2026, antes de la operación (18/06/2026). | salida 18/06/2026' and public.gd_expediente_faltantes(:'h1') <> '{}', 'certificado vencido un día antes de la salida: no cubre');
rollback to savepoint caso;
select pg_temp.cert(:'h1', '2026-06-19', '2027-06-19');
select pg_temp.verificar(pg_temp.est(:'h1') = 'futuro | Rige desde el 19/06/2026, después de la operación (18/06/2026). | salida 18/06/2026', 'certificado que empieza a regir después de la salida: no cubre, aunque hoy esté vigente');
rollback to savepoint caso;
select pg_temp.cert(:'h1', '2026-06-18', '2026-06-18');
select pg_temp.verificar(pg_temp.est(:'h1') = 'cubierto | Venció el 18/06/2026. Era válido en la fecha de la operación. | salida 18/06/2026', 'el primer y el último día de vigencia cuentan; que haya vencido después es solo una alerta');
rollback to savepoint caso;
select pg_temp.cert(:'h1', '2025-01-01', '2025-12-31'); select pg_temp.cert(:'h1', '2026-06-01', '2026-06-30'); select pg_temp.cert(:'h1', '2026-07-01', '2027-06-30');
select pg_temp.verificar(pg_temp.est(:'h1') like 'cubierto | Venció el 30/06/2026.%', 'entre varios certificados elige el que regía en la operación, no el más nuevo');
rollback to savepoint caso;
select pg_temp.cert(:'h1', null, null);
select pg_temp.verificar(pg_temp.est(:'h1') = 'cubierto | salida 18/06/2026', 'un documento sin vencimiento cubre');
rollback to savepoint caso;
-- Un segundo camión sale en julio: el certificado debe cubrir las dos salidas.
select pg_temp.cert(:'h1', '2026-06-01', '2026-06-30');
reset role; set local session_replication_role = replica;
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, salida_porteria, salida_porteria_autorizada) values (:'m1', :'tr', :'k1', :'v1', 'en_ruta', 1, '2026-07-02 23:30-04', true);
set local session_replication_role = origin; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.est(:'h1') = 'vencido | Venció el 30/06/2026, antes de la operación (02/07/2026). | salida 02/07/2026', 'con varias salidas debe regir en todas; el día se cuenta en hora de Bolivia');
rollback to savepoint caso;
-- El GPS no fija la salida: sin portería vale la fecha de la DEX y, sin ella, la de la factura.
reset role; set local session_replication_role = replica; update public.asignaciones set salida_porteria = null, salida_porteria_autorizada = null where id = :'a1';
insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values (:'a1', 'cambio_etapa', 'en_ruta', '2026-06-18 09:00-04', 'geocerca');
set local session_replication_role = origin; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.est(:'h1') = 'falta | hoy ' || pg_temp.dmy(pg_temp.hoy()), 'el GPS «en ruta» no fija la fecha de la operación');
select pg_temp.registrar(:'h1', jsonb_build_object('cuf', pg_temp.cuf(301), 'numero', '301', 'moneda', 'USD', 'total', 900));
select pg_temp.verificar(pg_temp.est(:'h1') = 'falta | factura 14/06/2026', 'sin salida ni DEX vale la emisión de la factura');
select public.gd_documento_crear(jsonb_build_object('expediente_id', :'h1', 'tipo', 'dex', 'numero', 'DEX-F-2', 'fecha', '2026-06-16'));
select pg_temp.verificar(pg_temp.est(:'h1') = 'falta | dex 16/06/2026', 'y la fecha de la DEX gana a la de la factura');
rollback to savepoint caso;
-- Expediente histórico: usa un certificado de la empresa que después venció, se reemplazó y se anuló.
select pg_temp.cert(null, '2026-01-01', '2026-06-30') as v0 \gset
select public.gd_vincular(:'h1', 'documento_corporativo', :'v0') ->> 'id' as lh \gset
select version_id as vh from public.gd_vinculos where id = :'lh' \gset
select pg_temp.carga(:'v0', 'copia-mejor', 'escaneo', 'Copia más legible');
select pg_temp.cert(null, '2026-07-01', '2027-06-30') as v1n \gset
select pg_temp.verificar(pg_temp.est(:'h1') = 'cubierto | Certificado de la empresa. | Venció el 30/06/2026. Era válido en la fecha de la operación. | salida 18/06/2026' and (select version_id = :'vh' from public.gd_vinculos where id = :'lh'), 'expediente histórico: el certificado venció y se renovó, y sigue cubriendo con la versión que se usó');
savepoint abierto;
select public.gd_documento_anular(:'v0', 'Lo reemplaza el de julio');
select pg_temp.verificar(pg_temp.est(:'h1') like 'falta%', 'anulado con el expediente todavía abierto: deja de cubrir');
rollback to savepoint abierto;
select public.gd_requisito_ajustar(id, '{"no_aplica":"Caso ficticio de prueba"}') from public.gd_requisitos where expediente_id = :'h1' and obligatorio and tipo <> 'certificado_origen';
select public.gd_expediente_cambiar(:'h1', 1, '{"estado":"cerrado"}', 'Operación histórica');
select public.gd_documento_anular(:'v0', 'Lo reemplaza el de julio');
select pg_temp.verificar(pg_temp.est(:'h1') like 'cubierto | Certificado de la empresa. | El certificado se anuló después de cerrar este expediente. |%' and public.gd_expediente_faltantes(:'h1') = '{}' and (public.gd_version_abrir(:'vh') ->> 'permitido')::boolean, 'anulado después del cierre: conserva la validez histórica, avisa y el archivo usado se sigue abriendo');
rollback to savepoint caso;
-- Sin operación todavía: se juzga con hoy y se avisa lo que está por vencer.
select pg_temp.abre('Vigencia: sin salida') as h2 \gset
savepoint futuro;
select pg_temp.cert(:'h2', pg_temp.hoy() - 300, pg_temp.hoy() + 20);
select pg_temp.verificar(pg_temp.est(:'h2') = 'cubierto | Vence el ' || pg_temp.dmy(pg_temp.hoy() + 20) || '. Si la salida es posterior, no cubrirá. | hoy ' || pg_temp.dmy(pg_temp.hoy()), 'sin fecha de operación cubre hoy, y avisa que está por vencer');
rollback to savepoint futuro;
select pg_temp.cert(:'h2', pg_temp.hoy() - 300, pg_temp.hoy() - 1);
select pg_temp.verificar(pg_temp.est(:'h2') like 'vencido | Venció el ' || pg_temp.dmy(pg_temp.hoy() - 1) || '. | hoy%', 'sin fecha de operación, uno ya vencido no cubre');
rollback to savepoint futuro;
select pg_temp.cert(:'h2', pg_temp.hoy() + 1, pg_temp.hoy() + 300);
select pg_temp.verificar(pg_temp.est(:'h2') like 'futuro | Rige desde el ' || pg_temp.dmy(pg_temp.hoy() + 1) || ': todavía no cubre. | hoy%', 'ni uno que todavía no empezó a regir');
rollback to savepoint futuro;
-- Cerrado sin salida, DEX ni factura: queda fijo el día del cierre.
select pg_temp.cert(:'h2', pg_temp.hoy() - 300, pg_temp.hoy() + 20);
select public.gd_requisito_ajustar(id, '{"no_aplica":"Caso ficticio de prueba"}') from public.gd_requisitos where expediente_id = :'h2' and obligatorio and tipo <> 'certificado_origen';
select public.gd_expediente_cambiar(:'h2', 1, '{"estado":"cerrado"}', 'Cierre ficticio');
select pg_temp.verificar(pg_temp.est(:'h2') = 'cubierto | cierre ' || pg_temp.dmy(pg_temp.hoy()), 'cerrado sin ninguna fecha: la vigencia queda juzgada al día del cierre');
rollback to savepoint vigencia;

-- 5 · Buscador ---------------------------------------------------------------------------------------------------------------------------
create function pg_temp.busca(p jsonb) returns text language sql as $$ select coalesce(string_agg(x ->> 'titulo', ', ' order by x ->> 'titulo'), '') from jsonb_array_elements(public.gd_bandeja('{"estado":"todos"}'::jsonb || p) -> 'filas') x $$;
select pg_temp.verificar(pg_temp.busca('{"q":"0101"}') = 'Harina para Balanceados' and pg_temp.busca('{"q":"dex-ficticia"}') = 'Harina a Perú' and pg_temp.busca('{"q":"ficti602"}') = 'Harina a Perú' and pg_temp.busca('{"q":"PERÚ"}') = 'Harina a Perú' and pg_temp.busca('{"q":"peru"}') = 'Harina a Perú'
  and pg_temp.busca('{"q":"inventados"}') = 'Harina para Balanceados' and pg_temp.busca(jsonb_build_object('q', lower(pg_temp.cuf(102)))) = 'Harina a Perú', 'busca por factura, documento, misión, título, cliente y CUF, con o sin tildes');
select pg_temp.verificar(pg_temp.busca('{"q":"%"}') = '' and pg_temp.busca('{"q":"har_na"}') = '', 'un comodín se busca como texto');
select pg_temp.verificar(pg_temp.busca('{"mercado":"exportacion"}') = 'Harina a Chile, Harina a Perú' and pg_temp.busca('{"pais":"CL"}') = 'Harina a Chile' and pg_temp.busca('{"alerta":"faltan"}') = 'Harina a Chile, Por clasificar' and pg_temp.busca('{"estado":"cerrado"}') = 'Harina a Perú, Harina para Balanceados', 'filtra por mercado, destino, faltantes y estado');

-- 6 · Permisos por persona -----------------------------------------------------------------------------------------------------------------
reset role;
create function pg_temp.coinciden(p_personas uuid[]) returns boolean language plpgsql as $$
declare u uuid; e uuid; a boolean; b boolean;
begin
  foreach u in array p_personas loop perform pg_temp.como(u);
    for e in select id from public.gd_expedientes loop a := public.gd_ve_expediente(e); b := public.gd__ve_usuario(u, e);
      if a is distinct from b then raise notice '% % % %', (select nombre from public.usuarios where id = u), (select titulo from public.gd_expedientes where id = e), a, b; return false; end if; end loop; end loop;
  return true;
end $$;
select pg_temp.verificar(pg_temp.coinciden(array[:'gg', :'con', :'conb', :'ven', :'otro', :'cex', :'alm', :'log', :'adm']::uuid[]), 'a quién se asigna y se avisa coincide con quién puede ver, para nueve personas y todos los expedientes');
select pg_temp.como(:'conb'); set local role authenticated;
select pg_temp.verificar(pg_temp.busca('{}') = 'Harina a Chile' and (public.gd_panel() ->> 'abiertos')::int = 1, 'la contadora de la planta B ve y cuenta solo su planta');
reset role; select pg_temp.como(:'otro'); set local role authenticated;
select pg_temp.verificar(pg_temp.busca('{}') = '' and pg_temp.error_de(format('select * from public.gd_requisitos_estado(%L)', :'x1')) like '42501%' and pg_temp.error_de(format('select * from public.gd_historial(%L)', :'x1')) like '42501%' and pg_temp.error_de(format('select * from public.gd_personas(%L)', :'x1')) like '42501%' and pg_temp.error_de(format('select * from public.gd_enlaces(%L)', :'x1')) like '42501%' and pg_temp.error_de(format('select * from public.gd_enlazables(%L, ''mision'')', :'x1')) like '42501%'
  and pg_temp.error_de('select public.gd_panel()') like '42501%' and pg_temp.error_de('select * from public.gd_comercio_exterior()') like '42501%' and pg_temp.error_de('select * from public.gd_almacen()') like '42501%' and not exists (select 1 from public.gd_requisitos where expediente_id is not null) and not exists (select 1 from public.gd_avisos), 'otro comercial no ve requisitos, historial, personas, panel, almacén ni avisos ajenos');
reset role; select pg_temp.como(:'log'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.gd_bandeja()') like '42501%' and pg_temp.error_de('select * from public.gd_personas()') like '42501%' and not (public.gd_yo() ->> 've')::boolean and not exists (select 1 from public.gd_requisitos), 'Logística no entra al módulo');
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.gd_panel()') like '42501%' and pg_temp.error_de(format('select public.gd_expediente_abrir(%L)', jsonb_build_object('titulo', 'Venta local', 'unidad_id', :'pa', 'mercado', 'nacional'))) like '42501%' and (select count(*) from public.clientes) = 0 and (select count(*) from public.erp_facturas) = 0, 'Comercio Exterior no abre ventas nacionales ni ve el panel, clientes o Finanzas');

-- 7 · Almacén: movimientos físicos sin facturas ni importes ----------------------------------------------------------------------------------
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select public.gd_expediente_cambiar(:'x1', 4, '{"estado":"abierto"}', 'Se reabre para la prueba');
reset role; select pg_temp.como(:'alm'); set local role authenticated;
select pg_temp.verificar((select string_agg(hecho || ':' || fecha || ':' || coalesce(kg::int, 0) || ':' || placa, ' ' order by ocurrido_en) from public.gd_almacen()) = 'carga:2026-06-17:28000:602AAA porteria:2026-06-18:0:602AAA', 'Almacén ve carga y portería con fecha, placa y kilos');
select pg_temp.verificar((select count(*) from public.gd_expedientes) + (select count(*) from public.gd_facturas) + (select count(*) from public.gd_documentos) + (select count(*) from public.gd_versiones) = 0 and pg_temp.error_de('select public.gd_bandeja()') like '42501%', 'y no ve expedientes, facturas ni archivos');
select public.gd_almacen_observar(:'x1', 'La balanza registró 27.950 kg');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_almacen_observar(%L, ''Diferencia inventada'')', :'x2')) like '42501%', 'no observa un expediente sin movimientos suyos');
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar((select responsable_id = :'cex' from public.gd_observaciones where expediente_id = :'x1' and detalle like 'Almacén: La balanza%') and (select texto like '%La balanza%' from public.gd_avisos where clase = 'observacion' and visto_en is null), 'la diferencia que anota Almacén llega al responsable del expediente');

-- 8 · Historial ---------------------------------------------------------------------------------------------------------------------------------
select pg_temp.verificar((select count(*) > 10 and bool_and(antes is null and despues is null) and bool_or(actor = 'Vendedora') and bool_or(motivo = 'El destino correcto es Perú') from public.gd_historial(:'x1')) and not exists (select 1 from public.gd_historial(:'x1') where que like 'reporte_sin%' and tabla = 'gd_documentos'),
  'Comercio Exterior ve qué pasó, quién y por qué, sin valores ni documentos reservados');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar((select bool_or(despues ->> 'pais' = 'PE' and antes ->> 'pais' = 'CO' and 'pais' = any (campos)) from public.gd_historial(:'x1')), 'la Gerencia ve además el valor anterior y el nuevo');

-- 9 · Panel de control -----------------------------------------------------------------------------------------------------------------------------
select public.gd_panel() as pan \gset
select pg_temp.verificar((:'pan'::jsonb ->> 'abiertos')::int = 3 and (:'pan'::jsonb ->> 'nacionales')::int = 1 and (:'pan'::jsonb ->> 'exportaciones')::int = 2 and (:'pan'::jsonb ->> 'cerrados_mes')::int = 1 and (:'pan'::jsonb ->> 'con_faltantes')::int = 2
  and :'pan'::jsonb -> 'condicion_fiscal' = '{"confirmada":1}' and :'pan'::jsonb -> 'vinculacion' = '{"pendiente":1}' and jsonb_array_length(:'pan'::jsonb -> 'certificados') = 1 and (:'pan'::jsonb -> 'respaldo' ->> 'listo')::boolean, 'el panel cuenta lo mismo que la bandeja');
select pg_temp.verificar((select sum((x ->> 'n')::int) from jsonb_array_elements(:'pan'::jsonb -> 'por_responsable') x) = (select count(*) from public.gd_observaciones o join public.gd_expedientes e on e.id = o.expediente_id where o.estado = 'abierta' and e.estado in ('abierto', 'completo')), 'las observaciones por responsable suman todas las abiertas');

reset role;
select pg_temp.verificar(exists (select 1 from public.gd_avisos) and not exists (select 1 from public.gd_avisos a where not public.gd__ve_usuario(a.usuario_id, a.expediente_id)) and not exists (select 1 from public.gd_avisos where usuario_id = :'gg') and not exists (select 1 from public.gd_avisos where usuario_id = :'conb' and expediente_id <> :'x2'),
  'nadie recibe avisos de un expediente que no ve, ni de lo que hizo uno mismo');
select pg_temp.como(:'gg'); set local role authenticated;

-- 10 · Sin atajos ni efectos en otros módulos -------------------------------------------------------------------------------------------------------
select pg_temp.verificar(pg_temp.error_de('update public.gd_requisitos set no_aplica = ''Atajo''') like '42501%' and pg_temp.error_de('insert into public.gd_avisos (usuario_id, expediente_id, clase, texto) select null, null, ''estado'', ''x''') like '42501%' and pg_temp.error_de('update public.gd_avisos set visto_en = now()') like '42501%', 'nadie escribe directo en requisitos ni avisos');
reset role; select set_config('request.jwt.claims', '{"role":"anon"}', true); set local role anon;
select pg_temp.verificar(pg_temp.error_de('select public.gd_bandeja()') like '42501%' and pg_temp.error_de('select public.gd_yo()') like '42501%' and pg_temp.error_de('select count(*) from public.gd_avisos') like '42501%', 'el visitante no llega a ninguna función ni tabla');
reset role; select set_config('request.jwt.claims', '{}', true);
select pg_temp.verificar(pg_temp.error_de('delete from public.gd_requisitos') like '55000%', 'los requisitos no se borran');
select pg_temp.verificar(pg_temp.huella() = :'antes', 'TODAS las tablas de los demás módulos (' || (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and relname not like 'gd\_%' and relname not in ('configuracion', 'configuracion_modulos', 'spatial_ref_sys')) || ') quedaron idénticas, fila por fila');
select pg_temp.verificar(not exists (select 1 from pg_trigger t join pg_proc p on p.oid = t.tgfoid where p.proname like 'gd\_%' and t.tgrelid::regclass::text not like 'gd\_%') and not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'gd\_%'
  and p.prosrc ~* '(insert into|update|delete from)\s+public\.(?!gd_|configuracion\s|configuracion$)'), 'ningún disparador ni escritura fuera del módulo');
rollback;
