-- Pedidos cancelados: no se reabren por ninguna vía y se crea uno nuevo vinculado, sin repetir envíos, reservas, cobros ni facturas.
-- Datos inventados; se deshace al final. Uso: psql -d BASE -f supabase/tests/686_pedido_vinculado.sql
\ir apoyo/666_base.sql
insert into auth.users (email) values ('com686@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro686@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');
update public.clientes set comercial_id = :'com' where id = :'cli';
insert into public.clientes (razon_social, pais, nit_ruc, comercial_id) values ('Cliente 686', 'BO', '6860001', :'com') returning id as cli2 \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Grano 686', 'terminado', 'GU', 180) returning id as gr \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 686', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst2 \gset
grant execute on all functions in schema pg_temp to authenticated;
create function pg_temp.datos(p_ped uuid, p_mas jsonb default '{}') returns jsonb language sql security definer as $$
  select jsonb_build_object('cliente_id', cliente_id, 'producto', producto, 'toneladas', 60, 'incoterm', incoterm, 'destino_id', destino_id, 'entrega_hasta', public.erp__hoy() + 20, 'presentacion', 'saco_50') || p_mas from public.pedidos where id = p_ped $$;
create function pg_temp.crea(p_ped uuid, p_mas jsonb, p_motivo text, p_uid text) returns text language plpgsql as $$
begin return public.crear_pedido_vinculado(p_ped, pg_temp.datos(p_ped, p_mas), p_motivo, p_uid)::text; exception when others then return sqlerrm; end $$;
create function pg_temp.filas(q text) returns int language plpgsql as $$ declare n int; begin execute q; get diagnostics n = row_count; return n; end $$;

-- Pedido de 100 t con condiciones, un envío, reservas y cuotas; se cancela.
select pg_temp.como(:'com');
insert into public.pedidos (cliente_id, comercial_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, presentacion, orden_compra, lugar_carga_id, lugar_incoterm_id)
values (:'cli', :'com', 'Harina 666', :'hi', :'dst', 'DAP', 'confirmado', 100, public.erp__hoy() + 5, now(), 'saco_50', 'OC-686', :'org', :'dst') returning id as ped \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago, nota) values (:'ped', 512.50, 'USD', 'anticipo_y_saldo', 30, 45, 'transferencia', 'Precio pactado')
on conflict (pedido_id) do update set precio_t = excluded.precio_t, terminos_pago = excluded.terminos_pago, anticipo_pct = excluded.anticipo_pct, saldo_dias = excluded.saldo_dias, medio_pago = excluded.medio_pago, nota = excluded.nota;
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (:'ped', 1, 30, public.erp__hoy(), public.erp__hoy() + 3, 'pendiente', 1);
select pg_temp.lote('GU686001', :'hi', 200) as l1 \gset
select pg_temp.como(:'adm');
select pg_temp.reservar(:'ped', 20, 'uid-reserva-686') \g /dev/null
select pg_temp.verificar(exists (select 1 from public.exi_reservas where pedido_id = :'ped'), 'el pedido anterior tenía reservas');
select pg_temp.verificar((public.pedido_vinculos(:'ped') ->> 'puede') = 'false' and pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0000') like 'Solo se crea un pedido a partir de otro que está cancelado%', 'de un pedido vigente no sale otro');
select public.cancelar_pedido(:'ped', 'El cliente suspendió la compra');
select to_jsonb(p) as antes from public.pedidos p where id = :'ped' \gset

-- 1 · Ninguna vía lo reabre.
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_pedido(%L, null)', :'ped')) <> '', 'confirmar: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_pedido(%L, ''El cliente quiere seguir'')', :'ped')) <> '', 'reabrir: rechazado, también para el administrador');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_pedido(%L, %L)', :'ped', pg_temp.datos(:'ped'))) <> '', 'editar: rechazado');
select public.recalcular_estado_pedido(:'ped') \g /dev/null
select pg_temp.verificar((select estado = 'cancelado' from public.pedidos where id = :'ped'), 'recalcular el estado lo deja cancelado');
set role authenticated;
select pg_temp.verificar(pg_temp.filas(format('update public.pedidos set estado = ''confirmado'' where id = %L', :'ped')) = 0, 'escribir en la tabla con una sesión del panel no cambia ninguna fila');
reset role;
grant update, select on public.pedidos to service_role;
set role service_role;
select pg_temp.verificar(pg_temp.error_de(format('update public.pedidos set estado = ''confirmado'' where id = %L', :'ped')) like '%no se reabre%', 'con la clave de servicio, tampoco');
reset role;
select pg_temp.verificar((select bool_and(pg_temp.error_de(format('update public.pedidos set estado = %L where id = %L', e, :'ped')) like '%no se reabre%') from unnest(array['borrador', 'confirmado', 'en_curso', 'cumplido']) e), 'a ningún otro estado');

-- 2 · Quién puede y qué se exige.
select pg_temp.como(:'alm'); set role authenticated;
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0001') like 'Solo el administrador o el comercial de este cliente%' and (public.pedido_vinculos(:'ped') ->> 'puede') = 'false', 'Almacén no crea pedidos');
reset role; select pg_temp.como(:'otro'); set role authenticated;
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0001') like 'Solo el administrador%' and public.pedido_vinculos(:'ped') is null, 'un comercial de otra cartera no lo crea ni ve sus vínculos');
reset role; select pg_temp.como(:'com'); set role authenticated;
select pg_temp.verificar((public.pedido_vinculos(:'ped') ->> 'puede') = 'true' and (public.pedido_vinculos(:'ped') ->> 'pendiente_t')::numeric = 100, 'el comercial del cliente sí; quedaron 100 t sin entregar');
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'corto', 'uid-686-0001') like 'Escriba por qué%', 'el motivo es obligatorio');
select pg_temp.verificar(pg_temp.crea(:'ped', '{"entrega_hasta":""}', 'El cliente retomó la compra', 'uid-686-0001') like 'Elija la fecha límite%' and pg_temp.crea(:'ped', '{"entrega_hasta":"2020-01-01"}', 'El cliente retomó la compra', 'uid-686-0001') like '%ya pasó%', 'la fecha es obligatoria y no puede haber pasado');
select pg_temp.verificar(pg_temp.crea(:'ped', jsonb_build_object('cliente_id', :'cli2'), 'El cliente retomó la compra', 'uid-686-0001') like '%mismo cliente%', 'el cliente es el mismo');
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', '') like 'Falta el identificador%', 'sin identificador no se guarda');
reset role;
select count(*) as n0 from public.pedidos where cliente_id = :'cli' \gset
select pg_temp.verificar(:n0 = 1, 'los intentos rechazados no dejaron pedidos');

-- 3 · El pedido nuevo.
select (select count(*) from public.erp_facturas) || '/' || (select count(*) from public.erp_cobros) || '/' || (select count(*) from public.erp_ventas) || '/' || (select count(*) from public.movimientos_lote) as libros \gset
set role authenticated;
select pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0001') as nue \gset
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0001') = :'nue', 'un reintento devuelve el mismo pedido');
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0002') like 'Este pedido ya tiene uno nuevo%', 'otro intento avisa que ya tiene uno');
reset role;
select pg_temp.verificar((select count(*) = 2 from public.pedidos where cliente_id = :'cli') and (select count(*) = 1 from public.pedidos_vinculos where pedido_anterior_id = :'ped'), 'quedó un solo pedido nuevo');
select pg_temp.verificar((select n.estado = 'borrador' and n.codigo <> a.codigo and n.toneladas = 60 and n.entrega_hasta = public.erp__hoy() + 20 and n.producto_id = a.producto_id and n.presentacion = 'saco_50'
   and n.lugar_carga_id = a.lugar_carga_id and n.lugar_incoterm_id = a.lugar_incoterm_id and n.confirmado_en is null and n.motivo_cancelacion is null from public.pedidos n, public.pedidos a where n.id = :'nue' and a.id = :'ped'), 'nace en borrador, con su código, lo que confirmó el usuario y los mismos lugares');
select pg_temp.verificar((select precio_t = 512.50 and moneda = 'USD' and terminos_pago = 'anticipo_y_saldo' and anticipo_pct = 30 and saldo_dias = 45 and nota like 'Condiciones del pedido %Precio pactado' from public.condiciones_pedido where pedido_id = :'nue'), 'copia las condiciones comerciales');
select pg_temp.verificar(not exists (select 1 from public.programa_envios where pedido_id = :'nue') and not exists (select 1 from public.exi_reservas where pedido_id = :'nue') and not exists (select 1 from public.cxc_cuotas where pedido_id = :'nue') and not exists (select 1 from public.erp_ventas where pedido_id = :'nue'), 'sin envíos, reservas, cuotas ni ventas');
select pg_temp.verificar(:'libros' = (select count(*) from public.erp_facturas) || '/' || (select count(*) from public.erp_cobros) || '/' || (select count(*) from public.erp_ventas) || '/' || (select count(*) from public.movimientos_lote), 'facturas, cobros, ventas y movimientos quedaron iguales');
select pg_temp.verificar((select to_jsonb(p) = :'antes'::jsonb from public.pedidos p where id = :'ped'), 'el pedido anterior no cambió');

-- 4 · El vínculo se ve en los dos sentidos y con las reglas de acceso.
set role authenticated;
select pg_temp.verificar(public.pedido_vinculos(:'nue') #>> '{anterior,id}' = :'ped' and public.pedido_vinculos(:'nue') #>> '{anterior,motivo}' = 'El cliente retomó la compra' and public.pedido_vinculos(:'ped') #>> '{nuevos,0,id}' = :'nue' and (public.pedido_vinculos(:'ped') ->> 'puede') = 'false', 'el vínculo se ve desde los dos pedidos');
select pg_temp.verificar((select count(*) = 1 from public.pedidos_vinculos), 'el comercial lee el vínculo de su cliente');
select pg_temp.verificar(pg_temp.error_de('update public.pedidos_vinculos set motivo = ''otro motivo cualquiera''') like '42501%' and pg_temp.error_de('delete from public.pedidos_vinculos') like '42501%', 'nadie lo cambia ni lo borra desde el panel');
reset role; select pg_temp.como(:'otro'); set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.pedidos_vinculos), 'el de otra cartera no lo lee');
select pg_temp.verificar(pg_temp.crea(:'ped', '{}', 'El cliente retomó la compra', 'uid-686-0001') like 'Solo el administrador%', 'ni con el identificador de otro');
reset role; select set_config('request.jwt.claims', '{}', true) \g /dev/null
set role anon;
select pg_temp.verificar(pg_temp.error_de('select 1 from public.pedidos_vinculos') like '42501%' and pg_temp.error_de(format('select public.pedido_vinculos(%L)', :'ped')) like '42501%', 'sin sesión, nada');
reset role;

-- 5 · Si el nuevo también se cancela, tampoco se reabre y se puede crear otro; con otro producto no arrastra el precio.
select pg_temp.como(:'com'); set role authenticated;
select public.cancelar_pedido(:'nue', 'Se registró con otro producto');
select pg_temp.crea(:'ped', '{"producto":"Grano 686"}', 'Ahora compra grano y no harina', 'uid-686-0003') as nue2 \gset
reset role;
select pg_temp.verificar((select producto_id = :'gr' from public.pedidos where id = :'nue2') and not exists (select 1 from public.condiciones_pedido where pedido_id = :'nue2'), 'cancelado el nuevo, se crea otro; con otro producto las condiciones se anotan de nuevo');
select pg_temp.verificar(jsonb_array_length(public.pedido_vinculos(:'ped') -> 'nuevos') = 2, 'el anterior conserva los dos vínculos');
set role authenticated;
select public.cancelar_pedido(:'nue2', 'Cambió el destino de la compra');
select pg_temp.crea(:'nue2', jsonb_build_object('destino_id', :'dst2'), 'Cambió el destino de la compra', 'uid-686-0004') as nue3 \gset
reset role;
select pg_temp.verificar((select lugar_carga_id is null and lugar_incoterm_id is null and destino_id = :'dst2' from public.pedidos where id = :'nue3'), 'con otro destino no arrastra los lugares del trayecto');
rollback;

-- 6 · Con proforma aprobada: el nuevo queda con ella y no se ofrece para generar un pedido repetido.
\ir apoyo/666_base.sql
insert into auth.users (email) values ('com686b@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.clientes set comercial_id = :'com' where id = :'cli';
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', public.erp__hoy(), 'despacho_hasta', public.erp__hoy() + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Ana'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', '[]'::jsonb))) as cot \gset
update public.cotizaciones set estado = 'aprobada', emitida_en = now(), aprobada_en = now(), vence_el = public.erp__hoy() + 5, lugar_carga_id = :'org' where id = :'cot';
select public.generar_pedido_cotizacion(:'cot') as ped \gset
select public.cancelar_pedido(:'ped', 'El cliente suspendió la compra');
select count(*) as ventas from public.erp_ventas \gset
select pg_temp.verificar(not exists (select 1 from public.cotizacion_pedidos_activos(:'cot')), 'cancelado el pedido, la proforma no tiene pedido vigente');
select public.crear_pedido_vinculado(:'ped', (select jsonb_build_object('cliente_id', cliente_id, 'producto', producto, 'toneladas', toneladas, 'incoterm', incoterm, 'destino_id', destino_id, 'entrega_hasta', public.erp__hoy() + 20, 'presentacion', presentacion) from public.pedidos where id = :'ped'), 'El cliente retomó la compra', 'uid-686-0005') as nue \gset
select pg_temp.verificar((select cotizacion_id = :'cot' from public.pedidos where id = :'nue') and (select count(*) = 1 from public.cotizacion_pedidos_activos(:'cot')), 'la proforma aprobada queda con el pedido nuevo');
select pg_temp.verificar((select count(*) from public.erp_ventas) - :ventas in (0) and not exists (select 1 from public.cxc_cuotas where pedido_id = :'nue'), 'sin repetir la venta ni las cuotas');
rollback;
