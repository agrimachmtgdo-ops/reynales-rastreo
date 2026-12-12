-- F7 + F8 · Seguimiento con responsable y canal, y contacto de la lista: errores claros, datos antiguos iguales, tarea al responsable, herencia.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com327@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro327@reynales.test') returning id as otro \gset
insert into auth.users (email) values ('baja327@reynales.test') returning id as baja \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');
update public.usuarios set activo = false where id = :'baja';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 327', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Otro cliente 327', 'PE', :'com') returning id as cli2 \gset
insert into public.clientes_contactos (cliente_id, nombre, puede_aprobar) values (:'cli', 'Juana Pérez', true) returning id as k1 \gset
insert into public.clientes_contactos (cliente_id, nombre) values (:'cli', 'Pedro Ríos') returning id as k2 \gset
insert into public.clientes_contactos (cliente_id, nombre) values (:'cli2', 'Ana Ajena') returning id as kx \gset
insert into public.productos (nombre, presentacion) values ('Harina 327', 'Sacos de 50 kg') returning id as p1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select pg_temp.verificar((select count(*) from public.cotizaciones where seguimiento_responsable is not null or seguimiento_canal is not null) = 0,
  'las cotizaciones existentes quedan sin responsable ni canal (se ven igual)');

select format('{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'cli', :'pe', :'hoy', (:'hoy'::date + 20)) as base \gset
select format('[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]', :'p1') as lineas \gset
select jsonb_build_object('proximo_seguimiento', (:'hoy'::date + 2) || 'T10:00:00-04:00', 'seguimiento_canal', 'whatsapp', 'seguimiento_responsable', :'otro')::text as seg \gset

set role authenticated;
select pg_temp.como(:'com');

-- 0 · Sin las claves nuevas: igual que siempre (la tarea queda con el comercial).
select public.guardar_cotizacion(null, (:'base')::jsonb || jsonb_build_object('proximo_seguimiento', (:'hoy'::date + 1) || 'T10:00:00-04:00'), '[]', :'lineas'::jsonb) as c0 \gset
select pg_temp.verificar((select seguimiento_canal is null and seguimiento_responsable is null and contacto_id = :'k1' from public.cotizaciones where id = :'c0'),
  'sin las claves nuevas se guarda como antes (el contacto se reconoce por el nombre)');
select pg_temp.verificar((select responsable_id = :'com' from public.tareas_comerciales where cotizacion_id = :'c0' and estado = 'pendiente'), 'tarea con el comercial, como hoy');

-- 1 · Errores claros.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'seg')::jsonb || '{"seguimiento_canal": ""}', '[]', :'lineas')) like 'Elija el canal del seguimiento%',
  'seguimiento sin canal: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'seg')::jsonb || '{"seguimiento_responsable": ""}', '[]', :'lineas')) = 'Elija quién hace el seguimiento.',
  'seguimiento sin responsable: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'seg')::jsonb || jsonb_build_object('seguimiento_responsable', :'baja'), '[]', :'lineas')) = 'El responsable del seguimiento no es un usuario activo.',
  'responsable dado de baja: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || jsonb_build_object('contacto_id', :'kx'), '[]', :'lineas')) = 'El contacto elegido no es de este cliente.',
  'contacto de otro cliente: error claro');

-- 2 · Se guarda; la tarea pasa al responsable con el canal; el contacto elegido queda.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'seg')::jsonb || jsonb_build_object('contacto_id', :'k2', 'contacto', 'Pedro Ríos'), '[]', :'lineas'::jsonb);
select pg_temp.verificar((select seguimiento_canal = 'whatsapp' and seguimiento_responsable = :'otro' and contacto_id = :'k2' from public.cotizaciones where id = :'c0'),
  'responsable, canal y contacto elegidos');
reset role;
select pg_temp.verificar((select count(*) = 1 and bool_and(responsable_id = :'otro' and detalle = 'Canal: WhatsApp' and vence_en = ((:'hoy'::date + 2) || 'T10:00:00-04:00')::timestamptz)
                            from public.tareas_comerciales where cotizacion_id = :'c0' and estado = 'pendiente'),
  'la tarea pendiente pasa al responsable y anota el canal');
set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'seg')::jsonb || '{"seguimiento_canal": "llamada"}' || jsonb_build_object('contacto_id', :'k2', 'contacto', 'Pedro Ríos'), '[]', :'lineas'::jsonb);
reset role;
select pg_temp.verificar((select detalle = 'Canal: Llamada' from public.tareas_comerciales where cotizacion_id = :'c0' and estado = 'pendiente'), 'cambia el canal en la tarea');
set role authenticated;
select pg_temp.como(:'com');

-- 3 · Sin fecha de seguimiento, responsable y canal quedan en blanco.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'seg')::jsonb || jsonb_build_object('proximo_seguimiento', '', 'contacto_id', :'k2', 'contacto', 'Pedro Ríos'), '[]', :'lineas'::jsonb);
select pg_temp.verificar((select seguimiento_canal is null and seguimiento_responsable is null and proximo_seguimiento is null from public.cotizaciones where id = :'c0'),
  'sin fecha: sin responsable ni canal');

-- 4 · La versión nueva hereda responsable y canal.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'seg')::jsonb || jsonb_build_object('contacto_id', :'k2', 'contacto', 'Pedro Ríos'), '[]', :'lineas'::jsonb);
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select public.cotizacion_entrega(:'c0', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c0') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c0') as c0v2 \gset
select pg_temp.verificar((select seguimiento_canal = 'whatsapp' and seguimiento_responsable = :'otro' and contacto_id = :'k2' from public.cotizaciones where id = :'c0v2'),
  'la versión nueva hereda responsable, canal y contacto');
reset role;

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cotizacion_seguimiento_guardar(uuid,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.cotizacion_seguimiento_campos(uuid,jsonb)', 'execute'),
  'funciones internas sin acceso para anon ni authenticated');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.tareas_comerciales where cliente_id in (:'cli', :'cli2');
delete from public.cotizaciones where cliente_id in (:'cli', :'cli2');
