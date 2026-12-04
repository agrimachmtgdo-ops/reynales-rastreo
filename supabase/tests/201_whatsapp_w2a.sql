-- W2a WhatsApp: turnos, ausencias, asignación, tipo de contacto, notas, alertas 15/45 y respuesta útil.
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
create function pg_temp.ts(t text) returns text language sql as $$
  select extract(epoch from (t::timestamp at time zone 'America/La_Paz'))::bigint::text
$$;
create function pg_temp.cambio(campo text, valor jsonb) returns jsonb language sql as $$
  select jsonb_build_object('object', 'whatsapp_business_account',
    'entry', jsonb_build_array(jsonb_build_object('id', 'WABA1', 'changes',
      jsonb_build_array(jsonb_build_object('field', campo,
        'value', jsonb_build_object('messaging_product', 'whatsapp',
                   'metadata', jsonb_build_object('display_phone_number', '59163365043', 'phone_number_id', '1')) || valor)))))
$$;
create function pg_temp.entra(id text, de text, cuando text, cuerpo text) returns integer language sql as $$
  select public.wa_registrar_evento(pg_temp.cambio('messages', jsonb_build_object('messages', jsonb_build_array(
    jsonb_build_object('id', id, 'from', de, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', cuerpo))))))
$$;
create function pg_temp.sale(id text, para text, cuando text, cuerpo text) returns integer language sql as $$
  select public.wa_registrar_evento(pg_temp.cambio('smb_message_echoes', jsonb_build_object('message_echoes', jsonb_build_array(
    jsonb_build_object('id', id, 'from', '59163365043', 'to', para, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', cuerpo))))))
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$
  select id from public.wa_conversaciones where telefono = tel
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.conv(text) to authenticated, anon;

select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset
select id as com from public.usuarios where nombre = 'com200@reynales.test' \gset
delete from public.feriados where fecha between '2027-01-04' and '2027-01-09';

-- ── Configuración y turnos iniciales ────────────────────────────────────────────────────────
select pg_temp.verificar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_escalar_min') = '45', 'escalada a los 45 min');
select pg_temp.verificar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_escalar_a') = :'ros', 'escala a Rosalia');
select pg_temp.verificar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_escalar_respaldo') = :'ron', 'si no, a Ronald');
select pg_temp.verificar((select count(*) = 6 from public.wa_turnos), 'turnos de lunes a sábado');
select pg_temp.verificar((select responsable = :'isa' and respaldo = :'ros' from public.wa_turnos where dia = 1), 'lunes: Isabel con respaldo Rosalia');
select pg_temp.verificar((select responsable = :'ros' and respaldo = :'isa' from public.wa_turnos where dia = 2), 'martes: Rosalia con respaldo Isabel');
select pg_temp.verificar(public.wa_responsable_actual('2027-01-04 10:00 America/La_Paz') = :'isa', 'el lunes recibe Isabel');
select pg_temp.verificar(public.wa_responsable_actual('2027-01-10 10:00 America/La_Paz') is null, 'el domingo no hay turno');

-- Respuesta útil en lo ya medido.
select pg_temp.verificar((select util_en = '2027-01-04 09:05 America/La_Paz'::timestamptz and minutos_util_laborales = 5
                            from public.wa_tiempos where conversacion_id = pg_temp.conv('59176666666')), 'tiempos previos con respuesta útil');

-- ── Respuesta útil ──────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not public.wa_es_util('text', 'Un momento por favor'), 'frase de espera no es útil');
select pg_temp.verificar(not public.wa_es_util('text', '¡Hola! Buenos días'), 'un saludo solo no es útil');
select pg_temp.verificar(public.wa_es_util('text', 'Hola, el precio es 480 Bs'), 'saludo con precio sí es útil');
select pg_temp.verificar(public.wa_es_util('document', null), 'un PDF es útil');
select pg_temp.verificar(not public.wa_es_util('text', (select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario')),
                         'el mensaje fuera de horario no es útil');

-- ── Cambio de un día y asignación automática ────────────────────────────────────────────────
select pg_temp.como(:'ron');
set role authenticated;
select public.wa_guardar_cambio_turno((now() at time zone 'America/La_Paz')::date, :'isa', :'ros', 'Prueba') \g /dev/null
reset role;
select pg_temp.verificar(public.wa_responsable_actual() = :'isa', 'el cambio del día manda');
select pg_temp.entra('wamid.W2A1', '59177000001', '2027-01-04 09:00', 'Buenos días, quiero cotizar') \g /dev/null
select pg_temp.verificar((select asignado_a = :'isa' and tipo_contacto is null from public.wa_conversaciones where telefono = '59177000001'),
                         'número nuevo va a quien está de turno');
select pg_temp.verificar((select motivo = 'automatica' and a = :'isa' from public.wa_asignaciones where conversacion_id = pg_temp.conv('59177000001')),
                         'la asignación queda en el historial');

-- Ausente: lo nuevo va al respaldo.
select pg_temp.como(:'isa');
set role authenticated;
select public.wa_marcar_ausente(true) \g /dev/null
reset role;
select pg_temp.verificar(public.wa_responsable_actual() = :'ros', 'Isabel ausente: recibe Rosalia');
select pg_temp.verificar(public.wa_suplente(:'isa') = :'ros', 'Rosalia reemplaza a Isabel');
select pg_temp.entra('wamid.W2A2', '59177000002', '2027-01-04 09:00', 'Hola, tienen soya?') \g /dev/null
select pg_temp.verificar((select asignado_a = :'ros' from public.wa_conversaciones where telefono = '59177000002'), 'número nuevo va al respaldo');
select pg_temp.como(:'isa');
set role authenticated;
select public.wa_marcar_ausente(false) \g /dev/null
reset role;
select pg_temp.verificar(public.wa_responsable_actual() = :'isa', 'Isabel vuelve');
select pg_temp.verificar((select count(*) = 1 and bool_and(hasta is not null) from public.wa_ausencias where usuario_id = :'isa'), 'la ausencia queda cerrada');

-- Una conversación archivada que vuelve a escribir se asigna.
update public.wa_conversaciones set asignado_a = null, archivada = true, pendiente_desde = null where telefono = '59174444444';
select pg_temp.entra('wamid.W2A3', '59174444444', '2027-01-04 09:10', 'Hola de nuevo, necesito precio') \g /dev/null
select pg_temp.verificar((select asignado_a = :'isa' and not archivada from public.wa_conversaciones where telefono = '59174444444'), 'archivada que vuelve: se asigna');

-- ── Acciones del panel ──────────────────────────────────────────────────────────────────────
select pg_temp.como(:'ros');
set role authenticated;
select public.wa_tomar(pg_temp.conv('59177000001')) \g /dev/null
select pg_temp.verificar((select asignado_a = auth.uid() from public.wa_conversaciones where id = pg_temp.conv('59177000001')), 'Rosalia toma la conversación');
select public.wa_poner_tipo(pg_temp.conv('59177000001'), 'prospecto') \g /dev/null
select public.wa_agregar_nota(pg_temp.conv('59177000001'), 'Pide 2 camiones para Puno') \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_notas where conversacion_id = pg_temp.conv('59177000001')), 've la nota');
select pg_temp.verificar((select count(*) = 2 from public.wa_asignaciones where conversacion_id = pg_temp.conv('59177000001')), 've el historial de asignación');
do $$ begin
  perform public.wa_pasar(pg_temp.conv('59177000001'), (select id from public.usuarios where nombre = 'Logística 201'));
  raise exception 'FALLÓ: pasó a logística';
exception when others then
  if sqlerrm like 'FALLÓ%' then raise; end if;
end $$;
select public.wa_pasar(pg_temp.conv('59177000001'), :'isa') \g /dev/null
do $$ begin
  insert into public.wa_notas (conversacion_id, texto) values (pg_temp.conv('59177000001'), 'directo');
  raise exception 'FALLÓ: insertó una nota directo';
exception when insufficient_privilege then null;
end $$;
select public.wa_marcar_leida(pg_temp.conv('59177000001')) \g /dev/null
reset role;
select pg_temp.verificar((select asignado_a = :'isa' and tipo_contacto = 'prospecto' and no_leidos = 0 from public.wa_conversaciones where telefono = '59177000001'),
                         'pasada a Isabel, prospecto y leída');
select pg_temp.verificar((select array_agg(motivo order by id) = '{automatica,tomar,pasar}' from public.wa_asignaciones where conversacion_id = pg_temp.conv('59177000001')),
                         'historial: automática, tomar, pasar');

-- Logística no atiende WhatsApp.
select pg_temp.como(:'log');
set role authenticated;
do $$ begin
  perform public.wa_agregar_nota(pg_temp.conv('59177000002'), 'x');
  raise exception 'FALLÓ: logística escribió una nota';
exception when insufficient_privilege then null;
end $$;
select pg_temp.verificar((select count(*) = 0 from public.wa_notas), 'logística no ve notas');
select pg_temp.verificar((select count(*) = 0 from public.wa_turnos), 'logística no ve turnos');
reset role;
select pg_temp.verificar(not has_table_privilege('anon', 'public.wa_notas', 'select'), 'anon no ve notas');

-- Proveedor: fuera de la meta.
update public.wa_conversaciones set tipo_contacto = 'proveedor' where telefono = '59177000002';

-- ── Alertas 15/45 ───────────────────────────────────────────────────────────────────────────
-- Lunes 9:00 (turno de Isabel): 59177000001 de Isabel, 59174444444 (9:10) de Isabel, 59177000002 proveedor.
select public.wa_revisar_alertas('2027-01-04 09:10 America/La_Paz') \g /dev/null
select pg_temp.verificar((select count(*) = 0 from public.wa_alertas a where conversacion_id in (pg_temp.conv('59177000001'), pg_temp.conv('59174444444'))),
                         'a los 10 min todavía no avisa');
select public.wa_revisar_alertas('2027-01-04 09:16 America/La_Paz') \g /dev/null
select pg_temp.verificar((select destinatario = :'isa' and nivel = 'aviso' from public.wa_alertas where conversacion_id = pg_temp.conv('59177000001')),
                         'a los 15 min avisa a quien atiende');
select pg_temp.verificar((select count(*) = 0 from public.wa_alertas where conversacion_id = pg_temp.conv('59177000002')), 'el proveedor no genera alertas');
select public.wa_revisar_alertas('2027-01-04 09:17 America/La_Paz') \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where conversacion_id = pg_temp.conv('59177000001')), 'no repite el aviso');
-- Isabel ausente: el aviso va a Rosalia.
insert into public.wa_ausencias (usuario_id, desde, hasta) values (:'isa', '2027-01-04 09:20 America/La_Paz', '2027-01-04 09:35 America/La_Paz');
select public.wa_revisar_alertas('2027-01-04 09:30 America/La_Paz') \g /dev/null
select pg_temp.verificar((select destinatario = :'ros' from public.wa_alertas where conversacion_id = pg_temp.conv('59174444444') and nivel = 'aviso'),
                         'si quien atiende está ausente, el aviso va a su respaldo');

select public.wa_revisar_alertas('2027-01-04 09:46 America/La_Paz') \g /dev/null
select pg_temp.verificar((select destinatario = :'ros' from public.wa_alertas where conversacion_id = pg_temp.conv('59177000001') and nivel = 'escalada'),
                         'a los 45 min escala a Rosalia');

-- Conversación de Rosalia: la escalada va a Ronald.
update public.wa_conversaciones set asignado_a = :'ros' where telefono = '59174444444';
select public.wa_revisar_alertas('2027-01-04 10:00 America/La_Paz') \g /dev/null
select pg_temp.verificar((select destinatario = :'ron' from public.wa_alertas where conversacion_id = pg_temp.conv('59174444444') and nivel = 'escalada'),
                         'si la conversación es de Rosalia, escala a Ronald');

-- Martes (Rosalia de turno): la escalada va a Ronald.
select pg_temp.entra('wamid.W2A4', '59177000003', '2027-01-05 09:00', 'Precio maíz?') \g /dev/null
update public.wa_conversaciones set asignado_a = :'isa' where telefono = '59177000003';
select public.wa_revisar_alertas('2027-01-05 09:50 America/La_Paz') \g /dev/null
select pg_temp.verificar((select destinatario = :'ron' from public.wa_alertas where conversacion_id = pg_temp.conv('59177000003') and nivel = 'escalada'),
                         'si Rosalia está de turno, escala a Ronald');

-- Fuera de horario no corre el reloj: sábado 13:00 → lunes 8:14 aún no avisa.
select pg_temp.entra('wamid.W2A5', '59177000004', '2027-01-09 13:00', 'Hola, precio?') \g /dev/null
select public.wa_revisar_alertas('2027-01-11 08:14 America/La_Paz') \g /dev/null
select pg_temp.verificar((select count(*) = 0 from public.wa_alertas where conversacion_id = pg_temp.conv('59177000004')), 'el reloj no corre fuera de horario');

-- La comercial ve sus alertas; las marca vistas.
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) >= 1 and bool_and(destinatario = auth.uid()) from public.wa_alertas), 'cada una ve sus alertas');
select public.wa_alerta_vista((select min(id) from public.wa_alertas where destinatario = auth.uid())) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where visto_en is not null), 'alerta marcada vista');

-- Respuesta: primero de espera, luego útil. Las alertas se resuelven solas.
select pg_temp.sale('wamid.W2A6', '59177000001', '2027-01-04 09:50', 'Un momento por favor') \g /dev/null
select pg_temp.verificar((select util_en is null and minutos_laborales = 50 from public.wa_tiempos where conversacion_id = pg_temp.conv('59177000001')),
                         'respuesta de espera: tiempo medido, sin respuesta útil');
select pg_temp.sale('wamid.W2A7', '59177000001', '2027-01-04 10:10', 'El precio es 480 Bs por quintal puesto en Puno') \g /dev/null
select pg_temp.verificar((select util_en = '2027-01-04 10:10 America/La_Paz'::timestamptz and minutos_util_laborales = 70
                            from public.wa_tiempos where conversacion_id = pg_temp.conv('59177000001')), 'la respuesta útil completa la espera');
select public.wa_revisar_alertas('2027-01-04 10:11 America/La_Paz') \g /dev/null
select pg_temp.verificar((select count(*) = 2 and bool_and(resuelta_en is not null) from public.wa_alertas where conversacion_id = pg_temp.conv('59177000001')),
                         'al responder se resuelven las alertas');

-- Resumen: solo contactos comerciales y con respuesta útil.
select pg_temp.verificar((select util_pct is not null and respuestas >= 2 from public.wa_resumen_tiempos('2027-01-04', '2027-01-04')), 'resumen con respuesta útil');

-- Unir a cliente: pasa a tipo cliente.
insert into public.clientes (razon_social) values ('Cliente W2a') returning id as cli \gset
select pg_temp.como(:'ron');
set role authenticated;
select public.wa_unir_cliente(pg_temp.conv('59177000003'), :'cli') \g /dev/null
reset role;
select pg_temp.verificar((select cliente_id = :'cli' and tipo_contacto = 'cliente' from public.wa_conversaciones where telefono = '59177000003'), 'unida al cliente');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_revisar_alertas(timestamptz)', 'execute'), 'el panel no corre las alertas');
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_tomar(uuid)', 'execute'), 'anon no toma conversaciones');
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.wa_guardar_turno(1, (select id from public.usuarios where nombre = 'Rosalia Martinez'), null);
  raise exception 'FALLÓ: una comercial cambió los turnos';
exception when insufficient_privilege then null;
end $$;
reset role;

-- Para la reversión: sin notas.
delete from public.wa_notas;
