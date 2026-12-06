-- WhatsApp A1: horario con almuerzo y análisis 24/7 (ráfagas, urgente por regla, cierre, corrección, límite de gasto).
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
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz)
returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text, 'text', jsonb_build_object('body', texto)),
    dir, origen, tel, 'Prueba A1') is not null
$$;
-- Lunes 7-dic-2026, hora de La Paz.
create function pg_temp.lp(h text) returns timestamptz language sql as $$ select ('2026-12-07 ' || h)::timestamp at time zone 'America/La_Paz' $$;
select id as ron from public.usuarios where nombre = 'Ronald' \gset
delete from public.feriados where fecha in ('2026-12-07', '2026-12-12', '2026-12-13');

-- 1. Horario con almuerzo.
select pg_temp.verificar((select valor -> '1' from public.configuracion where clave = 'whatsapp_horario') = '[["08:00","12:00"],["14:00","18:00"]]'::jsonb,
                         'el horario real queda cargado: lunes 8–12 y 14–18');
select pg_temp.verificar(public.minutos_laborales(pg_temp.lp('11:00'), pg_temp.lp('15:00')) = 120, 'de 11:00 a 15:00 cuentan 120 min (el almuerzo no)');
select pg_temp.verificar(public.minutos_laborales(pg_temp.lp('12:10'), pg_temp.lp('13:50')) = 0, 'en el almuerzo no corre la espera');
select pg_temp.verificar(public.wa_en_horario(pg_temp.lp('10:00')) and not public.wa_en_horario(pg_temp.lp('13:00'))
                         and not public.wa_en_horario(pg_temp.lp('19:00')), 'abierto 10:00, cerrado 13:00 y 19:00');
select pg_temp.verificar(not public.wa_en_horario(('2026-12-12 13:00')::timestamp at time zone 'America/La_Paz')
                         and public.wa_en_horario(('2026-12-12 09:00')::timestamp at time zone 'America/La_Paz'),
                         'sábado: abierto 9:00, cerrado 13:00');
select pg_temp.verificar(not public.wa_en_horario(('2026-12-13 10:00')::timestamp at time zone 'America/La_Paz'), 'domingo cerrado');

-- El formato anterior (un tramo) sigue valiendo y se guarda normalizado; los tramos superpuestos se rechazan.
select pg_temp.como(:'ron');
set role authenticated;
select public.wa_guardar_reglas('{"1": ["08:00","18:00"], "2": [["08:00","12:00"],["14:00","18:00"]], "7": []}'::jsonb, null, null, null, null, null);
reset role;
select pg_temp.verificar((select valor from public.configuracion where clave = 'whatsapp_horario')
                         = '{"1": [["08:00","18:00"]], "2": [["08:00","12:00"],["14:00","18:00"]]}'::jsonb, 'formato anterior aceptado y normalizado');
select pg_temp.verificar(public.minutos_laborales(pg_temp.lp('11:00'), pg_temp.lp('15:00')) = 240, 'con un solo tramo cuenta todo');
set role authenticated;
do $$ begin
  perform public.wa_guardar_reglas('{"1": [["08:00","13:00"],["12:00","18:00"]]}'::jsonb, null, null, null, null, null);
  raise exception 'FALLÓ: tramos superpuestos';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - tramos superpuestos se rechazan';
end $$;
reset role;
update public.configuracion set valor = '{"1": [["08:00","12:00"],["14:00","18:00"]], "2": [["08:00","12:00"],["14:00","18:00"]],
  "3": [["08:00","12:00"],["14:00","18:00"]], "4": [["08:00","12:00"],["14:00","18:00"]], "5": [["08:00","12:00"],["14:00","18:00"]],
  "6": [["08:00","12:00"]]}'::jsonb where clave = 'whatsapp_horario';
select pg_temp.verificar((select desde from public.wa_periodo_cerrado()) <= now(), 'el último rato cerrado empieza antes de ahora');

-- 2. Análisis: apagado no toma nada.
select pg_temp.verificar(public.wa_analisis_tomar(5) = '[]'::jsonb, 'apagado: no se analiza nada');
select pg_temp.verificar(not public.wa_analisis_hay_pendientes(), 'apagado: el cron no llama a la función');

-- Solo administración y gerencia lo encienden.
select pg_temp.como(:'ron');
set role authenticated;
select public.wa_analisis_configurar(true, 50);
select pg_temp.verificar((public.wa_analisis_estado() ->> 'activo')::boolean, 'Ronald lo enciende');
do $$ begin
  perform public.wa_analisis_tomar(5);
  raise exception 'FALLÓ: el panel tomó análisis';
exception when insufficient_privilege then raise notice 'ok - el panel no puede tomar análisis (solo la función)';
end $$;
reset role;

-- Una ráfaga de un prospecto nuevo que quiere cotizar (de noche): se agrupa y es urgente por regla.
select pg_temp.msg('51990000001', 'a1.p1', 'entrante', 'cliente', 'Buenas noches, somos una avícola de Arequipa', now() - interval '3 minutes');
select pg_temp.msg('51990000001', 'a1.p2', 'entrante', 'cliente', 'Necesito precio de harina integral, 2 camiones CPT Desaguadero', now() - interval '2 minutes');
select pg_temp.msg('51990000002', 'a1.r1', 'entrante', 'cliente', 'escribiendo…', now() - interval '5 seconds');
select pg_temp.verificar((select count(*) from public.wa_analisis_candidatas() c join public.wa_conversaciones w on w.id = c.conversacion_id
                           where w.telefono = '51990000001' and c.mensajes = 2) = 1, 'los dos mensajes van en una sola ráfaga');
select pg_temp.verificar(not exists (select 1 from public.wa_analisis_candidatas() c join public.wa_conversaciones w on w.id = c.conversacion_id
                                      where w.telefono = '51990000002'), 'si sigue escribiendo (menos de 20 s), se espera');
create temp table _t as select public.wa_analisis_tomar(5) as j;
select pg_temp.verificar((select jsonb_array_length(j) from _t) >= 1, 'la función recibe la ráfaga');
create temp table _p as
  select (e ->> 'analisis_id')::uuid as id, e from _t, jsonb_array_elements(j) e
   where e -> 'contacto' ->> 'prefijo_telefono' = '51 (Perú)' and jsonb_array_length(e -> 'mensajes') = 2;
select pg_temp.verificar((select count(*) from _p) = 1, 'con el país por el prefijo y los mensajes de la conversación');
select pg_temp.verificar((select (e -> 'mensajes' -> 1 ->> 'nuevo')::boolean from _p), 'marcando los mensajes nuevos');
select pg_temp.verificar(public.wa_analisis_tomar(5) = '[]'::jsonb or not exists (
                           select 1 from jsonb_array_elements(public.wa_analisis_tomar(5)) e where (e ->> 'analisis_id')::uuid = (select id from _p)),
                         'una ráfaga tomada no se vuelve a tomar');
select public.wa_analisis_guardar((select id from _p), jsonb_build_object(
  'resumen', 'Avícola de Arequipa pide precio de harina integral, 2 camiones CPT Desaguadero.',
  'intencion', 'cotizar', 'requiere_respuesta', true, 'tipo_sugerido', 'prospecto', 'confianza', 0.93,
  'pais', 'Perú', 'idioma', 'español', 'modelo', 'claude-opus-5-5', 'tokens_entrada', 2000, 'tokens_salida', 500,
  'datos', jsonb_build_object('producto', 'Harina integral', 'volumen', '2 camiones', 'destino', 'Arequipa', 'incoterm', 'CPT Desaguadero', 'presentacion', '')
)) \g /dev/null
select pg_temp.verificar((select prioridad = 'urgente' and motivo_prioridad = 'Prospecto nuevo que quiere comprar' and fuera_horario is not null
                            from public.wa_analisis where id = (select id from _p)), 'prospecto nuevo que quiere cotizar = urgente');
select pg_temp.verificar((select datos = '{"producto": "Harina integral", "volumen": "2 camiones", "destino": "Arequipa", "incoterm": "CPT Desaguadero"}'::jsonb
                            from public.wa_analisis where id = (select id from _p)), 'datos para cotizar sin los vacíos');
select pg_temp.verificar((select costo_usd = 0.018 from public.wa_analisis where id = (select id from _p)), 'costo: 2000 × 4 + 500 × 20 por millón = US$ 0,018');
select pg_temp.verificar((select tipo_contacto is null from public.wa_conversaciones where telefono = '51990000001'),
                         'hasta el 2-ene el tipo solo se sugiere');

-- Un cierre con confianza alta quita la espera; corregirlo la devuelve.
select pg_temp.msg('59170000101', 'a1.c0', 'saliente', 'celular', 'Su camión sale mañana 7:00', now() - interval '4 hours');
select pg_temp.msg('59170000101', 'a1.c1', 'entrante', 'cliente', 'Perfecto, quedamos así entonces, muchas gracias por todo', now() - interval '2 minutes');
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170000101'), 'el mensaje largo abrió espera');
create temp table _c as
  select (e ->> 'analisis_id')::uuid as id from jsonb_array_elements(public.wa_analisis_tomar(10)) e
   where e -> 'mensajes' -> -1 ->> 'texto' like 'Perfecto, quedamos así%';
select public.wa_analisis_guardar((select id from _c), jsonb_build_object(
  'resumen', 'Confirma la salida del camión y agradece.', 'intencion', 'cierre', 'requiere_respuesta', false,
  'confianza', 0.95, 'motivo', 'Solo agradece', 'tokens_entrada', 1000, 'tokens_salida', 100)) \g /dev/null
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59170000101'), 'el cierre quita la espera');
select pg_temp.verificar(exists (select 1 from public.wa_sin_respuesta s join public.wa_conversaciones w on w.id = s.conversacion_id
                                  where w.telefono = '59170000101' and s.motivo = 'analisis' and s.usuario is null), 'queda constancia «analisis»');
select pg_temp.verificar((select accion = 'cerro_espera' and prioridad = 'no_requiere' from public.wa_analisis where id = (select id from _c)), 'y lo dice el análisis');
grant select on _c to authenticated;
select pg_temp.como(:'ron');
set role authenticated;
select public.wa_analisis_corregir((select id from _c), 'normal', 'consulta_envio', null, 'Preguntaba la hora');
reset role;
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170000101'),
                         'corregir a «normal» la devuelve a pendientes');
select pg_temp.verificar((select correccion ->> 'nota' = 'Preguntaba la hora' and corregido_por = :'ron' from public.wa_analisis where id = (select id from _c)),
                         'la corrección queda registrada');

-- Error: se reintenta en la misma fila, hasta 3 veces.
select pg_temp.msg('59170000102', 'a1.e1', 'entrante', 'cliente', '¿Me envía la factura del último envío?', now() - interval '1 minute');
create temp table _e as
  select (e ->> 'analisis_id')::uuid as id from jsonb_array_elements(public.wa_analisis_tomar(10)) e
   where e -> 'mensajes' -> -1 ->> 'texto' like '¿Me envía la factura%';
select public.wa_analisis_error((select id from _e), 'La IA respondió con error 529', 0, 0);
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.wa_analisis_tomar(10)) e where (e ->> 'analisis_id')::uuid = (select id from _e)),
                         'un error se reintenta en la misma fila');
select pg_temp.verificar((select intentos = 2 and estado = 'pendiente' from public.wa_analisis where id = (select id from _e)), 'contando el intento');

-- Límite de gasto: al llegar, se apaga solo.
update public.wa_analisis set costo_usd = 60 where id = (select id from _p);
select pg_temp.msg('59170000103', 'a1.l1', 'entrante', 'cliente', 'Hola, ¿tienen stock?', now() - interval '1 minute');
select pg_temp.verificar(public.wa_analisis_tomar(10) = '[]'::jsonb, 'pasado el límite no se analiza más');
select pg_temp.verificar((select (valor ->> 'activo')::boolean = false and valor ->> 'apagado_motivo' = 'limite'
                            from public.configuracion where clave = 'whatsapp_analisis'), 'y queda apagado por límite');
select pg_temp.como(:'ron');
set role authenticated;
do $$ begin
  perform public.wa_analisis_configurar(true, 50);
  raise exception 'FALLÓ: encendió pasado el límite';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - no se enciende sin subir el límite';
end $$;
select public.wa_analisis_configurar(true, 100);
select pg_temp.verificar((public.wa_analisis_estado() ->> 'gasto_mes')::numeric >= 60, 'el estado muestra el gasto del mes');
select pg_temp.verificar((public.wa_resumen_cerrado() ->> 'desde') is not null, 'resumen del último rato cerrado');
reset role;

-- Seguridad.
select pg_temp.verificar(not has_table_privilege('anon', 'public.wa_analisis', 'select'), 'anon no lee análisis');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.wa_analisis', 'update'), 'el panel no edita análisis directamente');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_analisis_guardar(uuid, jsonb)', 'execute'), 'el panel no guarda análisis');
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_analisis_estado()', 'execute'), 'anon sin estado');
