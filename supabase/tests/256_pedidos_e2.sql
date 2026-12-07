-- Pedidos · Entrega 2: tolerancia del pedido (P4), orden de compra real (P5), cartera del comercial (P3),
-- validaciones con mensajes claros (M9, P6) y prioridad del pedido (M3). Todo se deshace al final.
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
insert into auth.users (email) values ('adm256@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'], nombre = 'Admin 256' where id = :'adm';
insert into auth.users (email) values ('com256a@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('com256b@reynales.test') returning id as comb \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('com256a@reynales.test', 'Comercial A 256', 'comercial') \g /dev/null
select public.registrar_personal('com256b@reynales.test', 'Comercial B 256', 'comercial') \g /dev/null
reset role;
update public.usuarios set perfiles = array['comercial'] where id in (:'coma', :'comb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente A 256', 'PE', :'coma') returning id as cla \gset
insert into public.clientes (razon_social, pais) values ('Cliente sin comercial 256', 'PE') returning id as cls \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset

-- ---------- M9: validaciones de guardar_pedido ----------
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_pedido(null, %L::jsonb)$$, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
    'toneladas', 0.5, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT'))) like 'Revise las toneladas: el pedido va de 1 a 100.000 t (escribió 0.5)%',
  'M9: menos de 1 t pide revisar las toneladas');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_pedido(null, %L::jsonb)$$, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
    'toneladas', 100, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'XYZ'))) like 'Elija un Incoterm de la lista%',
  'M9: Incoterm inexistente con mensaje claro');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_pedido(null, %L::jsonb)$$, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
    'toneladas', 100, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT', 'orden_compra', repeat('9', 61)))) like 'La orden de compra puede tener hasta 60%',
  'M9: orden de compra demasiado larga con mensaje claro');

-- ---------- P4: tolerancia del pedido ----------
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
  'toneladas', 100, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select pg_temp.verificar(public.tolerancia_pedido(:'ped') = 0.03, 'P4: sin condiciones, la tolerancia es 3 %');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_condiciones_pedido(%L, '{"precio_t": 1.395, "terminos_pago": "anticipado", "medio_pago": "transferencia"}')$$, :'ped')) like 'Revise el precio: 1.395 por tonelada es muy bajo%',
  'P6: el precio 1,395 (típico «1.395» mal leído) se rechaza con una pista');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_condiciones_pedido(%L, '{"precio_t": 480, "tolerancia_pct": 25, "terminos_pago": "anticipado", "medio_pago": "transferencia"}')$$, :'ped')) like 'La tolerancia va de 0 % a 20 %%',
  'M9: tolerancia fuera de rango con mensaje claro');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 480, "tolerancia_pct": 10, "terminos_pago": "anticipado", "medio_pago": "transferencia"}') \g /dev/null
select pg_temp.verificar((select tolerancia_pct = 10 from public.pedidos where id = :'ped'), 'P4: la tolerancia del contrato se copia al pedido');
select pg_temp.verificar(public.tolerancia_pedido(:'ped') = 0.10, 'P4: la tolerancia del pedido pasa a 10 %');
select public.confirmar_pedido(:'ped', '  OC-256-A  ') \g /dev/null
select pg_temp.verificar((select orden_compra = 'OC-256-A' and estado = 'confirmado' from public.pedidos where id = :'ped'),
  'P5: al confirmar se anota la orden de compra real del cliente');
select public.guardar_programa(:'ped', jsonb_build_array(
  jsonb_build_object('toneladas', 58, 'entrega', (:'hoy'::date + 6)::text, 'carga', (:'hoy'::date + 4)::text),
  jsonb_build_object('toneladas', 50, 'entrega', (:'hoy'::date + 15)::text, 'carga', (:'hoy'::date + 13)::text))) \g /dev/null
reset role;
select pg_temp.verificar((select public.toneladas_programadas(:'ped') = 108),
  'P4: con 10 % de tolerancia se programan 108 t de un pedido de 100 t (antes el tope era 103 t)');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_programa(%L, %L::jsonb)$$, :'ped', jsonb_build_array(
    jsonb_build_object('toneladas', 62, 'entrega', (:'hoy'::date + 6)::text, 'carga', (:'hoy'::date + 4)::text),
    jsonb_build_object('toneladas', 50, 'entrega', (:'hoy'::date + 15)::text, 'carga', (:'hoy'::date + 13)::text)))) like 'El programa suma 112% t y el pedido es de 100% t (se acepta hasta 10 % más, la tolerancia del pedido)%',
  'P4: más allá de la tolerancia del pedido, el programa se rechaza y dice cuál es');

-- Otro pedido del mismo cliente no repite la orden de compra.
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
  'toneladas', 50, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT')) as ped2 \gset
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.confirmar_pedido(%L, 'OC-256-A')$$, :'ped2')) like 'Ese cliente ya tiene un pedido con la orden de compra «OC-256-A»%',
  'P5: la orden de compra repetida se avisa con un mensaje claro');

select public.confirmar_pedido(:'ped2') \g /dev/null
select pg_temp.verificar((select orden_compra is null and estado = 'confirmado' from public.pedidos where id = :'ped2'),
  'P5: se puede confirmar sin la orden de compra');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.anotar_orden_compra(%L, 'OC-256-A')$$, :'ped2')) like 'Ese cliente ya tiene un pedido con la orden de compra%',
  'P5: al anotarla después tampoco se repite');
select public.anotar_orden_compra(:'ped2', 'OC-256-B') \g /dev/null
select pg_temp.verificar((select orden_compra = 'OC-256-B' from public.pedidos where id = :'ped2'), 'P5: la orden de compra se anota en un pedido ya confirmado');

-- ---------- P3: cliente sin comercial ----------
select pg_temp.como(:'comb');
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cls', 'producto', 'Harina',
  'toneladas', 30, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'FCA')) as ped3 \gset
reset role;
select pg_temp.verificar((select comercial_id = :'comb'::uuid from public.clientes where id = :'cls'),
  'P3: el cliente sin comercial queda con el comercial que carga su primer pedido');
select pg_temp.verificar((select comercial_id = :'comb'::uuid from public.pedidos where id = :'ped3'), 'P3: y el pedido también');
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.error_de(format($$update public.clientes set comercial_id = %L where id = %L$$, :'coma', :'cls')) \g /dev/null
reset role;
select pg_temp.verificar((select comercial_id = :'comb'::uuid from public.clientes where id = :'cls'),
  'P3: otro comercial no se queda a mano con ese cliente');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cancelar_pedido(%L, 'no es mío')$$, :'ped3')) is not null,
  'P3: el comercial A ya no puede cancelar el pedido de ese cliente');

-- ---------- P3: cartera al desactivar un comercial ----------
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.reasignar_cartera(%L, %L)$$, :'coma', :'comb')) like 'Solo un administrador reasigna%',
  'P3: un comercial no reasigna carteras');
select pg_temp.como(:'adm');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'Comercial A 256', array['comercial'], false)$$, :'coma')) like 'CARTERA_PENDIENTE: Comercial A 256 tiene 1 clientes a su cargo%',
  'P3: no se desactiva a un comercial con clientes sin reasignarlos antes');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.reasignar_cartera(%L, %L)$$, :'coma', :'adm')) like 'El nuevo responsable debe ser un comercial activo%',
  'P3: la cartera pasa solo a un comercial activo');
select pg_temp.verificar(public.reasignar_cartera(:'coma', :'comb') = 1, 'P3: el administrador reasigna la cartera (1 cliente)');
select public.guardar_personal(:'coma', 'Comercial A 256', array['comercial'], false) \g /dev/null
reset role;
select pg_temp.verificar((select comercial_id = :'comb'::uuid from public.clientes where id = :'cla'), 'P3: el cliente pasa al nuevo comercial');
select pg_temp.verificar((select bool_and(comercial_id = :'comb'::uuid) from public.pedidos where id in (:'ped', :'ped2')),
  'P3: sus pedidos abiertos también');
select pg_temp.verificar((select not activo from public.usuarios where id = :'coma'), 'P3: con la cartera reasignada, ya se desactiva');

-- ---------- P5: el pedido generado desde la cotización no lleva «Prof. …» ----------
select id as cot from public.cotizaciones where numero is not null and exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = cotizaciones.id)
 order by creado_en limit 1 \gset
update public.cotizacion_lineas set pedido_id = null where cotizacion_id = :'cot';
update public.cotizaciones set cliente_id = :'cla', comercial_id = :'comb', estado = 'aprobada', aprobada_en = now(), pedido_id = null,
       lugar_id = :'puno', despacho_desde = :'hoy'::date, despacho_hasta = :'hoy'::date + 25 where id = :'cot';
select pg_temp.como(:'adm');
set role authenticated;
select public.generar_pedido_cotizacion(:'cot') as pgc \gset
reset role;
select pg_temp.verificar((select orden_compra is null from public.pedidos where id = :'pgc'),
  'P5: el pedido generado queda sin orden de compra (se anota al confirmar)');
select pg_temp.verificar((select p.tolerancia_pct is not distinct from l.tolerancia_pct
                            from public.pedidos p join public.cotizacion_lineas l on l.pedido_id = p.id where p.id = :'pgc'),
  'P4: el pedido generado lleva la tolerancia de la cotización');

-- ---------- M3: prioridad del pedido (migración 20270130000100, sin prueba hasta hoy) ----------
select pg_temp.como(:'comb');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cambiar_prioridad_pedido(%L, 'urgente', '')$$, :'ped')) like 'Escriba el motivo%',
  'M3: urgente sin motivo no se acepta');
select public.cambiar_prioridad_pedido(:'ped', 'urgente', 'Barco sale el lunes') \g /dev/null
select pg_temp.verificar((select prioridad = 'urgente' and prioridad_motivo = 'Barco sale el lunes' from public.pedidos where id = :'ped'),
  'M3: el comercial del cliente marca el pedido urgente con su motivo');
select pg_temp.verificar((select count(*) = 1 from public.cambios_prioridad where pedido_id = :'ped'), 'M3: el cambio queda en el historial');
select pg_temp.como(:'coma');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cambiar_prioridad_pedido(%L, 'normal', null)$$, :'ped')) like 'Solo el administrador, logística o el comercial%',
  'M3: un comercial ajeno (ya desactivado) no cambia la prioridad');
reset role;

-- ---------- Permisos ----------
select pg_temp.verificar(not has_function_privilege('anon', 'public.reasignar_cartera(uuid,uuid)', 'execute')
  and not has_function_privilege('anon', 'public.confirmar_pedido(uuid,text)', 'execute')
  and not has_function_privilege('anon', 'public.anotar_orden_compra(uuid,text)', 'execute'),
  'Sin acceso anónimo a las funciones nuevas');

rollback;
