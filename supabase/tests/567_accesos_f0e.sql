-- F0-E · accesos: quién abre el archivo de una factura, qué se anota como apertura y qué recibe una sesión que no es del panel.
\set ON_ERROR_STOP on
create function pg_temp.verificar(ok boolean, texto text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FALLÓ: %', texto; end if; raise notice 'ok - %', texto; end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false) $$;
-- «archivo,registro»: si la regla del depósito deja leer el archivo y qué responde abrir_documento.
create function pg_temp.abre(usuario uuid, doc uuid, ruta text) returns text language plpgsql as $$
declare v_archivo boolean; v_abre text;
begin
  perform pg_temp.como(usuario);
  set local role authenticated;
  select exists (select 1 from storage.objects where bucket_id = 'documentos' and name = ruta) into v_archivo;
  begin
    perform public.abrir_documento(doc); v_abre := 'abre';
  exception when others then v_abre := sqlstate;
  end;
  reset role;
  return v_archivo::text || ',' || v_abre;
end $$;

begin;
create temp table u (perfil text, id uuid);
do $$
declare p text; v uuid;
begin
  foreach p in array array['administrador', 'gerencia', 'tesoreria', 'comercial', 'logistica', 'almacen', 'produccion', 'planta', 'porteria'] loop
    insert into auth.users (email) values (p || '567@reynales.test') returning id into v;
    update public.usuarios set activo = true, nombre = p || ' 567', perfiles = array[p] where id = v;
    insert into u values (p, v);
  end loop;
  insert into auth.users (email) values ('otro567@reynales.test') returning id into v;
  update public.usuarios set activo = true, nombre = 'Otro comercial 567', perfiles = '{comercial}' where id = v;
  insert into u values ('comercial_ajeno', v);
  insert into auth.users (email) values ('cargo567@reynales.test') returning id into v;
  update public.usuarios set activo = true, nombre = 'Almacén con cargo 567', perfiles = '{almacen}' where id = v;
  insert into public.erp_cargos (usuario_id, cargo) values (v, 'contadora');
  insert into u values ('almacen_con_cargo', v), ('chofer', gen_random_uuid());
end $$;
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 567', 'PE', (select id from u where perfil = 'comercial')) returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, codigo, fuera_programa_motivo) values (:'cli', :'fab', :'dest', 'MSN-567', 'Prueba 567') returning id as m \gset
select :'m' || '/factura.pdf' as rf, :'m' || '/guia.pdf' as rg, :'m' || '/falta.pdf' as rx \gset
insert into storage.objects (bucket_id, name) values ('documentos', :'rf'), ('documentos', :'rg');
insert into public.documentos (mision_id, tipo, numero, ruta_archivo) values (:'m', 'factura', 'F-567', :'rf') returning id as df \gset
insert into public.documentos (mision_id, tipo, numero, ruta_archivo) values (:'m', 'guia', 'G-567', :'rg') returning id as dg \gset
insert into public.documentos (mision_id, tipo, numero, ruta_archivo) values (:'m', 'guia', 'G-568', :'rx') returning id as dx \gset

create temp table r as select perfil, pg_temp.abre(id, :'df', :'rf') as factura, pg_temp.abre(id, :'dg', :'rg') as guia from u;
select pg_temp.verificar((select count(*) = 6 from r where factura = 'true,abre' and perfil in ('administrador', 'gerencia', 'tesoreria', 'comercial', 'logistica', 'almacen_con_cargo')),
                         'abren la factura: administrador, gerencia, tesorería, el comercial del cliente, logística y quien tiene cargo en el ERP');
select pg_temp.verificar((select count(*) = 2 from r where factura = 'false,42501' and guia = 'true,abre' and perfil in ('almacen', 'produccion')),
                         'almacén y producción abren la guía, pero no la factura (ni por el enlace ni por el archivo)');
select pg_temp.verificar((select count(*) = 4 from r where factura = 'false,42501' and guia = 'false,42501' and perfil in ('comercial_ajeno', 'planta', 'porteria', 'chofer')),
                         'el comercial de otro cliente, la tableta, portería y el chofer no abren ninguno');
select pg_temp.verificar((select count(*) from public.descargas_documentos where documento_id in (:'df', :'dg')) = 6 + 8,
                         'solo se anotan las aperturas permitidas; un rechazo no deja apertura');
select pg_temp.verificar(pg_temp.abre((select id from u where perfil = 'gerencia'), :'dx', :'rx') = 'false,RD404'
                         and not exists (select 1 from public.descargas_documentos where documento_id = :'dx'), 'un archivo que falta avisa y no cuenta como abierto');

update public.configuracion set valor = 'false' where clave = 'facturas_ve_logistica';
select pg_temp.verificar(pg_temp.abre((select id from u where perfil = 'logistica'), :'df', :'rf') = 'false,42501'
                         and pg_temp.abre((select id from u where perfil = 'logistica'), :'dg', :'rg') = 'true,abre', 'con el interruptor apagado, logística deja de abrir facturas y conserva las guías');
-- Restricción por planta: con plantas asignadas en Finanzas, el alcance se reduce también por enlace directo.
insert into public.unidades_negocio (nombre) values ('Planta 567') returning id as pla \gset
insert into public.fin_usuario_unidades (usuario_id, unidad_id) select id, :'pla' from u where perfil in ('tesoreria', 'almacen_con_cargo');
select pg_temp.verificar((select bool_and(pg_temp.abre(id, :'df', :'rf') = 'false,42501' and pg_temp.abre(id, :'dg', :'rg') = 'true,abre') from u where perfil in ('tesoreria', 'almacen_con_cargo')),
                         'quien está limitado a otra planta no abre la factura; conserva las guías de su perfil');
select pg_temp.verificar((select bool_and(pg_temp.abre(id, :'df', :'rf') = 'true,abre') from u where perfil in ('administrador', 'gerencia')), 'Administrador y Gerencia conservan su acceso');
delete from public.fin_usuario_unidades where unidad_id = :'pla';
select pg_temp.como((select id from u where perfil = 'almacen'));
set local role authenticated;
select pg_temp.verificar((select numero from public.documentos where id = :'df') = 'F-567', 'almacén sigue viendo que la factura existe: los controles de documentos no cambian');
reset role;

-- Sesión que no es del panel: las auxiliares no entregan nada; con usuario activo o tarea interna, sí.
insert into public.terceros (nombre, documento) values ('Tercero 567', '5670001') returning id as ter \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla 567', 'Jefe 567', :'ter') returning id as cua \gset
select pg_temp.como((select id from u where perfil = 'chofer'));
set local role authenticated;
select pg_temp.verificar(public.erp_roles_tercero(:'ter') = '{}' and public.fin_tercero_roles(:'ter') = '{}' and public.tipo_cuadrilla_en(:'cua', null) is null
                         and not exists (select 1 from public.vl_plantas), 'la sesión del chofer no obtiene datos de terceros, cuadrillas ni plantas de venta');
reset role;
select pg_temp.como((select id from u where perfil = 'gerencia'));
set local role authenticated;
select pg_temp.verificar(public.erp_roles_tercero(:'ter') = '{cuadrilla}' and 'cuadrilla' = any(public.fin_tercero_roles(:'ter')) and public.tipo_cuadrilla_en(:'cua', null) is not null
                         and exists (select 1 from public.vl_plantas), 'un usuario activo del panel recibe lo mismo que antes');
reset role;
select set_config('request.jwt.claims', '{}', false);
select pg_temp.verificar(public.erp_roles_tercero(:'ter') = '{cuadrilla}', 'las tareas internas de la base siguen calculando');
select pg_temp.verificar(not exists (select 1 from information_schema.role_table_grants where grantee = 'anon' and table_schema = 'public'
                                      and table_name in ('configuracion', 'tramos', 'operadores_transbordo', 'cxc_limites_credito')), 'los visitantes ya no conservan permisos en esas tablas');

-- Cargos del ERP: los importes de compras, proveedores y bancos son de Finanzas; Despacho conserva fletes y estiba; Comercial, ventas.
do $$
declare c text; v uuid;
begin
  foreach c in array array['gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora', 'despacho', 'comercial'] loop
    insert into auth.users (email) values ('c-' || c || '567@reynales.test') returning id into v;
    update public.usuarios set activo = true, nombre = 'Cargo ' || c || ' 567', perfiles = array[case when c = 'comercial' then 'comercial' else 'logistica' end] where id = v;
    delete from public.erp_cargos where cargo = c and c = 'gerente_general';
    insert into public.erp_cargos (usuario_id, cargo) values (v, c);
    insert into u values ('c_' || c, v);
  end loop;
end $$;
select id as gg from u where perfil = 'c_gerente_general' \gset
insert into public.erp_cuentas_bancarias (tercero_id, banco, numero, titular, moneda) values (:'ter', 'Banco Ejemplo', '5670', 'Tercero 567', 'BOB');
insert into public.erp_libro (tercero_id, moneda, monto, fecha, tipo, concepto, origen_tipo, origen_id) values (:'ter', 'BOB', 567, current_date, 'deuda', 'Deuda 567', 'compra', gen_random_uuid());
insert into public.erp_compras (tercero_id, moneda, forma_pago, total, registrado_por) values (:'ter', 'BOB', 'credito', 567, :'gg');
insert into public.erp_fletes (tercero_id, modalidad, total, registrado_por) values (:'ter', 'viaje', 567, :'gg');
create function pg_temp.ve(usuario uuid) returns text language plpgsql as $$
declare v text; t uuid := (select id from public.terceros where nombre = 'Tercero 567');
begin
  perform pg_temp.como(usuario);
  set local role authenticated;
  select concat_ws(' ',
    case when exists (select 1 from public.erp_compras_lista(null) where tercero_id = t) then 'compras' end,
    case when exists (select 1 from public.erp_saldos() where tercero_id = t) then 'saldos' end,
    case when exists (select 1 from public.erp_compras) or exists (select 1 from public.erp_libro) or exists (select 1 from public.erp_cuentas_bancarias) then 'tablas' end,
    case when exists (select 1 from public.erp_terceros(null) where id = t and cuenta is not null) then 'cuenta' end,
    case when exists (select 1 from public.erp_pendientes() where clase = 'compra') then 'firma-compra' end,
    case when exists (select 1 from public.erp_pendientes() where clase = 'flete') then 'firma-flete' end,
    case when exists (select 1 from public.erp_fletes_lista() where tercero_id = t) and exists (select 1 from public.erp_fletes) then 'fletes' end,
    case when exists (select 1 from public.erp_terceros(null) where id = t) then 'terceros' end,
    case when public.erp_ve_ventas() then 'ventas' end) into v;
  reset role;
  return v;
end $$;
create temp table ve as select perfil, pg_temp.ve(id) as v from u where perfil ~ '^c_' or perfil in ('administrador', 'comercial', 'logistica', 'almacen', 'produccion', 'porteria', 'planta', 'chofer');
select pg_temp.verificar((select count(*) = 5 from ve where v = 'compras saldos tablas cuenta firma-compra firma-flete fletes terceros ventas'
                           and perfil in ('administrador', 'c_gerente_general', 'c_jefe_adm_financiero', 'c_auxiliar_adm', 'c_contadora')), 'Administrador, Gerencia General y los cargos financieros conservan compras, saldos, bancos y aprobaciones');
select pg_temp.verificar((select v = 'firma-flete fletes terceros ventas' from ve where perfil = 'c_despacho'), 'el cargo Despacho conserva fletes y terceros; no ve compras, saldos ni cuentas bancarias');
select pg_temp.verificar((select count(*) = 2 from ve where v = 'terceros ventas' and perfil in ('c_comercial', 'comercial')), 'Comercial, con cargo o sin él, conserva clientes y ventas; no ve compras, saldos ni cuentas bancarias');
select pg_temp.verificar((select count(*) = 6 from ve where v = '' and perfil in ('logistica', 'almacen', 'produccion', 'porteria', 'planta', 'chofer')), 'Logística, Almacén, Producción, Portería, la tableta y el chofer no ven importes de Finanzas');
select pg_temp.verificar(pg_temp.abre((select id from u where perfil = 'c_comercial'), :'df', :'rf') = 'false,42501' and pg_temp.abre((select id from u where perfil = 'c_contadora'), :'df', :'rf') = 'true,abre',
                         'el cargo Comercial no abre facturas de clientes ajenos; la Contadora sí');
rollback;
