-- Silos de harina: conteo del silo vuelto a llenar, reparto a la hora del turno y envasado a ciegas con aviso. Se deshace al final.
begin;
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

insert into auth.users (email) values ('adm604@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro604@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger604@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
-- Producción con cargo de gerencia, pero sin el perfil: no aprueba ajustes de harina.
update public.usuarios set activo = true, rol = 'gerencia', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
create function pg_temp.soy(p uuid) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 604', 'terminado', 'HQ', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 604', 'materia_prima', 'SQ') returning id as psoya \gset
create temp table his_activos_604 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_604);
select pg_temp.soy(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 604', '6041', true) as jefe \gset
reset role;

-- Dos líneas iguales (1.000 kg/h; cuatro silos de 10.000 kg): A reparte a la hora del turno; B, al cargar.
create temp table s604 (l text, n int, silo uuid);
create temp table l604 (l text, lin uuid, ext uuid, t1 uuid, t2 uuid);
do $$
declare x text; v_lin uuid; v_e uuid; v_s uuid; v_ss uuid; a uuid; b uuid; v_l uuid; i int;
  v_prod uuid := (select id from public.productos where nombre = 'Harina 604'); v_soya uuid := (select id from public.productos where nombre = 'Soya 604');
begin
  foreach x in array array['A', 'B'] loop
    insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
    values ('harina_hora_' || lower(x), 'Harina 604 ' || x, 604, true, v_prod, 1000, 'estimado', 1.00) returning id into v_lin;
    insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (v_lin, 'Extrusora 604 ' || x, 1000) returning id into v_e;
    for i in 1 .. 4 loop
      insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values (format('Z%s-604-%s', x, i), 'Harina 604', 10000, v_prod, v_lin) returning id into v_s;
      insert into s604 values (x, i, v_s);
    end loop;
    insert into public.silos (codigo, nombre) values ('SV-604-' || x, 'Soya 604') returning id into v_ss;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
    values (v_soya, 'SV-604-' || x, current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 400000, v_ss) returning id into v_l;
    insert into public.movimientos_lote (lote_id, tipo, kg) values (v_l, 'inventario_inicial', 400000);
    update public.lineas_planta set silo_llenado_id = (select silo from s604 where l = x and n = 1), silo_materia_prima_id = v_ss where id = v_lin;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 604' || x, '03:00', '15:00', 1, v_lin) returning id into a;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 604' || x, '15:00', '03:00', 2, v_lin) returning id into b;
    insert into l604 values (x, v_lin, v_e, a, b);
  end loop;
end $$;
select pg_temp.verificar(not (select activo from public.controles_produccion where clave = 'reparto_por_hora'), 'el reparto a la hora del turno nace apagado');
update public.controles_produccion set activo = true where clave in ('envasado_ajuste_controlado', 'cierre_con_datos_reales');
update public.controles_produccion set activo = false where clave in ('envasado_tope_silo', 'exigir_arranque_parada');

select (now() at time zone 'America/La_Paz')::date - 3 as d \gset
create function pg_temp.ts(p_dia int, p_h text) returns timestamptz language sql as
$$ select ((now() at time zone 'America/La_Paz')::date - 3 + p_dia + p_h::time) at time zone 'America/La_Paz' $$;
-- Carga un turno (1 mañana, 2 tarde) del día indicado, con su arranque y su parada, ahora mismo.
create function pg_temp.cargar(p_l text, p_dia int, p_t int, p_horas text default '12', p_a text default null, p_p text default null) returns uuid language plpgsql as $$
declare v l604; v_id uuid; v_ini text := case p_t when 1 then '03:00' else '15:00' end; v_fin text := case p_t when 1 then '15:00' else '03:00' end; r jsonb;
begin
  select * into v from l604 where l = p_l;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (v.lin, (now() at time zone 'America/La_Paz')::date - 3 + p_dia, case p_t when 1 then v.t1 else v.t2 end,
          (select id from public.jefes_turno where nombre = 'Jefe 604'), pg_temp.ts(p_dia, v_ini), 'abierto', v_ini::time, v_fin::time, true, true) returning id into v_id;
  r := public.cerrar_turno_con_horas(v_id, (select id from public.jefes_turno where nombre = 'Jefe 604'), '6041', null, '[]', null, null, false, null,
         jsonb_build_array(jsonb_build_object('equipo_id', v.ext, 'horas', p_horas, 'arranque', coalesce(p_a, v_ini), 'parada', coalesce(p_p, v_fin), 'motivo', null)));
  if r ->> 'estado' <> 'ok' then raise exception 'no cerró: %', r; end if;
  return v_id;
end $$;
create function pg_temp.envasar(p_l text, p_n int, p_u int, p_en timestamptz, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select silo from s604 where l = p_l and n = p_n),
    'producto_id', (select id from public.productos where nombre = 'Harina 604'), 'presentacion', 'saco_50', 'unidades', p_u, 'envasado_en', p_en,
    'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 604'), 'pin', '6041') || p_mas) $$;
create function pg_temp.saldos(p_l text) returns text language sql as $$
  select string_agg(trim_scale(round(public.saldo_silo(silo)))::text, '/' order by n) from s604 where l = p_l $$;
create function pg_temp.silo(p_l text, p_n int) returns uuid language sql as $$ select silo from s604 where l = p_l and n = p_n $$;

select pg_temp.soy(:'adm') \gset
-- ===========================================================================
-- 1 · Reparto. Los mismos hechos, cargados tarde, en las dos líneas.
-- ===========================================================================
-- Día 0: mañana y tarde (24.000 kg): 10.000 / 10.000 / 4.000 / 0.
select pg_temp.cargar('B', 0, 1), pg_temp.cargar('B', 0, 2) \g /dev/null
select pg_temp.verificar(pg_temp.saldos('B') = '10000/10000/4000/0', 'apagado: cascada de siempre');
update public.controles_produccion set activo = true where clave = 'reparto_por_hora';
select pg_temp.cargar('A', 0, 1) as ta1, pg_temp.cargar('A', 0, 2) as ta2 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '10000/10000/4000/0', 'encendido y sin envasados: el mismo resultado que la cascada');
select pg_temp.verificar(round(public.saldo_silo_a_la_hora(pg_temp.silo('A', 1), pg_temp.ts(0, '08:00'))) = 5000
                     and round(public.saldo_silo_a_la_hora(pg_temp.silo('A', 2), pg_temp.ts(0, '14:00'))) = 1000
                     and round(public.saldo_silo_a_la_hora(pg_temp.silo('A', 2), pg_temp.ts(0, '18:00'))) = 5000
                     and round(public.saldo_silo_a_la_hora(pg_temp.silo('A', 1), pg_temp.ts(0, '18:00'), :'ta1')) = 0, 'saldo a la hora: cada turno por partes');

-- Día 1, 17:00: se vacía el silo 1 en sacos. El turno mañana del día 1 se carga recién después.
update public.controles_produccion set activo = false where clave = 'reparto_por_hora';
select pg_temp.envasar('B', 1, 200, pg_temp.ts(1, '17:00')) \g /dev/null
select pg_temp.cargar('B', 1, 1) \g /dev/null
select pg_temp.verificar(pg_temp.saldos('B') = '6000/10000/10000/0', 'apagado: la harina de la mañana va al silo 1, que a esa hora estaba lleno (el error de hoy)');
update public.controles_produccion set activo = true where clave = 'reparto_por_hora';
select pg_temp.envasar('A', 1, 200, pg_temp.ts(1, '17:00')) \g /dev/null
select pg_temp.cargar('A', 1, 1) as ta3 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '0/10000/10000/6000', 'encendido: va al silo 4, el que tocaba a la hora del turno');
select pg_temp.verificar((select bool_and((detalle -> 0 ->> 'por_hora')::boolean) and sum(kg) = 12000 from public.eventos_turno where turno_id = :'ta3' and tipo = 'llenado' and anulado_en is null),
  'el llenado dice que se repartió a su hora y el total del turno no cambia');

-- Corregir las horas del último turno: se reparte otra vez a su hora.
update public.horas_efectivas_turno set horas = 11 where turno_id = :'ta3';
select public.asentar_estimado_turno(:'ta3', false) \g /dev/null
select pg_temp.verificar(pg_temp.saldos('A') = '0/10000/10000/5000', 'al corregir a 11 horas, baja en el silo 4');
update public.horas_efectivas_turno set horas = 12 where turno_id = :'ta3';
select public.asentar_estimado_turno(:'ta3', false) \g /dev/null
select pg_temp.verificar(pg_temp.saldos('A') = '0/10000/10000/6000', 'y al volver a 12 horas queda como antes');

-- Tarde del día 1 (15:00 a 03:00): llena el silo 4 a las 19:00 y sigue en el silo 1, vacío desde las 17:00.
select pg_temp.cargar('A', 1, 2) as ta4 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '8000/10000/10000/10000', 'sigue la cascada: primero vacío en orden');
-- Un turno ya cargado no se recalcula y volver a asentarlo no mueve nada.
select public.asentar_estimado_turno(:'ta4', false) ->> 'cambio' as c, public.asentar_estimado_turno(:'ta1', false) ->> 'cambio' as c1 \gset
select pg_temp.verificar(:'c' = 'false' and :'c1' = 'false' and pg_temp.saldos('A') = '8000/10000/10000/10000', 'los turnos cargados quedan como están');

-- Día 2, 05:00: se envasan 10.000 kg del silo 3 y 9.000 del silo 1, que ya tenía 10.000 (2.000 del turno sin cargar).
select pg_temp.envasar('A', 1, 200, pg_temp.ts(2, '05:00')) as v1 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '0/8000/10000/10000' and (:'v1'::jsonb ->> 'otros_silos_kg')::numeric = 2000, 'antes de cargar el turno, el sistema toma 2.000 kg del silo 2');
select pg_temp.cargar('A', 2, 1, '12') as ta5 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '10000/10000/10000/10000', 'al cargarlo, los 2.000 kg vuelven al silo 2 y el silo 1 recibe lo suyo');
-- Todos llenos: la suma no se pierde y se avisa.
select pg_temp.verificar(public.silos_llenos_linea((select lin from l604 where l = 'A')), 'los cuatro silos quedaron llenos');
select pg_temp.cargar('A', 2, 2, '2', '15:00', '17:00') as ta6 \gset
select pg_temp.verificar((select sum(public.saldo_silo(silo)) from s604 where l = 'A') = 42000, 'con todo lleno, los kilos del turno quedan en el silo en uso');
-- Corregir un turno que ya tiene otro posterior: reparto de siempre, sin tocar el turno posterior.
select sum(kg) as antes from public.eventos_turno where turno_id = :'ta6' and tipo = 'llenado' and anulado_en is null \gset
update public.horas_efectivas_turno set horas = 11 where turno_id = :'ta5';
select public.asentar_estimado_turno(:'ta5', false) as r5 \gset
select pg_temp.verificar((:'r5'::jsonb ->> 'llenado_kg')::numeric = 11000 and (select sum(kg) from public.eventos_turno where turno_id = :'ta6' and tipo = 'llenado' and anulado_en is null) = :antes
                     and (select sum(public.saldo_silo(silo)) from s604 where l = 'A') = 41000
                     and not exists (select 1 from public.eventos_turno where turno_id = :'ta5' and tipo = 'llenado' and anulado_en is null and detalle -> 0 ? 'por_hora'),
  'con un turno posterior cargado, la corrección usa el reparto de siempre');

-- ===========================================================================
-- 2 · Conteo de un silo vaciado y vuelto a llenar (línea B: 6000/10000/10000/0).
-- ===========================================================================
create function pg_temp.fila(p_l text, p_n int) returns jsonb language sql as
$$ select x from jsonb_array_elements(public.conteo_silos() -> 'silos') x where x ->> 'id' = pg_temp.silo(p_l, p_n)::text $$;
create function pg_temp.contar(p_l text, p_n int, p_kg numeric, p_en timestamptz default null) returns jsonb language sql as
$$ select public.registrar_conteo_silo(pg_temp.silo(p_l, p_n), jsonb_build_object('kg', p_kg, 'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 604'), 'pin', '6041', 'medido_en', p_en)) $$;
select public.registrar_cierre_lote_silo(pg_temp.silo('B', 1), 'Vaciado 604') ->> 'cierre_id' as k1 \gset
-- Todo pasa en una sola transacción: el cierre se corre una hora atrás.
update public.cierres_lote_silo set hasta = now() - interval '1 hour' where id = :'k1';
update public.conteos_silo set contado_en = now() - interval '1 hour' where silo_id = pg_temp.silo('B', 1);
select pg_temp.verificar(pg_temp.fila('B', 1) #>> '{conteo,estado}' = 'aprobado' and pg_temp.fila('B', 1) -> 'vaciado_en' = 'null', 'vacío y sin harina nueva: el conteo en 0 vale');
select pg_temp.verificar(pg_temp.error_de($$select pg_temp.contar('B', 1, 500)$$) like '%ya se aprobó.', 'y no se cuenta dos veces');
-- Vuelve a entrar harina.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HQ-604-X', current_date, 'granel', 'en_produccion', 'produccion', 'terminado', 7000, pg_temp.silo('B', 1)) returning id as lx \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lx', 'produccion', 7000);
select pg_temp.verificar(pg_temp.fila('B', 1) -> 'conteo' = 'null' and pg_temp.fila('B', 1) ->> 'vaciado_en' is not null, 'vuelto a llenar: queda otra vez sin contar');
select pg_temp.verificar(pg_temp.error_de($$select pg_temp.contar('B', 1, 6000, now() - interval '5 hours')$$) like '%quedó vacío el%', 'una medición de antes del vaciado no vale');
select pg_temp.verificar(pg_temp.error_de($$select pg_temp.contar('B', 1, 6000, now() + interval '2 hours')$$) like '%no puede ser futura%', 'ni una hora futura');
select pg_temp.soy(:'pro') \gset
select pg_temp.contar('B', 1, 6000) as c1 \gset
select id as conteo from public.conteos_silo where silo_id = pg_temp.silo('B', 1) \gset
select pg_temp.verificar(:'c1'::jsonb ->> 'estado' = 'por_aprobar' and (:'c1'::jsonb ->> 'diferencia_kg')::numeric = -1000 and :'c1'::jsonb ->> 'medido_en' is not null, 'acepta el conteo nuevo: faltan 1.000 kg');
select pg_temp.verificar((select jsonb_array_length(anteriores) = 1 and anteriores -> 0 ->> 'estado' = 'aprobado' and (anteriores -> 0 ->> 'kg_contado')::numeric = 0 and aprobado_en is null
                            from public.conteos_silo where id = :'conteo') and (select conteo_silo_id is null from public.cierres_lote_silo where id = :'k1'), 'el conteo en 0 queda guardado y el cierre, aparte');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'conteo', 'Medido')) = 'El ajuste de un silo de harina lo aprueba gerencia o el administrador.',
  'producción no aprueba el ajuste de harina, aunque tenga cargo de gerencia');
select pg_temp.soy(:'ger') \gset
select public.aprobar_ajuste_silo(:'conteo', 'Medido con sonda') as ap \gset
select pg_temp.verificar((:'ap'::jsonb ->> 'ajuste_kg')::numeric = -1000 and public.saldo_silo(pg_temp.silo('B', 1)) = 6000, 'gerencia lo aprueba y el saldo queda en lo contado');
select pg_temp.verificar(pg_temp.fila('B', 1) #>> '{conteo,estado}' = 'aprobado', 'y el silo queda al día');
-- Los demás silos (soya) siguen con producción.
select pg_temp.soy(:'pro') \gset
select id as ssoya from public.silos where codigo = 'SV-604-B' \gset
select public.registrar_conteo_silo(:'ssoya', jsonb_build_object('kg', 300000, 'jefe_id', :'jefe', 'pin', '6041')) as cs \gset
select pg_temp.verificar((select medido_en is null from public.conteos_silo where silo_id = :'ssoya') and public.aprobar_ajuste_silo((:'cs'::jsonb ->> 'conteo_id')::uuid, 'Medido') ->> 'estado' = 'aprobado', 'soya: aprueba producción, como siempre');

-- Conteo con el turno sin cargar: se mide a las 16:00 del día 1 y después se carga la tarde de ese día.
select pg_temp.soy(:'adm') \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
select lin, :'d'::date + 1, t2, :'jefe', pg_temp.ts(1, '15:00'), 'abierto', '15:00', '03:00', true, true from l604 where l = 'B' returning id as tb \gset
select silo as b4 from s604 where l = 'B' and n = 4 \gset
update public.lineas_planta set silo_llenado_id = :'b4' where id = (select lin from l604 where l = 'B');
select pg_temp.contar('B', 4, 3000, pg_temp.ts(1, '18:00')) as c4 \gset
select id as conteo4 from public.conteos_silo where silo_id = :'b4' order by contado_en desc limit 1 \gset
select pg_temp.verificar(:'c4'::jsonb ->> 'estado' = 'por_aprobar' and (:'c4'::jsonb ->> 'diferencia_kg')::numeric = 3000 and (:'c4'::jsonb #>> '{turno_pendiente,abierto}')::boolean, 'avisa que hay un turno sin cerrar');
select pg_temp.soy(:'ger') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'conteo4', 'Medido')) like 'Primero cierre el turno%', 'con el turno abierto no se aprueba: se contaría dos veces');
select pg_temp.soy(:'adm') \gset
update public.controles_produccion set activo = false where clave = 'reparto_por_hora';
select public.cerrar_turno_con_horas(:'tb', :'jefe', '6041', null, '[]', null, null, false, null,
  jsonb_build_array(jsonb_build_object('equipo_id', (select ext from l604 where l = 'B'), 'horas', '12', 'arranque', '15:00', 'parada', '03:00'))) ->> 'estado' as cb \gset
select pg_temp.verificar(:'cb' = 'ok' and (select estado = 'ok' and kg_sistema = 3000 from public.conteos_silo where id = :'conteo4'),
  'al cerrar el turno, el conteo se compara con lo que había a las 18:00 (3.000 kg) y queda al día');

-- ===========================================================================
-- 3 · Envasado a ciegas.
-- ===========================================================================
select pg_temp.soy(:'pro') \gset
select pg_temp.saldos('B') as sb \gset
select pg_temp.envasar('B', 2, 100, now(), '{"primer_conteo": 100, "recuentos": 0}') as e1 \gset
select pg_temp.verificar(:'e1'::jsonb ->> 'estado' = 'ok' and :'e1'::jsonb ->> 'aviso' is null and :'e1'::jsonb ->> 'diferencia_kg' is null and (:'e1'::jsonb ->> 'saldo_sistema_kg')::numeric = 10000,
  'salida parcial: no hay con qué comparar y no avisa');
select pg_temp.envasar('B', 2, 98, now(), '{"primer_conteo": 98, "silo_vacio": true}') as e2 \gset
select pg_temp.verificar((:'e2'::jsonb ->> 'diferencia_kg')::numeric = -100 and :'e2'::jsonb ->> 'aviso' is null, 'silo vacío con 2 % de diferencia: dentro del margen');
select pg_temp.envasar('B', 3, 180, now(), '{"primer_conteo": 205, "recuentos": 1, "silo_vacio": true}') as e3 \gset
select pg_temp.verificar(:'e3'::jsonb ->> 'aviso' like 'Primer conteo 205, registrado 180 · Contó 9.000 kg y el sistema tenía 10.000 kg%', 'cambió el primer conteo y falta 10 %: aviso');
select pg_temp.verificar((select primer_conteo = 205 and recuentos = 1 and silo_vacio and saldo_sistema_kg = 10000 and diferencia_kg = -1000 from public.envasados_silo where id = (:'e3'::jsonb ->> 'id')::uuid), 'queda guardado en el envasado');
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas a join public.alarma_tipos t using (tipo) where a.tipo = 'envasado_diferencia' and a.ref_id = :'e3'::jsonb ->> 'id' and t.perfiles = '{gerencia}'),
  'gerencia recibe un aviso');
update public.controles_produccion set activo = true, valor = 2 where clave = 'envasado_tope_silo';
select pg_temp.error_de($$select pg_temp.envasar('B', 1, 400, now())$$) as et \gset
select pg_temp.verificar(:'et' like 'Lo contado (20.000 kg) pasa lo que el sistema tiene%' and :'et' not like '%6.000%', 'el tope no dice cuánto tiene el sistema');

-- 4 · Permisos.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.saldo_silo_a_la_hora(gen_random_uuid(), now())') like '%permission denied%'
                     and pg_temp.error_de('select public.recalcular_conteos_harina(gen_random_uuid())') like '%permission denied%'
                     and pg_temp.error_de('select public.reparto_por_hora_turno(gen_random_uuid(), null, null, 1, 1)') like '%permission denied%', 'las funciones internas no se llaman desde la aplicación');
reset role;
rollback;
select '604 · silos de harina: todo bien';
