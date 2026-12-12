-- Reportes R3a · responsable de la novedad, llegada estimada al transbordo y costo por tramo (plan R3, 2026-12-09).
-- Escenarios fijos en mayo de 2030, dentro de BEGIN … ROLLBACK (no deja datos).
\set ON_ERROR_STOP 1
\set QUIET on
\pset tuples_only on
\pset format unaligned
\o /dev/null
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.falla(p_sql text, p_texto text) returns boolean language plpgsql as $$
begin
  execute p_sql;
  return false;
exception when others then
  return position(p_texto in sqlerrm) > 0;
end $$;

alter table public.misiones disable trigger user;
alter table public.asignaciones disable trigger user;
alter table public.tramos disable trigger user;
alter table public.pruebas_entrega disable trigger user;
alter table public.recepciones_transbordo disable trigger user;
alter table public.eventos disable trigger user;

select id as admin from public.usuarios where 'administrador' = any(perfiles) and activo limit 1 \gset
select id as fabrica from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1 \gset
select id as destino from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1 \gset
select id as transbordo from public.ubicaciones
 where punto is not null and pais = 'BO' and id not in (:'fabrica', :'destino') and tipo <> 'fabrica' limit 1 \gset
insert into public.clientes (razon_social, pais) values ('QA R3a', 'BO') returning id as cli \gset

create function pg_temp.mision(p_etapa text default 'entregado') returns uuid language sql as $$
  insert into public.misiones (cliente_id, origen_id, destino_id, tonelaje_objetivo, entrega_comprometida, fuera_programa_motivo, etapa)
  select (select id from public.clientes where razon_social = 'QA R3a'),
         (select id from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1),
         (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1), 29,
         '2030-05-30 23:59-04', 'Prueba R3a', p_etapa::public.etapa_envio
  returning id $$;
create function pg_temp.camion(p_mision uuid, p_tramo int, p_etapa text default 'entregado') returns uuid language sql as $$
  insert into public.asignaciones (mision_id, transportista_id, vehiculo_id, conductor_id, tramo, etapa, toneladas_cargadas)
  select p_mision, a.transportista_id, a.vehiculo_id, a.conductor_id, p_tramo, p_etapa::public.etapa_envio, 29 from public.asignaciones a limit 1
  returning id $$;

-- ---------------------------------------------------------------- 1. Sugerencia
select pg_temp.verificar(public.responsable_sugerido_novedad('sin_novedad', 29000, 29000, 'roto') = 'transportista',
  'Precinto roto: responde el transportista');
select pg_temp.verificar(public.responsable_sugerido_novedad('sin_novedad', 29000, 29000, 'no_coincide') = 'transportista',
  'Precinto que no coincide: responde el transportista');
select pg_temp.verificar(public.responsable_sugerido_novedad('dano', 29000, 29000, 'intacto') = 'transportista',
  'Daño: responde el transportista');
select pg_temp.verificar(public.responsable_sugerido_novedad('humedad', 29000, 29000, 'intacto') = 'fabrica',
  'Humedad: responde la fábrica');
select pg_temp.verificar(public.responsable_sugerido_novedad('sin_novedad', 29000, 28500, null) = 'transportista',
  'Faltante de 1,7 % (sobre la tolerancia de 0,5 %): responde el transportista aunque no marcaron novedad');
select pg_temp.verificar(public.responsable_sugerido_novedad('sin_novedad', 29000, 28950, 'intacto') is null,
  'Faltante de 0,17 % (dentro de la tolerancia) sin novedad: no hay novedad');
select pg_temp.verificar(public.responsable_sugerido_novedad('faltante', 29000, 28950, 'intacto') = 'por_determinar',
  'Faltante marcado dentro de la tolerancia: por determinar');
select pg_temp.verificar(public.responsable_sugerido_novedad('otra', 29000, 29000, null) = 'por_determinar',
  'Otra novedad: por determinar');

-- ---------------------------------------------------------------- 2. Prueba de entrega con humedad
select pg_temp.mision() as m1 \gset
select pg_temp.camion(:'m1', 1) as a1 \gset
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, kg_despachados, novedad, origen, registrada_en)
values (:'a1', 'QA Cliente', 29000, 29000, 'humedad', 'logistica', '2030-05-10 12:00-04');
-- Sin novedad: no aparece.
select pg_temp.mision() as m2 \gset
select pg_temp.camion(:'m2', 1) as a2 \gset
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, kg_despachados, novedad, origen, registrada_en)
values (:'a2', 'QA Cliente', 29000, 29000, 'sin_novedad', 'logistica', '2030-05-10 12:00-04');

select set_config('request.jwt.claims', json_build_object('sub', :'admin', 'role', 'authenticated')::text, true) \g /dev/null
create function pg_temp.nov(p_asig uuid, p_origen text default 'entrega') returns jsonb language sql as $$
  select x from jsonb_array_elements(public.novedades_entrega('2030-05-01', '2030-05-31')) x
   where x ->> 'asignacion_id' = p_asig::text and x ->> 'origen' = p_origen $$;

select pg_temp.verificar(pg_temp.nov(:'a1') ->> 'sugerido' = 'fabrica' and pg_temp.nov(:'a1') ->> 'cuenta' = 'fabrica'
                         and pg_temp.nov(:'a1') ->> 'responsable' is null,
  'Novedad sin confirmar: se lista con la sugerencia (fábrica) y cuenta la sugerencia');
select pg_temp.verificar(pg_temp.nov(:'a2') is null, 'Una entrega sin novedad no se lista');

select pg_temp.verificar(pg_temp.falla(format('select public.fijar_responsable_novedad(%L, %L, %L)', 'entrega', :'a1', 'transportista'), 'Escriba el motivo'),
  'Cambiar la sugerencia sin motivo no se acepta');
select public.fijar_responsable_novedad('entrega', :'a1', 'transportista', 'El camión llegó con la lona rota');
select pg_temp.verificar(pg_temp.nov(:'a1') ->> 'responsable' = 'transportista' and pg_temp.nov(:'a1') ->> 'cuenta' = 'transportista'
                         and pg_temp.nov(:'a1') ->> 'motivo' = 'El camión llegó con la lona rota',
  'Con motivo, cuenta el responsable confirmado (transportista)');
select public.fijar_responsable_novedad('entrega', :'a1', 'fabrica');
select pg_temp.verificar((select count(*) from public.cambios_responsable_novedad where asignacion_id = :'a1') = 2
                         and (select anterior from public.cambios_responsable_novedad where asignacion_id = :'a1' order by id desc limit 1) = 'transportista',
  'Volver a la sugerencia no pide motivo y el historial guarda los dos cambios');
select pg_temp.verificar(pg_temp.falla(format('select public.fijar_responsable_novedad(%L, %L, %L)', 'transbordo', :'a2', 'fabrica'), 'no tiene recepción'),
  'Sin recepción en el transbordo no se fija responsable de transbordo');
select pg_temp.verificar(pg_temp.falla(format('select public.fijar_responsable_novedad(%L, %L, %L)', 'entrega', :'a1', 'aduana'), 'Elija quién responde'),
  'Solo transportista, fábrica, cliente o por determinar');

-- ---------------------------------------------------------------- 3. Recepción en el transbordo con precinto roto
select pg_temp.mision() as m3 \gset
insert into public.tramos (mision_id, numero, transportista_id, ubicacion_id)
select :'m3', 2, a.transportista_id, :'transbordo' from public.asignaciones a limit 1;
select pg_temp.camion(:'m3', 1) as a3 \gset
select pg_temp.camion(:'m3', 2) as a4 \gset
insert into public.recepciones_transbordo (asignacion_id, kg_recibidos, kg_esperados, novedad, fotos, precinto_estado, registrada_en)
values (:'a3', 29000, 29000, 'sin_novedad', array['qa.jpg'], 'roto', '2030-05-11 09:00-04');
select pg_temp.verificar(pg_temp.nov(:'a3', 'transbordo') ->> 'sugerido' = 'transportista' and (pg_temp.nov(:'a3', 'transbordo') ->> 'tramo')::int = 1,
  'Recepción en el transbordo con precinto roto: se lista, tramo 1, sugerido transportista');

-- ---------------------------------------------------------------- 4. Costo por la ruta del tramo (LOG-R7)
insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values
  (:'a3', 'cambio_etapa', 'en_ruta', '2030-05-09 08:00-04', 'chofer'),
  (:'a4', 'cambio_etapa', 'en_ruta', '2030-05-11 12:00-04', 'chofer');
create function pg_temp.viaje(p_asig uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.viajes_costos('2030-05-01', '2030-05-31') -> 'viajes') x
   where x ->> 'asignacion_id' = p_asig::text $$;
select pg_temp.verificar(pg_temp.viaje(:'a3') ->> 'tramo_origen_id' = :'fabrica' and pg_temp.viaje(:'a3') ->> 'tramo_destino_id' = :'transbordo'
                         and pg_temp.viaje(:'a3') ? 'distancia_km',
  'Tramo 1 con transbordo: su ruta es fábrica → transbordo (no el destino de la misión)');
select pg_temp.verificar(pg_temp.viaje(:'a4') ->> 'tramo_origen_id' = :'transbordo' and pg_temp.viaje(:'a4') ->> 'tramo_destino_id' = :'destino',
  'Tramo 2: su ruta es transbordo → destino');

-- ---------------------------------------------------------------- 5. Llegada estimada al transbordo
alter table public.asignaciones enable trigger asignaciones_eta_al_salir;
select pg_temp.mision('cargado') as m5 \gset
insert into public.tramos (mision_id, numero, transportista_id, ubicacion_id)
select :'m5', 2, a.transportista_id, :'transbordo' from public.asignaciones a limit 1;
select pg_temp.camion(:'m5', 1, 'cargado') as z1 \gset
select pg_temp.camion(:'m5', 2, 'cargado') as z2 \gset
update public.asignaciones set etapa = 'en_ruta' where id in (:'z1', :'z2');
select pg_temp.verificar((select eta_hasta is not null and eta_desde <= eta_hasta from public.asignaciones where id = :'z1'),
  'El camión del tramo 1 con transbordo recibe su llegada estimada al transbordo');
select pg_temp.verificar((select eta_hasta is not null from public.asignaciones where id = :'z2'),
  'El camión del último tramo sigue recibiendo su llegada estimada al destino');
select pg_temp.verificar((select a.eta_hasta from public.asignaciones a where a.id = :'z1') = (select r.eta_hasta from public.eta_al_salir(:'z1', now()) r),
  'La estimación del tramo 1 es la de fábrica → transbordo');
-- Transbordo sin lugar conocido: no se estima (no impide el cambio de etapa).
select pg_temp.mision('cargado') as m6 \gset
insert into public.tramos (mision_id, numero, transportista_id)
select :'m6', 2, a.transportista_id from public.asignaciones a limit 1;
select pg_temp.camion(:'m6', 1, 'cargado') as z3 \gset
update public.asignaciones set etapa = 'en_ruta' where id = :'z3';
select pg_temp.verificar((select etapa = 'en_ruta' and eta_hasta is null from public.asignaciones where id = :'z3'),
  'Transbordo sin lugar: el camión sale sin estimación');

-- ---------------------------------------------------------------- 6. Permisos
select set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true) \g /dev/null
select pg_temp.verificar(pg_temp.falla(format('select public.fijar_responsable_novedad(%L, %L, %L)', 'entrega', :'a1', 'fabrica'), 'Solo logística'),
  'Sin perfil no se fija el responsable');
select pg_temp.verificar(pg_temp.falla('select public.novedades_entrega(''2030-05-01'', ''2030-05-31'')', 'Solo logística'),
  'Sin perfil no se ven las novedades');
select pg_temp.verificar(not has_function_privilege('anon', 'public.fijar_responsable_novedad(text,uuid,text,text)', 'execute')
                         and not has_function_privilege('anon', 'public.novedades_entrega(date,date)', 'execute')
                         and has_function_privilege('authenticated', 'public.viajes_costos(date,date,uuid,text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.eta_al_salir(uuid,timestamptz)', 'execute')
                         and not has_table_privilege('authenticated', 'public.responsables_novedad', 'insert')
                         and not has_table_privilege('anon', 'public.cambios_responsable_novedad', 'select'),
  'Permisos: funciones solo con sesión; las tablas nuevas se escriben solo por la función');

rollback;
\o
