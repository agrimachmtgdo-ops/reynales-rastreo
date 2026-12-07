-- W5b: enlace de firma por WhatsApp, firma del cliente en el celular, respaldo en papel, copia final, requisitos del pedido.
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

insert into auth.users (email, raw_user_meta_data) values ('adm232@reynales.test', '{"nombre": "Ronald W5b"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log232@reynales.test', '{"nombre": "Logística W5b"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- Una cotización aprobada con contrato firmado por Reynales.
select id as c1 from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en desc limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'c1' \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
update public.contratos set estado = 'anulado', anulado_en = now(), motivo_anulacion = 'prueba 232' where cotizacion_id = :'c1' and anulado_en is null;
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Maribel Prueba', 'Jefa de compras', '59170000232')
returning id as ct \gset
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'cli', 'Sin cargo', '59170000233') returning id as ct2 \gset
select encode('\x89504e470d0a1a0a'::bytea || decode(repeat('00', 300), 'hex'), 'base64') as png \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_firmante('titular', :'adm', 'Ronald Reynales', 'Representante Legal') as tit \gset
select public.fijar_firma_firmante(:'tit', :'png') \g /dev/null
select public.fijar_pin_firmante(null, '2580') \g /dev/null
select public.fijar_reglas_contrato(false, null, null) \g /dev/null
select (public.emitir_contrato(:'c1', '{"titulo": ["CONTRATO", "N.º 1"], "partes": {"vendedor": "Industrias Reynales", "comprador": "Cliente W5b"}, "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}') ->> 'id') as k \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_enlace_preparar(%L, %L)', :'k', :'ct')) like '%Primero firma Reynales%',
                         'sin la firma de Reynales no se envía al cliente');
select pg_temp.verificar((public.firmar_contrato_reynales(:'k', '2580') ->> 'estado') = 'ok', 'Reynales firma');
select huella as huella0 from public.contratos where id = :'k' \gset

-- ── Preparar y registrar el envío ──────────────────────────────────────────────────────────
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_enlace_preparar(%L, %L)', :'k', gen_random_uuid())) like '%contacto de este cliente%',
                         'solo contactos del cliente');
select public.contrato_enlace_preparar(:'k', :'ct') as p1 \gset
select pg_temp.verificar((:'p1'::jsonb ->> 'token') ~ '^[0-9a-f]{32}$' and (:'p1'::jsonb ->> 'telefono') = '59170000232'
                         and (:'p1'::jsonb ->> 'panel') like 'https://%' and (:'p1'::jsonb ->> 'plantilla') = 'contrato_reynales',
                         'el enlace tiene un código de 32 caracteres y va al número registrado');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.contrato_enlaces') like '%permission denied%', 'nadie lee la tabla de enlaces');
reset role;
select (:'p1'::jsonb ->> 'token') as tok1, (:'p1'::jsonb ->> 'enlace') as e1 \gset
-- Sin registrar el envío, el enlace no sirve.
set role anon;
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok1', :'png') ->> 'estado') = 'no_disponible', 'un enlace no enviado no firma');
reset role;
select public.contrato_enlace_registrar(:'e1', 'wamid.prueba232', 'interactivo', :'adm') \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.contrato_eventos where contrato_id = :'k' and tipo = 'enviado'), 'el envío queda en la constancia');

-- Un segundo envío reemplaza al primero.
select pg_temp.como(:'adm');
set role authenticated;
select public.contrato_enlace_preparar(:'k', :'ct') as p2 \gset
reset role;
select (:'p2'::jsonb ->> 'token') as tok2, (:'p2'::jsonb ->> 'enlace') as e2 \gset
select public.contrato_enlace_registrar(:'e2', 'wamid.prueba232b', 'interactivo', :'adm') \g /dev/null

-- ── Página del cliente ─────────────────────────────────────────────────────────────────────
set role anon;
select pg_temp.verificar((public.contrato_por_enlace(:'tok1') ->> 'estado') = 'no_existe', 'el enlace anterior deja de servir');
select pg_temp.verificar((public.contrato_por_enlace('0123456789abcdef0123456789abcdef') ->> 'estado') = 'no_existe', 'un código inventado no muestra nada');
select pg_temp.verificar((public.contrato_por_enlace(:'tok2', 'Android') ->> 'estado') = 'para_firmar', 'el enlace vigente muestra el contrato para firmar');
select pg_temp.verificar((public.contrato_por_enlace(:'tok2') ->> 'contacto') = 'Maribel Prueba'
                         and (public.contrato_por_enlace(:'tok2') ->> 'cargo') = 'Jefa de compras', 'datos del firmante precargados');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.contratos') like '%permission denied%', 'anónimo sigue sin leer contratos');
select pg_temp.verificar(public.contrato_pdf_por_enlace(:'tok2') -> 'firma_cliente' = 'null'::jsonb
                         and public.contrato_pdf_por_enlace(:'tok2') ->> 'firma_reynales' is not null, 'el PDF del enlace trae la firma de Reynales');
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_cliente(%L, %L)', :'tok2', encode('hola', 'base64'))) like '%no es válida%',
                         'la firma tiene que ser una imagen');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.contrato_eventos where contrato_id = :'k' and tipo = 'abierto'), 'abrir queda registrado una sola vez');

-- Vencido no firma.
update public.contrato_enlaces set vence_en = now() - interval '1 minute' where id = :'e2';
set role anon;
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok2', :'png') ->> 'estado') = 'vencido', 'un enlace vencido no firma');
reset role;
update public.contrato_enlaces set vence_en = now() + interval '7 days' where id = :'e2';

-- ── Firmar ─────────────────────────────────────────────────────────────────────────────────
set role anon;
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok2', :'png', '200.87.1.1', 'Mozilla Android') ->> 'estado') = 'ok', 'el cliente firma');
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok2', :'png') ->> 'estado') = 'firmado', 'no se firma dos veces');
select pg_temp.verificar((public.contrato_por_enlace(:'tok2') ->> 'estado') = 'firmado', 'el enlace muestra «firmado»');
select pg_temp.verificar(public.contrato_pdf_por_enlace(:'tok2') ->> 'firma_cliente' is not null, 'la copia trae la firma del cliente');
reset role;
select pg_temp.verificar((select estado = 'firmado' and firma_cliente_modo = 'celular' and firma_cliente_nombre = 'Maribel Prueba' and huella = :'huella0'
                            from public.contratos where id = :'k'), 'contrato firmado por ambas partes; la huella no cambia');
select pg_temp.verificar((select ip = '200.87.1.1' and telefono = '59170000232' from public.contrato_firmas_cliente where contrato_id = :'k'),
                         'se guardan IP y teléfono');
select pg_temp.verificar((select copia_estado = 'pendiente' from public.contrato_enlaces where id = :'e2'), 'la copia final queda pendiente');
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.imagen_firma_cliente(:'k') is not null, 'el panel obtiene la firma del cliente');
select pg_temp.verificar((public.cotizacion_requisitos_pedido(:'c1') ->> 'hay_contrato')::boolean, 'el contrato firmado cumple el requisito del pedido');
select pg_temp.verificar((select count(*) = 1 from public.contrato_enlaces_ficha(:'k') where firmado_en is not null), 'la ficha muestra el enlace firmado');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(public.imagen_firma_cliente(:'k') is null, 'logística no obtiene la firma del cliente');
select pg_temp.verificar((select count(*) = 0 from public.contrato_enlaces_ficha(:'k')), 'logística no ve los enlaces');
reset role;

-- ── Copia final: el cron toma la pendiente; 3 fallas → tarea ─────────────────────────────────
select pg_temp.verificar((select count(*) = 1 from public.contrato_copias_pendientes() where enlace_id = :'e2' and token = :'tok2'), 'el cron toma la copia');
select pg_temp.verificar((select count(*) = 0 from public.contrato_copias_pendientes()), 'no la toma dos veces seguidas');
select public.contrato_copia_resultado(:'e2', null, 'sin plantilla') \g /dev/null
select pg_temp.verificar((select copia_estado = 'pendiente' from public.contrato_enlaces where id = :'e2'), 'tras una falla se reintenta');
update public.contrato_enlaces set copia_intentos = 3 where id = :'e2';
select public.contrato_copia_resultado(:'e2', null, 'sin plantilla') \g /dev/null
select pg_temp.verificar((select copia_estado = 'fallida' from public.contrato_enlaces where id = :'e2')
                         and exists (select 1 from public.tareas_comerciales where cotizacion_id = :'c1' and titulo = 'Enviar la copia firmada del contrato'),
                         'tras 3 fallas: fallida y tarea para enviarla a mano');
select public.contrato_copia_resultado(:'e2', 'wamid.copia232', null) \g /dev/null
select pg_temp.verificar((select copia_estado = 'enviada' from public.contrato_enlaces where id = :'e2')
                         and exists (select 1 from public.contrato_eventos where contrato_id = :'k' and tipo = 'copia_enviada'), 'copia enviada en la constancia');

-- ── Respaldo en papel ────────────────────────────────────────────────────────────────────────
select pg_temp.como(:'adm');
set role authenticated;
select public.anular_contrato(:'k', 'Prueba 232: papel') \g /dev/null
select (public.emitir_contrato(:'c1', '{"titulo": ["CONTRATO", "N.º 2"], "partes": {"comprador": "Cliente W5b"}, "clausulas": [{"titulo": "OBJETO", "texto": "Venta."}]}') ->> 'id') as k2 \gset
select public.firmar_contrato_reynales(:'k2', '2580') \g /dev/null
select public.contrato_enlace_preparar(:'k2', :'ct') as p3 \gset
reset role;
select public.contrato_enlace_registrar((:'p3'::jsonb ->> 'enlace')::uuid, 'wamid.prueba232c', 'plantilla', :'adm') \g /dev/null
select (:'p3'::jsonb ->> 'conversacion') as conv \gset
insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, media_ruta, media_mime, momento)
values (:'conv', 'wamid.foto232', 'entrante', 'cliente', 'image', :'conv' || '/foto.jpg', 'image/jpeg', now() + interval '1 second')
returning id as foto \gset
insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, momento)
values (:'conv', 'wamid.viejo232', 'entrante', 'cliente', 'image', now() - interval '1 day') returning id as vieja \gset
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.contrato_fotos_recibidas(:'k2') where mensaje_id = :'foto'), 'aparece la foto recibida después del envío');
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_foto_contrato(%L, %L, true)', :'k2', :'vieja')) like '%no llegó%',
                         'una foto anterior al envío no vale');
select public.confirmar_foto_contrato(:'k2', :'foto', true) \g /dev/null
select pg_temp.verificar((select estado = 'firmado' and firma_cliente_modo = 'papel' from public.contratos where id = :'k2'), 'firmado en papel');
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_foto_contrato(%L, %L, true)', :'k2', :'foto')) like '%no está esperando%',
                         'no se confirma dos veces');
reset role;
select pg_temp.verificar((select qr_leido and mensaje_id = :'foto' and confirmado_por = :'adm' from public.contrato_firmas_cliente where contrato_id = :'k2'),
                         'queda la foto, la lectura del QR y quién confirmó');
select pg_temp.verificar((select count(*) = 1 from public.contrato_eventos where contrato_id = :'k2' and tipo = 'foto_confirmada'), 'la foto queda en la constancia');
select pg_temp.verificar((select copia_estado = 'pendiente' from public.contrato_enlaces where contrato_id = :'k2' and firmado_en is not null),
                         'también se envía la copia final');
select pg_temp.verificar(not has_function_privilege('anon', 'public.contrato_copias_pendientes()', 'execute')
                         and not has_function_privilege('authenticated', 'public.contrato_enlace_registrar(uuid, text, text, uuid)', 'execute'),
                         'las funciones de envío solo para el servidor');
select codigo as cod2 from public.contratos where id = :'k2' \gset
set role anon;
select pg_temp.verificar(public.verificar_contrato(:'cod2') -> 'firma_cliente' ->> 'modo' = 'papel', 'el QR muestra quién firmó por el comprador');
reset role;
