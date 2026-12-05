-- Centro de alarmas E3: suscripciones, cola de avisos al celular, silencio, campana y reporte de tiempos.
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
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('ger235@reynales.test', '{"nombre": "Gerente 235"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('adm235@reynales.test', '{"nombre": "Admin 235"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log235@reynales.test', '{"nombre": "Logística 235"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
-- Sin otros gerentes activos que cambien la regla de «a quién le suena».
create temp table gerentes_antes as select id from public.usuarios where activo and perfiles && array['gerencia'] and id <> :'ger';
update public.usuarios set activo = false where id in (select id from gerentes_antes);

select pg_temp.verificar((select valor = '{"desde": "19:00", "hasta": "07:00"}'::jsonb from public.configuracion where clave = 'alarmas_silencio'), 'silencio 19:00 a 07:00 por defecto');
select pg_temp.verificar((select (valor #>> '{}')::int = 90 from public.configuracion where clave = 'alarmas_meta_a_tiempo'), 'meta 90 %');

-- Silencio: tramo que cruza la medianoche.
select pg_temp.verificar(public.alarmas_en_silencio('2026-12-05 23:30-04') and public.alarmas_en_silencio('2026-12-06 06:59-04')
  and not public.alarmas_en_silencio('2026-12-06 07:00-04') and not public.alarmas_en_silencio('2026-12-05 18:59-04'), 'silencio de 19:00 a 07:00 (hora de La Paz)');

-- Suscribirse: solo gerencia o administración.
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de($$select public.alarmas_suscribir('https://push.ejemplo/l1', repeat('p', 40), repeat('a', 16))$$) like '%gerencia o administración%', 'logística no activa avisos');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_alarmas_silencio('20:00', '06:00')$$) like 'Solo gerencia%', 'logística no cambia el silencio');
select pg_temp.como(:'ger');
select public.alarmas_suscribir('https://push.ejemplo/g1', repeat('p', 40), repeat('a', 16), 'Android Chrome') as sg \gset
select pg_temp.como(:'adm');
select public.alarmas_suscribir('https://push.ejemplo/a1', repeat('p', 40), repeat('a', 16), 'Windows Edge') as sa \gset
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_alarmas_silencio('7pm', '06:00')$$) like 'Escriba las horas%', 'hora mal escrita');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_alarmas_meta(30)$$) like 'La meta va de 50 a 100%', 'meta fuera de rango');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) = 2 from public.alarma_suscripciones where activa), 'gerencia ve las 2 suscripciones');
select pg_temp.verificar((select (public.alarmas_campana() ? 'silencio')), 'la campana dice si es horario de silencio');
reset role;
-- Volver a suscribirse con el mismo navegador no duplica.
select pg_temp.como(:'ger');
set role authenticated;
select public.alarmas_suscribir('https://push.ejemplo/g1', repeat('q', 40), repeat('b', 16)) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) = 1 from public.alarma_suscripciones where endpoint = 'https://push.ejemplo/g1' and p256dh = repeat('q', 40)), 'mismo navegador = misma suscripción');

-- Solo cuentan las alarmas de esta prueba: las de pruebas anteriores se cierran.
update public.alarmas set estado = 'resuelta', resuelta_en = now(), resuelta_como = 'manual', pospuesta_hasta = null where estado <> 'resuelta';
-- Silencio apagado (desde = hasta) para probar la cola.
update public.configuracion set valor = '{"desde": "00:00", "hasta": "00:00"}' where clave = 'alarmas_silencio';
update public.configuracion set valor = jsonb_build_object('activo', false) where clave = 'alarmas_fuera_oficina';
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('sin_contacto', 'p235-u', 'urgente', 'misiones', 'Camión sin contacto 235') returning id as au \gset
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('cotizacion_bajo_piso', 'p235-d', 'decidir', 'comercial', 'Cotización 235') returning id as ad \gset
insert into public.alarmas (tipo, ref_id, nivel, area, titulo, creada_en) values ('cotizacion_bajo_piso', 'p235-v', 'decidir', 'comercial', 'Vieja 235', now() - interval '2 hours') returning id as av \gset
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('tipo_cambio_revision', 'p235-r', 'resumen', 'administracion', 'Resumen 235') returning id as ar \gset
select pg_temp.verificar(public.alarmas_encolar_push() = 3, 'cola: urgente a 2 celulares + por decidir solo a gerencia');
select pg_temp.verificar((select count(*) = 2 from public.alarma_push where alarma_id = :'au')
  and (select count(*) = 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id where p.alarma_id = :'ad' and s.usuario_id = :'ger')
  and not exists (select 1 from public.alarma_push where alarma_id in (:'av', :'ar')), 'ni viejas (>30 min) ni de resumen');
select pg_temp.verificar(public.alarmas_encolar_push() = 0, 'no se repite el aviso');
-- Fuera de oficina: por decidir suena al administrador.
update public.configuracion set valor = jsonb_build_object('activo', true) where clave = 'alarmas_fuera_oficina';
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('precio_propuesta', 'p235-f', 'decidir', 'precios', 'Propuesta 235') returning id as af \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id where p.alarma_id = :'af' and s.usuario_id = :'adm'), 'fuera de oficina: avisa al administrador');
update public.configuracion set valor = jsonb_build_object('activo', false) where clave = 'alarmas_fuera_oficina';
-- Silencio encendido: solo urgentes.
update public.configuracion set valor = '{"desde": "00:00", "hasta": "23:59"}' where clave = 'alarmas_silencio';
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('estiba_por_aprobar', 'p235-n', 'decidir', 'almacen', 'Noche 235') returning id as an \gset
insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values ('emergencia_chofer', 'p235-e', 'urgente', 'misiones', 'Emergencia 235') returning id as ae \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarma_push where alarma_id = :'an')
  and (select count(*) = 2 from public.alarma_push where alarma_id = :'ae'), 'en silencio solo avisan las urgentes');

-- Envío: pendientes y resultado.
select pg_temp.verificar((select count(*) >= 5 from public.alarmas_push_pendientes(50)), 'la función de envío ve lo pendiente');
select pg_temp.verificar((select nivel = 'urgente' from public.alarmas_push_pendientes(1)), 'urgentes primero');
select id as p1 from public.alarma_push where alarma_id = :'au' and suscripcion_id = :'sg' \gset
select public.alarmas_push_resultado(:p1, true, 201) \g /dev/null
select pg_temp.verificar((select estado = 'enviado' and enviado_en is not null from public.alarma_push where id = :p1)
  and (select ultimo_ok_en is not null from public.alarma_suscripciones where id = :'sg'), 'enviado');
select id as p2 from public.alarma_push where alarma_id = :'au' and suscripcion_id = :'sa' \gset
select public.alarmas_push_resultado(:p2, false, 500, 'error del servicio') \g /dev/null
select pg_temp.verificar((select estado = 'pendiente' and intentos = 1 from public.alarma_push where id = :p2), 'error pasajero: se reintenta');
select public.alarmas_push_resultado(:p2, false, 410, 'gone') \g /dev/null
select pg_temp.verificar((select not activa from public.alarma_suscripciones where id = :'sa')
  and not exists (select 1 from public.alarma_push where suscripcion_id = :'sa' and estado = 'pendiente'), '410: la suscripción se da de baja');

-- Reporte: una resuelta a tiempo, una fuera de plazo y una escalada.
insert into public.configuracion (clave, valor) values ('whatsapp_horario',
  '{"1":["00:00","23:59"],"2":["00:00","23:59"],"3":["00:00","23:59"],"4":["00:00","23:59"],"5":["00:00","23:59"],"6":["00:00","23:59"],"7":["00:00","23:59"]}')
on conflict (clave) do nothing;
select valor as horario_antes from public.configuracion where clave = 'whatsapp_horario' \gset
update public.configuracion set valor = '{"1":["00:00","23:59"],"2":["00:00","23:59"],"3":["00:00","23:59"],"4":["00:00","23:59"],"5":["00:00","23:59"],"6":["00:00","23:59"],"7":["00:00","23:59"]}' where clave = 'whatsapp_horario';
delete from public.feriados where fecha >= current_date - 2;
update public.alarmas set creada_en = now() - interval '60 minutes', estado = 'resuelta', resuelta_en = now(), resuelta_como = 'origen' where id = :'ar';
insert into public.alarmas (tipo, ref_id, nivel, area, titulo, creada_en, estado, resuelta_en, resuelta_como)
values ('tipo_cambio_revision', 'p235-r2', 'resumen', 'administracion', 'Tarde 235', now() - interval '6 hours', 'resuelta', now(), 'origen') returning id as ar2 \gset
insert into public.alarmas (tipo, ref_id, nivel, area, titulo, creada_en, escalada_en, nivel_origen)
values ('tipo_cambio_revision', 'p235-r3', 'escalada', 'administracion', 'Escalada 235', now() - interval '5 hours', now() - interval '1 hour', 'resumen') returning id as ar3 \gset
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de($$select * from public.alarmas_tiempos_detalle(current_date, current_date)$$) like 'Solo gerencia%', 'logística no ve el reporte');
select pg_temp.como(:'ger');
select pg_temp.verificar((select a_tiempo and min_laborales between 59 and 61 from public.alarmas_tiempos_detalle(current_date - 1, current_date) where id = :'ar'), 'resuelta en 1 h: a tiempo (plazo 4 h)');
select pg_temp.verificar((select not a_tiempo from public.alarmas_tiempos_detalle(current_date - 1, current_date) where id = :'ar2'), 'resuelta en 6 h: fuera de plazo');
select pg_temp.verificar((select not a_tiempo and nivel_origen = 'resumen' from public.alarmas_tiempos_detalle(current_date - 1, current_date) where id = :'ar3'), 'escalada abierta: fuera de plazo');
select pg_temp.verificar((select a_tiempo is null and min_toma is null from public.alarmas_tiempos_detalle(current_date - 1, current_date) where id = :'ad'), 'por decidir: sin plazo');
select pg_temp.verificar(pg_temp.error_de($$select * from public.alarmas_tiempos_detalle(current_date, current_date - 1)$$) = 'Revise las fechas.', 'fechas al revés');
select pg_temp.verificar((select (r ->> 'suscripciones')::int = 1 and (r ->> 'enviados')::int = 1 and (r ->> 'meta')::int = 90
  from (select public.alarmas_avisos_resumen(current_date - 1, current_date) as r) x), 'tarjeta de avisos: 1 celular activo, 1 aviso enviado');
select public.fijar_alarmas_silencio('20:00', '06:30') \g /dev/null
select public.fijar_alarmas_meta(85) \g /dev/null
reset role;
select pg_temp.verificar((select valor = '{"desde": "20:00", "hasta": "06:30"}'::jsonb from public.configuracion where clave = 'alarmas_silencio')
  and (select (valor #>> '{}')::int = 85 from public.configuracion where clave = 'alarmas_meta_a_tiempo'), 'gerencia cambia silencio y meta');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.alarmas_encolar_push()', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_push_pendientes(integer)', 'execute')
  and has_function_privilege('service_role', 'public.alarmas_push_pendientes(integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_push_resultado(bigint, boolean, integer, text)', 'execute')
  and not has_function_privilege('anon', 'public.alarmas_suscribir(text, text, text, text)', 'execute')
  and not has_function_privilege('anon', 'public.alarmas_tiempos_detalle(date, date)', 'execute')
  and not has_table_privilege('anon', 'public.alarma_suscripciones', 'select')
  and not has_table_privilege('authenticated', 'public.alarma_suscripciones', 'insert'), 'permisos de E3');

-- Restaurar.
update public.configuracion set valor = :'horario_antes'::jsonb where clave = 'whatsapp_horario';
update public.configuracion set valor = '{"desde": "19:00", "hasta": "07:00"}' where clave = 'alarmas_silencio';
update public.configuracion set valor = '90' where clave = 'alarmas_meta_a_tiempo';
update public.usuarios set activo = true where id in (select id from gerentes_antes);
delete from public.alarmas where ref_id like 'p235-%';
delete from public.alarma_suscripciones where endpoint like 'https://push.ejemplo/%';
