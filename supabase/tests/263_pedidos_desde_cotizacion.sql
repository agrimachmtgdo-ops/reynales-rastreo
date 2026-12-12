-- Nuevo pedido · paso 2: generar con fecha de entrega, presentación del pedido y vincular un pedido
-- cargado a mano con su cotización aprobada. Todo se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

-- ---------- Datos ----------
select public.hoy_la_paz() as hoy \gset
insert into auth.users (email) values ('adm263@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'], nombre = 'Admin 263' where id = :'adm';
insert into auth.users (email) values ('com263a@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('com263b@reynales.test') returning id as comb \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('com263a@reynales.test', 'Comercial A 263', 'comercial') \g /dev/null
select public.registrar_personal('com263b@reynales.test', 'Comercial B 263', 'comercial') \g /dev/null
reset role;
update public.usuarios set perfiles = array['comercial'] where id in (:'coma', :'comb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente A 263', 'PE', :'coma') returning id as cla \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset

-- ---------- Presentación: texto → código ----------
select pg_temp.verificar(public.presentacion_codigo('Sacos de 50 kg') = 'saco_50', 'texto «Sacos de 50 kg» → saco_50');
select pg_temp.verificar(public.presentacion_codigo('Sacos de 40 kg') = 'saco_40', 'texto «Sacos de 40 kg» → saco_40');
select pg_temp.verificar(public.presentacion_codigo('Granel') = 'granel', 'texto «Granel» → granel');
select pg_temp.verificar(public.presentacion_codigo('Big bag 1.200 kg') = 'big_bag_1200', 'texto «Big bag 1.200 kg» → big_bag_1200');
select pg_temp.verificar(public.presentacion_codigo('') is null and public.presentacion_codigo('otra cosa') is null, 'texto vacío o desconocido → sin dato');

-- ---------- Generar con fecha límite de entrega ----------
select id as cot from public.cotizaciones where numero is not null and exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = cotizaciones.id)
 order by creado_en limit 1 \gset
update public.cotizacion_lineas set pedido_id = null, presentacion = 'Sacos de 50 kg' where cotizacion_id = :'cot';
update public.cotizaciones set cliente_id = :'cla', comercial_id = :'coma', estado = 'aprobada', aprobada_en = now(), pedido_id = null,
       lugar_id = :'puno', despacho_desde = :'hoy'::date + 2, despacho_hasta = :'hoy'::date + 12 where id = :'cot';
select p.nombre as producto from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
 where l.cotizacion_id = :'cot' order by l.orden limit 1 \gset
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.generar_pedido_cotizacion(%L, %L::date)$$, :'cot', (:'hoy'::date + 1)::text)) like 'La fecha límite de entrega (%) no puede ser anterior al inicio del despacho%',
  'la fecha de entrega no puede ser anterior al inicio del despacho');
select public.generar_pedido_cotizacion(:'cot', (:'hoy'::date + 16)) as pg1 \gset
select pg_temp.verificar((select entrega_hasta = :'hoy'::date + 16 and entrega_desde = :'hoy'::date + 2 and cotizacion_id = :'cot'::uuid
                            from public.pedidos where id = :'pg1'),
  'generar: la fecha límite es la de entrega que se indicó (no el fin del despacho)');
select pg_temp.verificar((select presentacion = 'saco_50' from public.pedidos where id = :'pg1'),
  'generar: la presentación de la cotización pasa al pedido como código');
select public.cancelar_pedido(:'pg1', 'Prueba 263: se carga de nuevo para vincular') \g /dev/null
select public.generar_pedido_cotizacion(:'cot') as pg2 \gset
select pg_temp.verificar((select entrega_hasta = :'hoy'::date + 12 from public.pedidos where id = :'pg2'),
  'generar sin fecha: usa el fin del despacho, como antes');
select public.cancelar_pedido(:'pg2', 'Prueba 263: se carga de nuevo para vincular') \g /dev/null

-- ---------- Vincular un pedido cargado a mano ----------
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cla', 'producto', :'producto', 'orden_compra', 'Prof. manual 263',
  'toneladas', 77, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT')) as man \gset
select pg_temp.verificar((select count(*) = 1 from public.cotizaciones_para_vincular(:'man') where id = :'cot'::uuid),
  'la cotización aprobada sin pedido aparece para vincular');
select pg_temp.como(:'comb');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.vincular_pedido_cotizacion(%L, %L)$$, :'man', :'cot')) like 'No puede vincular este pedido%',
  'el comercial de otro cliente no vincula');
select pg_temp.como(:'coma');
select public.vincular_pedido_cotizacion(:'man', :'cot', 'Es la proforma de este pedido') \g /dev/null
reset role;
select pg_temp.verificar((select cotizacion_id = :'cot'::uuid and toneladas = 77 and entrega_hasta = :'hoy'::date + 20 and presentacion = 'saco_50'
                            from public.pedidos where id = :'man'),
  'vincular: guarda el vínculo y la presentación sin cambiar toneladas ni fechas');
select pg_temp.verificar((select pedido_id = :'man'::uuid from public.cotizaciones where id = :'cot')
                         and exists (select 1 from public.cotizacion_lineas where cotizacion_id = :'cot' and pedido_id = :'man'),
  'vincular: la cotización y su línea apuntan al pedido');
select pg_temp.verificar(exists (select 1 from public.condiciones_pedido where pedido_id = :'man' and nota like '%vinculada después%'),
  'vincular: copia las condiciones cuando el pedido no tenía');
select pg_temp.verificar(exists (select 1 from public.cotizacion_eventos where cotizacion_id = :'cot' and pedido_id = :'man'
                                 and tipo = 'pedido_generado' and (detalle ->> 'vinculado')::boolean),
  'vincular: queda el evento (cierra la tarea «generar pedido» como al generar)');
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.vincular_pedido_cotizacion(%L, %L)$$, :'man', :'cot')) like 'Este pedido ya está vinculado%',
  'no se vincula dos veces');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.generar_pedido_cotizacion(%L)$$, :'cot')) like 'Esta cotización ya generó sus pedidos%',
  'una cotización vinculada ya no genera otro pedido');
select pg_temp.verificar((select count(*) = 0 from public.cotizaciones_para_vincular(:'man')),
  'un pedido vinculado ya no ofrece cotizaciones');

-- ---------- Presentación de un pedido abierto ----------
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.fijar_presentacion_pedido(%L, 'bolsa')$$, :'man')) like 'Elija la presentación%',
  'presentación desconocida se rechaza');
select public.fijar_presentacion_pedido(:'man', 'granel') \g /dev/null
select pg_temp.verificar((select presentacion = 'granel' from public.pedidos where id = :'man'), 'la presentación se cambia en un pedido abierto');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.fijar_presentacion_pedido(%L, 'granel')$$, :'pg1')) like 'El pedido está cerrado%',
  'un pedido cancelado no cambia la presentación');
reset role;

-- ---------- Permisos ----------
select pg_temp.verificar(not has_function_privilege('anon', 'public.vincular_pedido_cotizacion(uuid,uuid,text)', 'execute')
                         and not has_function_privilege('anon', 'public.generar_pedido_cotizacion(uuid,date)', 'execute')
                         and not has_function_privilege('anon', 'public.fijar_presentacion_pedido(uuid,text)', 'execute')
                         and not has_function_privilege('anon', 'public.cotizaciones_para_vincular(uuid)', 'execute'),
  'anon no ejecuta las funciones nuevas');
select pg_temp.verificar(to_regprocedure('public.generar_pedido_cotizacion(uuid)') is null, 'queda una sola versión de generar_pedido_cotizacion');

rollback;
