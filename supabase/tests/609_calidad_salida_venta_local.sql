-- Calidad al dar salida a una venta local (20280531230000). Datos ficticios; todo se deshace.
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
insert into auth.users (email) values ('ven609@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('ger609@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('alm609@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('log609@reynales.test') returning id as log \gset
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
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente ficticio 609', 'BO', '6090001') returning id as cli, tercero_id as ter \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto A 609', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as pa \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto B 609', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as pb \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 609', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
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

select pg_temp.como(:'ger');
select public.vl_precio_fijar(:'yac', :'pa', 210, null);
select pg_temp.lote('A609-1', :'pa', 100, 30) as l1 \gset
select pg_temp.lote('A609-2', :'pa', 75, 60) as l2 \gset
select pg_temp.lote('A609-3', :'pa', 60, 90) as l3 \gset
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 200))) as n1 \gset
select pg_temp.linea(:'n1', :'pa') as i1 \gset
select pg_temp.como(:'alm');
-- Los lotes 1 y 2 van enteros al vehículo: su saldo en planta queda en cero.
select pg_temp.verificar(pg_temp.cargar(:'n1', pg_temp.c(:'i1', :'l1', '100', :'l2', '75', :'l3', '25')) is null, 'la nota se carga con tres lotes liberados');
select pg_temp.verificar(not public.exi_calidad_obligatoria(), 'los interruptores generales están apagados');
create function pg_temp.salir(p_nota uuid) returns text language sql as $$ select pg_temp.falla(format('select public.vl_salida(%L, ''609ABC'', ''Chofer ficticio'')', p_nota)) $$;
-- Todo lo que la salida no debe tocar: saldos, movimientos, cargas y avisos.
create function pg_temp.foto(p_nota uuid) returns text language sql as $$
  select md5(concat((select string_agg(concat(l.id, l.estado, l.saldo_unidades, l.saldo_kg), ',' order by l.id) from public.lotes_producidos l where l.codigo like 'A609-%'),
    (select string_agg(m::text, ',' order by m.id) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.codigo like 'A609-%'),
    (select string_agg(c::text, ',' order by c.id) from public.vl_cargas c where c.nota_id = p_nota), (select count(*) from public.exi_eventos)))
$$;

-- 1. Cada estado que Calidad puede poner después de cargar impide la salida, con los interruptores apagados.
create function pg_temp.con_estado(p_nota uuid, p_lote uuid, p_estado text) returns text language plpgsql as $$
declare v text; v_antes text; v_igual boolean;
begin
  begin
    alter table public.lotes_producidos disable trigger user;
    update public.lotes_producidos set estado = p_estado where id = p_lote;
    alter table public.lotes_producidos enable trigger user;
    v_antes := pg_temp.foto(p_nota);
    v := pg_temp.salir(p_nota);
    v_igual := v_antes = pg_temp.foto(p_nota) and (select estado = 'cargada' and salida_en is null from public.vl_notas where id = p_nota);
    raise exception using errcode = 'P0609';
  exception when sqlstate 'P0609' then null;
  end;
  return case when v_igual then '' else 'CAMBIÓ ALGO · ' end || coalesce(v, 'salió');
end $$;
select pg_temp.verificar(pg_temp.con_estado(:'n1', :'l2', x.estado) like 'No puede salir la nota %: Calidad objeta A609-2 (' || x.causa || ').%', 'un lote cargado que pasa a ' || x.causa || ' impide la salida y no cambia nada')
  from (values ('retenido', 'retenido'), ('rechazado', 'rechazado'), ('en_reproceso', 'en reproceso'), ('en_analisis', 'en análisis')) x(estado, causa);

-- 2. Con las acciones de Calidad: se revoca la liberación y se retiene una parte de lo que está arriba.
select pg_temp.como(:'alm');
select public.decidir_lote(:'l1', 'retener', 'Se revoca la liberación por muestra dudosa');
select public.exi_retener(:'l3', 40, 'Parte de los sacos del vehículo en duda') as ret \gset
select pg_temp.como(:'log');
select pg_temp.foto(:'n1') as antes \gset
select pg_temp.verificar(pg_temp.salir(:'n1') like '%objeta A609-1 (retenido), A609-3 (retenido en parte).%', 'el mensaje nombra todos los lotes objetados, aunque su saldo en planta sea cero');
select pg_temp.verificar(pg_temp.foto(:'n1') = :'antes' and (select estado = 'cargada' from public.vl_notas where id = :'n1'), 'la nota sigue cargada; saldos, movimientos y cargas quedan iguales');

-- 3. Calidad resuelve y la salida se habilita, sin descontar otra vez.
select pg_temp.como(:'alm');
select public.exi_retencion_decidir(:'ret', 'liberar', null, 'Segunda muestra conforme') as rr \gset
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.salir(:'n1') like '%objeta A609-1 (retenido).%', 'mientras quede uno sin resolver, no sale');
alter table public.lotes_producidos disable trigger user;
update public.lotes_producidos set estado = 'liberado' where id = :'l1';
alter table public.lotes_producidos enable trigger user;
select pg_temp.foto(:'n1') as antes \gset
select pg_temp.verificar(pg_temp.salir(:'n1') is null, 'con todo resuelto por Calidad, la salida se acepta');
select pg_temp.verificar((select estado = 'salio' and salida_por = :'log' from public.vl_notas where id = :'n1'), 'la nota queda como salida, con quien la registró');
select pg_temp.verificar(pg_temp.foto(:'n1') = :'antes', 'la salida no agrega movimientos ni cambia saldos');
select pg_temp.verificar((select count(*) = 3 and sum(kg) = -10000 from public.movimientos_lote where nota_venta_id = :'n1'), 'hay un solo descuento por lote: 10.000 kg');
select pg_temp.verificar(pg_temp.salir(:'n1') like '%no está esperando salida%', 'la misma nota no sale dos veces');

-- 4. Un lote que venció estando cargado tampoco tiene liberación vigente.
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 10))) as n2 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(pg_temp.linea(:'n2', :'pa'), :'l3', '10')) is null, 'segunda nota cargada');
alter table public.lotes_producidos disable trigger user;
update public.lotes_producidos set vence = public.erp__hoy() - 1 where id = :'l3';
alter table public.lotes_producidos enable trigger user;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.salir(:'n2') like '%A609-3 (vencido)%', 'un lote vencido impide la salida');
-- Si se anula, los sacos vuelven y la nota ya no depende de Calidad.
select pg_temp.como(:'ger');
select public.vl_nota_anular(:'n2', 'Prueba 609');
select pg_temp.verificar((select saldo_unidades = 35 from public.lotes_producidos where id = :'l3'), 'anular la nota devuelve los sacos al lote');

-- 5. Los camiones siguen con sus interruptores.
select pg_temp.verificar(pg_get_functiondef('public.exi__trg_salida'::regproc) similar to '%(exi_calidad_obligatoria\(\)|calidad\_\_decide\(new.id, null, r.lote_id, r.causa\) d\)) and j ->> ''salida_porteria''%', 'el camión sigue dependiendo de «Calidad obligatoria»');
rollback;
