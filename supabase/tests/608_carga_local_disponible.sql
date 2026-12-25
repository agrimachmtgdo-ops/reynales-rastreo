-- Carga de ventas locales con varios lotes (20280531210000). Datos ficticios; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
insert into auth.users (email) values ('ven608@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('ger608@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('alm608@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('log608@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general');
-- Los interruptores generales quedan apagados, como hoy: el control de la venta local no depende de ellos.
update public.configuracion set valor = 'false'::jsonb where clave = 'lotes_bloquear_no_liberado';
update public.exi_politica set proteger_reservas = false, calidad_obligatoria = false;
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select public.erp__hoy() as hoy \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente ficticio 608', 'BO', '6080001') returning id as cli, tercero_id as ter \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto A 608', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as pa \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto B 608', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as pb \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 608', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
create function pg_temp.lote(p_cod text, p_prod uuid, p_sacos int, p_dias int, p_estado text default 'liberado', p_pres text default 'saco_50') returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
  values (p_prod, p_cod, public.erp__hoy() - 60, public.erp__hoy() + p_dias, p_pres, p_estado, 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres), 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres));
  return v;
end $$;
create function pg_temp.nota(p_ven uuid, p_unidad uuid, p_ter uuid, p_lineas jsonb) returns uuid language plpgsql as $$
declare v uuid;
begin
  perform pg_temp.como(p_ven);
  v := public.vl_nota_registrar(jsonb_build_object('unidad_id', p_unidad, 'tercero_id', p_ter, 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', p_lineas));
  update public.vl_notas set estado = 'lista' where id = v;
  return v;
end $$;
create function pg_temp.linea(p_nota uuid, p_prod uuid) returns uuid language sql as $$ select id from public.vl_lineas where nota_id = p_nota and producto_id = p_prod order by orden limit 1 $$;
-- Arma las cargas de una línea: pares lote, sacos.
create function pg_temp.c(p_linea uuid, variadic p text[]) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('linea_id', p_linea, 'lote_id', p[i], 'sacos', p[i + 1]::int) order by i) from generate_series(1, cardinality(p), 2) i
$$;
create function pg_temp.cargar(p_nota uuid, p jsonb) returns text language sql as $$ select pg_temp.falla(format('select public.vl_cargar(%L, %L)', p_nota, p)) $$;
create function pg_temp.cupo(p_unidad uuid, p_nota uuid, p_lote uuid) returns bigint language sql as $$ select cupo from public.vl_carga_lotes(p_unidad) where nota_id = p_nota and id = p_lote $$;

select pg_temp.como(:'ger');
select public.vl_precio_fijar(:'yac', :'pa', 210, null);
select public.vl_precio_fijar(:'yac', :'pb', 100, null);
-- Seis lotes que alcanzan justo para 460, con vencimientos en desorden, y cinco que no se pueden cargar.
select pg_temp.lote('A608-3', :'pa', 60, 90) as l3 \gset
select pg_temp.lote('A608-1', :'pa', 100, 30) as l1 \gset
select pg_temp.lote('A608-6', :'pa', 80, 150) as l6 \gset
select pg_temp.lote('A608-2', :'pa', 75, 60) as l2 \gset
select pg_temp.lote('A608-5', :'pa', 95, 130) as l5 \gset
select pg_temp.lote('A608-4', :'pa', 50, 120) as l4 \gset
select pg_temp.lote('A608-RET', :'pa', 500, 200, 'retenido') as xret \gset
select pg_temp.lote('A608-ANA', :'pa', 500, 200, 'en_analisis') as xana \gset
select pg_temp.lote('A608-RECH', :'pa', 500, 200, 'rechazado') as xrec \gset
select pg_temp.lote('A608-REPR', :'pa', 500, 200, 'en_reproceso') as xrep \gset
select pg_temp.lote('A608-VENC', :'pa', 500, -1) as xven \gset
select pg_temp.lote('B608-1', :'pb', 100, 90, 'liberado', 'saco_40') as lb \gset
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 460))) as n1 \gset
select pg_temp.linea(:'n1', :'pa') as i1 \gset

-- 1. Permisos y lectura.
select pg_temp.verificar(not has_function_privilege('anon', 'public.vl_carga_lotes(uuid)', 'execute') and not has_function_privilege('authenticated', 'public.vl__lotes_nota(uuid, uuid[])', 'execute')
  and has_function_privilege('authenticated', 'public.vl_carga_lotes(uuid)', 'execute'), 'la función interna está cerrada y no hay acceso anónimo');
select pg_temp.como(:'ven');
select pg_temp.verificar((select count(*) = 0 from public.vl_carga_lotes(:'yac')), 'quien no carga no lee los lotes de la carga');
select pg_temp.como(:'alm');
select pg_temp.verificar((select array_agg(codigo) from (select codigo from public.vl_carga_lotes(:'yac') where nota_id = :'n1' and cupo > 0) x) = '{A608-1,A608-2,A608-3,A608-4,A608-5,A608-6}'
  and (select sum(cupo) = 460 from public.vl_carga_lotes(:'yac') where nota_id = :'n1'), 'FEFO: los lotes salen por vencimiento y su disponible suma 460');
select pg_temp.verificar((select array_agg(impedimento order by codigo) from public.vl_carga_lotes(:'yac') where nota_id = :'n1' and cupo = 0) = array['En análisis', 'Rechazado', 'En reproceso', 'Retenido', 'Vencido'],
  'cada lote que no se puede cargar dice por qué');
select pg_temp.verificar(not exists (select 1 from public.vl_carga_lotes(:'yac') where nota_id = :'n1' and producto_id <> :'pa'), 'no se ofrecen lotes de otro producto');

-- 2. Lo que no se puede cargar, con los interruptores generales apagados.
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', x.id::text, '460')) like '%no tiene liberación válida (' || x.causa || ')%', 'no se carga un lote ' || x.causa)
  from (values (:'xret'::uuid, 'retenido'), (:'xana', 'en análisis'), (:'xrec', 'rechazado'), (:'xrep', 'en reproceso'), (:'xven', 'vencido')) x(id, causa);
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '50', :'l1', '50')) like '%lote repetido%', 'el mismo lote no va en dos filas');
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '101')) like '%A608-1 hay 100 sacos disponibles%', 'no se carga más de lo disponible en el lote');
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '100', :'l2', '75', :'l3', '60', :'l4', '50', :'l5', '95')) like '%380 de 460%', 'con 380 de 460 no se registra');
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'lb', '10')) like '%otro producto%', 'no se carga otro producto');
select pg_temp.verificar((select count(*) = 0 from public.vl_cargas where nota_id = :'n1') and (select sum(saldo_unidades) = 460 from public.lotes_producidos where id in (:'l1', :'l2', :'l3', :'l4', :'l5', :'l6')),
  'un intento rechazado no deja cargas ni descuentos a medias');

-- 3. Reservas: lo de otra venta no se toca; lo propio sí.
insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, presentacion)
values (:'cli', 'x', :'pa', :'dst', 'DAP', 'confirmado', 1.5, :'hoy'::date + 5, now(), 'saco_50') returning id as ped \gset
select public.exi_reservar(jsonb_build_object('pedido_id', :'ped', 'cantidad', 30, 'lote_id', :'l1')) ->> 'reservado_kg' as rk \gset
select pg_temp.verificar(pg_temp.cupo(:'yac', :'n1', :'l1') = 70, 'reservados 30 para un pedido: quedan 70 para la nota');
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '100', :'l2', '75', :'l3', '60', :'l4', '50', :'l5', '95', :'l6', '80')) like '%A608-1 hay 70 sacos disponibles para esta nota (30 sacos reservados para otra venta)%',
  'no se toma lo reservado para otra venta');
select public.exi_reserva_liberar((select id from public.exi_reservas where pedido_id = :'ped'), null, 'Prueba 608');
select public.exi_reservar(jsonb_build_object('linea_id', :'i1', 'cantidad', 40, 'lote_id', :'l2')) ->> 'reservado_kg' as rk \gset
select pg_temp.verificar(pg_temp.cupo(:'yac', :'n1', :'l2') = 75, 'lo reservado para esta misma nota sí se puede cargar');
select public.exi_retener(:'l3', 10, 'Muestra por repetir') as ret \gset
select pg_temp.verificar(pg_temp.cupo(:'yac', :'n1', :'l3') = 50, 'una retención parcial de Calidad baja lo disponible');
select public.exi_retencion_decidir(:'ret', 'liberar', null, 'Segunda muestra conforme') as rr \gset

-- 4. 460 sacos en seis lotes.
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '100', :'l2', '75', :'l3', '60', :'l4', '50', :'l5', '95', :'l6', '80')) is null, '460 sacos en seis lotes se registran');
select pg_temp.verificar((select count(*) = 6 and sum(sacos) = 460 and sum(kg) = 23000 from public.vl_cargas where nota_id = :'n1')
  and (select count(*) = 6 and sum(unidades) = -460 and sum(kg) = -23000 from public.movimientos_lote where nota_venta_id = :'n1' and tipo = 'carga')
  and (select bool_and(saldo_unidades = 0 and saldo_kg = 0) from public.lotes_producidos where id in (:'l1', :'l2', :'l3', :'l4', :'l5', :'l6')), 'cada lote queda con su cantidad y su descuento');
select pg_temp.verificar((select consumido_kg = 2000 and estado = 'consumida' from public.exi_reservas where linea_id = :'i1'), 'Reservas: la de la nota se convierte en salida');
select pg_temp.verificar((select sum(en_carga_kg) = 23000 from public.exi_existencias() where lote_id in (:'l1', :'l2', :'l3', :'l4', :'l5', :'l6')), 'Existencias: 23.000 kg en carga hasta que salga');
select pg_temp.verificar((select bool_and(public.exi_lote(id) -> 'ventas' -> 0 ->> 'cliente' = 'Cliente ficticio 608' and (public.exi_lote(id) -> 'ventas' -> 0 ->> 'sacos')::int > 0) from public.lotes_producidos where id in (:'l1', :'l2', :'l3', :'l4', :'l5', :'l6')),
  'Trazabilidad: cada lote llega hasta el cliente con sus sacos');
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '460')) like '%ya fue cargada: no se descuenta otra vez%', 'la misma nota no se descuenta dos veces');
select pg_temp.como(:'log');
select public.vl_salida(:'n1', '608ABC', 'Chofer ficticio');
select pg_temp.verificar((select estado = 'salio' from public.vl_notas where id = :'n1'), 'Portería registra la salida');

-- 5. Dos productos, una línea igual repetida y una nota que se anula.
select pg_temp.lote('A608-7', :'pa', 75, 90) as l7 \gset
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 40), jsonb_build_object('producto_id', :'pa', 'sacos', 40), jsonb_build_object('producto_id', :'pb', 'sacos', 20))) as n2 \gset
select id as j1 from public.vl_lineas where nota_id = :'n2' order by orden limit 1 \gset
select id as j2 from public.vl_lineas where nota_id = :'n2' order by orden offset 1 limit 1 \gset
select pg_temp.linea(:'n2', :'pb') as j3 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(:'j1', :'l7', '40') || pg_temp.c(:'j2', :'l7', '40') || pg_temp.c(:'j3', :'lb', '20')) like '%A608-7 hay 35 sacos%', 'el mismo lote en dos líneas se suma contra su saldo');
select pg_temp.lote('A608-8', :'pa', 5, 95) as l8 \gset
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(:'j1', :'l7', '40') || pg_temp.c(:'j2', :'l7', '35', :'l8', '5') || pg_temp.c(:'j3', :'lb', '20')) is null, 'dos productos se cargan completos');
select pg_temp.como(:'ger');
select public.vl_nota_anular(:'n2', 'Prueba 608');
select pg_temp.verificar((select saldo_unidades = 75 from public.lotes_producidos where id = :'l7') and (select saldo_unidades = 100 from public.lotes_producidos where id = :'lb'), 'al anular, cada lote recupera lo suyo');

-- 6. Kilos que no alcanzan para los sacos del lote.
select pg_temp.lote('A608-9', :'pa', 75, 90) as l9 \gset
update public.lotes_producidos set saldo_kg = 3740 where id = :'l9';
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 75))) as n3 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cupo(:'yac', :'n3', :'l9') = 74, 'con 3.740 kg un lote de 75 sacos da 74');
select pg_temp.verificar(pg_temp.cargar(:'n3', pg_temp.c(pg_temp.linea(:'n3', :'pa'), :'l9', '75')) like '%A608-9 hay 74 sacos%', 'el aviso es claro y no un error de la base');
rollback;
