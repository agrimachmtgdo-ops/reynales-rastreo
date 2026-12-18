-- Auditoría del módulo de producción (17-dic) · Fase 2: «el silo quedó vacío» al envasar cierra el lote del silo con lo
-- contado (solo quien envasó, en 15 minutos, si es el último envasado del silo) y el rendimiento de la línea se guarda
-- desde Catálogos › Planta › Líneas.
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
  return '';
exception when others then return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;
grant execute on function pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm536@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab536@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select coalesce((select activo from public.controles_produccion where clave = 'envasado_ajuste_controlado'), false) as ctl_antes \gset
update public.controles_produccion set activo = false where clave = 'envasado_ajuste_controlado';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 536', 'terminado', 'HV', true, 90, 970) returning id as prod \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 536', '5361', true) as jefe \gset
reset role;

insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_auditoria_fase_dos', 'Harina 536', 536, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 536', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('AFD-01', 'Harina 536 uno', 100000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('AFD-02', 'Harina 536 dos', 100000, :'prod', :'lin') returning id as yb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HV-536-A', current_date - 2, 'granel', 'liberado', 'inventario_inicial', 'terminado', 12000, :'ya') returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'inventario_inicial', 12000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HV-536-B', current_date - 2, 'granel', 'liberado', 'inventario_inicial', 'terminado', 12000, :'yb') returning id as lb \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lb', 'inventario_inicial', 12000);

create function pg_temp.envasar(p_uid uuid, p_silo uuid, p_prod uuid, p_jefe uuid, p_sacos integer) returns jsonb language plpgsql as $$
begin
  return public.envasar_desde_silo(jsonb_build_object('uid', p_uid, 'silo_id', p_silo, 'producto_id', p_prod,
           'presentacion', 'saco_50', 'unidades', p_sacos, 'jefe_id', p_jefe, 'pin', '5361', 'nave', 'Nave 536',
           'envasado_en', now()));
end $$;
grant execute on function pg_temp.envasar(uuid, uuid, uuid, uuid, integer) to authenticated;

-- 0. Permisos: el cierre interno no se ejecuta desde afuera; anon no cierra lotes ni guarda rendimientos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cierre_lote_silo_interno(uuid,text)', 'execute')
                         and not has_function_privilege('anon', 'public.cierre_lote_silo_interno(uuid,text)', 'execute'),
  'el cierre interno no lo ejecuta nadie desde afuera');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cerrar_lote_al_envasar(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.guardar_rendimiento_linea(uuid,numeric)', 'execute')
                         and not has_function_privilege('anon', 'public.registrar_cierre_lote_silo(uuid,text)', 'execute'),
  'anon no cierra lotes ni guarda rendimientos');

-- 1. Planta envasa 230 sacos (11.500 kg) de AFD-01; el sistema tenía 12.000 kg.
select gen_random_uuid() as u1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'u1', :'ya', :'prod', :'jefe', 230) ->> 'estado' as e1 \gset
reset role;
select pg_temp.verificar(:'e1' = 'ok' and public.saldo_silo(:'ya') = 500, 'envasado de 230 sacos: el sistema muestra 500 kg en AFD-01');

-- 2. Otra persona no marca el silo vacío por el envasado de planta; la planta sigue sin cerrar lotes en Silos.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_lote_al_envasar(%L)', :'u1')) like 'Solo quien registró el envasado%',
  'solo quien registró el envasado marca que el silo quedó vacío');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_lote_silo(%L, %L)', :'ya', 'Silo vacío')) like 'Solo producción o el administrador%',
  'el cierre de lote en Producción › Silos sigue siendo de producción o el administrador');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_lote_al_envasar(%L)', gen_random_uuid())) = 'El envasado no existe.',
  'un envasado que no existe no cierra nada');

-- 3. Quien envasó marca «el silo quedó vacío»: el lote se cierra con lo contado y los 500 kg quedan como diferencia.
select public.cerrar_lote_al_envasar(:'u1') as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'diferencia_kg')::numeric = -500 and (:'r1'::jsonb ->> 'silo') = 'AFD-01'
                         and public.saldo_silo(:'ya') = 0,
  'silo vacío: el lote de AFD-01 queda en 0 y la diferencia es −500 kg');
select pg_temp.verificar((select motivo from public.cierres_lote_silo where id = (:'r1'::jsonb ->> 'cierre_id')::uuid)
                         = 'Silo vacío al envasar 230 sacos (11.500 kg contados)',
  'el cierre de lote anota los sacos contados');
select pg_temp.verificar((select estado = 'aprobado' and kg_contado = 0 from public.conteos_silo
                           where silo_id = :'ya' and semana = public.lunes_de((now() at time zone 'America/La_Paz')::date)),
  'el conteo de la semana queda aprobado en 0, como en el cierre de lote de Silos');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_lote_al_envasar(%L)', :'u1')) like 'El cierre de lote de AFD-01 ya se registró%',
  'el mismo cierre no se registra dos veces');
reset role;

-- 4. Si hubo otro envasado del silo después, o pasaron más de 15 minutos, se cierra en Producción › Silos.
select gen_random_uuid() as u2 \gset
select gen_random_uuid() as u3 \gset
set role authenticated;
select pg_temp.envasar(:'u2', :'yb', :'prod', :'jefe', 100) ->> 'estado' as e2 \gset
select pg_temp.envasar(:'u3', :'yb', :'prod', :'jefe', 100) ->> 'estado' as e3 \gset
reset role;
update public.envasados_silo set registrado_en = registrado_en - interval '1 second' where uid = :'u2';
select pg_temp.verificar(:'e2' = 'ok' and :'e3' = 'ok' and public.saldo_silo(:'yb') = 2000, 'dos envasados de AFD-02: quedan 2.000 kg');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_lote_al_envasar(%L)', :'u2')) like 'Hubo otro envasado de ese silo después%',
  'el primer envasado no cierra el lote si hubo otro después');
reset role;
update public.envasados_silo set registrado_en = now() - interval '20 minutes' where uid = :'u3';
update public.envasados_silo set registrado_en = now() - interval '21 minutes' where uid = :'u2';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_lote_al_envasar(%L)', :'u3')) like 'Pasaron más de 15 minutos%',
  'pasados 15 minutos el lote se cierra en Producción › Silos');
reset role;
select pg_temp.verificar(public.saldo_silo(:'yb') = 2000, 'AFD-02 no se tocó');

-- 5. Producción o el administrador siguen cerrando el lote en Silos (ahora por el cierre interno).
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_lote_silo(:'yb', 'Silo vacío, prueba 536') as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'diferencia_kg')::numeric = -2000 and public.saldo_silo(:'yb') = 0,
  'el cierre de lote desde Silos funciona igual que antes');

-- 6. Rendimiento de la línea desde Catálogos › Planta › Líneas.
set role authenticated;
select public.guardar_rendimiento_linea(:'lin', 98);
reset role;
select pg_temp.verificar((select rendimiento_plan_pct from public.lineas_planta where id = :'lin') = 98, 'el administrador guarda 98 %');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rendimiento_linea(%L, 101)', :'lin')) = 'El rendimiento va de 1 a 100 %.',
  'más de 100 % no se guarda');
reset role;
update public.lineas_planta set rechazo_pct = 2 where id = :'lin';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rendimiento_linea(%L, 99)', :'lin')) like 'Rendimiento más rechazo (2.00 %) no pueden pasar 100 %%',
  'rendimiento más rechazo no pasan 100 %');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rendimiento_linea(%L, null)', :'lin')) like 'La línea tiene 2.00 % de rechazo%',
  'con rechazo el rendimiento no queda vacío');
select public.guardar_rendimiento_linea(:'lin', 97.5);
reset role;
select pg_temp.verificar((select rendimiento_plan_pct from public.lineas_planta where id = :'lin') = 97.5, 'se guarda 97,5 %');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_rendimiento_linea(%L, 90)', :'lin')) like 'Solo producción, gerencia o el administrador%',
  'la tableta de planta no cambia el rendimiento');
reset role;

update public.controles_produccion set activo = :'ctl_antes'::boolean where clave = 'envasado_ajuste_controlado';
\echo 'ok - 536 auditoría de producción fase 2'
