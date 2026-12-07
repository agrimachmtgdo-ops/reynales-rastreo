-- Pedidos · Entrega 1: ajustar y cerrar el pedido (P1), causa «cliente» restringida y fuera de plazo (P2),
-- volver a generar desde la cotización (M2) y fecha límite pasada (B1). Todo se deshace al final.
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
insert into auth.users (email) values ('adm252@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'], nombre = 'Admin 252' where id = :'adm';
insert into auth.users (email) values ('ger252@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'gerencia', perfiles = array['gerencia'], nombre = 'Gerente 252' where id = :'ger';
insert into auth.users (email) values ('log252@reynales.test') returning id as log \gset
update public.usuarios set activo = true, rol = 'despacho', perfiles = array['logistica'] where id = :'log';
insert into auth.users (email) values ('com252a@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('com252b@reynales.test') returning id as comb \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('com252a@reynales.test', 'Comercial A 252', 'comercial') \g /dev/null
select public.registrar_personal('com252b@reynales.test', 'Comercial B 252', 'comercial') \g /dev/null
reset role;
update public.usuarios set perfiles = array['comercial'] where id in (:'coma', :'comb');
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente A 252', 'PE', :'coma') returning id as cla \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset

-- ---------- B1: fecha límite pasada ----------
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_pedido(null, %L::jsonb)$$, jsonb_build_object('cliente_id', :'cla', 'producto', 'Harina',
    'toneladas', 100, 'entrega_hasta', (:'hoy'::date - 1)::text, 'destino_id', :'puno', 'incoterm', 'CPT'))) like 'La fecha límite % ya pasó%',
  'B1: no se crea un pedido con la fecha límite vencida');
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cla', 'orden_compra', 'OC-252', 'producto', 'Harina',
  'toneladas', 100, 'entrega_hasta', (:'hoy'::date + 20)::text, 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select pg_temp.verificar(:'ped' is not null, 'B1: con fecha de hoy en adelante sí se crea');
select public.confirmar_pedido(:'ped') \g /dev/null
select public.guardar_programa(:'ped', jsonb_build_array(
  jsonb_build_object('toneladas', 50, 'entrega', (:'hoy'::date + 5)::text, 'carga', (:'hoy'::date + 3)::text),
  jsonb_build_object('toneladas', 50, 'entrega', (:'hoy'::date + 15)::text, 'carga', (:'hoy'::date + 13)::text))) \g /dev/null
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset
select id as e2 from public.programa_envios where pedido_id = :'ped' and numero = 2 \gset

-- ---------- P1a: ajustar toneladas o plazo ----------
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.ajustar_pedido(%L, '{"toneladas": 120, "causa": "cliente", "nota": "correo"}')$$, :'ped')) like 'Solo el administrador o el comercial%',
  'P1: logística no ajusta el pedido');
select pg_temp.como(:'coma');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.ajustar_pedido(%L, '{"toneladas": 120, "causa": "cliente"}')$$, :'ped')) like 'Escriba una nota%',
  'P1: causa «cliente» sin nota no se acepta');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.ajustar_pedido(%L, '{"toneladas": 80, "causa": "cliente", "nota": "correo de Juan"}')$$, :'ped')) like 'El programa ya tiene 100%',
  'P1: no se baja el pedido por debajo de lo programado');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.ajustar_pedido(%L, %L::jsonb)$$, :'ped', jsonb_build_object('entrega_hasta', (:'hoy'::date - 2)::text, 'causa', 'cliente', 'nota', 'correo de Juan'))) like 'La nueva fecha límite % ya pasó%',
  'P1: el plazo nuevo no puede estar vencido');
select public.ajustar_pedido(:'ped', jsonb_build_object('toneladas', 120, 'entrega_hasta', (:'hoy'::date + 30)::text,
  'causa', 'cliente', 'nota', 'Correo de Juan Pérez del 05/12')) \g /dev/null
reset role;
select pg_temp.verificar((select toneladas = 120 and entrega_hasta = :'hoy'::date + 30 and estado = 'confirmado' from public.pedidos where id = :'ped'),
  'P1: el ajuste cambia toneladas y plazo y el pedido sigue confirmado');
select pg_temp.verificar((select count(*) = 1 from public.cambios_pedido where pedido_id = :'ped' and tipo = 'ajuste'
                            and toneladas_anterior = 100 and toneladas_nueva = 120 and hasta_anterior = :'hoy'::date + 20
                            and usuario_nombre = 'Comercial A 252'),
  'P1: el ajuste queda en el historial con el valor anterior y quién lo hizo');

-- ---------- P2: causa «cliente» y fecha fuera de plazo ----------
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.reprogramar_envio(%L, %L, null, 'cliente', 'lo pidió por teléfono')$$, :'e1', :'hoy'::date + 7)) like 'Solo el administrador o el comercial del cliente registran%',
  'P2: logística no usa la causa «cliente»');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cancelar_envio(%L, 'cliente', 'lo pidió')$$, :'e1')) like 'Solo el administrador o el comercial del cliente registran%',
  'P2: logística tampoco cancela con la causa «cliente»');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.reprogramar_envio(%L, %L, null, 'transporte', null)$$, :'e2', :'hoy'::date + 40)) like 'FUERA_DE_PLAZO:%',
  'P2: después de la fecha límite pide confirmación');
select public.reprogramar_envio(:'e2', :'hoy'::date + 40, null, 'transporte', null, true) \g /dev/null
reset role;
select pg_temp.verificar((select entrega_vigente = :'hoy'::date + 40 and entrega_comprometida = :'hoy'::date + 15 from public.programa_envios where id = :'e2'),
  'P2: confirmado fuera de plazo, la causa interna no mueve el compromiso');
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.reprogramar_envio(%L, %L, null, 'cliente', null)$$, :'e1', :'hoy'::date + 7)) like 'Con la causa «Pedido del cliente», escriba%',
  'P2: el comercial debe escribir quién lo pidió');
select public.reprogramar_envio(:'e1', :'hoy'::date + 7, null, 'cliente', 'WhatsApp de Juan Pérez') \g /dev/null
reset role;
select pg_temp.verificar((select entrega_comprometida = :'hoy'::date + 7 from public.programa_envios where id = :'e1'),
  'P2: con causa «cliente» y nota, el comercial sí mueve el compromiso');

-- ---------- P1b: cerrar con lo entregado ----------
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cerrar_pedido_entregado(%L, 'cliente_acepta_saldo', null)$$, :'ped')) like 'Todavía no se entregó nada%',
  'P1: sin nada entregado se usa «Cancelar el pedido»');
reset role;
update public.programa_envios set estado = 'cumplido' where id = :'e1';
select pg_temp.como(:'comb');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cerrar_pedido_entregado(%L, 'cliente_acepta_saldo', null)$$, :'ped')) like 'Solo el administrador, gerencia o el comercial%',
  'P1: el comercial de otro cliente no cierra el pedido');
select pg_temp.como(:'log');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cerrar_pedido_entregado(%L, 'cliente_acepta_saldo', null)$$, :'ped')) like 'Solo el administrador, gerencia o el comercial%',
  'P1: logística no cierra el pedido');
select pg_temp.como(:'ger');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.cerrar_pedido_entregado(%L, 'otro', null)$$, :'ped')) like 'Con el motivo «Otro»%',
  'P1: motivo «Otro» pide nota');
select public.cerrar_pedido_entregado(:'ped', 'cliente_acepta_saldo', 'El cliente no necesita el segundo envío') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'cumplido' and cerrado_en is not null and cerrado_por = :'ger'::uuid and cierre_motivo = 'cliente_acepta_saldo'
                            from public.pedidos where id = :'ped'),
  'P1: gerencia cierra el pedido con lo entregado: queda cumplido y marcado');
select pg_temp.verificar((select estado = 'cancelado' from public.programa_envios where id = :'e2'), 'P1: el envío que no salió se cancela');
select pg_temp.verificar(exists (select 1 from public.cambios_compromiso where envio_id = :'e2' and tipo = 'cancelado' and causa = 'cliente' and mueve_compromiso),
  'P1: la cancelación del envío queda como pedido del cliente');
select pg_temp.verificar((select saldo_toneladas = 120 and usuario_nombre = 'Gerente 252' from public.cambios_pedido where pedido_id = :'ped' and tipo = 'cierre'),
  'P1: el cierre guarda el saldo que no se despachó');
select public.recalcular_estado_pedido(:'ped');
select pg_temp.verificar((select estado = 'cumplido' from public.pedidos where id = :'ped'), 'P1: el recálculo automático no reabre un pedido cerrado');
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.ajustar_pedido(%L, '{"toneladas": 130, "causa": "produccion"}')$$, :'ped')) like 'Solo se ajusta un pedido confirmado%',
  'P1: un pedido cerrado ya no se ajusta');
select pg_temp.verificar((select count(*) = 2 from public.cambios_pedido), 'P1: el comercial del cliente ve el historial del pedido');
select pg_temp.como(:'comb');
select pg_temp.verificar((select count(*) = 0 from public.cambios_pedido), 'P1: el comercial de otro cliente no ve ese historial');
reset role;

-- ---------- M2: volver a generar desde la cotización ----------
select id as cot from public.cotizaciones where numero is not null and exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = cotizaciones.id)
 order by creado_en limit 1 \gset
update public.cotizacion_lineas set pedido_id = null where cotizacion_id = :'cot';
update public.cotizaciones set cliente_id = :'cla', comercial_id = :'coma', estado = 'aprobada', aprobada_en = now(), pedido_id = null,
       lugar_id = :'puno', despacho_desde = :'hoy'::date, despacho_hasta = :'hoy'::date + 25 where id = :'cot';
select pg_temp.como(:'adm');
set role authenticated;
select public.generar_pedido_cotizacion(:'cot') as pg1 \gset
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.generar_pedido_cotizacion(%L)$$, :'cot')) like 'Esta cotización ya generó sus pedidos%',
  'M2: con un pedido activo no se genera otro');
select public.cancelar_pedido(p.pedido_id, 'Prueba 252: el cliente cambió la orden') from public.cotizacion_pedidos_activos(:'cot') p \g /dev/null
select public.generar_pedido_cotizacion(:'cot') as pg2 \gset
reset role;
select pg_temp.verificar(:'pg2' <> :'pg1' and (select pedido_id = :'pg2'::uuid from public.cotizaciones where id = :'cot'),
  'M2: con todos sus pedidos cancelados, la cotización genera el pedido otra vez');

rollback;
