-- Bandeja v2 ordenada: tipo «transportista», vínculo con el catálogo y historial de la asignación automática.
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

insert into auth.users (email, raw_user_meta_data) values ('ger253@reynales.test', '{"nombre": "Gerente 253"}') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

-- Catálogo: un transportista con su número y otro con un chofer que escribe por WhatsApp.
insert into public.transportistas (razon_social, telefono) values ('Transportes Prueba 253', '+59172600253') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Flota Prueba 253') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre, telefono) values (:'t2', 'Chofer 253', '+59172600254');

create temp table _tel(tel text);
insert into _tel values ('59172600253'), ('59172600254'), ('59172600255');
select public.wa_guardar_mensaje(
  jsonb_build_object('id', 't253.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - interval '2 minutes')::bigint::text,
                     'text', jsonb_build_object('body', 'Le encargo el flete de la unidad')),
  'entrante', 'cliente', tel, 'Prueba 253') from _tel \g /dev/null
select id as c1 from public.wa_conversaciones where telefono = '59172600253' \gset
select id as c2 from public.wa_conversaciones where telefono = '59172600254' \gset
select id as c3 from public.wa_conversaciones where telefono = '59172600255' \gset

set role authenticated;
select pg_temp.como(:'ger');
-- Marcar «transportista»: si el número es de un solo transportista del catálogo, se vincula solo.
select public.wa_poner_tipo(:'c1', 'transportista') \g /dev/null
reset role;
select pg_temp.verificar((select tipo_contacto = 'transportista' and transportista_id = :'t1' from public.wa_conversaciones where id = :'c1'),
                         'tipo transportista y vínculo automático por el número del transportista');
select pg_temp.verificar(not public.wa_cuenta_meta('transportista'), 'transportista no cuenta para la meta');
select pg_temp.verificar(not exists (select 1 from public.wa_analisis_candidatas() where conversacion_id = :'c1'), 'transportista no se analiza');

set role authenticated;
select pg_temp.como(:'ger');
-- El número de un chofer sugiere su transportista (sin vincular todavía).
create temp table _f as select public.wa_transportista_conversacion(:'c2') as f;
select pg_temp.verificar((select f -> 'vinculado' = 'null'::jsonb and f -> 'sugeridos' -> 0 ->> 'id' = :'t2'
                                 and f -> 'sugeridos' -> 0 ->> 'por' = 'chofer' and f -> 'sugeridos' -> 0 ->> 'chofer' = 'Chofer 253' from _f),
                         'el número del chofer sugiere a su transportista');
select pg_temp.verificar((select jsonb_array_length(f -> 'lista') >= 2 from _f), 'la lista trae los transportistas para elegir');
select public.wa_vincular_transportista(:'c2', :'t2') \g /dev/null
select pg_temp.verificar((select f -> 'vinculado' ->> 'nombre' = 'Flota Prueba 253' and jsonb_array_length(f -> 'sugeridos') = 0
                                 and (f ->> 'camiones_en_curso')::int = 0
                            from (select public.wa_transportista_conversacion(:'c2') as f) x), 'vincular a mano');
-- Un número sin coincidencias: nada sugerido; vincular uno que no existe falla.
select pg_temp.verificar((select jsonb_array_length(public.wa_transportista_conversacion(:'c3') -> 'sugeridos') = 0), 'número desconocido: sin sugerencias');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_vincular_transportista(%L, gen_random_uuid())', :'c3')) like '%no encontrado%',
                         'transportista inexistente: error');
-- Cambiar a otro tipo (no proveedor) suelta el vínculo.
select public.wa_poner_tipo(:'c2', 'interno') \g /dev/null
reset role;
select pg_temp.verificar((select tipo_contacto = 'interno' and transportista_id is null from public.wa_conversaciones where id = :'c2'),
                         'pasar a «interno» quita el vínculo');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_poner_tipo(%L, %L)', :'c3', 'chofer')) like '%no válido%', 'tipo desconocido: error');

-- Anon sin acceso.
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_transportista_conversacion(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_vincular_transportista(uuid, uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_transportistas_del_numero(text)', 'execute'),
                         'anon sin acceso; la búsqueda por número solo por dentro');

-- Historial: la asignación que hace el turno (disparador BEFORE) ahora queda registrada.
select pg_temp.verificar((select tgattr::text = '' from pg_trigger where tgname = 'wa_conversacion_despues'),
                         'el disparador del historial corre en todo UPDATE (no solo «update of asignado_a»)');
update public.wa_conversaciones set asignado_a = null, pendiente_desde = null where id = :'c3';
delete from public.wa_asignaciones where conversacion_id = :'c3';
update public.wa_conversaciones set asignado_a = :'ger', pendiente_desde = now() where id = :'c3';
update public.wa_conversaciones set asignado_a = null where id = :'c3';
-- Lo deja sin dueño y vuelve a quedar pendiente: lo asigna el turno sin tocar asignado_a en el UPDATE.
update public.wa_conversaciones set pendiente_desde = null where id = :'c3';
update public.wa_conversaciones set pendiente_desde = now() where id = :'c3';
select pg_temp.verificar(
  (select coalesce((select asignado_a from public.wa_conversaciones where id = :'c3') is not distinct from
            (select a from public.wa_asignaciones where conversacion_id = :'c3' order by id desc limit 1), false)),
  'la última fila del historial coincide con quien quedó asignado');
select pg_temp.verificar(
  public.wa_responsable_actual(now()) is null
  or exists (select 1 from public.wa_asignaciones where conversacion_id = :'c3' and motivo = 'automatica' and a = public.wa_responsable_actual(now())),
  'la asignación por turno queda en el historial (si hoy hay turno)');

delete from public.wa_asignaciones where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_mensajes where wa_id like 't253.%';
delete from public.wa_conversaciones where telefono in (select tel from _tel);
delete from public.conductores where transportista_id = :'t2';
delete from public.transportistas where id in (:'t1', :'t2');
