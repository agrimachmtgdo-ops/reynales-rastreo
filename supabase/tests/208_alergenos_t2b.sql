-- Control de producción · T2b: limpieza de alérgenos al cambiar de producto (hallazgo 6).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm208@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab208@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro208@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com208@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T2b actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset

insert into public.productos (nombre, tipo_material, se_planifica, vida_util_dias) values ('Base 208', 'terminado', true, 90) returning id as base \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, alergeno, vida_util_dias)
values ('Expeller de maní 208', 'terminado', 'EM', :'base', 'mani', 90) returning id as mani \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, vida_util_dias)
values ('Harina integral 208', 'terminado', 'HI', :'base', 90) returning id as harina \gset
insert into public.productos (nombre, tipo_material) values ('Soya 208', 'materia_prima') returning id as soya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_g', 'Línea 208 G', 99, true, :'base') returning id as lg \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-208', 'Silo 208', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'soya', 'S208-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 30000, :'silo') returning id as lote_s \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_s', 'recepcion', 30000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 208', '6402', true) as jefe \gset
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lg', :'pl', :'f_actual', :'jefe', '6402', '[]', true) ->> 'turno_id' as t \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 10000, 'silo_id', :'silo', 'clase', 'materia_prima'));
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'mani', 'presentacion', 'saco_50',
  'unidades', 20, 'jefe_id', :'jefe', 'pin', '6402')) ->> 'estado' as e_mani \gset
select (public.limpieza_alergeno_turno(:'t') -> 'pendiente') ->> 'alergeno' as pend \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '6402')) as bloq \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'mani', 'presentacion', 'saco_50',
  'unidades', 2, 'jefe_id', :'jefe', 'pin', '6402')) ->> 'estado' as e_mani2 \gset
reset role;
select pg_temp.verificar(:'e_mani' = 'ok' and :'pend' = 'mani', 'después de envasar maní, la línea queda con alérgeno pendiente');
select pg_temp.verificar(:'bloq'::jsonb ->> 'estado' = 'falta_limpieza' and :'bloq'::jsonb ->> 'desde' = 'Expeller de maní 208'
  and :'bloq'::jsonb ->> 'hasta' = 'Harina integral 208', 'pasar a un producto sin alérgeno se bloquea hasta la limpieza');
select pg_temp.verificar(:'e_mani2' = 'ok', 'seguir con el mismo alérgeno no se bloquea');
select pg_temp.verificar((select count(*) = 2 from public.eventos_turno where turno_id = :'t' and tipo = 'envasado'), 'el envasado bloqueado no se registró');

-- Limpieza
select array_to_json(array_agg(id order by orden))::text as pasos from public.pasos_limpieza_alergeno where activo \gset
select (array_agg(id order by orden))[1]::text as paso1 from public.pasos_limpieza_alergeno where activo \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_limpieza_alergeno('%s', '{"uid":"%s","pasos":["%s"],"kg_purga":25,"jefe_id":"%s","pin":"6402"}')$$,
  :'t', gen_random_uuid(), :'paso1', :'jefe')) like 'Marque todos los pasos%', 'sin todos los pasos no se registra');
select public.registrar_limpieza_alergeno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'pasos', :'pasos'::jsonb, 'kg_purga', 25,
  'jefe_id', :'jefe', 'pin', '1111')) ->> 'estado' as pin_mal \gset
select gen_random_uuid() as uid_l \gset
select public.registrar_limpieza_alergeno(:'t', jsonb_build_object('uid', :'uid_l', 'pasos', :'pasos'::jsonb, 'kg_purga', 25,
  'jefe_id', :'jefe', 'pin', '6402')) ->> 'estado' as lim \gset
select public.registrar_limpieza_alergeno(:'t', jsonb_build_object('uid', :'uid_l', 'pasos', :'pasos'::jsonb, 'kg_purga', 25,
  'jefe_id', :'jefe', 'pin', '6402')) ->> 'estado' as lim2 \gset
select (public.limpieza_alergeno_turno(:'t') ->> 'pendiente') is null as sin_pend \gset
reset role;
select pg_temp.verificar(:'pin_mal' = 'pin_incorrecto', 'la limpieza pide el PIN del jefe');
select pg_temp.verificar(:'lim' = 'ok' and :'lim2' = 'repetido', 'la limpieza se registra una vez (un envío repetido no duplica)');
select pg_temp.verificar(:'sin_pend'::boolean, 'después de la limpieza ya no hay alérgeno pendiente');
select pg_temp.verificar((select e.kg = 25 and e.destino = 'descarte' and m.nombre = 'Purga de alérgeno'
  from public.limpiezas_alergeno l join public.eventos_turno e on e.id = l.merma_evento_id join public.motivos_planta m on m.id = e.motivo_id
  where l.uid = :'uid_l'), 'la purga queda como merma «Purga de alérgeno» (descarte)');
select pg_temp.verificar((select jsonb_array_length(pasos) = 4 and sacos_retenidos = 10 and producto_desde_id = :'mani' from public.limpiezas_alergeno where uid = :'uid_l'),
  'la limpieza guarda los pasos del día, los sacos a retener y de qué producto venía');

-- Lote retenido: 6 + 6 sacos (el segundo registro completa los 10), luego lote normal.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '6402')) as r1 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '6402')) as r2 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 30, 'jefe_id', :'jefe', 'pin', '6402')) as r3 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'retenido')::boolean and (:'r2'::jsonb ->> 'retenido')::boolean and not (:'r3'::jsonb ->> 'retenido')::boolean,
  'los primeros sacos van al lote retenido y después al lote normal');
select pg_temp.verificar(:'r1'::jsonb ->> 'codigo' = :'r2'::jsonb ->> 'codigo' and :'r1'::jsonb ->> 'codigo' <> :'r3'::jsonb ->> 'codigo',
  'el lote retenido es aparte del lote normal');
select pg_temp.verificar((select estado = 'retenido' and unidades_producidas = 12 and kg_producidos = 600 from public.lotes_producidos where codigo = :'r1'::jsonb ->> 'codigo'),
  'el lote retenido queda «retenido» con sus 12 sacos');
select pg_temp.verificar((select count(*) = 1 from public.cambios_estado_lote c join public.lotes_producidos l on l.id = c.lote_id
  where l.codigo = :'r1'::jsonb ->> 'codigo' and c.estado_nuevo = 'retenido'), 'la retención queda en el historial del lote');
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where codigo = :'r3'::jsonb ->> 'codigo'), 'el lote normal sigue en análisis');
select pg_temp.verificar((select completa and unidades_retenidas = 12 from public.limpiezas_alergeno where uid = :'uid_l'), 'la limpieza queda completa');

-- Catálogos: pasos y sacos
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_paso_limpieza(null, 'Lavar con agua', null)$$) like 'Solo producción o el administrador%', 'comercial no edita los pasos');
select pg_temp.verificar(pg_temp.error_de('insert into public.pasos_limpieza_alergeno (texto) values (''x x x'')') is not null, 'nadie escribe la tabla de pasos directamente');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select public.guardar_paso_limpieza(null, 'Revisar el detector de metales', null) as paso5 \gset
select public.guardar_sacos_retenidos(:'lg', 0);
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_sacos_retenidos('%s', 500)$$, :'lg')) like 'Los sacos retenidos van%', 'los sacos retenidos tienen un tope');
reset role;
select pg_temp.verificar((select orden = 5 from public.pasos_limpieza_alergeno where id = :'paso5'), 'producción agrega un paso al final');
select pg_temp.verificar((select sacos_retenidos_alergeno = 0 from public.lineas_planta where id = :'lg'), 'producción cambia los sacos retenidos de la línea');

-- Con 0 sacos retenidos, después de la limpieza se envasa directo al lote normal.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'mani', 'presentacion', 'saco_50',
  'unidades', 2, 'jefe_id', :'jefe', 'pin', '6402'));
select array_to_json(array_agg(id order by orden))::text as pasos2 from public.pasos_limpieza_alergeno where activo \gset
select public.registrar_limpieza_alergeno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'pasos', :'pasos2'::jsonb, 'kg_purga', 0,
  'jefe_id', :'jefe', 'pin', '6402')) ->> 'estado' as lim3 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 4, 'jefe_id', :'jefe', 'pin', '6402')) ->> 'retenido' as r4 \gset
reset role;
select pg_temp.verificar(:'lim3' = 'ok' and :'r4' = 'false', 'con 0 sacos retenidos no se crea lote retenido');
select pg_temp.verificar((select merma_evento_id is null from public.limpiezas_alergeno where turno_id = :'t' order by registrado_en desc limit 1), 'sin purga no se anota merma');

select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_limpieza_alergeno(uuid, jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.limpieza_alergeno_turno(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.alergeno_pendiente_linea(uuid)', 'execute'), 'anon no entra; el cálculo interno no se llama directo');

create table public._prueba_t2b as select :'t'::uuid as turno;
