-- W3c: tareas de seguimiento comercial, siguiente paso y tareas que crea la cotización.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset

-- Lo que trajo la migración.
select pg_temp.verificar((select count(*) from public.tareas_comerciales where origen = 'cotizacion') =
                         (select count(*) from public.cotizaciones where estado in ('borrador', 'pendiente_aprobacion', 'enviada')
                             and proximo_seguimiento is not null and comercial_id is not null),
                         'cada cotización abierta con seguimiento tiene su tarea');
select pg_temp.verificar((select count(*) >= 1 from public.tareas_comerciales where origen = 'cotizacion'),
                         'la prueba trae al menos una tarea copiada de una cotización');
select pg_temp.verificar(not exists (select 1 from public.tareas_comerciales where vence_en < now() and avisada_en is null),
                         'las tareas ya vencidas al instalar no hacen sonar el aviso');

create temp table _k (clave text primary key, id uuid);
grant select, insert on _k to authenticated;
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente W3c', 'PE', :'isa') returning id as cli \gset
select set_config('w3c.ros', :'ros', false) \g /dev/null

-- Isabel crea un prospecto y una tarea suya ligada a él.
select pg_temp.como(:'isa');
set role authenticated;
insert into _k select 'pros', public.prospecto_guardar(null, '{"empresa": "Prospecto W3c", "origen": "feria"}');
insert into _k select 't1', public.tarea_guardar(null, jsonb_build_object('titulo', 'Llamar a compras', 'vence_en', now() - interval '10 minutes',
  'prospecto_id', (select id from _k where clave = 'pros')));
do $$ begin
  perform public.tarea_guardar(null, jsonb_build_object('titulo', 'X', 'vence_en', now(), 'responsable_id', current_setting('w3c.ros')));
  raise exception 'FALLÓ: el comercial asignó una tarea a otra persona';
exception when insufficient_privilege then raise notice 'ok - el comercial solo se asigna tareas a sí mismo';
end $$;
do $$ begin
  perform public.tarea_guardar(null, jsonb_build_object('titulo', '  ', 'vence_en', now()));
  raise exception 'FALLÓ: tarea sin título';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - la tarea necesita qué hacer';
end $$;
reset role;
select pg_temp.verificar((select responsable_id = :'isa' and cliente_id is null and estado = 'pendiente' and creado_por = :'isa'
                            from public.tareas_comerciales where id = (select id from _k where clave = 't1')),
                         'la tarea queda a nombre de quien la crea');
select pg_temp.verificar(exists (select 1 from public.prospectos_historial where prospecto_id = (select id from _k where clave = 'pros')
                                   and detalle = 'Tarea: Llamar a compras'),
                         'la tarea queda en el historial del prospecto');

-- Ronald (administración) asigna una tarea a Rosalia; Isabel no la ve, Rosalia (gerencia) ve todas.
select pg_temp.como(:'ron');
set role authenticated;
insert into _k select 't2', public.tarea_guardar(null, jsonb_build_object('titulo', 'Visitar Molinos', 'vence_en', now() + interval '1 day',
  'responsable_id', current_setting('w3c.ros')));
reset role;
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.tareas_comerciales where id = (select id from _k where clave = 't2')),
                         'el comercial no ve tareas ajenas');
do $$ begin
  perform public.tarea_posponer((select id from _k where clave = 't2'), 60);
  raise exception 'FALLÓ: el comercial movió una tarea ajena';
exception when insufficient_privilege then raise notice 'ok - el comercial no toca tareas ajenas';
end $$;
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 from public.tareas_comerciales where id in (select id from _k where clave in ('t1', 't2'))),
                         'gerencia ve las tareas de todos');
select pg_temp.verificar((select hoy_total >= 0 from public.tareas_equipo_hoy() where responsable_id = :'isa'),
                         'gerencia ve el resumen del equipo');
reset role;
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.tareas_equipo_hoy()), 'el comercial no ve el resumen del equipo');

-- Aviso, posponer y hecha con siguiente paso.
select public.tarea_avisada((select id from _k where clave = 't1'));
reset role;
select pg_temp.verificar((select avisada_en is not null from public.tareas_comerciales where id = (select id from _k where clave = 't1')),
                         'el aviso queda marcado como visto');
select pg_temp.como(:'isa');
set role authenticated;
select public.tarea_posponer((select id from _k where clave = 't1'), 60);
reset role;
select pg_temp.verificar((select avisada_en is null and vence_en between now() + interval '59 minutes' and now() + interval '61 minutes'
                            from public.tareas_comerciales where id = (select id from _k where clave = 't1')),
                         'posponer 1 h mueve la tarea y vuelve a avisar');
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.tarea_hecha((select id from _k where clave = 't1'), '   ');
  raise exception 'FALLÓ: hecha sin resultado';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - para cerrar hay que anotar qué pasó';
end $$;
do $$ begin
  perform public.tarea_hecha((select id from _k where clave = 't1'), 'Atendió', 'Enviar muestra', null);
  raise exception 'FALLÓ: siguiente paso sin fecha';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - el siguiente paso necesita fecha';
end $$;
insert into _k select 't3', public.tarea_hecha((select id from _k where clave = 't1'), 'Pidió muestra', 'Enviar muestra', now() + interval '2 days');
reset role;
select pg_temp.verificar((select estado = 'hecha' and resultado = 'Pidió muestra' and hecha_por = :'isa'
                            from public.tareas_comerciales where id = (select id from _k where clave = 't1')),
                         'la tarea queda hecha con su resultado');
select pg_temp.verificar((select titulo = 'Enviar muestra' and responsable_id = :'isa' and estado = 'pendiente'
                                 and prospecto_id = (select id from _k where clave = 'pros')
                            from public.tareas_comerciales where id = (select id from _k where clave = 't3')),
                         'el siguiente paso es una tarea nueva ligada al mismo prospecto');
select pg_temp.verificar(exists (select 1 from public.prospectos_historial where prospecto_id = (select id from _k where clave = 'pros')
                                   and detalle like 'Hecho: Llamar a compras — Pidió muestra. Siguiente: Enviar muestra'),
                         'el resultado queda en el historial del prospecto');
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.tarea_hecha((select id from _k where clave = 't1'), 'Otra vez');
  raise exception 'FALLÓ: se cerró dos veces';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - una tarea cerrada no se cierra otra vez';
end $$;
select public.tarea_cancelar((select id from _k where clave = 't3'), 'Ya no hace falta');
reset role;
select pg_temp.verificar((select estado = 'cancelada' and resultado = 'Ya no hace falta' from public.tareas_comerciales
                           where id = (select id from _k where clave = 't3')), 'cancelar deja el motivo');

-- Quien no es comercial no usa tareas.
select pg_temp.como(:'log');
set role authenticated;
do $$ begin
  perform public.tarea_guardar(null, jsonb_build_object('titulo', 'X', 'vence_en', now()));
  raise exception 'FALLÓ: logística creó una tarea comercial';
exception when insufficient_privilege then raise notice 'ok - logística no usa tareas comerciales';
end $$;
select pg_temp.verificar((select count(*) = 0 from public.tareas_comerciales), 'logística no ve tareas comerciales');
reset role;

-- Seguimiento de una cotización de Isabel.
select id as prod from public.productos limit 1 \gset
select id as dst from public.ubicaciones limit 1 \gset
select pg_temp.como(:'isa');
insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago,
                                 medio_pago, comercial_id, proximo_seguimiento)
values (:'cli', :'prod', 29, 'FCA', :'dst', current_date + 20, 500, 'anticipado', 'transferencia', :'isa', now() + interval '1 day')
returning id as cot \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(responsable_id = :'isa' and titulo = 'Seguimiento cotización borrador · Cliente W3c'
                                 and cliente_id = :'cli')
                            from public.tareas_comerciales where cotizacion_id = :'cot' and estado = 'pendiente'),
                         'la fecha de seguimiento de la cotización crea la tarea de su comercial');
update public.cotizaciones set proximo_seguimiento = now() + interval '3 days', nota_interna = 'x' where id = :'cot';
update public.cotizaciones set nota_interna = 'y', proximo_seguimiento = proximo_seguimiento where id = :'cot';
select pg_temp.verificar((select count(*) = 1 and bool_and(vence_en > now() + interval '2 days')
                            from public.tareas_comerciales where cotizacion_id = :'cot' and estado = 'pendiente'),
                         'cambiar la fecha mueve la misma tarea (sin duplicar)');
select id as tc from public.tareas_comerciales where cotizacion_id = :'cot' and estado = 'pendiente' \gset
set role authenticated;
select public.tarea_hecha(:'tc', 'Dijo que decide el lunes', 'Llamar de nuevo', now() + interval '5 days') as tc2 \gset
reset role;
select pg_temp.verificar((select proximo_seguimiento > now() + interval '4 days' from public.cotizaciones where id = :'cot'),
                         'el siguiente paso pasa a la fecha de seguimiento de la cotización');
select pg_temp.verificar((select count(*) = 1 and bool_and(id = :'tc2' and origen = 'cotizacion' and titulo = 'Llamar de nuevo')
                            from public.tareas_comerciales where cotizacion_id = :'cot' and estado = 'pendiente'),
                         'queda una sola tarea pendiente: el siguiente paso');
set role authenticated;
select public.tarea_posponer(:'tc2', 120);
reset role;
select pg_temp.verificar((select abs(extract(epoch from proximo_seguimiento - (now() + interval '2 hours'))) < 60
                            from public.cotizaciones where id = :'cot'),
                         'posponer también mueve el seguimiento de la cotización');
-- Nueva versión: la anterior queda reemplazada y su tarea se cancela; la nueva trae la suya.
insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago,
                                 medio_pago, comercial_id, proximo_seguimiento, version)
values (:'cli', :'prod', 29, 'FCA', :'dst', current_date + 20, 490, 'anticipado', 'transferencia', :'isa', now() + interval '4 days', 2)
returning id as cot2 \gset
update public.cotizaciones set estado = 'reemplazada' where id = :'cot';
select pg_temp.verificar((select estado = 'cancelada' and resultado = 'Reemplazada por una nueva versión'
                            from public.tareas_comerciales where id = :'tc2'),
                         'la tarea de la versión reemplazada se cancela');
select pg_temp.verificar(exists (select 1 from public.tareas_comerciales where cotizacion_id = :'cot2' and estado = 'pendiente'),
                         'la versión nueva tiene su tarea');
update public.cotizaciones set estado = 'perdida', perdida_motivo = 'precio' where id = :'cot2';
select pg_temp.verificar(not exists (select 1 from public.tareas_comerciales where cotizacion_id = :'cot2' and estado = 'pendiente'),
                         'cotización perdida: su tarea se cancela');
insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago,
                                 medio_pago, comercial_id, proximo_seguimiento, version)
values (:'cli', :'prod', 29, 'FCA', :'dst', current_date + 20, 480, 'anticipado', 'transferencia', :'isa', now() + interval '4 days', 3)
returning id as cot3 \gset
update public.cotizaciones set proximo_seguimiento = null where id = :'cot3';
select pg_temp.verificar((select resultado = 'Seguimiento quitado de la cotización' from public.tareas_comerciales where cotizacion_id = :'cot3'),
                         'quitar la fecha de seguimiento cancela la tarea');
insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago,
                                 medio_pago, proximo_seguimiento, version)
values (:'cli', :'prod', 29, 'FCA', :'dst', current_date + 20, 480, 'anticipado', 'transferencia', now() + interval '4 days', 4)
returning id as cot4 \gset
update public.cotizaciones set comercial_id = null where id = :'cot4';
update public.cotizaciones set proximo_seguimiento = now() + interval '6 days' where id = :'cot4';
select pg_temp.verificar(true, 'una cotización sin comercial no rompe el disparador');

-- Nadie escribe directo ni anon lee.
set role authenticated;
do $$ begin
  insert into public.tareas_comerciales (titulo, vence_en, responsable_id) values ('X', now(), auth.uid());
  raise exception 'FALLÓ: escritura directa';
exception when insufficient_privilege then raise notice 'ok - nadie escribe directo en la tabla';
end $$;
reset role;
set role anon;
do $$ begin
  perform 1 from public.tareas_comerciales;
  raise exception 'FALLÓ: anon leyó tareas';
exception when insufficient_privilege then raise notice 'ok - anon no lee tareas';
end $$;
reset role;
