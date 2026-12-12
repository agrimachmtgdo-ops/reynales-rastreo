-- E2 · Contactos que pueden aprobar y firmar.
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
-- «Acepto la proforma» tal como llega de Meta (botón de mensaje interactivo).
create function pg_temp.boton(tel text, msg text, responde text, titulo text) returns void language sql as $$
  select public.wa_registrar_evento(jsonb_build_object('entry', jsonb_build_array(jsonb_build_object('changes', jsonb_build_array(
    jsonb_build_object('field', 'messages', 'value', jsonb_build_object(
      'metadata', jsonb_build_object('display_phone_number', '59163365043'),
      'contacts', jsonb_build_array(jsonb_build_object('wa_id', tel, 'profile', jsonb_build_object('name', 'Cliente'))),
      'messages', jsonb_build_array(
        jsonb_build_object('from', tel, 'id', msg, 'timestamp', extract(epoch from now())::bigint::text,
                           'context', jsonb_build_object('id', responde), 'type', 'interactive', 'interactive',
                           jsonb_build_object('type', 'button_reply', 'button_reply', jsonb_build_object('id', 'x', 'title', titulo)))))))))))
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('adm312@reynales.test', '{"nombre": "Admin 312"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('com312@reynales.test', '{"nombre": "Comercial 312"}') returning id as com \gset
insert into auth.users (email, raw_user_meta_data) values ('otro312@reynales.test', '{"nombre": "Otro 312"}') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');

-- Una cotización enviada y vigente, de un cliente a cargo del comercial, con dos contactos.
select id as cot from public.cotizaciones where emitida_en is not null and numero is not null order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'cot' \gset
update public.clientes set comercial_id = :'com' where id = :'cli';
update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null,
       aprobacion_tipo = null, aprobacion_nota = null, emitida_en = now() - interval '1 day',
       vence_el = ((now() at time zone 'America/La_Paz')::date + 5), comercial_id = :'com'
 where id = :'cot';
delete from public.clientes_contactos where telefono in ('59170000312', '59170000313');
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Ana Gerente', 'Gerente general', '59170000312') returning id as ka \gset
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Beto Compras', 'Compras', '59170000313') returning id as kb \gset
insert into public.wa_conversaciones (telefono, cliente_id) values ('59170000312', :'cli') on conflict (telefono) do update set cliente_id = excluded.cliente_id;
insert into public.wa_conversaciones (telefono, cliente_id) values ('59170000313', :'cli') on conflict (telefono) do update set cliente_id = excluded.cliente_id;
select id as conv_a from public.wa_conversaciones where telefono = '59170000312' \gset
select id as conv_b from public.wa_conversaciones where telefono = '59170000313' \gset

select pg_temp.verificar((select not puede_aprobar and not puede_firmar from public.clientes_contactos where id = :'ka'),
                         'un contacto nuevo no aprueba ni firma');

-- ── Quién marca ───────────────────────────────────────────────────────────────────────────
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cliente_contacto_facultades(%L, true, true)', :'ka')) like '%comercial del cliente%',
                         'el comercial de otro cliente no marca facultades');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.cliente_contacto_facultades(:'ka', true, false) \g /dev/null
select pg_temp.verificar(pg_temp.error_de('update public.clientes_contactos set puede_firmar = true') is not null,
                         'nadie cambia las facultades directamente en la tabla');
reset role;
select pg_temp.verificar((select puede_aprobar and not puede_firmar from public.clientes_contactos where id = :'ka'),
                         'el comercial del cliente marca «puede aprobar»');
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.cliente_contacto_facultades(%L, true, true)', :'kb')) like '%permission denied%',
                         'anónimo sin acceso');
reset role;

-- ── «Acepto» de un contacto sin «puede aprobar» → no aprueba, tarea ──────────────────────────
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', :'kb', 'Beto Compras', '59170000313', :'conv_b', 'interactivo', 'wamid.E2B', :'com') returning id as env_b \gset
select pg_temp.boton('59170000313', 'wamid.E2B-r', 'wamid.E2B', 'Acepto la proforma');
select pg_temp.verificar((select resultado = 'no_contacto' and respuesta = 'acepto' and tarea_id is not null and auto_estado is null
                            from public.cotizacion_envios_wa where id = :'env_b')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'contacto sin «puede aprobar»: no se aprueba, queda tarea «no_contacto»');
select pg_temp.verificar((select titulo like '%no puede aprobar%' and responsable_id = :'com' from public.tareas_comerciales
                            where id = (select tarea_id from public.cotizacion_envios_wa where id = :'env_b')),
                         'la tarea explica que el contacto no puede aprobar y va al comercial');

-- «Tengo una consulta» del mismo contacto sigue igual.
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', :'kb', 'Beto Compras', '59170000313', :'conv_b', 'interactivo', 'wamid.E2C', :'com') returning id as env_c \gset
select pg_temp.boton('59170000313', 'wamid.E2C-r', 'wamid.E2C', 'Tengo una consulta');
select pg_temp.verificar((select resultado = 'consulta' from public.cotizacion_envios_wa where id = :'env_c'),
                         'una consulta de un contacto sin facultades se atiende como antes');

-- ── «Acepto» de un contacto con «puede aprobar» → aprueba ───────────────────────────────────
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', :'ka', 'Ana Gerente', '59170000312', :'conv_a', 'interactivo', 'wamid.E2A', :'com') returning id as env_a \gset
select pg_temp.boton('59170000312', 'wamid.E2A-r', 'wamid.E2A', 'Acepto la proforma');
select pg_temp.verificar((select estado = 'aprobada' and aprobacion_tipo = 'whatsapp' from public.cotizaciones where id = :'cot')
                         and (select resultado = 'aprobada' from public.cotizacion_envios_wa where id = :'env_a'),
                         'contacto con «puede aprobar»: la proforma queda aprobada');

-- ── Enlace de firma: solo a quien puede firmar ──────────────────────────────────────────────
-- Un contrato del cliente ya firmado por Reynales y hecho con plantilla vigente.
select id as k, cotizacion_id as kcot from public.contratos where firma_reynales_en is not null order by generado_en desc limit 1 \gset
update public.contratos set estado = 'anulado', anulado_en = now() where cotizacion_id = :'kcot' and anulado_en is null and id <> :'k';
update public.contratos set estado = 'firmado_reynales', plantilla_vigente = true, anulado_en = null, anulado_por = null, motivo_anulacion = null
 where id = :'k';
update public.cotizaciones set cliente_id = :'cli' where id = (select cotizacion_id from public.contratos where id = :'k');
update public.configuracion set valor = '"activo"' where clave = 'whatsapp_envio_modo';
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.contrato_enlace_preparar(%L, %L)', :'k', :'ka')) like 'Ana Gerente no está autorizado para firmar%',
                         'sin «puede firmar» no se prepara el enlace de firma (mensaje claro)');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.cliente_contacto_facultades(:'ka', true, true) \g /dev/null
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.contrato_enlace_preparar(:'k', :'ka') as p \gset
reset role;
select pg_temp.verificar((:'p'::jsonb ->> 'token') ~ '^[0-9a-f]{32}$' and (:'p'::jsonb ->> 'contacto') = 'Ana Gerente',
                         'con «puede firmar» se prepara el enlace');
select public.contrato_enlace_registrar((:'p'::jsonb ->> 'enlace')::uuid, 'wamid.E2K', 'interactivo', :'adm') \g /dev/null
select pg_temp.verificar((select detalle ->> 'contacto' = 'Ana Gerente' and detalle ->> 'cargo' = 'Gerente general'
                            from public.contrato_eventos where contrato_id = :'k' and tipo = 'enviado' order by en desc limit 1),
                         'la constancia del envío guarda nombre y cargo del firmante');
update public.configuracion set valor = '"prueba"' where clave = 'whatsapp_envio_modo';
