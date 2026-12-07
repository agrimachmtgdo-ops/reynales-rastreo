-- W4b: proforma por WhatsApp con «Acepto la proforma» / «Tengo una consulta».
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
-- Mensaje del cliente tal como lo manda Meta: respuesta a un botón (interactive o button de plantilla).
create function pg_temp.boton(tel text, msg text, responde text, titulo text, plantilla boolean default false) returns void language sql as $$
  select public.wa_registrar_evento(jsonb_build_object('entry', jsonb_build_array(jsonb_build_object('changes', jsonb_build_array(
    jsonb_build_object('field', 'messages', 'value', jsonb_build_object(
      'metadata', jsonb_build_object('display_phone_number', '59163365043'),
      'contacts', jsonb_build_array(jsonb_build_object('wa_id', tel, 'profile', jsonb_build_object('name', 'Cliente'))),
      'messages', jsonb_build_array(
        jsonb_build_object('from', tel, 'id', msg, 'timestamp', extract(epoch from now())::bigint::text,
                           'context', jsonb_build_object('id', responde))
        || case when plantilla
                then jsonb_build_object('type', 'button', 'button', jsonb_build_object('text', titulo, 'payload', titulo))
                else jsonb_build_object('type', 'interactive', 'interactive',
                       jsonb_build_object('type', 'button_reply', 'button_reply', jsonb_build_object('id', 'x', 'title', titulo))) end))))))))
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset

-- Una cotización «enviada» y vigente, de un cliente a cargo de Isabel, con su PDF fijo (W4a) y dos contactos.
select id as cot from public.cotizaciones where emitida_en is not null and numero is not null and estado in ('enviada', 'aprobada') order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'cot' \gset
update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null,
       aprobacion_tipo = null, aprobacion_nota = null, emitida_en = now() - interval '1 day',
       vence_el = ((now() at time zone 'America/La_Paz')::date + 5), comercial_id = :'isa'
 where id = :'cot';
update public.clientes set comercial_id = :'isa' where id = :'cli';
insert into public.clientes (razon_social, pais) values ('Otro cliente W4b', 'PE') returning id as otro \gset
delete from public.clientes_contactos where telefono in ('51987000111', '51987000222', '51987000333');
update public.clientes_contactos set principal = false where cliente_id = :'cli';
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, principal) values (:'cli', 'Juana Quispe', 'Compras', '51987000111', true) returning id as k1 \gset
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'cli', 'Luis Mamani', '51987000222') returning id as k2 \gset
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'otro', 'Ajeno', '51987000333') returning id as k3 \gset
insert into public.wa_conversaciones (telefono, cliente_id, ultimo_entrante_en) values ('51987000111', :'cli', now() - interval '8 minutes')
on conflict (telefono) do update set ultimo_entrante_en = excluded.ultimo_entrante_en;
select 'cotizaciones/' || :'cot' || '/Proforma-w4b-' || gen_random_uuid() || '.pdf' as ruta \gset
insert into storage.objects (bucket_id, name) values ('comercial', :'ruta');
update public.configuracion set valor = '"activo"' where clave = 'whatsapp_envio_modo';
update public.documentos_comerciales set anulado_en = now(), anulado_por = :'isa', motivo_anulacion = 'Prueba W4b'
 where cotizacion_id = :'cot' and tipo = 'proforma_emitida' and anulado_en is null;

select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_proforma_preparar(%L, %L)', :'cot', :'k1')) like '%Falta el PDF%',
                         'sin PDF fijo no se envía');
reset role;
select pg_temp.como(:'isa');
set role authenticated;
select public.registrar_proforma_emitida(:'cot', :'ruta', repeat('b', 64), 1000) as doc \gset
select public.wa_proforma_preparar(:'cot', :'k1') as prep1 \gset
select public.wa_proforma_preparar(:'cot', :'k2') as prep2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_proforma_preparar(%L, %L)', :'cot', :'k3')) like '%contacto de este cliente%',
                         'solo contactos del cliente de la cotización');
select pg_temp.verificar((select count(*) = 2 from public.cotizacion_contactos_whatsapp(:'cot')), 'la ficha lista los 2 contactos con WhatsApp');
select pg_temp.verificar((select ventana_abierta and principal from public.cotizacion_contactos_whatsapp(:'cot') where contacto_id = :'k1'),
                         'el principal escribió hace 8 min: ventana de 24 h abierta');
reset role;
select pg_temp.verificar((:'prep1'::jsonb ->> 'ventana_abierta')::boolean and :'prep1'::jsonb ->> 'documento' = :'doc'
                         and :'prep1'::jsonb ->> 'ruta' like 'cotizaciones/%' and :'prep1'::jsonb ->> 'total' ~ '^(USD|Bs) [0-9.]+,[0-9]{2}$',
                         'preparar devuelve ventana, PDF y total con formato boliviano');
select pg_temp.verificar(not (:'prep2'::jsonb ->> 'ventana_abierta')::boolean
                         and exists (select 1 from public.wa_conversaciones where telefono = '51987000222' and cliente_id = :'cli'),
                         'sin conversación previa: la crea unida al cliente y pide plantilla');
select pg_temp.verificar(:'prep1'::jsonb ->> 'plantilla' = 'proforma_reynales', 'nombre de la plantilla configurable');

select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_proforma_preparar(%L, %L)', :'cot', :'k1')) like '%permiso%',
                         'logística no envía proformas');
select pg_temp.verificar((select count(*) = 0 from public.cotizacion_contactos_whatsapp(:'cot')), 'logística no ve los contactos para enviar');
reset role;
update public.configuracion set valor = '"prueba"' where clave = 'whatsapp_envio_modo';
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_proforma_preparar(%L, %L)', :'cot', :'k1')) like '%modo de prueba%',
                         'en modo de prueba solo envía el administrador');
reset role;
update public.configuracion set valor = '"activo"' where clave = 'whatsapp_envio_modo';

-- La función registra el envío (clave de servicio).
select (:'prep1'::jsonb ->> 'conversacion') as conv1 \gset
select public.wa_registrar_envio(:'conv1', 'wamid.W4B1', 'interactive', 'Proforma (PDF)', :'isa') \g /dev/null
select public.wa_proforma_registrar(:'cot', :'k1', :'conv1', :'doc', 'wamid.W4B1', 'interactivo', :'isa') as env1 \gset
select pg_temp.verificar((select contacto_nombre = 'Juana Quispe' and telefono = '51987000111' and respuesta is null from public.cotizacion_envios_wa where id = :'env1'),
                         'el envío queda registrado con el contacto');
select pg_temp.verificar(exists (select 1 from public.cotizacion_eventos where cotizacion_id = :'cot' and tipo = 'proforma_whatsapp'), 'y en el historial de la cotización');

-- El cliente pulsa «Acepto la proforma» → aprobada por WhatsApp, respuesta automática en cola y tarea para Isabel.
select pg_temp.boton('51987000111', 'wamid.R1', 'wamid.W4B1', 'Acepto la proforma');
select pg_temp.verificar((select estado = 'aprobada' and aprobacion_tipo = 'whatsapp' and aprobada_en is not null and aprobacion_nota like 'Juana Quispe%'
                            from public.cotizaciones where id = :'cot'), 'Acepto dentro de la validez aprueba la cotización (tipo whatsapp)');
select pg_temp.verificar((select resultado = 'aprobada' and respuesta = 'acepto' and auto_estado = 'pendiente' and auto_texto like 'Gracias%'
                            from public.cotizacion_envios_wa where id = :'env1'), 'queda la respuesta automática en cola');
select pg_temp.verificar((select origen = 'whatsapp' and responsable_id = :'isa' and titulo like '%generar pedido%' and estado = 'pendiente'
                            from public.tareas_comerciales where id = (select tarea_id from public.cotizacion_envios_wa where id = :'env1')),
                         'Isabel recibe la tarea «generar pedido»');
select pg_temp.boton('51987000111', 'wamid.R1b', 'wamid.W4B1', 'Tengo una consulta');
select pg_temp.verificar((select respuesta = 'acepto' and respuesta_wa_id = 'wamid.R1' from public.cotizacion_envios_wa where id = :'env1'),
                         'solo vale la primera respuesta a cada envío');

-- El cron toma la respuesta automática una sola vez.
select count(*) as cola from public.wa_proforma_respuestas_pendientes() \gset
select pg_temp.verificar(:cola = 1, 'el cron toma la respuesta pendiente');
select pg_temp.verificar((select count(*) = 0 from public.wa_proforma_respuestas_pendientes()), 'y no la repite mientras se envía');
select public.wa_proforma_respuesta_resultado(:'env1', 'wamid.AUTO1', null);
select pg_temp.verificar((select auto_estado = 'enviada' and auto_wa_id = 'wamid.AUTO1' from public.cotizacion_envios_wa where id = :'env1'), 'queda marcada como enviada');

-- «Tengo una consulta» → tarea, sin respuesta automática.
select public.wa_proforma_registrar(:'cot', :'k1', :'conv1', :'doc', 'wamid.W4B2', 'interactivo', :'isa') as env2 \gset
select pg_temp.boton('51987000111', 'wamid.R2', 'wamid.W4B2', 'Tengo una consulta');
select pg_temp.verificar((select resultado = 'consulta' and auto_estado is null and tarea_id is not null from public.cotizacion_envios_wa where id = :'env2'),
                         'consulta: tarea para responder y sin respuesta automática');

-- Número que no es contacto del cliente → no aprueba, solo avisa.
update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobacion_tipo = null, aprobacion_nota = null where id = :'cot';
select public.wa_proforma_registrar(:'cot', :'k2', :'conv1', :'doc', 'wamid.W4B3', 'plantilla', :'isa') as env3 \gset
select pg_temp.boton('51999999999', 'wamid.R3', 'wamid.W4B3', 'Acepto la proforma', true);
select pg_temp.verificar((select resultado = 'no_contacto' and tarea_id is not null from public.cotizacion_envios_wa where id = :'env3')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'desde un número ajeno no se aprueba: tarea de aviso');

-- «Acepto» después de la validez → no aprueba, respuesta automática y tarea.
update public.cotizaciones set vence_el = (now() at time zone 'America/La_Paz')::date - 1 where id = :'cot';
select public.wa_proforma_registrar(:'cot', :'k1', :'conv1', :'doc', 'wamid.W4B4', 'plantilla', :'isa') as env4 \gset
select pg_temp.boton('51987000111', 'wamid.R4', 'wamid.W4B4', 'Acepto la proforma', true);
select pg_temp.verificar((select resultado = 'vencida' and auto_texto like '%venció%' and auto_estado = 'pendiente' from public.cotizacion_envios_wa where id = :'env4')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'Acepto (botón de plantilla) fuera de validez: no se aprueba y se avisa al cliente');
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_proforma_preparar(%L, %L)', :'cot', :'k1')) like '%venció%',
                         'una cotización vencida no se envía');
select pg_temp.verificar((select count(*) = 4 from public.cotizacion_envios_whatsapp(:'cot')), 'la ficha muestra los 4 envíos');
select pg_temp.verificar((select estado = 'enviado' from public.cotizacion_envios_whatsapp(:'cot') where id = :'env1'),
                         'el historial trae el estado del mensaje');
select pg_temp.verificar(pg_temp.error_de('update public.cotizacion_envios_wa set resultado = null') is not null
                         or (select count(*) = 0 from public.cotizacion_envios_wa where resultado is null), 'nadie modifica los envíos directamente');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.cotizacion_envios_wa where cotizacion_id = :'cot'), 'logística no ve los envíos con precios');
reset role;
select pg_temp.verificar(has_function_privilege('authenticated', 'public.wa_proforma_registrar(uuid, uuid, uuid, uuid, text, text, uuid)', 'execute') = false
                         and has_function_privilege('authenticated', 'public.wa_proforma_respuestas_pendientes()', 'execute') = false
                         and has_function_privilege('anon', 'public.wa_proforma_preparar(uuid, uuid)', 'execute') = false,
                         'registrar y la cola solo con la clave de servicio; anon sin acceso');
