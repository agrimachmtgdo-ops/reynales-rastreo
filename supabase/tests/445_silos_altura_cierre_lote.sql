-- Turnos · E2: medida de silo por altura (tabla de equivalencia) y cierre de lote.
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

insert into auth.users (email) values ('adm445@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab445@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro445@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com445@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 445', 'materia_prima', 'SZ') returning id as prod \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id) values ('T445-A', 'Silo A 445', 200000, :'prod') returning id as sa \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id) values ('T445-B', 'Silo B 445', 200000, :'prod') returning id as sb \gset
-- Silo A: recibió 100.000 (lote viejo) + 50.000 (lote nuevo); salieron 90.000 del viejo. Saldo 60.000.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SZ-445-V', current_date - 10, 'granel', 'liberado', 'recepcion', 100000, 'materia_prima', :'sa') returning id as lv \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SZ-445-N', current_date - 2, 'granel', 'liberado', 'recepcion', 50000, 'materia_prima', :'sa') returning id as ln \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lv', 'recepcion', 100000), (:'ln', 'recepcion', 50000), (:'lv', 'consumo', -90000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 445', '4451', true) as jefe \gset
reset role;

-- ---------------------------------------------------------------------------
-- Tabla de altura
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":1,"kg":40000},{"altura_m":2,"kg":80000}]')) like 'Solo el administrador, gerencia o producción%', 'la tableta no edita la tabla');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":1,"kg":40000},{"altura_m":2,"kg":30000}]')) like 'A más altura no puede haber menos kg%', 'kg que bajan');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":1,"kg":40000},{"altura_m":1,"kg":45000}]')) like 'La altura 1.00 m está repetida%', 'altura repetida');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":1,"kg":40000}]')) = 'La tabla necesita al menos 2 filas.', 'una sola fila');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":1,"kg":40000},{"altura_m":9,"kg":300000}]')) like 'La fila de 9.00 m pasa la capacidad%', 'pasa la capacidad');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tabla_altura_silo(%L, %L)', :'sa', '[{"altura_m":"uno","kg":40000},{"altura_m":2,"kg":80000}]')) like 'Hay un número mal escrito%', 'número mal escrito');
select pg_temp.verificar(public.guardar_tabla_altura_silo(:'sa', '[{"altura_m":5,"kg":200000},{"altura_m":1,"kg":40000},{"altura_m":2,"kg":80000}]') = 3, 'producción guarda 3 filas (en cualquier orden)');
select pg_temp.verificar(public.kg_por_altura(:'sa', 1.5) = 60000, '1,5 m = 60.000 kg (interpola entre 1 y 2 m)');
select pg_temp.verificar(public.kg_por_altura(:'sa', 0.5) = 20000, '0,5 m = 20.000 kg (desde 0 m = 0 kg)');
select pg_temp.verificar(public.kg_por_altura(:'sa', 5) = 200000, '5 m = 200.000 kg (fila exacta)');
select pg_temp.verificar(public.kg_por_altura(:'sa', 6) is null, '6 m pasa la tabla');
select pg_temp.verificar(public.kg_por_altura(:'sb', 1) is null, 'silo sin tabla');
reset role;

-- ---------------------------------------------------------------------------
-- Conteo por altura
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sb', jsonb_build_object('altura_m', 1, 'jefe_id', :'jefe', 'pin', '4451'))) like 'El silo T445-B no tiene tabla de altura%', 'altura en silo sin tabla');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('altura_m', 6, 'jefe_id', :'jefe', 'pin', '4451'))) like 'La altura 6,00 m pasa la última fila%', 'altura fuera de la tabla');
-- 1,4 m = 56.000 kg frente a 60.000 (−6,67 %): con «solo anotar» queda al día.
select public.registrar_conteo_silo(:'sa', jsonb_build_object('altura_m', '1.4', 'solo_anotar', true, 'jefe_id', :'jefe', 'pin', '4451')) as r \gset
select pg_temp.verificar(:'r'::jsonb ->> 'estado' = 'ok' and (:'r'::jsonb ->> 'kg')::numeric = 56000 and (:'r'::jsonb ->> 'diferencia_kg')::numeric = -4000, 'altura 1,4 m: 56.000 kg, solo anotar = al día');
select pg_temp.verificar((select altura_m = 1.4 and solo_anotar and kg_contado = 56000 and estado = 'ok' from public.conteos_silo where silo_id = :'sa'), 'conteo guarda altura y «solo anotar»');
-- Sin «solo anotar», la misma medida pide aprobación (como hoy).
select pg_temp.verificar(public.registrar_conteo_silo(:'sa', jsonb_build_object('altura_m', '1.4', 'jefe_id', :'jefe', 'pin', '4451')) ->> 'estado' = 'por_aprobar', 'sin solo anotar: por aprobar');
select public.conteo_silos() as c \gset
select pg_temp.verificar((select jsonb_array_length(x -> 'tabla') = 3 and (x -> 'conteo' ->> 'altura_m')::numeric = 1.4
                                 and (x -> 'desde_cierre' ->> 'recibido_kg')::numeric = 150000 and (x -> 'desde_cierre' ->> 'recepciones')::integer = 2
                                 and (x -> 'desde_cierre' ->> 'salida_kg')::numeric = 90000 and (x -> 'desde_cierre' ->> 'saldo_kg')::numeric = 60000
                                 and x -> 'desde_cierre' -> 'desde' = 'null'::jsonb and x -> 'ultimo_cierre' = 'null'::jsonb
                            from jsonb_array_elements(:'c'::jsonb -> 'silos') x where x ->> 'codigo' = 'T445-A'),
                         'conteo_silos trae tabla, altura y lo pasado desde el último cierre');
-- La tableta no registra el cierre de lote.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_lote_silo(%L, %L)', :'sa', 'Silo vacío')) like 'Solo producción o el administrador%', 'la tableta no cierra lote');
select pg_temp.verificar(pg_temp.error_de('select public.resumen_cierre_lote(gen_random_uuid())') like 'permission denied%', 'resumen interno no se llama desde la sesión');
reset role;

-- ---------------------------------------------------------------------------
-- Cierre de lote
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_lote_silo(%L, %L)', :'sa', ' ')) = 'Escriba el motivo o una nota del cierre de lote.', 'cierre sin motivo');
select public.registrar_cierre_lote_silo(:'sa', 'Silo vacío al terminar la campaña') as k \gset
select pg_temp.verificar((:'k'::jsonb ->> 'diferencia_kg')::numeric = -60000 and (:'k'::jsonb ->> 'diferencia_pct')::numeric = -40 and (:'k'::jsonb ->> 'lotes')::integer = 2,
                         'cierre: merma no registrada −60.000 kg (−40 % de lo recibido), 2 lotes');
select :'k'::jsonb ->> 'cierre_id' as kid \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_lote_silo(%L, %L)', :'sa', 'Otra vez')) like 'El cierre de lote de T445-A ya se registró%', 'no se registra dos veces seguidas');
reset role;
select pg_temp.verificar((select sum(saldo_kg) from public.lotes_producidos where silo_id = :'sa') = 0, 'los lotes del silo quedan en 0');
select pg_temp.verificar((select count(*) = 2 and bool_and(tipo = 'ajuste' and motivo_tipo = 'conteo' and conteo_silo_id is not null) from public.movimientos_lote where cierre_lote_id = :'kid'), '2 ajustes «conteo» atados al cierre y al conteo');
select pg_temp.verificar((select estado = 'aprobado' and kg_contado = 0 and kg_sistema = 60000 and motivo like 'Cierre de lote:%' and altura_m is null from public.conteos_silo where silo_id = :'sa'), 'el conteo de la semana queda aprobado en 0');
select pg_temp.verificar((select recibido_kg = 150000 and salida_kg = 90000 and saldo_sistema_kg = 60000 and conteo_antes ->> 'estado' = 'por_aprobar' from public.cierres_lote_silo where id = :'kid'), 'el cierre guarda sus cifras y el conteo de antes');

-- Después del cierre, lo recibido se cuenta desde cero.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase, silo_id)
values (:'prod', 'SZ-445-R', current_date, 'granel', 'liberado', 'recepcion', 30000, 'materia_prima', :'sa') returning id as lr \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lr', 'recepcion', 30000);

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conteo_silos() as c \gset
select pg_temp.verificar((select (x -> 'desde_cierre' ->> 'recibido_kg')::numeric = 30000 and (x -> 'desde_cierre' ->> 'recepciones')::integer = 1
                                 and x -> 'desde_cierre' ->> 'desde' is not null and (x -> 'ultimo_cierre' ->> 'diferencia_kg')::numeric = -60000
                                 and x -> 'conteo' ->> 'estado' = 'aprobado'
                            from jsonb_array_elements(:'c'::jsonb -> 'silos') x where x ->> 'codigo' = 'T445-A'),
                         'desde el cierre: solo la recepción nueva');
select pg_temp.verificar((:'c'::jsonb ->> 'cierre_kg')::numeric = -60000 and (:'c'::jsonb ->> 'cierres')::integer = 1
                         and (:'c'::jsonb ->> 'ajuste_kg')::numeric <= -60000, 'el cierre sale en el ajuste de inventario de la semana');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_conteo_silo(%L, %L)', :'sa', jsonb_build_object('kg', 30000, 'jefe_id', :'jefe', 'pin', '4451'))) like 'El ajuste del silo T445-A de esta semana ya se aprobó%', 'después del cierre no se recuenta la semana');
-- Producción no anula.
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_cierre_lote_silo(%L, %L)', :'kid', 'Error')) = 'Solo el administrador anula un cierre de lote.', 'producción no anula');
reset role;

-- ---------------------------------------------------------------------------
-- Anular (administrador): el saldo vuelve a los mismos lotes y el conteo a como estaba.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_cierre_lote_silo(%L, %L)', :'kid', '')) = 'Escriba el motivo de la anulación.', 'anular sin motivo');
select public.anular_cierre_lote_silo(:'kid', 'El silo no estaba vacío');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_cierre_lote_silo(%L, %L)', :'kid', 'Otra')) = 'Ese cierre de lote ya está anulado.', 'no se anula dos veces');
reset role;
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'lv') = 10000 and (select saldo_kg from public.lotes_producidos where id = :'ln') = 50000, 'los lotes recuperan su saldo');
select pg_temp.verificar((select estado = 'por_aprobar' and altura_m = 1.4 and kg_contado = 56000 and motivo is null from public.conteos_silo where silo_id = :'sa'), 'el conteo vuelve a como estaba');
select pg_temp.verificar((select coalesce(sum(kg), 0) = 0 from public.movimientos_lote where cierre_lote_id = :'kid'), 'los movimientos del cierre anulado suman 0');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conteo_silos() as c \gset
select pg_temp.verificar((:'c'::jsonb ->> 'cierres')::integer = 0 and (:'c'::jsonb ->> 'cierre_kg')::numeric = 0, 'sin cierres vigentes en la semana');
-- Un cierre nuevo toma todo lo de antes (no hay otro cierre vigente): recibido 180.000, saldo 90.000.
select public.registrar_cierre_lote_silo(:'sa', 'Ahora sí vacío') as k2 \gset
select pg_temp.verificar((:'k2'::jsonb ->> 'diferencia_kg')::numeric = -90000 and (:'k2'::jsonb ->> 'diferencia_pct')::numeric = -50, 'cierre nuevo: −90.000 kg (−50 % de 180.000)');
reset role;

-- Permisos
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_cierre_lote_silo(uuid,text)', 'execute')
                         and not has_function_privilege('anon', 'public.guardar_tabla_altura_silo(uuid,jsonb)', 'execute')
                         and not has_function_privilege('anon', 'public.kg_por_altura(uuid,numeric)', 'execute')
                         and not has_function_privilege('authenticated', 'public.resumen_cierre_lote(uuid)', 'execute')
                         and has_function_privilege('authenticated', 'public.anular_cierre_lote_silo(uuid,text)', 'execute'), 'permisos de las funciones nuevas');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.cierres_lote_silo) = 0, 'comercial no lee los cierres de lote');
reset role;
