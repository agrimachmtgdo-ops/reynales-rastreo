-- E8: la respuesta a la proforma se reconoce por el identificador del botón; el texto queda de respaldo.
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
-- Respuesta a un botón con su identificador (id del botón interactivo o payload del botón de plantilla).
create function pg_temp.boton(tel text, msg text, responde text, titulo text, ident text, plantilla boolean default false) returns void language sql as $$
  select public.wa_registrar_evento(jsonb_build_object('entry', jsonb_build_array(jsonb_build_object('changes', jsonb_build_array(
    jsonb_build_object('field', 'messages', 'value', jsonb_build_object(
      'metadata', jsonb_build_object('display_phone_number', '59163365043'),
      'contacts', jsonb_build_array(jsonb_build_object('wa_id', tel, 'profile', jsonb_build_object('name', 'Cliente'))),
      'messages', jsonb_build_array(
        jsonb_build_object('from', tel, 'id', msg, 'timestamp', extract(epoch from now())::bigint::text,
                           'context', jsonb_build_object('id', responde))
        || case when plantilla
                then jsonb_build_object('type', 'button', 'button', jsonb_build_object('text', titulo, 'payload', ident))
                else jsonb_build_object('type', 'interactive', 'interactive',
                       jsonb_build_object('type', 'button_reply', 'button_reply', jsonb_build_object('id', ident, 'title', titulo))) end))))))))
$$;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset

select id as cot from public.cotizaciones where emitida_en is not null and numero is not null and estado in ('enviada', 'aprobada') order by creado_en limit 1 \gset
select cliente_id as cli from public.cotizaciones where id = :'cot' \gset
create function pg_temp.reiniciar(p uuid) returns void language sql as $$
  update public.cotizaciones set estado = 'enviada', aprobada_en = null, aprobada_registrada_en = null, aprobada_registro = null,
         aprobacion_tipo = null, aprobacion_nota = null, emitida_en = now() - interval '1 day',
         vence_el = ((now() at time zone 'America/La_Paz')::date + 5)
   where id = p
$$;
select pg_temp.reiniciar(:'cot');
update public.cotizaciones set comercial_id = :'isa' where id = :'cot';
delete from public.clientes_contactos where telefono = '51987000817';
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'cli', 'Pedro Huanca', '51987000817') returning id as k1 \gset
do $$ begin
  if exists (select 1 from information_schema.columns where table_name = 'clientes_contactos' and column_name = 'puede_aprobar') then
    execute 'update public.clientes_contactos set puede_aprobar = true where telefono = ''51987000817''';
  end if;
end $$;
insert into public.wa_conversaciones (telefono, cliente_id, ultimo_entrante_en) values ('51987000817', :'cli', now() - interval '5 minutes')
on conflict (telefono) do update set ultimo_entrante_en = excluded.ultimo_entrante_en, cliente_id = excluded.cliente_id;
select id as conv from public.wa_conversaciones where telefono = '51987000817' \gset

-- 1) Botón interactivo con id «acepto» y un título cualquiera: aprueba por el identificador.
select public.wa_proforma_registrar(:'cot', :'k1', :'conv', null::uuid, 'wamid.E8A', 'interactivo', :'isa') as env1 \gset
select pg_temp.boton('51987000817', 'wamid.E8R1', 'wamid.E8A', 'Sí, de acuerdo', 'acepto');
select pg_temp.verificar((select boton_id = 'acepto' and texto = 'Sí, de acuerdo' from public.wa_mensajes where wa_id = 'wamid.E8R1'),
                         'el mensaje guarda el identificador del botón interactivo');
select pg_temp.verificar((select respuesta = 'acepto' and resultado = 'aprobada' from public.cotizacion_envios_wa where id = :'env1')
                         and (select estado = 'aprobada' from public.cotizaciones where id = :'cot'),
                         'se reconoce «acepto» por el identificador aunque el texto no lo diga');

-- 2) Botón de plantilla con payload «consulta» y otro texto: consulta.
select pg_temp.reiniciar(:'cot');
select public.wa_proforma_registrar(:'cot', :'k1', :'conv', null::uuid, 'wamid.E8B', 'plantilla', :'isa') as env2 \gset
select pg_temp.boton('51987000817', 'wamid.E8R2', 'wamid.E8B', 'Quiero preguntar algo', 'consulta', true);
select pg_temp.verificar((select boton_id = 'consulta' from public.wa_mensajes where wa_id = 'wamid.E8R2'),
                         'el mensaje guarda el payload del botón de plantilla');
select pg_temp.verificar((select respuesta = 'consulta' and resultado = 'consulta' from public.cotizacion_envios_wa where id = :'env2'),
                         'se reconoce «consulta» por el payload de la plantilla');

-- 3) El identificador manda sobre el texto.
select public.wa_proforma_registrar(:'cot', :'k1', :'conv', null::uuid, 'wamid.E8C', 'interactivo', :'isa') as env3 \gset
select pg_temp.boton('51987000817', 'wamid.E8R3', 'wamid.E8C', 'Acepto la proforma', 'consulta');
select pg_temp.verificar((select respuesta = 'consulta' from public.cotizacion_envios_wa where id = :'env3')
                         and (select estado = 'enviada' from public.cotizaciones where id = :'cot'),
                         'si el identificador dice «consulta», no aprueba aunque el texto diga «Acepto»');

-- 4) Sin identificador reconocible: el texto sirve de respaldo (plantilla cuyo payload es el texto del botón).
select public.wa_proforma_registrar(:'cot', :'k1', :'conv', null::uuid, 'wamid.E8D', 'plantilla', :'isa') as env4 \gset
select pg_temp.boton('51987000817', 'wamid.E8R4', 'wamid.E8D', 'Acepto la proforma', 'Acepto la proforma', true);
select pg_temp.verificar((select respuesta = 'acepto' and resultado = 'aprobada' from public.cotizacion_envios_wa where id = :'env4'),
                         'sin identificador conocido, el texto «Acepto…» sigue valiendo');

-- 5) Un texto entrante normal no guarda identificador.
select pg_temp.verificar((select count(*) = 0 from public.wa_mensajes where tipo = 'text' and boton_id is not null),
                         'los mensajes de texto no tienen identificador de botón');
delete from public.clientes_contactos where telefono = '51987000817';
