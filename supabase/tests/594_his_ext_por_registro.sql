-- HIS-EXT solo por registro (transición, Gerencia 23-dic): el cierre no lo descuenta por su cuenta; lo no declarado queda pendiente.
-- Compara existencias antes y después. Todo se deshace al final. Datos inventados.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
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
create function pg_temp.saldo(c text) returns numeric language sql security definer as $$ select public.saldo_silo(id) from public.silos where codigo = c $$;
create function pg_temp.lote(l uuid) returns numeric language sql security definer as $$ select saldo_kg from public.lotes_producidos where id = l $$;
create function pg_temp.hace(h numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (email) values ('adm594@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab594@ficticio.test') returning id as tab \gset
insert into auth.users (email) values ('con594@ficticio.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'con';
insert into public.erp_cargos (usuario_id, cargo) values (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 594', 'terminado', 'HZ', 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 594', 'materia_prima', 'ZS') returning id as soya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 594', 'aditivo', 'ZE') returning id as ses \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Expeller 594', 'aditivo', 'ZX') returning id as expe \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Subproducto 594', 'subproducto', 'ZH') returning id as his \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Z-S1','Z-S2','Z-G1','Z-G3','Z-H1']) x;
select id as s1 from public.silos where codigo = 'Z-S1' \gset
select id as s2 from public.silos where codigo = 'Z-S2' \gset
select id as g1 from public.silos where codigo = 'Z-G1' \gset
select id as g3 from public.silos where codigo = 'Z-G3' \gset
select id as h1 from public.silos where codigo = 'Z-H1' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, materia_prima_id, silo_materia_prima_id, silos_aditivos)
values ('harina_transicion', 'Harina 594', 594, true, :'prod', 2000, 'estimado', 1.00, :'soya', :'s1', array[:'g1', :'g3']::uuid[]) returning id as lin \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E1', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e1 \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E2', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e2 \gset
update public.lineas_planta set silo_llenado_id = :'e1' where id = :'lin';
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 594', 'his_ext', 992, :'h1', :'his');
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora A594', 1000) returning id as eqa \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora B594', 1000) returning id as eqb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Z594', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'ZS-594-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s1'),
  (:'soya', 'ZS-594-2', current_date - 8, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s2'),
  (:'ses', 'ZE-594-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 1000, :'g1'),
  (:'expe', 'ZX-594-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'expe', 'ZX-594-2', current_date - 7, 'granel', 'retenido', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'his', 'ZH-594-1', current_date - 2, 'granel', 'liberado', 'produccion', 'subproducto', 9000, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo like 'Z_-594-_' and saldo_kg = 0;
select id as lse from public.lotes_producidos where codigo = 'ZE-594-1' \gset
select id as lret from public.lotes_producidos where codigo = 'ZX-594-2' \gset
select id as lhis from public.lotes_producidos where codigo = 'ZH-594-1' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 594', '5940', true) as jefe \gset
reset role;


create function pg_temp.pend(t uuid) returns numeric language sql security definer as $$ select (public.calcular_estimado_turno(t) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric $$;
create function pg_temp.autom(t uuid, c text) returns numeric language sql security definer as $$ select coalesce(sum(kg), 0) from public.eventos_turno where turno_id = t and tipo = 'consumo' and asiento_estimado and anulado_en is null and clase = c $$;
create function pg_temp.asentar(t uuid) returns jsonb language sql security definer as $$ select public.asentar_estimado_turno(t) $$;
create function pg_temp.turno(h numeric, est text, lin uuid, pl uuid, je uuid, tab uuid, a uuid, b uuid) returns uuid language plpgsql security definer as $$
declare v uuid;
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (lin, (now() at time zone 'America/La_Paz')::date - (h / 24)::int, pl, je, now() - make_interval(hours => h::int), est, case when est = 'cerrado' then now() end, case when est = 'cerrado' then je end, tab,
          ((now() - interval '8 hours') at time zone 'America/La_Paz')::time, ((now() + interval '4 hours') at time zone 'America/La_Paz')::time, false, true) returning id into v;
  insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (v, a, 5, 'manual'), (v, b, 5, 'manual');
  perform set_config('session_replication_role', 'origin', true);
  return v;
end $$;
grant execute on all functions in schema pg_temp to authenticated;
-- 10 h × 1.000 kg/h = 10.000 kg; entre 0,97 = 10.309,3 kg de materia prima. HIS-EXT liberado: 9.000 kg.

-- 1. Un turno anterior a la protección conserva su cálculo y su asiento.
select pg_temp.turno(30, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as viejo \gset
select public.calcular_estimado_turno(:'viejo') as v0 \gset
update public.lineas_planta set his_ext_registro_desde = now() - interval '9 hours' where id = :'lin';
select pg_temp.verificar(public.calcular_estimado_turno(:'viejo') = :'v0'::jsonb and (:'v0'::jsonb ->> 'his_ext_kg')::numeric = 9000, 'un turno anterior a la protección no cambia de cálculo');
savepoint anterior;
select pg_temp.asentar(:'viejo') \gset
select pg_temp.verificar(pg_temp.autom(:'viejo', 'subproducto') = 9000, 'y su asiento sigue la regla con la que se cerró');
rollback to savepoint anterior;

-- 2. Turno protegido sin declarar: el cierre no toca HIS-EXT, no lo da por cero ni lo pasa a soya.
savepoint s2;
select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t \gset
select pg_temp.asentar(:'t') as a \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 9000 and pg_temp.autom(:'t', 'subproducto') = 0, 'el cierre no descuenta HIS-EXT sin registro');
select pg_temp.verificar(pg_temp.pend(:'t') = 9000 and (:'a'::jsonb ->> 'his_ext_pendiente_kg')::numeric = 9000, 'lo que pudo usarse queda «por declarar»: 9.000 kg');
select pg_temp.verificar(pg_temp.autom(:'t', 'materia_prima') = 1309.3 and pg_temp.saldo('Z-S1') = 48690.7, 'de soya sale solo lo que no pudo ser HIS-EXT (1.309,3 kg)');
select pg_temp.verificar(pg_temp.saldo('Z-E1') = 10000, 'la harina producida entra completa a su silo');
select pg_temp.verificar((pg_temp.asentar(:'t') ->> 'cambio') = 'false' and pg_temp.saldo('Z-S1') = 48690.7, 'repetir el asiento no mueve nada');
select pg_temp.verificar(public.alertas_rojas_turno_interna(:'t') -> 0 ->> 'clave' = 'his_ext_por_declarar', 'el turno muestra HIS-EXT por declarar');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'Motivo de prueba')) like 'No se puede aprobar: HIS-EXT por declarar%', 'y no se aprueba, ni con motivo, hasta resolverlo');

-- 3. Declaración con el turno ya cerrado (dentro del plazo de siempre).
select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_his_ext_turno(%L, %L, 100, %L)', :'t', gen_random_uuid(), 'pesado')) like 'Solo la tableta%', 'Gerencia y Contabilidad consultan, no registran');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_his_ext_turno(%L, %L, 100, null)', :'t', gen_random_uuid())) like 'Indique cómo se conoce%', 'cada registro dice cómo se conoce la cantidad');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_his_ext_turno(%L, %L, 100, %L)', :'t', gen_random_uuid(), 'big_bags')) like 'Escriba de dónde%', 'lo que no se pesó lleva su origen');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_his_ext_turno(%L, %L, 9001, %L)', :'t', gen_random_uuid(), 'pesado')) like '%no alcanza%', 'no se registra más HIS-EXT del que hay');
\set u1 '00000000-0000-4000-8000-000000005941'
select public.registrar_his_ext_turno(:'t', :'u1', 2700, 'big_bags', '3 big bags de 900 kg') as r1 \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 6300 and pg_temp.pend(:'t') = 6300 and pg_temp.saldo('Z-S1') = 48690.7, 'declarar 2.700 kg los descuenta una vez; la soya no cambia y quedan 6.300 por declarar');
select pg_temp.verificar(public.registrar_his_ext_turno(:'t', :'u1', 2700, 'big_bags', '3 big bags de 900 kg') ->> 'estado' = 'repetido' and pg_temp.saldo('Z-H1') = 6300, 'un reenvío de la tableta no descuenta dos veces');
select public.registrar_his_ext_turno(:'t', gen_random_uuid(), 300, 'pesado', null, true) \gset
select pg_temp.verificar(pg_temp.pend(:'t') = 0 and pg_temp.saldo('Z-H1') = 6000 and pg_temp.saldo('Z-S1') = 50000 - 7309.3, 'con «es todo lo usado», el resto se asienta como soya (7.309,3 kg)');
select pg_temp.verificar(public.confirmar_his_ext_turno(:'t', 'otra vez') ->> 'estado' = 'repetido', 'la constancia es una sola');
select pg_temp.verificar(jsonb_array_length(public.turno_his_ext_ver(:'t') -> 'registros') = 2 and public.turno_his_ext_ver(:'t') -> 'confirmacion' ->> 'registrado_kg' = '3000.0', 'el turno muestra los dos registros y la constancia');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_confirmacion_his_ext(%L, %L)', :'t', 'x')) like 'Escriba por qué%', 'anular la constancia pide motivo');
select public.anular_confirmacion_his_ext(:'t', 'Faltaba un big bag') \gset
select pg_temp.verificar(pg_temp.pend(:'t') = 6000 and pg_temp.saldo('Z-S1') = 48690.7 and pg_temp.saldo('Z-H1') = 6000, 'al anularla vuelve a quedar por declarar y la soya se devuelve');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.turno_his_ext_confirmaciones (turno_id, registrado_kg, pendiente_kg, nota) values (%L, 1, 0, null)', :'t')) like '%permission denied%', 'la constancia no se escribe por fuera');
reset role;
select set_config('app.nada', '', false) \gset
select pg_temp.verificar((select sum(kg) from public.movimientos_lote where lote_id = :'lhis') = pg_temp.lote(:'lhis'), 'el saldo del lote es la suma de sus movimientos');
rollback to savepoint s2;

-- 4. «No se usó»: exige decir cómo se comprobó.
savepoint s4;
select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t \gset
select pg_temp.asentar(:'t') \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_his_ext_turno(%L)', :'t')) like 'Escriba cómo se comprobó%', 'cero no se acepta sin respaldo');
select public.confirmar_his_ext_turno(:'t', 'Big bags contados, sin movimiento') \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 9000 and pg_temp.saldo('Z-S1') = 50000 - 10309.3 and pg_temp.pend(:'t') = 0, 'confirmado con respaldo: HIS-EXT intacto y toda la materia prima es soya');
reset role;
select pg_temp.verificar(public.alertas_rojas_turno_interna(:'t')::text not like '%his_ext_por_declarar%', 'la alerta desaparece');
rollback to savepoint s4;

-- 5. Turno abierto: se declara durante el turno; un asiento parcial anterior a la protección se corrige solo.
select pg_temp.turno(8, 'abierto', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t \gset
update public.lineas_planta set his_ext_registro_desde = null where id = :'lin';
select public.asentar_estimado_turno_base(:'t', true) \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 0, 'antes de la protección, el envasado del turno abierto ya se llevaba todo el HIS-EXT');
update public.lineas_planta set his_ext_registro_desde = now() - interval '9 hours' where id = :'lin';
select public.asentar_estimado_turno_base(:'t', true) \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 9000 and pg_temp.pend(:'t') = 9000 and pg_temp.saldo('Z-S1') = 48690.7, 'con la protección se devuelve y queda por declarar');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_his_ext_turno(:'t', gen_random_uuid(), 1500, 'estimado', 'A ojo, medio big bag cada hora') as r5 \gset
select pg_temp.verificar((select estimada from public.eventos_turno where id = (:'r5'::jsonb ->> 'evento_id')::uuid), 'lo estimado queda marcado como estimado');
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 7500, 'durante el turno se descuenta al registrarlo');
reset role;
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'t';
select public.asentar_estimado_turno(:'t') \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 7500 and pg_temp.pend(:'t') = 7500 and pg_temp.saldo('Z-S1') = 48690.7, 'el cierre no lo vuelve a descontar ni toca lo que falta declarar');

-- 6. Un lote de HIS-EXT que entra después del cierre no agranda lo pendiente; uno retenido no se usa.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values
  (:'his', 'ZH-594-8', current_date, 'granel', 'liberado', 'produccion', 'subproducto', 500, :'h1', now() + interval '1 minute'),
  (:'his', 'ZH-594-9', current_date, 'granel', 'retenido', 'produccion', 'subproducto', 500, :'h1', now() - interval '1 day');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo in ('ZH-594-8', 'ZH-594-9') and saldo_kg = 0;
select pg_temp.verificar(pg_temp.pend(:'t') = 7500, 'el HIS-EXT posterior al cierre y el retenido no cuentan');

-- 7. Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', 'execute') and not has_function_privilege('authenticated', 'public.his_ext_disponible_turno(uuid)', 'execute'), 'sin acceso anónimo ni a las funciones internas');
rollback;
