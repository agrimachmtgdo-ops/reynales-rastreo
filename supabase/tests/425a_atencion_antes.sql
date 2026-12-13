-- Atención comercial · A1 (corrección única): datos ANTES de aplicar 20271006000100_whatsapp_atencion_comercial.
-- Tres conversaciones donde el mensaje automático del celular «respondió» (y cerró la espera, como pasaba antes):
-- una de hace 3 días, una de hace 20 días y una archivada. La prueba 425 revisa qué hizo la corrección.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    dir, origen, tel, case when dir = 'entrante' then 'Prueba 425' end)
$$;
-- Hace 3 días: el cliente pregunta, responde el automático (antes cerraba la espera y medía un tiempo).
select pg_temp.msg('59170425001', '425.a1', 'entrante', 'cliente', '¿Precio de la harina integral?', now() - interval '3 days');
select pg_temp.msg('59170425001', '425.a2', 'saliente', 'celular', 'Gracias por tu mensaje. En este momento no podemos responder, te contactaremos pronto.', now() - interval '3 days' + interval '1 minute');
-- Hace 20 días: igual, pero fuera de los 7 días.
select pg_temp.msg('59170425002', '425.b1', 'entrante', 'cliente', 'Hola, ¿tienen soya?', now() - interval '20 days');
select pg_temp.msg('59170425002', '425.b2', 'saliente', 'celular', 'Gracias por comunicarte con industriasreynalesrl, en breve te atendemos', now() - interval '20 days' + interval '1 minute');
-- Hace 3 días, pero archivada.
select pg_temp.msg('59170425003', '425.c1', 'entrante', 'cliente', 'Cotización por favor', now() - interval '3 days');
select pg_temp.msg('59170425003', '425.c2', 'saliente', 'celular', 'Gracias por tu mensaje. En este momento no podemos responder', now() - interval '3 days' + interval '2 minutes');
update public.wa_conversaciones set archivada = true where telefono = '59170425003';
do $$
begin
  if (select count(*) from public.wa_conversaciones where telefono in ('59170425001', '59170425002', '59170425003') and pendiente_desde is null) <> 3
     or (select count(*) from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id
          where w.telefono in ('59170425001', '59170425002', '59170425003')) <> 3 then
    raise exception 'FALLÓ: antes de la migración, el automático debía cerrar las tres esperas y medir tres tiempos';
  end if;
  raise notice 'ok - antes: el automático cerró las 3 esperas y midió 3 tiempos (el problema que corrige A1)';
end $$;
