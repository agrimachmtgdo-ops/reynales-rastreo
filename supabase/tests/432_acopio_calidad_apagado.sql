-- Fase 1 · B · En una base como la de Yacuiba (módulo «acopio» apagado) la calidad, los microlotes y la aflatoxina no
-- hacen nada: las tablas no muestran filas, todas las funciones nuevas se niegan y la configuración nueva viene vacía
-- (solo la aflatoxina obligatoria, lo más seguro).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;

insert into auth.users (email) values ('adm432@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('alm432@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger432@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

-- 1 · Apagado y configuración nueva sin valores inventados.
select pg_temp.verificar(not public.acopio_activo(), 'el módulo «acopio» sigue apagado');
select pg_temp.verificar((select aflatoxina_obligatoria and calibres_tolerancia_pct = 0 from public.acopio_configuracion),
  'configuración nueva: aflatoxina obligatoria (lo más seguro) y la suma de calibres exacta');
select pg_temp.verificar((select count(*) from public.acopio_destinos) = 0, 'no viene ningún destino ni límite de aflatoxina cargado');
select pg_temp.verificar((select aflatoxina_margen_contramuestra_pct = 20 from public.acopio_configuracion)
  and exists (select 1 from information_schema.columns where table_name = 'microlotes_acopio' and column_name = 'aflatoxina_contramuestra_pct'),
  'retener para contramuestra (20271210000100): el margen viene en 20 % y el microlote guarda con cuál quedó retenido');

-- 2 · Datos puestos a mano: no se ven con el módulo apagado.
insert into public.productos (nombre, codigo, tipo_material) values ('Maní 432', 'M-432', 'materia_prima') returning id as mani \gset
insert into public.proveedores (codigo, nombre, documento) values ('PR-432', 'Productor 432', '432432') returning id as prov \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (99432, current_date, :'prov', :'mani', 2, 100, 0.2, 0.2, 0.4) returning id as bol \gset
insert into public.acopio_destinos (nombre, limite_ppb, accion) values ('Destino 432', 10, 'retener') returning id as des \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, ubicacion, destino_id, estado, requiere_laboratorio)
values ('ML-099432-1', :'bol', 1, :'prov', 99.6, 'Pila 432', :'des', 'pendiente_laboratorio', true) returning id as ml \gset
insert into public.resultados_aflatoxina_acopio (microlote_id, muestra, ppb, metodo, fecha, destino_id, limite_ppb, dictamen, cuenta)
values (:'ml', 2, 3, 'HPLC', current_date, :'des', 10, 'dentro_limite', false);
insert into public.acopio_calidad_cambios (tipo, despues, motivo) values ('configuracion', '{}', 'Prueba 432');
insert into public.microlotes_acopio_eventos (microlote_id, evento, estado) values (:'ml', 'creado', 'pendiente_laboratorio');
insert into public.analisis_calidad_acopio (boleta_id) values (:'bol') returning id as an \gset
insert into public.valores_calidad_acopio (analisis_id, rubro, nombre, unidad, valor) values (:'an', 'humedad', 'Humedad', '%', 7);

select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.microlotes_acopio) = 0, 'almacén no ve microlotes con el módulo apagado');
select pg_temp.verificar((select count(*) from public.microlotes_acopio_eventos) = 0, 'ni su historia');
select pg_temp.verificar((select count(*) from public.analisis_calidad_acopio) = 0 and (select count(*) from public.valores_calidad_acopio) = 0
  and (select count(*) from public.calibres_calidad_acopio) = 0, 'ni los análisis de calidad');
select pg_temp.verificar((select count(*) from public.acopio_destinos) = 0, 'ni los destinos de aflatoxina');
select pg_temp.verificar((select count(*) from public.resultados_aflatoxina_acopio) = 0, 'ni los resultados de laboratorio');
select pg_temp.verificar((select count(*) from public.acopio_calidad_cambios) = 0, 'ni la historia de la configuración');
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set kg = 1 where id = %L$$, :'ml')) like '42501%'
  and pg_temp.error_de($$insert into public.acopio_destinos (nombre, limite_ppb, accion) values ('X 432', 1, 'retener')$$) like '42501%'
  and pg_temp.error_de($$delete from public.resultados_aflatoxina_acopio$$) like '42501%',
  'authenticated solo lee: no escribe en las tablas nuevas');

-- 3 · Todas las funciones nuevas se niegan.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_calidad_acopio(jsonb_build_object('boleta_id', %L, 'valores', '{"humedad":7}'::jsonb))$$, :'bol'))
  like '42501 El acopio no está activo en esta base.%', 'registrar calidad se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', %L, 'partes', '[{}]'::jsonb))$$, :'bol'))
  like '42501 El acopio no está activo%', 'armar microlotes se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', %L, 'ppb', 1, 'metodo', 'HPLC'))$$, :'ml'))
  like '42501 El acopio no está activo%', 'registrar aflatoxina se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.retener_microlote_acopio(%L, 'Sospecha de humedad', null)$$, :'ml'))
  like '42501 El acopio no está activo%', 'retener se niega');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_microlote_acopio(%L, 'rechazar', 'Prueba de rechazo')$$, :'ml'))
  like '42501 El acopio no está activo%', 'decidir sobre un microlote se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Prueba de anulación')$$, :'ml'))
  like '42501 El acopio no está activo%', 'anular un microlote se niega');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false,"motivo":"Prueba 432"}')$$)
  like '42501 El acopio no está activo%', 'cambiar la configuración de calidad se niega');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_destino_aflatoxina(null, '{"nombre":"X","limite_ppb":4,"accion":"retener"}')$$)
  like '42501 El acopio no está activo%', 'guardar un destino de aflatoxina se niega');
reset role;
select pg_temp.verificar((select estado = 'pendiente_laboratorio' and aflatoxina_ppb is null from public.microlotes_acopio where id = :'ml'), 'el microlote no se tocó');
select pg_temp.verificar((select aflatoxina_obligatoria from public.acopio_configuracion) and (select count(*) from public.acopio_destinos) = 1,
  'la configuración y los destinos no se tocaron');

-- 4 · Nada se lee ni se ejecuta sin sesión.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.microlotes_acopio') like '42501%', 'anon no lee microlotes');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.analisis_calidad_acopio') like '42501%', 'anon no lee análisis');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_destinos') like '42501%', 'anon no lee destinos');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.resultados_aflatoxina_acopio') like '42501%', 'anon no lee resultados');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_calidad_cambios') like '42501%', 'anon no lee la historia de la configuración');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_calidad_acopio('{}')$$) like '42501%', 'anon no registra calidad');
select pg_temp.verificar(pg_temp.error_de($$select public.crear_microlotes_acopio('{}')$$) like '42501%', 'anon no arma microlotes');
reset role;

-- 5 · Las reglas de la tabla valen también con el módulo apagado.
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set estado = 'liberado' where id = %L$$, :'ml'))
  like '23514 %microlotes_acopio_liberado%', 'la base no libera sin resultado de aflatoxina');
select pg_temp.verificar(pg_temp.error_de(format($$update public.microlotes_acopio set ubicacion = null where id = %L$$, :'ml'))
  like '23514 %microlotes_acopio_ubicacion%', 'lo que espera laboratorio tiene ubicación');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, estado, requiere_laboratorio,
  aflatoxina_ppb, aflatoxina_limite_ppb, aflatoxina_dictamen, aflatoxina_resultado_id)
  values ('ML-099432-2', %L, 2, %L, 0.4, 'liberado', true, 3, 10, 'dentro_limite', (select id from public.resultados_aflatoxina_acopio limit 1))$$, :'bol', :'prov'))
  like '23514 %microlotes_acopio_liberado%', 'un liberado que esperaba laboratorio tiene destino');
select pg_temp.verificar(pg_temp.error_de($$insert into public.acopio_calidad_cambios (tipo, despues) values ('configuracion', '{}')$$)
  like '23514 %acopio_calidad_cambios_motivo%', 'un cambio de configuración sin motivo no se guarda');

-- Limpieza: lo puesto a mano se quita (la prueba 433 trabaja con el módulo prendido).
delete from public.analisis_calidad_acopio where id = :'an';
delete from public.acopio_calidad_cambios;
delete from public.microlotes_acopio where id = :'ml';
delete from public.acopio_destinos where id = :'des';
delete from public.boletas_acopio where id = :'bol';
delete from public.proveedores where id = :'prov';
delete from public.productos where id = :'mani';
