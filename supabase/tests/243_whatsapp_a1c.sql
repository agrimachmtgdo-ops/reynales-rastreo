-- WhatsApp A1c: el análisis solo lee clientes, prospectos y sin clasificar.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
update public.configuracion set valor = valor || '{"activo": true, "limite_usd": 500}'::jsonb where clave = 'whatsapp_analisis';

create temp table _c(tel text, tipo text);
insert into _c values ('59170000301', null), ('59170000302', 'cliente'), ('59170000303', 'prospecto'),
                      ('59170000304', 'interno'), ('59170000305', 'proveedor'), ('59170000306', 'otro');
select public.wa_guardar_mensaje(
  jsonb_build_object('id', 'a1c.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - interval '2 minutes')::bigint::text,
                     'text', jsonb_build_object('body', 'Hola, necesito precio')),
  'entrante', 'cliente', tel, 'Prueba A1c') from _c;
update public.wa_conversaciones w set tipo_contacto = _c.tipo from _c where w.telefono = _c.tel;

create temp table _r as
  select w.telefono from public.wa_analisis_candidatas() c join public.wa_conversaciones w on w.id = c.conversacion_id
   where w.telefono like '5917000030%';
select pg_temp.verificar((select count(*) from _r) = 3, 'se analizan exactamente 3 de las 6 conversaciones');
select pg_temp.verificar(exists (select 1 from _r where telefono = '59170000301'), 'sin clasificar se analiza (cliente nuevo)');
select pg_temp.verificar(exists (select 1 from _r where telefono = '59170000302'), 'cliente se analiza');
select pg_temp.verificar(exists (select 1 from _r where telefono = '59170000303'), 'prospecto se analiza');
select pg_temp.verificar(not exists (select 1 from _r where telefono in ('59170000304', '59170000305', '59170000306')),
                         'interno, proveedor y otro no se analizan');
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_analisis_candidatas()', 'execute'), 'anon sin acceso');

delete from public.wa_mensajes where wa_id like 'a1c.%';
delete from public.wa_conversaciones where telefono like '5917000030%';
update public.configuracion set valor = valor || '{"activo": false}'::jsonb where clave = 'whatsapp_analisis';
