-- Control de producción · R2: balance y parte diario por tipo de producto.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

insert into auth.users (email) values ('pro172@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as leche from public.lineas_planta where codigo = 'leche' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 172', 'x') returning id as jefe \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya hilum 172', 'SH-172', 'materia_prima', 'SHB') returning id as sh \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya industria 172', 'SI-172', 'materia_prima', 'SIB') returning id as si \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SL-172A', 'Hilum 172', 'silo', :'sh') returning id as silo_sh \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SL-172B', 'Industria 172', 'silo', :'si') returning id as silo_si \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Hilum solo para leche; industria sin líneas (cualquiera).
select public.guardar_descuentos_recepcion(:'sh', jsonb_build_object('lineas', jsonb_build_array(:'leche')));
select public.guardar_proveedor(null, '{"codigo":"PR-172","nombre":"Productor 172"}', array[:'t_soya']::uuid[]) as prov \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'sh', 'silo_id', :'silo_sh',
  'placa', '1720-AAA', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 12, 'impurezas_pct', 1)) as r1 \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'si', 'silo_id', :'silo_si',
  'placa', '1720-BBB', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 14, 'impurezas_pct', 1)) as r2 \gset
reset role;
select r.lote_id as lote_sh, l.codigo as cod_sh from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1' \gset
select r.lote_id as lote_si, l.codigo as cod_si from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r2' \gset

-- Turno de harina que consume hilum (no marcado para harina) e industria.
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'harina', '2030-02-10', :'manana', 'cerrado', :'jefe', '2030-02-10 10:00Z', :'jefe', '2030-02-10 18:00Z') returning id as t1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, detalle) values
  (:'t1', gen_random_uuid(), 'consumo', 3000, :'silo_sh', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_sh', 'codigo', :'cod_sh', 'kg', 3000))),
  (:'t1', gen_random_uuid(), 'consumo', 6000, :'silo_si', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_si', 'codigo', :'cod_si', 'kg', 6000))),
  (:'t1', gen_random_uuid(), 'consumo', 1000, :'silo_si', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_si', 'codigo', :'cod_si', 'kg', 1000)));
-- Turno de leche con hilum (sí marcado)
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'leche', '2030-02-10', :'manana', 'cerrado', :'jefe', '2030-02-10 10:00Z', :'jefe', '2030-02-10 18:00Z') returning id as t2 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, detalle) values
  (:'t2', gen_random_uuid(), 'consumo', 2000, :'silo_sh', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_sh', 'codigo', :'cod_sh', 'kg', 2000)));

select public.calcular_balance_planta(:'harina', array[:'t1']::uuid[]) as b1 \gset
select public.calcular_balance_planta(:'leche', array[:'t2']::uuid[]) as b2 \gset

select pg_temp.verificar(jsonb_array_length(:'b1'::jsonb -> 'por_tipo') = 2, 'dos tipos en el balance de harina');
select pg_temp.verificar((select (x ->> 'kg')::numeric = 7000 and (x ->> 'pct')::numeric = 70 and (x ->> 'humedad_pct')::numeric = 14
                                 and x -> 'silos' = '["SL-172B"]'::jsonb and (x ->> 'lotes')::int = 1 and not (x ->> 'no_marcado')::boolean
                            from jsonb_array_elements(:'b1'::jsonb -> 'por_tipo') x where x ->> 'producto_id' = :'si'), 'industria: 7.000 kg, 70 %, 14 % de humedad');
select pg_temp.verificar((select (x ->> 'kg')::numeric = 3000 and (x ->> 'no_marcado')::boolean
                            from jsonb_array_elements(:'b1'::jsonb -> 'por_tipo') x where x ->> 'producto_id' = :'sh'), 'hilum en harina: no marcado');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(:'b1'::jsonb -> 'avisos') a
                           where a ->> 'tipo' = 'tipo_no_marcado' and a ->> 'producto_id' = :'sh' and a ->> 'texto' like 'Soya hilum 172 no está marcado%3000 kg%'), 'aviso de tipo no marcado');
select pg_temp.verificar((select bool_and(x ? 'producto' and x ? 'no_marcado') from jsonb_array_elements(:'b1'::jsonb -> 'consumos') x), 'cada consumo trae su tipo');
select pg_temp.verificar(((:'b1'::jsonb -> 'entradas' ->> 'total_kg')::numeric = 10000), 'el total de entradas no cambia');
select pg_temp.verificar((select count(*) = 0 from jsonb_array_elements(:'b2'::jsonb -> 'avisos') a where a ->> 'tipo' = 'tipo_no_marcado'), 'hilum en leche: sin aviso');
select pg_temp.verificar((select not (x ->> 'no_marcado')::boolean from jsonb_array_elements(:'b2'::jsonb -> 'por_tipo') x), 'hilum marcado para leche');

-- El balance del turno sigue disponible para el personal.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.balance_turno(:'t1') -> 'por_tipo') = 2, 'balance_turno trae por_tipo');
reset role;
set role anon;
select pg_temp.verificar(not has_function_privilege('anon', 'public.tipo_no_marcado(uuid, uuid)', 'execute'), 'anon no ejecuta tipo_no_marcado');
reset role;
