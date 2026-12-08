-- WhatsApp · Bandeja v3: a la hora sin respuesta la conversación queda sin dueño y se avisa a la encargada de turno
-- (si la dueña es ella, a «Después pasa a»); los chats de prueba no se asignan, no avisan ni escalan.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.conversacion(tel text, asignada uuid, tipo text, cliente uuid, espera interval)
returns uuid language plpgsql as $$
declare v uuid;
begin
  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', 'v3.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - espera)::bigint::text,
                       'text', jsonb_build_object('body', 'Consulta v3')),
    'entrante', 'cliente', tel, 'Prueba v3 ' || tel);
  select id into v from public.wa_conversaciones where telefono = tel;
  update public.wa_conversaciones set asignado_a = asignada, tipo_contacto = tipo, cliente_id = cliente, pendiente_desde = now() - espera where id = v;
  return v;
end $$;

insert into auth.users (email, raw_user_meta_data) values ('adm264@reynales.test', '{"nombre": "Admin 264"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('isa264@reynales.test', '{"nombre": "Isabel 264"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ros264@reynales.test', '{"nombre": "Rosalia 264"}') returning id as ros \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'isa', :'ros');

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_escalar_a');
create temp table hoy as select (now() at time zone 'America/La_Paz')::date as fecha;
delete from public.wa_turno_cambios where fecha = (select fecha from hoy);
insert into public.wa_turno_cambios (fecha, responsable, respaldo) values ((select fecha from hoy), :'isa', :'ros');
insert into public.configuracion (clave, valor) values ('whatsapp_escalar_a', to_jsonb(:'adm'::text))
on conflict (clave) do update set valor = excluded.valor;
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(0, 7) d)
 where clave = 'whatsapp_horario';

-- ── Configuración ──────────────────────────────────────────────────────────────
select pg_temp.verificar((public.wa_avisos_config() ->> 'escalar_min')::int = 60, 'una sola regla: sin dueño a la hora');
select pg_temp.verificar(not (public.wa_avisos_config() ? 'antes_v3'), 'lo guardado para la reversión no sale en la configuración');
select pg_temp.verificar((select valor ? 'antes_v3' from public.configuracion where clave = 'whatsapp_avisos'), 'la escalada anterior queda guardada');
select pg_temp.verificar(public.wa_responsable_actual() = :'isa', 'encargada de turno: Isabel');

-- ── Dueño que no es la encargada ───────────────────────────────────────────────
select pg_temp.conversacion('59170264001', :'ros', 'cliente', null, interval '35 minutes') as c1 \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c1' and nivel = 'aviso')
                         and not exists (select 1 from public.wa_alertas where conversacion_id = :'c1' and nivel <> 'aviso'),
                         'a los 35 min solo el aviso al dueño (ya no pasa a la suplente a los 30)');
update public.wa_conversaciones set pendiente_desde = pendiente_desde - interval '30 minutes' where id = :'c1';
update public.wa_alertas set pendiente_desde = pendiente_desde - interval '30 minutes' where conversacion_id = :'c1';
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where conversacion_id = :'c1' and nivel = 'escalada' and destinatario = :'isa')
                         and not exists (select 1 from public.wa_alertas where conversacion_id = :'c1' and nivel = 'gerencia'),
                         'a la hora: sin dueño y aviso a la encargada de turno');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \g /dev/null
select pg_temp.verificar((select destinatario = :'isa' from public.wa_escalada_actual(:'c1', (select pendiente_desde from public.wa_conversaciones where id = :'c1'))),
                         'la bandeja muestra a quién se avisó');

-- ── La dueña es la encargada ───────────────────────────────────────────────────
select pg_temp.conversacion('59170264002', :'isa', 'cliente', null, interval '65 minutes') as c2 \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where conversacion_id = :'c2' and nivel = 'escalada' and destinatario = :'adm'),
                         'si la dueña es la encargada, se avisa a «Después pasa a»');
select pg_temp.verificar(not exists (select 1 from public.wa_escalada_destinos(:'isa', 30)), 'antes de la hora no hay escalada');
select pg_temp.verificar(not exists (select 1 from public.wa_escalada_destinos(:'adm', 90) where destinatario = :'adm'), 'nunca a quien ya atiende');

-- ── Chats de prueba ────────────────────────────────────────────────────────────
insert into public.clientes (razon_social, pais) values ('PRUEBA WhatsApp 264 (no usar)', 'BO') returning id as cprueba \gset
insert into public.clientes (razon_social, pais) values ('Molinos Pruebas 264', 'BO') returning id as creal \gset
select pg_temp.verificar(public.wa_es_prueba(:'cprueba') and not public.wa_es_prueba(:'creal') and not public.wa_es_prueba(null),
                         'chat de prueba: cliente que empieza con PRUEBA');
select pg_temp.conversacion('59170264003', null, 'cliente', :'cprueba', interval '70 minutes') as c3 \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select asignado_a is null from public.wa_conversaciones where id = :'c3'), 'el chat de prueba no entra al reparto');
select pg_temp.verificar(not exists (select 1 from public.wa_alertas where conversacion_id = :'c3'), 'el chat de prueba no avisa ni escala');

-- ── Permisos ───────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_es_prueba(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_revisar_alertas(timestamptz)', 'execute'),
                         'funciones internas sin acceso desde el panel ni sin sesión');

-- ── Limpieza ───────────────────────────────────────────────────────────────────
delete from public.wa_alertas where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_mensajes where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_conversaciones where id in (:'c1', :'c2', :'c3');
delete from public.clientes where id in (:'cprueba', :'creal');
delete from public.wa_turno_cambios where fecha = (select fecha from hoy);
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id in (:'adm', :'isa', :'ros');
