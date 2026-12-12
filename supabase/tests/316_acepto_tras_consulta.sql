-- E7: «Acepto» después de «Tengo una consulta» se procesa.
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
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset

-- Cotización «enviada» y vigente, con un contacto del cliente y su PDF fijo.
select id as cot from public.cotizaciones where emitida_en is not null and numero is not null and estado in ('enviada', 'aprobada') order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'cot' \gset
update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null,
       aprobacion_tipo = null, aprobacion_nota = null, emitida_en = now() - interval '1 day',
       vence_el = ((now() at time zone 'America/La_Paz')::date + 5), comercial_id = :'isa'
 where id = :'cot';
delete from public.clientes_contactos where telefono = '51987000716';
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono) values (:'cli', 'Rosa Condori', 'Gerente', '51987000716') returning id as k1 \gset
-- Si ya existe la facultad «puede aprobar» (E2), se marca para que el «Acepto» valga.
do $$ begin
  if exists (select 1 from information_schema.columns where table_name = 'clientes_contactos' and column_name = 'puede_aprobar') then
    execute 'update public.clientes_contactos set puede_aprobar = true where telefono = ''51987000716''';
  end if;
end $$;
insert into public.wa_conversaciones (telefono, cliente_id, ultimo_entrante_en) values ('51987000716', :'cli', now() - interval '5 minutes')
on conflict (telefono) do update set ultimo_entrante_en = excluded.ultimo_entrante_en, cliente_id = excluded.cliente_id;
select id as conv from public.wa_conversaciones where telefono = '51987000716' \gset
select coalesce((select id::text from public.documentos_comerciales where cotizacion_id = :'cot' and tipo = 'proforma_emitida' and anulado_en is null limit 1), '') as doc \gset

select public.wa_proforma_registrar(:'cot', :'k1', :'conv', nullif(:'doc', '')::uuid, 'wamid.E7A', 'interactivo', :'isa') as env \gset

-- 1) «Tengo una consulta»: tarea para responder, sin aprobar.
select pg_temp.boton('51987000716', 'wamid.E7R1', 'wamid.E7A', 'Tengo una consulta');
select tarea_id as tarea1 from public.cotizacion_envios_wa where id = :'env' \gset
select pg_temp.verificar((select respuesta = 'consulta' and resultado = 'consulta' and tarea_id is not null from public.cotizacion_envios_wa where id = :'env')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'la consulta deja una tarea y no aprueba');

-- 2) Otra «consulta» sobre el mismo envío: no crea otra tarea.
select pg_temp.boton('51987000716', 'wamid.E7R2', 'wamid.E7A', 'Tengo una consulta');
select pg_temp.verificar((select respuesta_wa_id = 'wamid.E7R1' and tarea_id = :'tarea1' from public.cotizacion_envios_wa where id = :'env')
                         and (select count(*) = 1 from public.cotizacion_eventos where cotizacion_id = :'cot' and tipo = 'respuesta_whatsapp'
                                and detalle ->> 'envio' = :'env'),
                         'una consulta repetida no crea otra tarea ni otro evento');

-- 3) «Acepto la proforma» después de la consulta: se procesa y aprueba.
select pg_temp.boton('51987000716', 'wamid.E7R3', 'wamid.E7A', 'Acepto la proforma');
select pg_temp.verificar((select estado = 'aprobada' and aprobacion_tipo = 'whatsapp' from public.cotizaciones where id = :'cot'),
                         '«Acepto» después de «Tengo una consulta» aprueba la cotización');
select pg_temp.verificar((select respuesta = 'acepto' and resultado = 'aprobada' and respuesta_wa_id = 'wamid.E7R3' and auto_estado = 'pendiente'
                                 and tarea_id <> :'tarea1'
                            from public.cotizacion_envios_wa where id = :'env'),
                         'el envío pasa a «acepto», con respuesta automática y tarea «generar pedido»');
select pg_temp.verificar(exists (select 1 from public.tareas_comerciales where id = :'tarea1'),
                         'la tarea de la consulta se conserva');
select pg_temp.verificar((select array_agg(detalle ->> 'respuesta' order by creado_en, id) = array['consulta', 'acepto']
                            from public.cotizacion_eventos where cotizacion_id = :'cot' and tipo = 'respuesta_whatsapp' and detalle ->> 'envio' = :'env'),
                         'el historial guarda la consulta y la aceptación');

-- 4) Después del «Acepto», nada más cambia la respuesta.
select pg_temp.boton('51987000716', 'wamid.E7R4', 'wamid.E7A', 'Tengo una consulta');
select pg_temp.boton('51987000716', 'wamid.E7R5', 'wamid.E7A', 'Acepto la proforma');
select pg_temp.verificar((select respuesta = 'acepto' and respuesta_wa_id = 'wamid.E7R3' from public.cotizacion_envios_wa where id = :'env'),
                         'tras el «Acepto» se ignoran las demás respuestas');

-- 5) «Acepto» tras consulta, pero vencida: no aprueba y avisa.
update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobacion_tipo = null, aprobacion_nota = null,
       vence_el = (now() at time zone 'America/La_Paz')::date - 1 where id = :'cot';
select public.wa_proforma_registrar(:'cot', :'k1', :'conv', nullif(:'doc', '')::uuid, 'wamid.E7B', 'interactivo', :'isa') as env2 \gset
select pg_temp.boton('51987000716', 'wamid.E7R6', 'wamid.E7B', 'Tengo una consulta');
select pg_temp.boton('51987000716', 'wamid.E7R7', 'wamid.E7B', 'Acepto la proforma');
select pg_temp.verificar((select respuesta = 'acepto' and resultado = 'vencida' and auto_texto like '%venció%' from public.cotizacion_envios_wa where id = :'env2')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'el «Acepto» tras consulta pasa por las mismas revisiones (validez)');
delete from public.clientes_contactos where telefono = '51987000716';
