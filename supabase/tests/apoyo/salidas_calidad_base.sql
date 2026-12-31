-- Datos inventados de las pruebas 662, 663 y 665: personas de cada perfil, tres camiones con carga cerrada, lotes en cada estado y una venta local pagada.
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;
-- Respaldo suficiente: informe con número y archivo que cubre toda la producción del lote. Vale antes y después del módulo de Calidad.
create function pg_temp.respaldar(p_lote uuid) returns void language plpgsql as $$
declare v uuid;
begin
  insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (p_lote, 'laboratorio', 'Laboratorio de prueba 66', 'INF-66', array['calidad/' || p_lote || '/informe.pdf']) returning id into v;
  if to_regprocedure('public.calidad__version_lote(uuid)') is not null then
    execute 'update public.analisis_lote set cubre_lote = true, version_lote = public.calidad__version_lote(lote_id) where id = $1' using v;
  end if;
end $$;
begin;
create function pg_temp.persona(p_nombre text, p_perfiles text[]) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into auth.users (email) values (lower(p_nombre) || '@salidas.test') returning id into v;
  update public.usuarios set activo = true, nombre = 'Persona ' || p_nombre, perfiles = p_perfiles where id = v;
  return v;
end $$;
select pg_temp.persona('Log66', '{logistica}') as log, pg_temp.persona('Alm66', '{almacen}') as alm, pg_temp.persona('Pro66', '{produccion}') as pro, pg_temp.persona('Com66', '{comercial}') as com,
       pg_temp.persona('Ger66', '{gerencia}') as ger, pg_temp.persona('Geb66', '{gerencia}') as geb, pg_temp.persona('Gua66', '{porteria}') as gua, pg_temp.persona('Adm66', '{administrador}') as adm, pg_temp.persona('Pla66', '{planta}') as pla,
       pg_temp.persona('Cal66', '{produccion}') as cal, pg_temp.persona('Sup66', '{produccion}') as sup, pg_temp.persona('Tes66', '{tesoreria}') as tes \gset
delete from public.erp_cargos where cargo = 'gerente_general';
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general');
insert into public.clientes (razon_social, pais) values ('Cliente de prueba 66', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina de prueba 66', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Transporte de prueba 66') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 66') returning id as c1 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta) values (:'cli', 'Harina de prueba 66', :'dest', 'CPT', 'confirmado', 87, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente) values (:'ped', 1, 87, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id) values (:'cli', :'fab', :'dest', :'prod', 'F-66', :'env') returning id as m1 \gset
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 3, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds') returning id as s1 \gset
create function pg_temp.camion(p_placa text, p_mision uuid, p_tr uuid, p_ch uuid, p_sol uuid) returns uuid language plpgsql as $$
declare v uuid; a uuid;
begin
  insert into public.vehiculos (transportista_id, placa) values (p_tr, p_placa) returning id into v;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id) values (p_mision, p_tr, p_ch, v, p_sol) returning id into a;
  update public.asignaciones set llegada_fabrica = now() - interval '3 hours' where id = a;
  insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (a, 'documentos', 'Contrato en firma');
  return a;
end $$;
select pg_temp.camion('066AAA', :'m1', :'t1', :'c1', :'s1') as a1, pg_temp.camion('066BBB', :'m1', :'t1', :'c1', :'s1') as a2, pg_temp.camion('066CCC', :'m1', :'t1', :'c1', :'s1') as a3 \gset
insert into public.configuracion (clave, valor) values ('erp_control_despacho', 'false') on conflict (clave) do update set valor = excluded.valor;
insert into public.configuracion (clave, valor) values ('inspeccion_obligatoria', 'false') on conflict (clave) do update set valor = excluded.valor;
create or replace function public.seguimiento_app_lista(p_asignacion uuid) returns boolean language sql stable security definer set search_path = public as 'select true';
create function pg_temp.lote(p_codigo text, p_producto uuid, p_estado text default 'liberado', p_pres text default 'saco_50', p_dias int default 60) returns uuid language plpgsql as $$
declare v uuid; v_kg numeric := 100 * public.kg_por_unidad(p_pres);
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
    values (p_producto, p_codigo, current_date - 30, public.erp__hoy() + p_dias, p_pres, p_estado, 'inventario_inicial', 100, v_kg, 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', 100, v_kg);
  return v;
end $$;
select pg_temp.lote('P66-LIB', :'prod') as lib, pg_temp.lote('P66-ANA', :'prod', 'en_analisis') as ana, pg_temp.lote('P66-RET', :'prod', 'retenido') as ret, pg_temp.lote('P66-REC', :'prod', 'rechazado') as rec, pg_temp.lote('P66-VEN', :'prod', 'liberado', 'saco_50', -1) as ven \gset
-- Con sus requisitos sanitarios cumplidos: a los lotes sin liberar solo les falta el dictamen.
select count(pg_temp.respaldar(id)::text) as respaldados from public.lotes_producidos where codigo like 'P66-%' \gset
-- Venta local pagada, lista para cargar.
insert into public.productos (nombre, presentacion) values ('Harina local 66', 'Sacos de 40 kg') returning id as ploc \gset
select pg_temp.lote('P66-LOC', :'ploc', 'liberado', 'saco_40') as loc \gset
select pg_temp.respaldar(:'loc');
insert into public.terceros (nombre, documento) values ('Comprador de prueba 66', '6600066') returning id as ter \gset
select id as uni from public.unidades_negocio where nombre = 'Yacuiba' \gset
create function pg_temp.nota(p_codigo text, p_uni uuid, p_ter uuid, p_prod uuid) returns uuid language plpgsql as $$
declare n uuid;
begin
  insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, estado, placa, conductor, total_lista, total)
    values (p_uni, 660000 + (random() * 9000)::int, p_codigo, public.erp__hoy(), p_ter, 'retiro', 'contado', 'lista', '066VLO', 'Retira 66', 1000, 1000) returning id into n;
  insert into public.vl_lineas (nota_id, producto_id, presentacion, sacos, kg_unidad, precio_lista, precio, descuento_pct, importe, orden) values (n, p_prod, 'saco_40', 10, 40, 100, 100, 0, 1000, 1);
  return n;
end $$;
