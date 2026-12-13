-- Atención comercial (encargo v3.1) · A0, A1 y A1b: suma de minutos de atención, el automático del celular no es
-- respuesta, un saludo no apaga la espera, y la corrección única de los últimos 7 días.
-- Pruebas de aceptación: 01, 02 y 07 de la Propuesta 3.0; «Corrección de A1»; interruptor whatsapp_atencion_util.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz default now()) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    dir, origen, tel, case when dir = 'entrante' then 'Prueba 425' end)
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$ select id from public.wa_conversaciones where telefono = tel $$;
create function pg_temp.lp(t text) returns timestamptz language sql as $$ select t::timestamp at time zone 'America/La_Paz' $$;

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_atencion_util', 'whatsapp_textos_automaticos');

-- ── Corrección de A1 (los datos se cargaron en 425a, antes de la migración) ───────────────────
select pg_temp.verificar((select pendiente_desde = (select momento from public.wa_mensajes where wa_id = '425.a1')
                            from public.wa_conversaciones where telefono = '59170425001'),
                         'Corrección de A1: la conversación de hace 3 días vuelve a esperar desde el mensaje del cliente');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59170425002'),
                         'Corrección de A1: la de hace 20 días no vuelve a la bandeja (la verá Rescate)');
select pg_temp.verificar((select pendiente_desde is null and archivada from public.wa_conversaciones where telefono = '59170425003'),
                         'Corrección de A1: la archivada no se toca');
select pg_temp.verificar(not exists (select 1 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id
                                      where w.telefono in ('59170425001', '59170425002', '59170425003'))
                         and (select count(*) = 3 from public.wa_aut_respaldo_tiempos r join public.wa_conversaciones w on w.id = r.conversacion_id
                               where w.telefono in ('59170425001', '59170425002', '59170425003')),
                         'Corrección de A1: los tiempos que terminaron en el automático pasan al respaldo');

-- ── A0 · Sumar minutos de atención (prueba 07) ───────────────────────────────────────────────
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["08:00","12:00"],["14:00","18:00"]]'::jsonb) from generate_series(1, 5) d)
                                        || '{"6": [["08:00","12:00"]]}'::jsonb
 where clave = 'whatsapp_horario';
delete from public.feriados where fecha between '2027-03-01' and '2027-03-10';
select pg_temp.verificar(public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-02 11:50'), 15) = pg_temp.lp('2027-03-02 14:05'),
                         '07 · quedan 10 min de turno: vence 5 min después de la reapertura');
select pg_temp.verificar(public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-02 19:00'), 15) = pg_temp.lp('2027-03-03 08:15'),
                         'lo que entra fuera de horario empieza a contar al abrir el siguiente turno');
select pg_temp.verificar(public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-06 11:55'), 15) = pg_temp.lp('2027-03-08 08:10'),
                         'sábado a última hora: sigue el lunes (domingo sin horario)');
select pg_temp.verificar(public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-02 09:00'), 120) = pg_temp.lp('2027-03-02 11:00')
                         and public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-02 09:00'), 0) = pg_temp.lp('2027-03-02 09:00'),
                         'dentro del tramo suma reloj; cero minutos no mueve la hora');
select pg_temp.verificar(public.minutos_laborales(pg_temp.lp('2027-03-02 11:50'), public.wa_sumar_minutos_laborales(pg_temp.lp('2027-03-02 11:50'), 135)) = 135,
                         'sumar y contar minutos de atención son inversos');

-- De aquí en adelante, horario de 24 h para que las pruebas no dependan de la hora en que corren.
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';

-- ── A1 · El automático del celular ──────────────────────────────────────────────────────────
select pg_temp.verificar(public.wa_es_auto_celular('   gracias POR TU mensaje. En este momento no podemos responder; te escribimos pronto')
                         and public.wa_es_auto_celular('Gracias por comunicarte con industriasreynalesrl 😊')
                         and not public.wa_es_auto_celular('Gracias por su mensaje, le paso el precio')
                         and not public.wa_es_auto_celular(null),
                         'el automático se reconoce por su comienzo, sin mayúsculas ni espacios al inicio');
select pg_temp.verificar(not public.wa_es_util('text', 'Gracias por tu mensaje. En este momento no podemos responder, te contactaremos pronto'),
                         'wa_es_util: el automático no es respuesta útil');

-- 01 · Acuse automático y lectura.
select pg_temp.msg('59170425011', '425.01a', 'entrante', 'cliente', 'Buenas, ¿precio de la harina integral puesto en Desaguadero?', now() - interval '20 minutes');
select pg_temp.msg('59170425011', '425.01b', 'saliente', 'celular', 'Gracias por tu mensaje. En este momento no podemos responder, te contactaremos pronto.', now() - interval '19 minutes');
select pg_temp.conv('59170425011') as c01 \gset
select pg_temp.verificar((select pendiente_desde = (select momento from public.wa_mensajes where wa_id = '425.01a') from public.wa_conversaciones where id = :'c01')
                         and not exists (select 1 from public.wa_tiempos where conversacion_id = :'c01')
                         and exists (select 1 from public.wa_mensajes where wa_id = '425.01b'),
                         '01 · el automático se guarda, pero no cierra la espera ni crea wa_tiempos');
insert into auth.users (email, raw_user_meta_data) values ('isa425@reynales.test', '{"nombre": "Isabel 425"}') returning id as isa \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'isa';
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c01';
select set_config('request.jwt.claims', json_build_object('sub', :'isa', 'role', 'authenticated')::text, false) \g /dev/null
select public.wa_marcar_leida(:'c01') \g /dev/null
select set_config('request.jwt.claims', '{}', false) \g /dev/null
select pg_temp.verificar((select pendiente_desde = (select momento from public.wa_mensajes where wa_id = '425.01a') from public.wa_conversaciones where id = :'c01'),
                         '01 · marcar como leído no cambia pendiente_desde');
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c01' and nivel = 'aviso' and resuelta_en is null),
                         '01 · el aviso sigue');

-- 02 · Solo un saludo.
select pg_temp.msg('59170425011', '425.02a', 'saliente', 'celular', 'Buenos días, un momento por favor', now() - interval '10 minutes');
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where id = :'c01')
                         and (select count(*) = 1 and bool_and(util_en is null) from public.wa_tiempos where conversacion_id = :'c01'),
                         '02 · el saludo se registra en wa_tiempos (primera respuesta), pero pendiente_desde sigue y no hay atención útil');
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c01' and nivel = 'aviso' and resuelta_en is null),
                         '02 · después del saludo el aviso sigue');
select pg_temp.msg('59170425011', '425.02b', 'saliente', 'celular', 'El precio CPT Desaguadero es USD 520 la tonelada, se lo confirmo por proforma.', now() - interval '5 minutes');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = :'c01')
                         and (select util_en is not null from public.wa_tiempos where conversacion_id = :'c01'),
                         '02 · una respuesta útil posterior cierra la espera y completa la atención útil');
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.wa_alertas where conversacion_id = :'c01' and resuelta_en is null),
                         '02 · y el aviso se resuelve solo');

-- Interruptor: con whatsapp_atencion_util en falso, un saludo vuelve a cerrar la espera.
insert into public.configuracion (clave, valor) values ('whatsapp_atencion_util', 'false'::jsonb)
on conflict (clave) do update set valor = excluded.valor;
select pg_temp.msg('59170425012', '425.i1', 'entrante', 'cliente', 'Hola, consulta', now() - interval '3 minutes');
select pg_temp.msg('59170425012', '425.i2', 'saliente', 'celular', 'Hola, buenos días', now() - interval '2 minutes');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59170425012'),
                         'Interruptores · con whatsapp_atencion_util en falso, un saludo vuelve a cerrar la espera');
-- …pero el automático del celular sigue sin cerrar.
select pg_temp.msg('59170425012', '425.i3', 'entrante', 'cliente', 'Otra consulta', now() - interval '1 minute');
select pg_temp.msg('59170425012', '425.i4', 'saliente', 'celular', 'Gracias por comunicarte con industriasreynalesrl', now());
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170425012'),
                         'con el interruptor en falso, el automático del celular igual no es respuesta');
update public.configuracion set valor = 'true'::jsonb where clave = 'whatsapp_atencion_util';

-- Automático del panel (fuera de horario): no es respuesta de nadie.
select pg_temp.verificar(public.wa_es_automatico('panel', (select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario'))
                         and not public.wa_es_automatico('panel', 'Le envío la proforma'),
                         'el mensaje de fuera de horario del panel cuenta como automático');

-- ── Permisos ─────────────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_sumar_minutos_laborales(timestamptz, integer)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_es_auto_celular(text)', 'execute')
                         and not has_table_privilege('authenticated', 'public.wa_aut_respaldo_tiempos', 'select'),
                         'ayudas internas y respaldo sin acceso desde el panel ni sin sesión');

-- ── Limpieza ─────────────────────────────────────────────────────────────────────────────────
delete from public.wa_alertas where conversacion_id in (select id from public.wa_conversaciones where telefono in ('59170425011', '59170425012'));
delete from public.wa_conversaciones where telefono in ('59170425011', '59170425012');
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id = :'isa';
