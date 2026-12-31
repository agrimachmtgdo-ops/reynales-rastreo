-- Escenario inventado de Almacenes V2.2: 6.800 kg a granel y 2.740 kg envasados de una harina, 500 kg en entrega, dos camiones y tres ventas locales.
-- Lo usan la prueba 700, la de dos sesiones y la demostración. Quien lo incluye abre y cierra la transacción.
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$ begin if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if; raise notice 'ok - %', mensaje; end $$;
create function pg_temp.pide(p_sql text, p_texto text, p_mensaje text) returns void language plpgsql as $$
declare e text; begin begin execute p_sql; exception when others then e := sqlerrm; end; if e is null or e not like '%' || p_texto || '%' then raise exception 'FALLÓ: % (dijo: %)', p_mensaje, coalesce(e, 'nada'); end if; raise notice 'ok - %', p_mensaje; end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false) $$;
create function pg_temp.d(variadic p text[]) returns jsonb language sql as $$ select jsonb_object(p) || jsonb_build_object('uid', gen_random_uuid()) $$;
create function pg_temp.persona(p_nombre text, p_perfiles text[]) returns uuid language plpgsql as $$
declare v uuid; begin insert into auth.users (email) values (md5(p_nombre) || '@v22.test') returning id into v; update public.usuarios set activo = true, nombre = p_nombre, perfiles = p_perfiles where id = v; return v; end $$;
insert into public.empresa (razon_social, nombre_corto, ciudad) values ('Industrias Demostración S.A.', 'Demostración', 'Yacuiba') on conflict do nothing;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino 22', 'PE', 'destino', -15.8, -70), ('Fábrica 22', 'BO', 'fabrica', -22, -63.6);
select pg_temp.persona('Almacén Demo', '{almacen}') as alm, pg_temp.persona('Almacén Relevo', '{almacen}') as al2, pg_temp.persona('Producción Demo', '{produccion}') as pro, pg_temp.persona('Gerencia Demo', '{gerencia}') as ger, pg_temp.persona('Administrador Demo', '{administrador}') as adm,
       pg_temp.persona('Portería Demo', '{porteria}') as gua, pg_temp.persona('Planta Demo', '{planta}') as pla, pg_temp.persona('Comercial Demo', '{comercial}') as com \gset
insert into public.productos (nombre, presentacion) values ('Harina integral de soya', 'Sacos de 50 kg') returning id as har \gset
insert into public.productos (nombre, presentacion) values ('Soya en grano para leche', 'Sacos de 50 kg') returning id as sle \gset
insert into public.productos (nombre, presentacion, producto_base_id, clase_tamano) values ('Soya en grano para leche C-3', 'Sacos de 50 kg', :'sle', 'C-3') returning id as sc3 \gset
insert into public.productos (nombre, presentacion) values ('Soya industrial', 'Granel') returning id as ind \gset
insert into public.productos (nombre, presentacion) values ('Sésamo', 'Sacos de 50 kg') returning id as ses \gset
insert into public.productos (nombre, presentacion) values ('Grano partido', 'Big bag') returning id as gpa \gset
insert into public.lineas_planta (codigo, nombre, registro_produccion) values ('harina_prueba', 'Harina 22', 'estimado') returning id as lin \gset
insert into public.silos (codigo, nombre, tipo, linea_id, producto_id) values ('PTHIS-01', 'Silo de harina 1', 'silo', :'lin', :'har') returning id as si1 \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SI-04', 'Silo de grano 4', 'silo', :'ind') returning id as si4 \gset
insert into public.alm_sectores (nave, sector, creado_en) values ('Nave 1', 'Sector A', now() - interval '3 days') returning id as sa \gset
insert into public.alm_sectores (nave, sector, creado_en) values ('Nave 1', 'Sector B', now() - interval '3 days') returning id as sb \gset
insert into public.alm_sectores (nave, sector, creado_en) values ('Nave 2', 'Sector A', now() - interval '3 days') returning id as sc \gset
insert into public.alm_sectores (nave, sector, creado_en) values ('Galpón', 'GL-02', now() - interval '3 days') returning id as sg \gset
-- Un lote con su entrada de hace dos días, su lugar y sus parciales. Las unidades incluyen los parciales.
create function pg_temp.lote(p_codigo text, p_prod uuid, p_clase text, p_pres text, p_kg numeric, p_u int, p_sector uuid default null, p_silo uuid default null, p_par numeric[] default '{}', p_estado text default 'liberado') returns uuid language plpgsql as $$
declare v uuid; m uuid; o uuid; x numeric; t timestamptz := now() - interval '2 days';
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, clase, estado, origen, unidades_producidas, kg_producidos, silo_id, creado_en) values (p_prod, p_codigo, current_date - 2, current_date + 90, p_pres, p_clase, p_estado, 'inventario_inicial', p_u, p_kg, p_silo, t) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, creado_en) values (v, 'inventario_inicial', p_u, p_kg, t) returning id into m;
  if p_sector is not null then
    insert into public.alm_operaciones (uid, tipo, documento_tipo, documento_id, documento, producto_id, lote_id, metodo, destino_tipo, sector_id, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, ocurrido_en, registrado_en)
      values (gen_random_uuid(), 'ingreso', 'movimiento', m, 'Inventario inicial ' || p_codigo, p_prod, v, 'nominal', 'sector', p_sector, p_u, p_kg, p_u, p_kg, p_u, p_kg, t, t) returning id into o;
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id, registrado_en) values (m, v, p_sector, p_u, p_kg, o, t);
    foreach x in array p_par loop insert into public.alm_parciales (lote_id, sector_id, kg, operacion_id, registrado_en) values (v, p_sector, x, o, t); end loop;
    update public.lotes_producidos l set nave = (select nave from public.alm_sectores where id = p_sector) where l.id = v;
  end if;
  if p_clase = 'terminado' and p_estado = 'liberado' then
    insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos, cubre_lote, version_lote) values (v, 'laboratorio', 'Laboratorio de prueba', 'INF-22', array['calidad/' || v || '/informe.pdf'], true, null);
  end if;
  return v;
end $$;
create function pg_temp.respaldado(p_lote uuid) returns void language sql as $$ update public.analisis_lote set version_lote = public.calidad__version_lote(lote_id) where lote_id = p_lote $$;
select pg_temp.lote('HIS-101', :'har', 'terminado', 'granel', 7300, null, null, :'si1') as h1, pg_temp.lote('HIS-102', :'har', 'terminado', 'saco_50', 970, 20, :'sa', null, '{20}') as h2, pg_temp.lote('HIS-103', :'har', 'terminado', 'saco_50', 1770, 36, :'sb', null, '{20}') as h3,
       pg_temp.lote('SG-205', :'sc3', 'terminado', 'saco_50', 3300, 66, :'sc', null, '{}', 'retenido') as g5, pg_temp.lote('SI-402', :'ind', 'materia_prima', 'granel', 9110, null, null, :'si4') as i2, pg_temp.lote('SES-07', :'ses', 'aditivo', 'saco_50', 600, 12) as s7,
       pg_temp.lote('GP-34', :'gpa', 'subproducto', 'big_bag_1200', 1200, 1, :'sg') as p4 \gset
-- ENV-204: 500 kg envasados desde el silo que Almacenes todavía no recibió.
create function pg_temp.entrega(p_silo uuid, p_linea uuid, p_lote uuid, p_prod uuid, p_quien uuid, p_codigo text, p_sacos int, p_hace interval) returns uuid language plpgsql as $$
declare v uuid; l uuid;
begin
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, registrado_por, registrado_en) values (gen_random_uuid(), p_silo, p_linea, p_prod, 'saco_50', p_sacos, p_sacos * 50, now() - p_hace, p_quien, now() - p_hace) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, creado_en) values (p_lote, 'consumo', -p_sacos * 50, v, now() - p_hace);
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, unidades_producidas, kg_producidos) values (p_prod, p_codigo, current_date, current_date + 90, 'saco_50', 'en_analisis', p_sacos, p_sacos * 50) returning id into l;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, creado_en) values (l, 'produccion', p_sacos, p_sacos * 50, v, now() - p_hace);
  return v;
end $$;
select pg_temp.entrega(:'si1', :'lin', :'h1', :'har', :'pro', 'HIS-104', 10, interval '3 hours') as env \gset
select id as h4 from public.lotes_producidos where codigo = 'HIS-104' \gset
select pg_temp.respaldado(l.id) from public.lotes_producidos l where l.codigo in ('HIS-101', 'HIS-102', 'HIS-103');
-- Exportación: un camión habilitado y otro sin contrato.
insert into public.configuracion (clave, valor) values ('control_carga_desde', '"2020-01-01T00:00:00Z"'), ('exigir_contrato_anticipo', 'true'), ('erp_control_despacho', 'false'), ('inspeccion_obligatoria', 'true') on conflict (clave) do update set valor = excluded.valor;
update public.exi_politica set calidad_obligatoria = true;
insert into public.clientes (razon_social, pais) values ('Comercial Andina', 'PE') returning id as cl1 \gset
insert into public.clientes (razon_social, pais) values ('Distribuidora Sur', 'PE') returning id as cl2 \gset
insert into public.transportistas (razon_social) values ('Transporte de prueba') returning id as tra \gset
insert into public.conductores (transportista_id, nombre) values (:'tra', 'Chofer de prueba') returning id as cho \gset
create function pg_temp.camion(p_mision text, p_cli uuid, p_prod uuid, p_sacos int, p_placa text, p_tra uuid, p_cho uuid, p_contrato boolean) returns uuid language plpgsql as $$
declare v_ped uuid; v_env uuid; v_mis uuid; v_veh uuid; a uuid; v_des uuid := (select id from public.ubicaciones where nombre = 'Destino 22'); v_fab uuid := (select id from public.ubicaciones where nombre = 'Fábrica 22'); v_t numeric := p_sacos * 0.05;
begin
  insert into public.pedidos (cliente_id, producto, producto_id, presentacion, destino_id, incoterm, estado, toneladas, entrega_hasta) values (p_cli, (select nombre from public.productos where id = p_prod), p_prod, 'saco_50', v_des, 'CPT', 'confirmado', v_t, current_date + 30) returning id into v_ped;
  if p_contrato then insert into public.documentos_comerciales (pedido_id, tipo, ruta, sha256, bytes, mime) values (v_ped, 'contrato', 'pedidos/' || v_ped || '/contrato.pdf', repeat('a', 64), 100, 'application/pdf'); end if;
  insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, camiones_necesarios) values (v_ped, 1, v_t, current_date, current_date + 3, 1) returning id into v_env;
  insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, envio_id) values (p_cli, v_fab, v_des, p_prod, v_env) returning id into v_mis;
  update public.misiones set codigo = p_mision where id = v_mis;
  insert into public.vehiculos (transportista_id, placa) values (p_tra, p_placa) returning id into v_veh;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (v_mis, p_tra, p_cho, v_veh) returning id into a;
  return a;
end $$;
select pg_temp.camion('EX-501', :'cl1', :'har', 20, '1234DMO', :'tra', :'cho', true) as e1, pg_temp.camion('EX-502', :'cl2', :'har', 10, '5678DMO', :'tra', :'cho', false) as e2 \gset
create or replace function public.seguimiento_app_lista(p_asignacion uuid) returns boolean language sql stable security definer set search_path = public as 'select true';
-- Ventas locales: dos habilitadas y una por cobrar.
select id as uni from public.unidades_negocio where nombre = 'Yacuiba' \gset
create function pg_temp.nota(p_codigo text, p_cliente text, p_uni uuid, p_prod uuid, p_sacos int, p_estado text) returns uuid language plpgsql as $$
declare n uuid; t uuid; v_num int := regexp_replace(p_codigo, '\D', '', 'g')::int;
begin
  insert into public.terceros (nombre, documento) values (p_cliente, '2200' || v_num) returning id into t;
  insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, estado, total_lista, total) values (p_uni, 220000 + v_num, p_codigo, public.erp__hoy(), t, 'retiro', 'contado', p_estado, p_sacos * 100, p_sacos * 100) returning id into n;
  insert into public.vl_lineas (nota_id, producto_id, presentacion, sacos, kg_unidad, precio_lista, precio, descuento_pct, importe, orden) values (n, p_prod, 'saco_50', p_sacos, 50, 100, 100, 0, p_sacos * 100, 1);
  return n;
end $$;
select pg_temp.nota('VL-306', 'Avícola del Valle', :'uni', :'har', 5, 'lista') as v6, pg_temp.nota('VL-307', 'Cliente de mostrador', :'uni', :'har', 2, 'por_cobrar') as v7, pg_temp.nota('VL-308', 'Granja Central', :'uni', :'har', 3, 'lista') as v8 \gset
insert into public.terceros (nombre, documento) values ('Cuadrilla Norte', '22001') returning id as tcu \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla Norte', 'Responsable de prueba', :'tcu') returning id as cu1 \gset
insert into public.terceros (nombre, documento) values ('Cuadrilla Sur', '22002') returning id as tcs \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla Sur', 'Responsable de prueba', :'tcs') returning id as cu2 \gset
create function pg_temp.saldo(p_prod uuid) returns text language sql security definer as $$ select coalesce(sum(l.saldo_kg) filter (where l.presentacion = 'granel'), 0)::float || '/' || (coalesce(sum(l.saldo_kg) filter (where l.presentacion <> 'granel'), 0) - (select coalesce(sum(p.kg), 0) from public.alm__pendientes() p join public.lotes_producidos q on q.id = p.lote_id where q.producto_id = p_prod))::float from public.lotes_producidos l where l.producto_id = p_prod $$;
create function pg_temp.en(p_lote uuid, p_sector uuid) returns text language sql security definer as $$ select kg::float || '/' || unidades from public.alm__en_sector(p_lote, p_sector) $$;
grant execute on all functions in schema pg_temp to authenticated;
