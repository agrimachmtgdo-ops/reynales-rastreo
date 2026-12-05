-- Control de producción · T3a: conteo físico semanal de silos con ajuste aprobado.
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

insert into auth.users (email) values ('adm211@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab211@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro211@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com211@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 211', 'materia_prima', 'SY') returning id as prod \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id) values ('T211-A', 'Silo A 211', 100000, :'prod') returning id as sa \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id) values ('T211-B', 'Silo B 211', 100000, :'prod') returning id as sb \gset
insert into public.silos (codigo, nombre) values ('T211-C', 'Silo C 211') returning id as sc \gset
-- Silo A: dos lotes (el viejo 30.000 y el nuevo 20.000). Silo B: un lote de 10.000.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SY-211-V', current_date - 10, 'granel', 'liberado', 'recepcion', 30000, 'materia_prima', :'sa') returning id as lv \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SY-211-N', current_date - 2, 'granel', 'liberado', 'recepcion', 20000, 'materia_prima', :'sa') returning id as ln \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SY-211-B', current_date - 5, 'granel', 'liberado', 'recepcion', 10000, 'materia_prima', :'sb') returning id as lb \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lv', 'recepcion', 30000), (:'ln', 'recepcion', 20000), (:'lb', 'recepcion', 10000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 211', '2111', true) as jefe \gset
reset role;

-- Comercial no ve ni registra.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.conteo_silos()') like 'El conteo de silos lo ven%', 'comercial no ve el conteo');
select pg_temp.verificar((select count(*) from public.conteos_silo) = 0, 'comercial no lee la tabla');
reset role;

-- La tableta ve los silos con su saldo y lotes del más nuevo al más antiguo.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conteo_silos() as c \gset
select pg_temp.verificar((select (x ->> 'saldo_kg')::numeric = 50000 and x -> 'lotes' -> 0 ->> 'codigo' = 'SY-211-N' and x -> 'conteo' = 'null'::jsonb
                            from jsonb_array_elements(:'c'::jsonb -> 'silos') x where x ->> 'codigo' = 'T211-A'),
                         'silo A con 50.000 kg, lote nuevo primero y sin conteo');
select pg_temp.verificar((:'c'::jsonb ->> 'tolerancia_pct')::numeric = 0.5, 'tolerancia ±0,5 %');

-- PIN incorrecto: no se guarda nada.
select pg_temp.verificar(public.registrar_conteo_silo(:'sa', jsonb_build_object('kg', 49000, 'jefe_id', :'jefe', 'pin', '0000')) ->> 'estado' = 'pin_incorrecto', 'PIN incorrecto');
select pg_temp.verificar((select count(*) from public.conteos_silo) = 0, 'sin conteo con PIN malo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('jefe_id', :'jefe', 'pin', '2111'))) = 'Escriba los kg contados del silo.', 'falta kg');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('kg', 200000, 'jefe_id', :'jefe', 'pin', '2111'))) like 'El conteo pasa la capacidad%', 'pasa la capacidad');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('kg', 1, 'jefe_id', :'jefe', 'pin', '2111', 'fecha', current_date + 8))) like 'No se puede contar una semana%', 'semana futura');

-- Silo B dentro de la tolerancia (−0,4 %): queda al día sin ajuste.
select pg_temp.verificar(public.registrar_conteo_silo(:'sb', jsonb_build_object('kg', 9960, 'jefe_id', :'jefe', 'pin', '2111')) ->> 'estado' = 'ok', 'silo B dentro de ±0,5 %: al día');
-- Silo A fuera de tolerancia (−5.000 kg, −10 %): pide aprobación.
select public.registrar_conteo_silo(:'sa', jsonb_build_object('kg', '45000', 'jefe_id', :'jefe', 'pin', '2111', 'nota', 'Medido con cinta')) as r \gset
select pg_temp.verificar(:'r'::jsonb ->> 'estado' = 'por_aprobar' and (:'r'::jsonb ->> 'diferencia_kg')::numeric = -5000 and (:'r'::jsonb ->> 'diferencia_pct')::numeric = -10, 'silo A −5.000 kg (−10 %) por aprobar');
select :'r'::jsonb ->> 'conteo_id' as ca \gset
-- La tableta no aprueba.
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'ca', 'Merma')) like 'Solo producción%', 'planta no aprueba');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'ca', '')) = 'Escriba el motivo del ajuste.', 'motivo obligatorio');
-- Pedir recontar y volver a contar.
select public.pedir_recontar_silo(:'ca', 'Medir de nuevo con la sonda');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'ca', 'Merma')) = 'Este conteo no tiene un ajuste por aprobar.', 'recontar: no se aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.registrar_conteo_silo(:'sa', jsonb_build_object('kg', 27000, 'jefe_id', :'jefe', 'pin', '2111')) ->> 'estado' = 'por_aprobar', 'recontado: 27.000 kg (−23.000)');
reset role;

-- Producción aprueba: −23.000 se reparte del lote nuevo (20.000) al viejo (3.000).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_ajuste_silo(:'ca', 'Humedad perdida en el secado') as ap \gset
reset role;
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'ln') = 0, 'lote nuevo queda en 0');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'lv') = 27000, 'lote viejo queda en 27.000');
select pg_temp.verificar((select count(*) from public.movimientos_lote where conteo_silo_id = :'ca' and tipo = 'ajuste' and motivo_tipo = 'conteo') = 2, 'dos movimientos de ajuste atados al conteo');
select pg_temp.verificar((select motivo like 'Conteo T211-A semana %: Humedad perdida en el secado' from public.movimientos_lote where conteo_silo_id = :'ca' limit 1), 'motivo con silo y semana');
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' from public.conteos_silo where id = :'ca'), 'conteo aprobado por producción');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('kg', 1, 'jefe_id', :'jefe', 'pin', '2111'))) like 'El ajuste del silo T211-A de esta semana ya se aprobó.', 'no se recuenta un silo aprobado');
-- Silo C vacío y sin lotes: un sobrante no tiene dónde entrar.
select public.registrar_conteo_silo(:'sc', jsonb_build_object('kg', 500, 'jefe_id', :'jefe', 'pin', '2111')) ->> 'conteo_id' as cc \gset
select public.conteo_silos() as c \gset
select pg_temp.verificar((:'c'::jsonb ->> 'contados')::integer >= 3 and (:'c'::jsonb ->> 'por_aprobar')::integer >= 1, 'resumen: contados y por aprobar');
select pg_temp.verificar((:'c'::jsonb ->> 'ajuste_kg')::numeric = -23000, 'ajuste de la semana −23.000 kg');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'cc', 'Sobrante')) like 'El silo T211-C no tiene ningún lote%', 'sobrante sin lote: error claro');
reset role;

-- Sobrante en silo B (semana anterior): entra al lote más nuevo.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_conteo_silo(:'sb', jsonb_build_object('kg', 10500, 'jefe_id', :'jefe', 'pin', '2111', 'fecha', current_date - 7)) ->> 'conteo_id' as cb \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_ajuste_silo(:'cb', 'Error de tara en la recepción');
reset role;
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'lb') = 10500, 'sobrante +500 al lote del silo B');

-- anon sin acceso.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.conteo_silos()') like 'permission denied%', 'anon sin acceso');
reset role;

-- Limpieza.
delete from public.conteos_silo where silo_id in (:'sa', :'sb', :'sc') and not exists (select 1 from public.movimientos_lote m where m.conteo_silo_id = conteos_silo.id);
