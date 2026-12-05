-- Centro de alarmas E1: fuentes, sincronización, visibilidad por perfil y acciones.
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

insert into auth.users (email, raw_user_meta_data) values ('ger233@reynales.test', '{"nombre": "Gerente 233"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('log233@reynales.test', '{"nombre": "Logística 233"}') returning id as log \gset
insert into auth.users (email, raw_user_meta_data) values ('com233@reynales.test', '{"nombre": "Comercial 233"}') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

-- Datos de origen: un camión sin contacto 5 h, otro con emergencia, una propuesta de precio.
select id as a1 from public.asignaciones order by creado_en limit 1 \gset
select id as a2 from public.asignaciones where id <> :'a1' order by creado_en limit 1 \gset
update public.asignaciones set etapa = 'en_ruta', ultima_senal = now() - interval '5 hours', tel_estado_en = null, emergencia_en = null where id = :'a1';
update public.asignaciones set etapa = 'en_ruta', ultima_senal = now(), emergencia_en = now() - interval '3 minutes', emergencia_motivo = 'accidente' where id = :'a2';
update public.precios_propuestas set estado = 'retirada', resuelto_en = now() where estado = 'pendiente';
select id as prod from public.productos order by nombre limit 1 \gset
select id as lug from public.ubicaciones order by nombre limit 1 \gset
insert into public.precios_propuestas (producto_id, incoterm, precio_lista, vigente_desde, motivo, propuesto_por, lugar_id)
values (:'prod', 'FCA', 430, current_date + 2, 'Prueba 233', :'com', :'lug') returning id as prop \gset

select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1' and estado = 'abierta'), 'camión sin contacto 5 h crea alarma urgente');
select pg_temp.verificar((select titulo like '% sin contacto hace 5 h 0_ min' from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1'), 'el título dice cuánto tiempo lleva');
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'emergencia_chofer' and ref_id = :'a2'), 'emergencia del chofer crea alarma');
select pg_temp.verificar((select nivel = 'decidir' from public.alarmas where tipo = 'precio_propuesta' and ref_id = :'prop'), 'propuesta de precio va a «Por decidir»');
select pg_temp.verificar((select count(*) from public.alarma_eventos e join public.alarmas a on a.id = e.alarma_id where a.ref_id in (:'a1', :'a2', :'prop') and e.accion = 'creada') = 3, 'historial: creada');

-- Sincronizar de nuevo no duplica.
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1'), 'no se duplica al sincronizar otra vez');

-- Visibilidad: gerencia ve todo; logística no ve la propuesta de precio; comercial no ve los camiones.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.alarmas where ref_id in (:'a1', :'a2', :'prop')) = 3, 'gerencia ve las tres');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.alarmas where ref_id in (:'a1', :'a2')) = 2 and not exists (select 1 from public.alarmas where ref_id = :'prop'), 'logística ve sus camiones y no la propuesta');
select pg_temp.como(:'com');
select pg_temp.verificar(not exists (select 1 from public.alarmas where ref_id in (:'a1', :'a2', :'prop')), 'comercial no ve alarmas que no son de su perfil');
select pg_temp.verificar(pg_temp.error_de('select public.alarmas_sincronizar()') like '%permission denied%', 'el personal no llama directo a sincronizar');
select pg_temp.verificar(pg_temp.error_de('insert into public.alarmas (tipo, ref_id, nivel, area, titulo) values (''sin_contacto'', ''x'', ''urgente'', ''misiones'', ''x'')') like '%permission denied%', 'nadie escribe directo en alarmas');

-- Acciones.
select pg_temp.como(:'log');
select id as al1 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1' \gset
select public.alarma_tomar(:'al1') \g /dev/null
select pg_temp.verificar((select estado = 'en_atencion' and tomada_por = :'log' and tomada_nombre = 'Logística 233' from public.alarmas where id = :'al1'), 'logística la toma (queda su nombre)');
select pg_temp.verificar(pg_temp.error_de(format('select public.alarma_posponer(%L, 2)', :'al1')) like '%urgente no se pospone%', 'una urgente no se pospone');
select pg_temp.verificar(pg_temp.error_de(format('select public.alarma_resolver(%L, null)', :'al1')) like '%se cierra sola%', 'una de origen no se cierra a mano');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.alarma_tomar(%L)', :'al1')) like '%No existe%', 'quien no la ve no la toma');
select pg_temp.como(:'ger');
select id as al3 from public.alarmas where tipo = 'precio_propuesta' and ref_id = :'prop' \gset
select public.alarma_posponer(:'al3', 2) \g /dev/null
select pg_temp.verificar((select estado = 'pospuesta' and pospuesta_hasta > now() + interval '119 minutes' from public.alarmas where id = :'al3'), 'gerencia pospone 2 h');
select pg_temp.verificar(pg_temp.error_de(format('select public.alarma_posponer(%L, 100)', :'al3')) like '%entre 1 y 72%', 'plazo de espera entre 1 y 72 h');
reset role;

-- La pospuesta vuelve sola al vencer el plazo.
update public.alarmas set pospuesta_hasta = now() - interval '1 minute' where id = :'al3';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select estado = 'abierta' from public.alarmas where id = :'al3'), 'la pospuesta se reabre al vencer');

-- Al resolverse en su origen, se cierran solas.
update public.asignaciones set ultima_senal = now() where id = :'a1';
update public.asignaciones set emergencia_en = null where id = :'a2';
update public.precios_propuestas set estado = 'aprobada', resuelto_en = now() where id = :'prop';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 3 from public.alarmas where ref_id in (:'a1', :'a2', :'prop') and estado = 'resuelta' and resuelta_como = 'origen'), 'se cierran solas al resolverse en su pantalla');
-- Si el camión vuelve a perder la señal, nace una alarma nueva.
update public.asignaciones set ultima_senal = now() - interval '6 hours' where id = :'a1';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 2 from public.alarmas where tipo = 'sin_contacto' and ref_id = :'a1'), 'un nuevo silencio crea otra alarma');

-- Tipo apagado: sus alarmas se cierran y no nacen nuevas.
update public.alarma_tipos set activa = false where tipo = 'sin_contacto';
select public.alarmas_sincronizar() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'sin_contacto' and estado <> 'resuelta'), 'apagar un tipo cierra sus alarmas');
update public.alarma_tipos set activa = true where tipo = 'sin_contacto';

-- Permisos de las funciones.
select pg_temp.verificar(has_function_privilege('authenticated', 'public.alarma_tomar(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.alarma_tomar(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.alarmas_refrescar()', 'execute')
  and not has_function_privilege('authenticated', 'public.alarmas_fuentes()', 'execute'), 'permisos de las funciones');

-- Limpieza de los datos de prueba de origen.
update public.asignaciones set ultima_senal = now(), emergencia_en = null where id in (:'a1', :'a2');
