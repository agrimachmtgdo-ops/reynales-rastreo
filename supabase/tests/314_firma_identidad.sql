-- E3 · Identidad al firmar: código de 6 dígitos por WhatsApp, nombre, documento y declaración de facultad.
\set QUIET on
\pset tuples_only on
\pset format unaligned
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
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('adm314@reynales.test', '{"nombre": "Admin 314"}') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
select encode('\x89504e470d0a1a0a'::bytea || decode(repeat('00', 300), 'hex'), 'base64') as png \gset

-- Un contrato firmado por Reynales (plantilla vigente) con su enlace enviado al contacto.
select id as k, cotizacion_id as kcot from public.contratos where firma_reynales_en is not null order by generado_en desc limit 1 \gset
update public.contratos set estado = 'anulado', anulado_en = now() where cotizacion_id = :'kcot' and anulado_en is null and id <> :'k';
update public.contratos set estado = 'firmado_reynales', plantilla_vigente = true, anulado_en = null, anulado_por = null, motivo_anulacion = null,
       firma_cliente_en = null, firma_cliente_nombre = null, firma_cliente_cargo = null, firma_cliente_modo = null where id = :'k';
delete from public.contrato_firmas_cliente where contrato_id = :'k';
select cliente_id as cli from public.cotizaciones where id = :'kcot' \gset
delete from public.clientes_contactos where telefono = '59170000314';
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Ana Firmante', 'Gerente general', '59170000314') returning id as ct \gset
-- E2 · El contacto puede aprobar y firmar (sin esa marca no se envía el enlace ni vale «Acepto»).
update public.clientes_contactos set puede_aprobar = true, puede_firmar = true where id = :'ct';
update public.configuracion set valor = '"activo"' where clave = 'whatsapp_envio_modo';
select pg_temp.como(:'adm');
set role authenticated;
select public.contrato_enlace_preparar(:'k', :'ct') as p \gset
reset role;
select (:'p'::jsonb ->> 'token') as tok, (:'p'::jsonb ->> 'enlace') as e \gset
select public.contrato_enlace_registrar(:'e', 'wamid.E3', 'interactivo', :'adm') \g /dev/null
update public.configuracion set valor = '"prueba"' where clave = 'whatsapp_envio_modo';

-- ── Sin código no se firma ───────────────────────────────────────────────────────────────────
set role anon;
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok', :'png', null, null, 'Ana María Firmante', '4567890', true) ->> 'estado') = 'falta_codigo',
                         'sin código confirmado no se firma');
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok', :'png') ->> 'estado') = 'falta_codigo', 'la llamada antigua (sin datos) tampoco firma');
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', '123456') ->> 'estado') = 'sin_codigo', 'verificar sin haber pedido código');
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_codigo_generar(%L)', :'tok')) like '%permission denied%',
                         'la página no genera el código: solo la función de envío (clave de servicio)');
reset role;

-- ── Código: lo genera la función de envío ────────────────────────────────────────────────────
select public.contrato_codigo_generar(:'tok') as g1 \gset
select pg_temp.verificar((:'g1'::jsonb ->> 'estado') = 'ok' and (:'g1'::jsonb ->> 'codigo') ~ '^[0-9]{6}$'
                         and (:'g1'::jsonb ->> 'telefono') = '59170000314' and (:'g1'::jsonb ->> 'plantilla') = 'codigo_firma_reynales',
                         'código de 6 dígitos para el mismo número del enlace');
select (:'g1'::jsonb ->> 'codigo') as cod1 \gset
select pg_temp.verificar((select codigo_hash <> :'cod1' and codigo_hash like '$2%' and codigo_vence_en between now() + interval '9 minutes' and now() + interval '11 minutes'
                            from public.contrato_enlaces where id = :'e'), 'se guarda cifrado y vence a los 10 minutos');
select pg_temp.verificar((public.contrato_codigo_generar(:'tok') ->> 'estado') = 'espere', 'otro código recién después de 60 segundos');
select public.contrato_codigo_resultado(:'e', 'wamid.COD1', null) \g /dev/null

-- 3 intentos por código.
set role anon;
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', '000000') ->> 'quedan') = '2'
                         and (public.contrato_codigo_verificar(:'tok', '00000x') ->> 'quedan') = '1', 'código incorrecto: quedan menos intentos');
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', '999999') ->> 'estado') = 'bloqueado', 'el tercer error bloquea el código');
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', :'cod1') ->> 'estado') = 'bloqueado', 'tras 3 intentos fallidos el código ya no sirve, aunque sea el correcto');
reset role;

-- Código nuevo; vencido no sirve.
update public.contrato_enlaces set codigo_creado_en = now() - interval '2 minutes' where id = :'e';
select (public.contrato_codigo_generar(:'tok') ->> 'codigo') as cod2 \gset
update public.contrato_enlaces set codigo_vence_en = now() - interval '1 second' where id = :'e';
set role anon;
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', :'cod2') ->> 'estado') = 'vencido', 'un código vencido no sirve');
reset role;
update public.contrato_enlaces set codigo_creado_en = now() - interval '2 minutes' where id = :'e';
select (public.contrato_codigo_generar(:'tok') ->> 'codigo') as cod3 \gset
set role anon;
select pg_temp.verificar((public.contrato_codigo_verificar(:'tok', :'cod3') ->> 'estado') = 'ok', 'el código correcto y vigente se confirma');

-- ── Nombre, documento y declaración ─────────────────────────────────────────────────────────
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_cliente(%L, %L, null, null, %L, %L, true)', :'tok', :'png', 'Ana', '4567890')) like '%nombre completo%',
                         'pide nombre y apellido');
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_cliente(%L, %L, null, null, %L, %L, true)', :'tok', :'png', 'Ana María Firmante', '')) like '%documento%',
                         'pide el número de documento');
select pg_temp.verificar(pg_temp.error_de(format('select public.firmar_contrato_cliente(%L, %L, null, null, %L, %L, false)', :'tok', :'png', 'Ana María Firmante', '4567890')) like '%declaración de facultad%',
                         'pide la declaración de facultad');
select pg_temp.verificar((public.firmar_contrato_cliente(:'tok', :'png', '200.87.1.1', 'Android', ' Ana  María Firmante ', '4567890 lp', true) ->> 'estado') = 'ok',
                         'con código, nombre, documento y declaración: firma');
reset role;
select pg_temp.verificar((select nombre_escrito = 'Ana María Firmante' and documento = '4567890LP' and declara_facultad and codigo_verificado_en is not null
                                 and nombre = 'Ana Firmante' and cargo = 'Gerente general'
                            from public.contrato_firmas_cliente where contrato_id = :'k'), 'se guardan nombre, documento, declaración y código en la firma');
select pg_temp.verificar((select estado = 'firmado' and firma_cliente_nombre = 'Ana María Firmante' from public.contratos where id = :'k'), 'el contrato queda firmado a nombre de quien firmó');
select pg_temp.verificar((select detalle ->> 'documento' = '4567890LP' and (detalle ->> 'declara_facultad')::boolean and detalle ->> 'codigo_verificado' is not null
                            from public.contrato_eventos where contrato_id = :'k' and tipo = 'firmado_cliente' order by en desc limit 1),
                         'y quedan en la hoja de constancia');
select pg_temp.verificar((select codigo_hash is null from public.contrato_enlaces where id = :'e'), 'tras firmar se borra el código');

-- Límite de 5 códigos por enlace.
update public.contrato_enlaces set firmado_en = null, codigos_enviados = 5, codigo_creado_en = now() - interval '2 minutes' where id = :'e';
update public.contratos set estado = 'firmado_reynales', firma_cliente_en = null, firma_cliente_nombre = null, firma_cliente_cargo = null, firma_cliente_modo = null where id = :'k';
select pg_temp.verificar((public.contrato_codigo_generar(:'tok') ->> 'estado') = 'limite', 'hasta 5 códigos por enlace');
select pg_temp.verificar(not has_function_privilege('anon', 'public.contrato_codigo_generar(text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.contrato_codigo_resultado(uuid, text, text)', 'execute')
                         and has_function_privilege('anon', 'public.contrato_codigo_verificar(text, text)', 'execute'),
                         'permisos: generar y registrar solo con la clave de servicio; verificar desde la página');
