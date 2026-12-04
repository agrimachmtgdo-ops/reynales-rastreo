-- W1 WhatsApp comercial: recibir avisos del proveedor, medir la primera respuesta y quién ve qué.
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
-- Momento en hora de La Paz → segundos (como los manda Meta).
create function pg_temp.ts(t text) returns text language sql as $$
  select extract(epoch from (t::timestamp at time zone 'America/La_Paz'))::bigint::text
$$;
-- Arma un aviso del webhook con un solo cambio.
create function pg_temp.aviso(valor jsonb) returns jsonb language sql as $$
  select jsonb_build_object('object', 'whatsapp_business_account',
    'entry', jsonb_build_array(jsonb_build_object('id', 'WABA1', 'changes',
      jsonb_build_array(jsonb_build_object('field', 'messages',
        'value', jsonb_build_object('messaging_product', 'whatsapp',
                   'metadata', jsonb_build_object('display_phone_number', '59170011122', 'phone_number_id', '1')) || valor)))))
$$;
create function pg_temp.entrante(id text, de text, cuando text, texto text, tipo text default 'text') returns jsonb language sql as $$
  select pg_temp.aviso(jsonb_build_object(
    'contacts', jsonb_build_array(jsonb_build_object('wa_id', de, 'profile', jsonb_build_object('name', 'Juan Compras'))),
    'messages', jsonb_build_array(case when tipo = 'reaction'
      then jsonb_build_object('id', id, 'from', de, 'timestamp', pg_temp.ts(cuando), 'type', 'reaction', 'reaction', jsonb_build_object('emoji', texto))
      else jsonb_build_object('id', id, 'from', de, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', texto)) end)))
$$;
create function pg_temp.eco(id text, para text, cuando text, texto text) returns jsonb language sql as $$
  select pg_temp.aviso(jsonb_build_object('message_echoes', jsonb_build_array(
    jsonb_build_object('id', id, 'from', '59170011122', 'to', para, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', texto)))))
$$;
create function pg_temp.estado(id text, estado text) returns jsonb language sql as $$
  select pg_temp.aviso(jsonb_build_object('statuses', jsonb_build_array(jsonb_build_object('id', id, 'status', estado, 'timestamp', '1'))))
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('ger157@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('com157@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('otro157@reynales.test') returning id as com2 \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com2';
insert into auth.users (email) values ('log157@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais, comercial_id, whatsapp) values ('Cliente 157', 'PE', :'com', '+51 987 654 321') returning id as cli \gset
delete from public.feriados where fecha between '2027-01-04' and '2027-01-11';

-- Horario: minutos laborales.
select pg_temp.verificar(public.minutos_laborales('2027-01-04 09:00 America/La_Paz', '2027-01-04 09:20 America/La_Paz') = 20, 'lunes 9:00 a 9:20 = 20 min');
select pg_temp.verificar(public.minutos_laborales('2027-01-04 07:00 America/La_Paz', '2027-01-04 08:10 America/La_Paz') = 10, 'antes de abrir no cuenta');
select pg_temp.verificar(public.minutos_laborales('2027-01-08 17:50 America/La_Paz', '2027-01-11 08:10 America/La_Paz') = 260, 'viernes 10 + sábado 240 + lunes 10');
insert into public.feriados (fecha, nombre) values ('2027-01-09', 'Feriado de prueba');
select pg_temp.verificar(public.minutos_laborales('2027-01-08 17:50 America/La_Paz', '2027-01-11 08:10 America/La_Paz') = 20, 'el feriado no cuenta');
delete from public.feriados where fecha = '2027-01-09';

-- Primer mensaje del cliente: conversación unida al cliente y asignada a su comercial.
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.entrante('wamid.A1', '51987654321', '2027-01-04 09:00', 'Hola, precio de soya 300 t a Puno?')) = 1, 'un mensaje registrado');
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.entrante('wamid.A1', '51987654321', '2027-01-04 09:00', 'Hola, precio de soya 300 t a Puno?')) = 0, 'el reintento no duplica');
select id as conv from public.wa_conversaciones where telefono = '51987654321' \gset
select pg_temp.verificar((select cliente_id = :'cli' and asignado_a = :'com' and nombre_perfil = 'Juan Compras' from public.wa_conversaciones where id = :'conv'), 'cliente y comercial reconocidos');
select pg_temp.verificar((select pendiente_desde = '2027-01-04 09:00 America/La_Paz'::timestamptz and no_leidos = 1 from public.wa_conversaciones where id = :'conv'), 'queda pendiente desde las 9:00');
select public.wa_registrar_evento(pg_temp.entrante('wamid.A2', '51987654321', '2027-01-04 09:05', '¿Me confirma?')) \g /dev/null
select pg_temp.verificar((select pendiente_desde = '2027-01-04 09:00 America/La_Paz'::timestamptz and no_leidos = 2 from public.wa_conversaciones where id = :'conv'), 'el segundo mensaje no reinicia la espera');

-- Respuesta desde el celular (eco de la coexistencia).
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.eco('wamid.B1', '51987654321', '2027-01-04 09:20', 'Buen día, le cotizo')) = 1, 'eco registrado');
select pg_temp.verificar((select minutos_reloj = 20 and minutos_laborales = 20 and origen = 'celular' from public.wa_tiempos where conversacion_id = :'conv'), 'primera respuesta en 20 min');
select pg_temp.verificar((select pendiente_desde is null and no_leidos = 0 from public.wa_conversaciones where id = :'conv'), 'ya no está pendiente');
select public.wa_registrar_evento(pg_temp.eco('wamid.B2', '51987654321', '2027-01-04 09:21', 'Adjunto proforma')) \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_tiempos where conversacion_id = :'conv'), 'la segunda respuesta no se mide');

-- Estados: no retroceden.
select public.wa_registrar_evento(pg_temp.estado('wamid.B1', 'read')) \g /dev/null
select public.wa_registrar_evento(pg_temp.estado('wamid.B1', 'delivered')) \g /dev/null
select pg_temp.verificar((select estado = 'leido' from public.wa_mensajes where wa_id = 'wamid.B1'), 'leído no vuelve a entregado');
select public.wa_registrar_evento(pg_temp.estado('wamid.B2', 'failed')) \g /dev/null
select pg_temp.verificar((select estado = 'fallido' from public.wa_mensajes where wa_id = 'wamid.B2'), 'fallido se registra');

-- Una reacción no abre espera; el viernes tarde se responde el lunes.
select public.wa_registrar_evento(pg_temp.entrante('wamid.A3', '51987654321', '2027-01-04 09:30', '👍', 'reaction')) \g /dev/null
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = :'conv'), 'la reacción no espera respuesta');
select public.wa_registrar_evento(pg_temp.entrante('wamid.A4', '51987654321', '2027-01-08 17:50', 'Necesito para el lunes')) \g /dev/null
select public.wa_registrar_evento(pg_temp.eco('wamid.B3', '51987654321', '2027-01-11 08:10', 'Listo')) \g /dev/null
select pg_temp.verificar((select minutos_laborales = 260 from public.wa_tiempos where conversacion_id = :'conv' and entrante_en = '2027-01-08 17:50 America/La_Paz'), 'tiempo laboral fin de semana = 260');

-- Número nuevo: sin cliente ni comercial (lo toma el responsable de turno).
select public.wa_registrar_evento(pg_temp.entrante('wamid.C1', '59176543210', '2027-01-04 10:00', 'Buenas, venden harina?')) \g /dev/null
select id as nuevo from public.wa_conversaciones where telefono = '59176543210' \gset
select pg_temp.verificar((select cliente_id is null and asignado_a is null from public.wa_conversaciones where id = :'nuevo'), 'número nuevo sin asignar');

-- Historial importado: entra sin medir tiempos.
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.aviso(jsonb_build_object('history', jsonb_build_array(jsonb_build_object('threads', jsonb_build_array(
  jsonb_build_object('id', '59160000001', 'messages', jsonb_build_array(
    jsonb_build_object('id', 'wamid.H1', 'from', '59160000001', 'timestamp', pg_temp.ts('2026-11-02 10:00'), 'type', 'text', 'text', jsonb_build_object('body', 'Consulta vieja')),
    jsonb_build_object('id', 'wamid.H2', 'from', '59170011122', 'timestamp', pg_temp.ts('2026-11-02 11:00'), 'type', 'text', 'text', jsonb_build_object('body', 'Respuesta vieja')))))))))) = 2,
  'historial importado');
select pg_temp.verificar((select count(*) = 1 from public.wa_mensajes where wa_id = 'wamid.H2' and direccion = 'saliente' and origen = 'historial'), 'el historial distingue lo enviado por la empresa');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59160000001'), 'el historial no deja pendientes');
select pg_temp.verificar((select count(*) = 0 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono = '59160000001'), 'el historial no se mide');
select pg_temp.verificar((select count(*) >= 10 from public.wa_eventos), 'cada aviso queda copiado');

-- Quién ve qué.
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.wa_conversaciones where telefono in ('51987654321', '59176543210')) = 2, 'el comercial ve lo suyo y lo sin asignar');
select pg_temp.verificar((select count(*) from public.wa_mensajes where conversacion_id = :'conv') = 7, 'el comercial lee los mensajes de su cliente');
select pg_temp.verificar(pg_temp.error_de('select public.wa_registrar_evento(''{}''::jsonb)') is not null, 'el panel no puede inyectar avisos');
select pg_temp.verificar(pg_temp.error_de(format('update public.wa_conversaciones set asignado_a = null where id = %L', :'conv')) is not null, 'el panel no cambia conversaciones directo');
select pg_temp.como(:'com2');
select pg_temp.verificar((select count(*) from public.wa_conversaciones where telefono = '51987654321') = 0, 'otro comercial no ve el cliente ajeno');
select pg_temp.verificar((select count(*) from public.wa_conversaciones where telefono = '59176543210') = 1, 'otro comercial ve el número nuevo');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.wa_conversaciones) = 0, 'logística no ve WhatsApp comercial');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.wa_eventos') is not null, 'nadie del panel lee la copia de avisos');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) from public.wa_conversaciones) >= 3, 'gerencia ve todo');
select pg_temp.verificar((select respuestas = 2 and mediana_laboral_min = 140 and dentro_meta_pct = 0 and sin_respuesta >= 1
                            from public.wa_resumen_tiempos('2027-01-01', '2027-01-31')), 'resumen de tiempos');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.wa_conversaciones') is not null, 'anon no lee conversaciones');
reset role;

-- Limpieza para la reversión.
delete from public.wa_conversaciones;
delete from public.wa_eventos;
delete from public.clientes where id = :'cli';
