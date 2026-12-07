-- Programa · Entrega 3: validaciones del programa (M1), edición simultánea (M4), reprogramar (M2),
-- 29 t por camión (M5), último tramo planificado (A8), camiones confirmados (B4) y embarque (B5).
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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

-- ---------- M5: 29 t por camión ----------
select pg_temp.verificar(public.camiones_estimados(150) = 6, '150 t son 6 camiones de 29 t (antes 5)');
select pg_temp.verificar(public.camiones_estimados(29) = 1 and public.camiones_estimados(58) = 2 and public.camiones_estimados(0) = 1,
  '29 t = 1 camión, 58 t = 2, sin toneladas = 1');

-- ---------- Datos ----------
insert into auth.users (email) values ('adm254@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'] where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 254', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, tipo, pais, lat, lon) values ('El Alto 254', 'destino', 'BO', -16.50, -68.17) returning id as alto \gset
insert into public.transportistas (razon_social) values ('Trans 254') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 254 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 254', '25401', '+59170025401') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '254AAA') returning id as v1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-254', 'producto', 'Maní',
  'toneladas', 87, 'entrega_hasta', '2027-03-31', 'destino_id', :'puno', 'incoterm', 'FOB')) as ped \gset

-- ---------- M1: fechas y toneladas ----------
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 29, "entrega": "2020-01-10"}]')) like 'Envío 1: la fecha de entrega (10/01/2020) ya pasó%',
  'no acepta una entrega en el pasado');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 29, "entrega": "2027-03-10", "carga": "2020-01-05"}]')) like 'Envío 1: la fecha de carga (05/01/2020) ya pasó%',
  'no acepta una carga en el pasado');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 2900, "entrega": "2027-03-10"}]')) like 'Envío 1: 2900 t es más que el pedido completo%',
  'no acepta toneladas absurdas (más que el pedido)');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 1e40, "entrega": "2027-03-10"}]')) is not null,
  'un número gigante da un error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 29, "entrega": "2207-03-10"}]')) like '%más de dos años%',
  'un año mal escrito (2207) se detecta');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 29, "entrega": "2027-04-10", "carga": "2027-04-05"}]')) like 'FUERA_DE_PLAZO: el envío 1 se entregaría el 10/04/2027%',
  'una entrega después de la fecha límite pide la causa');
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2027-03-10", "carga": "2027-03-06"}, {"toneladas": 29, "entrega": "2027-04-10", "carga": "2027-04-05"}]'::jsonb,
  null, 'El cliente pidió el último en abril') \g /dev/null
select pg_temp.verificar((select fuera_plazo_causa from public.programa_envios where pedido_id = :'ped' and numero = 2) = 'El cliente pidió el último en abril'
  and (select fuera_plazo_causa from public.programa_envios where pedido_id = :'ped' and numero = 1) is null,
  'con causa se guarda, y la causa queda solo en el envío fuera de plazo');

-- ---------- M4: edición simultánea ----------
select actualizado_en as v_vieja from public.pedidos where id = :'ped' \gset
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2027-03-10", "carga": "2027-03-06"}, {"toneladas": 29, "entrega": "2027-03-20", "carga": "2027-03-16"}]'::jsonb,
  :'v_vieja'::timestamptz) \g /dev/null
select pg_temp.verificar((select count(*) from public.programa_envios where pedido_id = :'ped' and estado = 'planificado') = 2,
  'con la versión vigente se guarda');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb, %L::timestamptz)', :'ped',
  '[{"toneladas": 87, "entrega": "2027-03-12"}]', :'v_vieja')) like 'PROGRAMA_CAMBIO:%',
  'con una versión vieja avisa que otra persona guardó');
select pg_temp.verificar((select count(*) from public.programa_envios where pedido_id = :'ped' and estado = 'planificado' and entrega_vigente = '2027-03-20') = 1,
  'y no borra lo que guardó la otra persona');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_programa(%L, %L::jsonb)', :'ped',
  '[{"toneladas": 29, "entrega": "2027-03-10", "carga": "2027-03-06"}, {"toneladas": 29, "entrega": "2027-03-20", "carga": "2027-03-16"}]')) is null,
  'la forma vieja (sin versión) sigue funcionando durante la transición');

select public.confirmar_pedido(:'ped') \g /dev/null
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset
select id as e2 from public.programa_envios where pedido_id = :'ped' and numero = 2 \gset

-- ---------- M2: reprogramar ----------
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reprogramar_envio(%L, %L::date, null, %L)', :'e1', '2027-03-05', 'produccion'))
  like 'La entrega (05/03/2027) no puede ser antes de la carga (06/03/2027)%',
  'no acepta una entrega antes de la carga');
select pg_temp.verificar(pg_temp.error_de(format('select public.reprogramar_envio(%L, %L::date, null, %L)', :'e1', '2020-03-05', 'produccion'))
  like 'La nueva fecha de entrega (05/03/2020) ya pasó%',
  'no acepta una entrega en el pasado');
select pg_temp.verificar(pg_temp.error_de(format('select public.reprogramar_envio(%L, %L::date, null, %L)', :'e1', '2027-03-12', 'produccion')) is null,
  'una fecha válida se acepta');

-- Envío 1 en curso con 29 t pesadas: no se baja de lo despachado y la misión toma las toneladas nuevas.
select public.guardar_requerimiento(:'e1', 1, '2027-03-05 18:00-04') \g /dev/null
select public.pedir_camiones(:'e1', :'t1', 1) as s1 \gset
select public.responder_solicitud(:'s1', 1) \g /dev/null

-- ---------- B4: no se piden menos camiones que los confirmados ----------
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_requerimiento(%L, 1, null)', :'e1')) is null,
  'pedir los mismos camiones que los confirmados se acepta');
select public.pedir_camiones(:'e1', :'t2', 1) as s1b \gset
select public.responder_solicitud(:'s1b', 1) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_requerimiento(%L, 1, null)', :'e1')) like 'Ya hay 2 camiones confirmados%',
  'no se baja el número de camiones por debajo de los 2 confirmados');
select public.guardar_requerimiento(:'e1', 2, '2027-03-05 18:00-04') \g /dev/null

select public.crear_mision_envio(:'e1', :'fab') as m1 \gset
select public.agregar_camion_solicitud(:'s1', :'c1', :'v1') as a1 \gset
select public.registrar_balanza(:'a1', 'TK-254', null, null, 29) \g /dev/null
reset role;
select public.aplicar_etapa(:'a1', 'cargado', 'chofer', now()) \g /dev/null
select public.aplicar_etapa(:'a1', 'en_ruta', 'chofer', now()) \g /dev/null
select pg_temp.verificar((select estado from public.programa_envios where id = :'e1') = 'en_curso', 'el envío 1 está en curso');
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reprogramar_envio(%L, %L::date, 20, %L)', :'e1', '2027-03-12', 'produccion'))
  like 'Ya salieron 29.00 t de este envío: no puede bajarlo a 20 t%',
  'en curso no baja de lo ya despachado');
select pg_temp.verificar(pg_temp.error_de(format('select public.reprogramar_envio(%L, %L::date, 30, %L)', :'e1', '2027-03-12', 'produccion')) is null,
  'en curso sí puede subir las toneladas');
select pg_temp.verificar((select tonelaje_objetivo from public.misiones where id = :'m1') = 30, 'la misión toma las toneladas nuevas');

-- ---------- A8: último tramo planificado ----------
select pg_temp.verificar(public.ultimo_tramo_envio(:'e1') = 1, 'sin transbordo, el último tramo es el 1');
select public.guardar_requerimiento(:'e2', 1, '2027-03-15 18:00-04') \g /dev/null
select public.pedir_camiones(:'e2', :'t1', 1, '2027-03-15 18:00-04', null, 'viaje', 'BOB', null, 1::smallint, :'alto') \g /dev/null
select pg_temp.verificar(public.ultimo_tramo_envio(:'e2') = 2,
  'con el tramo 1 hasta El Alto, el envío termina en el tramo 2 aunque aún no haya misión');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('set role anon; select public.ultimo_tramo_envio(%L)', :'e1')) like 'permission denied%',
  'anon no consulta el tramo directamente');
reset role;
select pg_temp.verificar(position('''tramos''' in (select prosrc from pg_proc where proname = 'seguimiento_pedido_publico')) > 0,
  'la página del cliente recibe el último tramo de cada envío');

-- ---------- B5: embarque de un envío cancelado ----------
select pg_temp.como(:'adm');
set role authenticated;
select public.cancelar_envio(:'e2', 'produccion', null) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_embarque(%L, %L::date)', :'e2', '2027-03-20')) like 'El envío está cancelado%',
  'no se registra el embarque de un envío cancelado');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_embarque(%L, %L::date)', :'e1', '2027-03-14')) is null,
  'el embarque de un envío vivo FOB se registra');
reset role;
