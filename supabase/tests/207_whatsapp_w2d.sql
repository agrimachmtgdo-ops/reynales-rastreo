-- W2d WhatsApp: respuestas rápidas, prospecto rápido y reglas de atención.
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
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset
create temp table _c as
  select id from public.wa_conversaciones where telefono is not null and not archivada and cliente_id is null
     and (asignado_a = :'isa' or asignado_a is null) order by creado_en limit 1;
grant select on _c to authenticated;

select pg_temp.verificar((select count(*) = 3 from public.wa_respuestas_rapidas), 'vienen 3 respuestas rápidas del diseño');

-- Isabel (comercial): lee respuestas, guarda prospecto; no cambia reglas ni respuestas.
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 3 from public.wa_respuestas_rapidas), 'comercial lee las respuestas');
select public.wa_guardar_prospecto((select id from _c), 'Distribuidora (Juliaca)', 'Perú', 3, null, 'caliente') \g /dev/null
do $$ begin
  perform public.wa_guardar_reglas(null, 10, 30, null, null, null);
  raise exception 'FALLÓ: comercial cambió las reglas';
exception when insufficient_privilege then raise notice 'ok - comercial no cambia reglas';
end $$;
do $$ begin
  perform public.wa_guardar_respuesta(null, 'X', 'Y');
  raise exception 'FALLÓ: comercial creó respuesta';
exception when insufficient_privilege then raise notice 'ok - comercial no crea respuestas';
end $$;
reset role;
select pg_temp.verificar((select temperatura = 'caliente' and camiones_mes = 3 from public.wa_prospectos where conversacion_id = (select id from _c)),
                         'el prospecto queda guardado');
select pg_temp.verificar((select tipo_contacto = 'prospecto' from public.wa_conversaciones where id = (select id from _c)),
                         'la conversación pasa a prospecto (cuenta para la meta)');

-- Rosalia (gerencia): cambia reglas y respuestas.
select pg_temp.como(:'ros');
set role authenticated;
select public.wa_guardar_reglas('{"1":["08:00","18:00"],"2":["08:00","18:00"],"3":["08:00","18:00"],"4":["08:00","18:00"],"5":["08:00","17:30"],"6":["08:00","12:00"]}'::jsonb,
                                15, 30, null, 'Gracias por escribir a Industrias Reynales. Le responderemos a primera hora.', true) \g /dev/null
select public.wa_guardar_respuesta(null, 'Pedir ubicación', 'Por favor compártame la ubicación de su almacén.', 40) \g /dev/null
do $$ begin
  perform public.wa_guardar_reglas('{"1":["18:00","08:00"]}'::jsonb, null, null, null, null, null);
  raise exception 'FALLÓ: aceptó un horario al revés';
exception when raise_exception then raise notice 'ok - rechaza cierre antes que apertura';
end $$;
do $$ begin
  perform public.wa_guardar_reglas(null, 30, 20, null, null, null);
  raise exception 'FALLÓ: aceptó escalada antes del aviso';
exception when raise_exception then raise notice 'ok - la escalada va después del aviso';
end $$;
reset role;
select pg_temp.verificar((select valor -> '5' ->> 1 = '17:30' from public.configuracion where clave = 'whatsapp_horario'), 'el horario del viernes cambió');
select pg_temp.verificar((select (valor #>> '{}')::int = 30 from public.configuracion where clave = 'whatsapp_escalar_min'), 'la escalada baja a 30 min');
select pg_temp.verificar((select (valor #>> '{}')::boolean from public.configuracion where clave = 'whatsapp_fuera_horario_activo'), 'mensaje fuera de horario encendido');
select pg_temp.verificar((select count(*) = 4 from public.wa_respuestas_rapidas), 'la respuesta nueva se guardó');

-- Logística no ve nada.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.wa_respuestas_rapidas), 'logística no ve respuestas');
select pg_temp.verificar(not exists (select 1 from public.wa_prospectos), 'logística no ve prospectos');
reset role;
select pg_temp.verificar(not has_table_privilege('anon', 'public.wa_prospectos', 'select'), 'anon sin acceso');

-- Deja la configuración como estaba.
update public.configuracion set valor = '{"1": ["08:00", "18:00"], "2": ["08:00", "18:00"], "3": ["08:00", "18:00"], "4": ["08:00", "18:00"], "5": ["08:00", "18:00"], "6": ["08:00", "12:00"]}'::jsonb where clave = 'whatsapp_horario';
update public.configuracion set valor = '45'::jsonb where clave = 'whatsapp_escalar_min';
update public.configuracion set valor = 'false'::jsonb where clave = 'whatsapp_fuera_horario_activo';
drop table _c;
