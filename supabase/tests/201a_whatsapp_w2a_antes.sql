-- W2a (antes de la migración): el equipo comercial con sus nombres reales, para probar los turnos iniciales.
\set QUIET on
insert into auth.users (email, raw_user_meta_data) values
  ('isa201@reynales.test', '{"nombre": "Isabel Paredes"}'),
  ('ros201@reynales.test', '{"nombre": "Rosalia Martinez"}'),
  ('ron201@reynales.test', '{"nombre": "Ronald"}'),
  ('log201@reynales.test', '{"nombre": "Logística 201"}');
update public.usuarios set activo = true, perfiles = '{logistica,comercial}' where nombre = 'Isabel Paredes';
update public.usuarios set activo = true, perfiles = '{logistica,comercial,gerencia}' where nombre = 'Rosalia Martinez';
update public.usuarios set activo = true, perfiles = '{administrador}' where nombre = 'Ronald';
update public.usuarios set activo = true, perfiles = '{logistica}' where nombre = 'Logística 201';
-- Una espera ya medida en W1 que se respondió con un precio (debe quedar con respuesta útil).
select public.wa_registrar_evento(jsonb_build_object('entry', jsonb_build_array(jsonb_build_object('changes', jsonb_build_array(
  jsonb_build_object('field', 'messages', 'value', jsonb_build_object('messages', jsonb_build_array(
    jsonb_build_object('id', 'wamid.U1', 'from', '59176666666', 'timestamp', extract(epoch from '2027-01-04 09:00 America/La_Paz'::timestamptz)::bigint::text,
                       'type', 'text', 'text', jsonb_build_object('body', 'Precio de harina?'))))),
  jsonb_build_object('field', 'smb_message_echoes', 'value', jsonb_build_object('message_echoes', jsonb_build_array(
    jsonb_build_object('id', 'wamid.U2', 'from', '59163365043', 'to', '59176666666', 'timestamp', extract(epoch from '2027-01-04 09:05 America/La_Paz'::timestamptz)::bigint::text,
                       'type', 'text', 'text', jsonb_build_object('body', 'Buenos días, el precio es 480 Bs por quintal')))))))))) \g /dev/null
