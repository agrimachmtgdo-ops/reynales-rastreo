-- Corrección 2 · el seguimiento avanza solo.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('ger249@reynales.test', '{"nombre": "Gerente 249"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('com249@reynales.test', '{"nombre": "Comercial 249"}') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

-- Cliente nuevo, su chat y un prospecto rápido de ese chat (sin cliente, como en la prueba del 6-dic).
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 249', 'BO', :'com') returning id as cli \gset
insert into public.wa_conversaciones (telefono, nombre_perfil) values ('59176000901', 'Saray 249') returning id as conv \gset
insert into public.prospectos (empresa, pais, origen, conversacion_id, comercial_id) values ('Saray 249', 'Perú', 'whatsapp', :'conv', :'com') returning id as pro \gset
update public.wa_conversaciones set cliente_id = :'cli' where id = :'conv';

-- Una cotización de ese cliente, salida del chat, todavía en borrador.
select id as cot from public.cotizaciones where numero is not null and estado in ('enviada', 'aprobada', 'perdida') order by creado_en limit 1 \gset
update public.cotizacion_lineas set pedido_id = null where cotizacion_id = :'cot';
update public.cotizaciones set cliente_id = :'cli', conversacion_id = :'conv', comercial_id = :'com', estado = 'borrador',
       emitida_en = null, aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null, aprobacion_tipo = null,
       aprobacion_nota = null, perdida_motivo = null, perdida_detalle = null, pedido_id = null, proximo_seguimiento = null
 where id = :'cot';
update public.cotizaciones o set estado = 'perdida', perdida_motivo = 'otro' where o.cliente_id = :'cli' and o.id <> :'cot';
select pg_temp.verificar((select estado = 'nuevo' from public.prospectos where id = :'pro'), 'antes de emitir sigue Nuevo');

-- Emitir → Cotizado en el momento, unido al cliente.
update public.cotizaciones set emitida_en = now(), estado = 'enviada' where id = :'cot';
select pg_temp.verificar((select estado = 'cotizado' and cliente_id = :'cli'::uuid from public.prospectos where id = :'pro'), 'al emitir: Cotizado y unido al cliente');
select pg_temp.verificar(exists (select 1 from public.prospectos_historial where prospecto_id = :'pro' and detalle like 'Cotizado: se emitió % (automático)'),
                         'queda anotado como automático');

-- Tareas del WhatsApp: «consulta» y «generar pedido».
insert into public.tareas_comerciales (titulo, vence_en, responsable_id, cliente_id, cotizacion_id, origen)
values ('Responder consulta sobre la proforma 999/26', now(), :'com', :'cli', :'cot', 'whatsapp') returning id as t_consulta \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), aprobada_registrada_en = now(), aprobacion_tipo = 'whatsapp',
       aprobacion_nota = 'Prueba 249 pulsó «Acepto la proforma» por WhatsApp' where id = :'cot';
select pg_temp.verificar((select estado = 'hecha' and cerrada_sola and resultado like '%se aprobó%' from public.tareas_comerciales where id = :'t_consulta'),
                         'la consulta se cierra sola al aprobarse');
insert into public.tareas_comerciales (titulo, vence_en, responsable_id, cliente_id, cotizacion_id, origen)
values ('Proforma 999/26 aceptada por WhatsApp: generar pedido', now(), :'com', :'cli', :'cot', 'whatsapp') returning id as t_pedido \gset
select pg_temp.verificar((select tipo = 'generar_pedido' from public.tareas_comerciales where id = :'t_pedido'), 'la tarea se reconoce como «generar pedido»');

-- Pedido generado → Ganado y la tarea se cierra.
select id as ped, codigo as ped_cod from public.pedidos where estado <> 'cancelado' order by creado_en limit 1 \gset
update public.cotizaciones set pedido_id = :'ped' where id = :'cot';
insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo) values (:'cot', :'ped', 'pedido_generado');
select pg_temp.verificar((select estado = 'ganado' from public.prospectos where id = :'pro'), 'al generar el pedido: Ganado en el momento');
select pg_temp.verificar((select estado = 'hecha' and cerrada_sola and resultado like '%' || :'ped_cod' from public.tareas_comerciales where id = :'t_pedido'),
                         'la tarea «generar pedido» se cierra sola con el número del pedido');

-- Anular con pedido activo: no se puede; un comercial tampoco.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, 'prueba', null)$$, :'cot')) like 'Solo administración y gerencia%',
                         'el comercial no anula');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, 'prueba', null)$$, :'cot')) like '%tiene el pedido ' || :'ped_cod' || ' activo%',
                         'con pedido activo no se anula');
select pg_temp.verificar((select count(*) = 1 from public.cotizacion_pedidos_activos(:'cot')), 'la ficha ve el pedido activo');
reset role;

-- Cancelar el pedido → vuelve a Cotizado, la tarea no se reabre y se crea «revisar pedido cancelado».
update public.pedidos set estado = 'cancelado', motivo_cancelacion = 'Prueba 249' where id = :'ped';
select pg_temp.verificar((select estado = 'cotizado' from public.prospectos where id = :'pro'), 'pedido cancelado: el prospecto vuelve a Cotizado');
select pg_temp.verificar((select estado = 'hecha' from public.tareas_comerciales where id = :'t_pedido'), 'la tarea «generar pedido» no se reabre');
select pg_temp.verificar(exists (select 1 from public.tareas_comerciales where cotizacion_id = :'cot' and tipo = 'revisar_cancelado' and estado = 'pendiente'
                                   and titulo like 'Revisar pedido cancelado ' || :'ped_cod' || '%' and responsable_id = :'com'), 'se crea «revisar pedido cancelado»');

-- Ahora sí se anula: motivo obligatorio; con «Otro», detalle obligatorio.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, null, null)$$, :'cot')) like 'Elija el motivo%', 'motivo obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, 'otro', '')$$, :'cot')) like '%escriba el detalle%', '«Otro» pide detalle');
select public.cotizacion_anular(:'cot', 'prueba', 'Prueba del flujo comercial') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'perdida' and perdida_motivo = 'prueba' and anulada_en is not null and anulada_por = :'ger'::uuid
                            from public.cotizaciones where id = :'cot'), 'anulada: pasa a Perdida con motivo, quién y cuándo');
select pg_temp.verificar((select estado = 'perdido' and motivo_perdido = 'otro' from public.prospectos where id = :'pro'),
                         'sin otra cotización abierta: el prospecto pasa a Perdido');
select pg_temp.verificar(exists (select 1 from public.cotizacion_eventos where cotizacion_id = :'cot' and tipo = 'anulada'), 'queda el evento «anulada»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, 'prueba', null)$$, :'cot')) is not null, 'no se anula dos veces');

set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cotizacion_anular(%L, 'prueba', null)$$, :'cot')) like '%permission denied%', 'anon sin acceso');
reset role;
