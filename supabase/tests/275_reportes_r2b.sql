-- Reportes R2b · causa con responsable, OTIF bruto/controlable y punto de medición (plan R2, 2026-12-09).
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
-- true si la llamada falla con un mensaje que contiene el texto.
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
alter table public.programa_envios disable trigger user;

select id as admin from public.usuarios where 'administrador' = any(perfiles) and activo limit 1 \gset
select id as destino from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1 \gset
select a.transportista_id as t1 from public.asignaciones a limit 1 \gset
insert into public.clientes (razon_social, pais) values ('QA R2b', 'BO') returning id as cli \gset

create function pg_temp.mision(p_envio uuid) returns uuid language sql as $$
  insert into public.misiones (cliente_id, origen_id, destino_id, tonelaje_objetivo, entrega_comprometida, envio_id, etapa)
  select (select id from public.clientes where razon_social = 'QA R2b'),
         (select id from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1),
         (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1), 29,
         '2030-05-30 23:59-04', p_envio, 'entregado'
  returning id $$;
create function pg_temp.camion(p_mision uuid, p_tn numeric, p_tramo int default 1) returns uuid language sql as $$
  insert into public.asignaciones (mision_id, transportista_id, vehiculo_id, conductor_id, tramo, etapa, toneladas_cargadas)
  select p_mision, a.transportista_id, a.vehiculo_id, a.conductor_id, p_tramo, 'entregado', p_tn from public.asignaciones a limit 1
  returning id $$;
create function pg_temp.evento(p_asig uuid, p_etapa text, p_hora timestamptz) returns void language sql as $$
  insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values (p_asig, 'cambio_etapa', p_etapa::public.etapa_envio, p_hora, 'chofer') $$;
create function pg_temp.pedido(p_incoterm text default 'CPT') returns uuid language sql as $$
  insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
  select (select id from public.clientes where razon_social = 'QA R2b'),
         'Torta de soya', (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1),
         p_incoterm, 'entrega', 'en_ejecucion', 290, '2030-05-30'
  returning id $$;
create function pg_temp.envio(p_pedido uuid, p_numero int, p_tn numeric, p_fecha date) returns uuid language sql as $$
  insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
  values (p_pedido, p_numero, p_tn, p_fecha, p_fecha, 'cumplido') returning id $$;
create function pg_temp.envio_de(p_envio uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.reporte_cumplimiento('2030-05-01', '2030-05-31') -> 'envios') x
   where x ->> 'envio_id' = p_envio::text $$;

-- ---------------------------------------------------------------- Escenarios
-- A: 145 t pasan a un envío posterior por «transporte» → incompleto; causa sugerida = transportista (ausencia).
select pg_temp.pedido() as ped_a \gset
select pg_temp.envio(:'ped_a', 1, 29, '2030-05-05') as e_a \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso)
values (:'e_a', 'reprogramado', '2030-05-05', '2030-05-05', 145, 29, 'transporte', false);
select pg_temp.mision(:'e_a') as m_a \gset
select pg_temp.camion(:'m_a', 29) as x_a \gset
select pg_temp.evento(:'x_a', 'en_ruta', '2030-05-04 08:00-04');
select pg_temp.evento(:'x_a', 'entregado', '2030-05-05 10:00-04');

-- B: llegó 2 días tarde, sin causa anotada (no hay sugerencia).
select pg_temp.pedido() as ped_b \gset
select pg_temp.envio(:'ped_b', 1, 29, '2030-05-06') as e_b \gset
select pg_temp.mision(:'e_b') as m_b \gset
select pg_temp.camion(:'m_b', 29) as x_b \gset
select pg_temp.evento(:'x_b', 'en_ruta', '2030-05-06 08:00-04');
select pg_temp.evento(:'x_b', 'entregado', '2030-05-08 10:00-04');

-- C: con transbordo; llegó a El Alto el 14, al destino el 18; comprometido el 15.
select pg_temp.pedido('FCA') as ped_c \gset
select pg_temp.envio(:'ped_c', 1, 29, '2030-05-15') as e_c \gset
select pg_temp.mision(:'e_c') as m_c \gset
insert into public.tramos (mision_id, numero, transportista_id) values (:'m_c', 2, :'t1');
select pg_temp.camion(:'m_c', 29, 1) as x_c1 \gset
select pg_temp.camion(:'m_c', 29, 2) as x_c2 \gset
update public.asignaciones set llegada_transbordo = '2030-05-14 16:00-04' where id = :'x_c1';
select pg_temp.evento(:'x_c1', 'en_ruta', '2030-05-12 08:00-04');
select pg_temp.evento(:'x_c2', 'en_ruta', '2030-05-16 08:00-04');
select pg_temp.evento(:'x_c2', 'entregado', '2030-05-18 10:00-04');

select set_config('request.jwt.claims', json_build_object('sub', :'admin', 'role', 'authenticated')::text, true) \g /dev/null

select pg_temp.verificar((pg_temp.envio_de(:'e_a') ->> 'completo')::boolean = false
                         and pg_temp.envio_de(:'e_a') ->> 'sugerida' = 'transportista_ausencia'
                         and pg_temp.envio_de(:'e_a') ->> 'sugerida_motivo' = 'anotada'
                         and pg_temp.envio_de(:'e_a') -> 'falla' = 'null'::jsonb,
  'Sugerencia: «transporte» anotado al mover toneladas sugiere transportista (ausencia); sin causa confirmada');
select pg_temp.verificar(pg_temp.envio_de(:'e_b') ->> 'sugerida' is null and (pg_temp.envio_de(:'e_b') ->> 'a_tiempo')::boolean = false,
  'Sin datos no se inventa una causa');

-- ---------------------------------------------------------------- Confirmar causa
select pg_temp.verificar(pg_temp.falla(format('select public.confirmar_causa_falla(%L, %L, null, null, %L)', :'e_a', 'fabrica', 'transportista_ausencia'), 'Escriba una nota'),
  'Cambiar la causa sugerida exige nota');
select pg_temp.verificar(pg_temp.falla(format('select public.confirmar_causa_falla(%L, %L, null, null, %L)', :'e_a', 'transportista_ausencia', 'transportista_ausencia'), 'transportista responsable'),
  'Causa del transportista exige el transportista');
select pg_temp.verificar(pg_temp.falla(format('select public.confirmar_causa_falla(%L, %L, %L)', :'e_b', 'cliente', :'t1'), 'solo se indica'),
  'El transportista no se indica en causas que no son suyas');
select pg_temp.verificar(pg_temp.falla(format('select public.confirmar_causa_falla(%L, %L)', :'e_b', 'inventada'), 'Elija una causa'),
  'Solo causas de la lista');
select public.confirmar_causa_falla(:'e_a', 'transportista_ausencia', :'t1', null, 'transportista_ausencia');
select pg_temp.verificar(pg_temp.envio_de(:'e_a') -> 'falla' ->> 'responsable' = 'transportista'
                         and pg_temp.envio_de(:'e_a') -> 'falla' ->> 'exclusion' = 'no_aplica'
                         and pg_temp.envio_de(:'e_a') -> 'falla' ->> 'transportista_id' = :'t1',
  'Causa propia confirmada: responsable transportista, no se excluye');
select public.confirmar_causa_falla(:'e_b', 'bloqueo', null, 'Bloqueo en la carretera, 26 h detenido', null);
select pg_temp.verificar(pg_temp.envio_de(:'e_b') -> 'falla' ->> 'exclusion' = 'pendiente'
                         and (pg_temp.envio_de(:'e_b') -> 'falla' ->> 'ajena')::boolean,
  'Causa ajena confirmada queda pendiente de gerencia');

-- ---------------------------------------------------------------- Validar exclusión
select pg_temp.verificar(pg_temp.falla(format('select public.validar_exclusion(%L, false, null)', :'e_b'), 'por qué'),
  'Rechazar una exclusión exige nota');
select pg_temp.verificar(pg_temp.falla(format('select public.validar_exclusion(%L, true)', :'e_a'), 'ya fue resuelta'),
  'Una causa propia no se valida como exclusión');
select public.validar_exclusion(:'e_b', true, null);
select pg_temp.verificar(pg_temp.envio_de(:'e_b') -> 'falla' ->> 'exclusion' = 'validada'
                         and pg_temp.envio_de(:'e_b') -> 'falla' ->> 'validado_en' is not null,
  'Gerencia valida: la falla sale del OTIF controlable');
select pg_temp.verificar(pg_temp.falla(format('select public.reabrir_exclusion(%L, %L)', :'e_b', 'x'), 'motivo'),
  'Reabrir exige motivo');
select public.reabrir_exclusion(:'e_b', 'Se revisó el GPS: no hubo bloqueo');
select pg_temp.verificar(pg_temp.envio_de(:'e_b') -> 'falla' ->> 'exclusion' = 'pendiente'
                         and jsonb_array_length(public.historial_causa_falla(:'e_b')) = 3,
  'Reabrir vuelve a pendiente y queda en el historial (confirmada, validada, reabierta)');
select public.validar_exclusion(:'e_b', false, 'El camión salió tarde de fábrica');
select pg_temp.verificar(pg_temp.envio_de(:'e_b') -> 'falla' ->> 'exclusion' = 'rechazada',
  'Gerencia rechaza: la falla queda como propia');
select public.confirmar_causa_falla(:'e_b', 'fabrica', null, 'Salió tarde de fábrica', null);
select pg_temp.verificar(pg_temp.envio_de(:'e_b') -> 'falla' ->> 'exclusion' = 'no_aplica'
                         and pg_temp.envio_de(:'e_b') -> 'falla' ->> 'validado_en' is null,
  'Cambiar la causa borra la validación anterior');

-- ---------------------------------------------------------------- Punto de medición
select pg_temp.verificar(public.punto_sugerido('EXW', 'destino') = 'fabrica' and public.punto_sugerido('FCA', 'destino') = 'el_alto'
                         and public.punto_sugerido('CPT', 'frontera') = 'frontera' and public.punto_sugerido('FOB', 'destino') = 'puerto'
                         and public.punto_sugerido('DAP', 'destino') = 'bodega',
  'Punto sugerido según Incoterm y destino');
select pg_temp.verificar(pg_temp.envio_de(:'e_c') ->> 'fecha_real' = '2030-05-18' and (pg_temp.envio_de(:'e_c') ->> 'a_tiempo')::boolean = false
                         and pg_temp.envio_de(:'e_c') ->> 'punto' is null and not (pg_temp.envio_de(:'e_c') ->> 'punto_confirmado')::boolean,
  'Sin punto confirmado se mide como antes (entrega en destino, tarde)');
select public.fijar_punto_medicion(:'ped_c', 'el_alto', null);
select pg_temp.verificar(pg_temp.envio_de(:'e_c') ->> 'fecha_real' = '2030-05-14' and (pg_temp.envio_de(:'e_c') ->> 'a_tiempo')::boolean
                         and (pg_temp.envio_de(:'e_c') ->> 'punto_confirmado')::boolean,
  'FCA El Alto: se mide la llegada al transbordo (a tiempo)');
select pg_temp.verificar(pg_temp.falla(format('select public.fijar_punto_medicion(%L, %L, null)', :'ped_c', 'bodega'), 'motivo'),
  'Cambiar un punto ya fijado exige motivo');
select pg_temp.verificar(pg_temp.falla(format('select public.fijar_punto_medicion(%L, %L, null)', :'ped_a', 'fabrica'), 'motivo'),
  'Apartarse del punto sugerido exige motivo');
select public.fijar_punto_medicion(:'ped_a', 'fabrica', 'El contrato mide la carga en fábrica');
select pg_temp.verificar((select hito = 'carga' and punto_medicion = 'fabrica' from public.pedidos where id = :'ped_a')
                         and (select count(*) = 1 from public.cambios_punto_medicion where pedido_id = :'ped_a'),
  'Punto «fábrica» pasa el hito a «carga» y queda en el historial');
select pg_temp.verificar(pg_temp.envio_de(:'e_a') ->> 'fecha_real' = '2030-05-04',
  'Punto «fábrica»: se mide la salida de fábrica');

-- ---------------------------------------------------------------- Permisos
select set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true) \g /dev/null
select pg_temp.verificar(pg_temp.falla(format('select public.confirmar_causa_falla(%L, %L, null, %L)', :'e_a', 'cliente', 'Prueba sin permiso'), 'Solo logística'),
  'Sin perfil no se confirma una causa');
select pg_temp.verificar(pg_temp.falla(format('select public.validar_exclusion(%L, true)', :'e_b'), 'Solo gerencia'),
  'Sin perfil no se valida una exclusión');
select pg_temp.verificar(not has_function_privilege('anon', 'public.confirmar_causa_falla(uuid,text,uuid,text,text)', 'execute')
                         and not has_function_privilege('anon', 'public.fijar_punto_medicion(uuid,text,text)', 'execute')
                         and has_function_privilege('authenticated', 'public.validar_exclusion(uuid,boolean,text)', 'execute')
                         and not has_table_privilege('authenticated', 'public.causas_falla', 'select')
                         and not has_table_privilege('anon', 'public.cambios_punto_medicion', 'select'),
  'Permisos: funciones solo con sesión; las tablas nuevas solo por las funciones');

rollback;
\o
