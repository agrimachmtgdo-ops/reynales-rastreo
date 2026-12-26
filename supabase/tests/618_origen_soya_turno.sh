#!/usr/bin/env bash
# De qué silo sale la soya de un turno de harina: las 32 pruebas que pidió Gerencia (25-dic-2026), con datos inventados.
# Usa los datos de la prueba 613 y se deshace al final. Uso: bash supabase/tests/618_origen_soya_turno.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya leche 618', 'materia_prima', 'QL') returning id as leche \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Q-S2','Q-S3','Q-S4']) x;
select id as s2 from public.silos where codigo = 'Q-S2' \gset
select id as s3 from public.silos where codigo = 'Q-S3' \gset
select id as s4 from public.silos where codigo = 'Q-S4' \gset
create function pg_temp.lote(p uuid, c text, f int, e text, k numeric, s uuid) returns void language plpgsql security definer as $$
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (p, c, (now() at time zone 'America/La_Paz')::date - f, 'granel', e, 'recepcion', 'materia_prima', k, s);
  insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo = c and saldo_kg = 0;
end $$;
select pg_temp.lote(:'soya', 'QS4-A', 8, 'liberado', 3000, :'s4'), pg_temp.lote(:'soya', 'QS4-B', 7, 'liberado', 60000, :'s4'), pg_temp.lote(:'leche', 'QL-A', 9, 'liberado', 40000, :'s2') \gset
create function pg_temp.sale(t uuid, c text) returns numeric language sql security definer as $$
  select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.silos s on s.id = e.silo_id where e.turno_id = t and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.anulado_en is null and s.codigo = c $$;
create function pg_temp.r(t uuid, k text) returns numeric language sql security definer as $$ select (public.soya_reparto_turno(t) ->> k)::numeric $$;
create function pg_temp.ver(t uuid) returns jsonb language sql as $$ select public.turno_origen_soya_ver(t) $$;
create function pg_temp.h(horas numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (horas * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
create function pg_temp.harina(t uuid) returns text language sql security definer as $$ select md5(string_agg(e.id::text || e.kg || e.lote_id, ',' order by e.id)) from public.eventos_turno e where e.turno_id = t and e.tipo = 'llenado' and e.anulado_en is null $$;
create function pg_temp.masa(t uuid) returns boolean language sql security definer as $$
  select (j ->> 'total_kg')::numeric = (j ->> 'asignado_kg')::numeric + (j ->> 'falta_kg')::numeric + (j ->> 'sin_silo_kg')::numeric
     and (j ->> 'total_kg')::numeric = coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(j -> 'tramos') x), 0)
     and not exists (select 1 from jsonb_array_elements(j -> 'tramos') x where (x ->> 'asignado_kg')::numeric <> coalesce((select sum((l ->> 'kg')::numeric) from jsonb_array_elements(x -> 'lotes') l), 0))
    from (select public.soya_reparto_turno(t) as j) z $$;
create function pg_temp.reg(t uuid, s uuid, h text default null, m text default null) returns jsonb language sql as $$ select public.soya_silo_registrar(t, gen_random_uuid(), s, h, m) $$;
create function pg_temp.reloj(t uuid, eq uuid, a numeric, b numeric, hs numeric) returns void language sql security definer as $$
  update public.horas_efectivas_turno set arranque = now() - make_interval(mins => (a * 60)::int), parada = now() - make_interval(mins => (b * 60)::int), horas = hs where turno_id = t and equipo_id = eq $$;
create function pg_temp.sin_his(t uuid) returns jsonb language sql as $$ select public.confirmar_his_ext_turno(t, 'Big bags contados, sin movimiento') $$;
-- Un turno devuelto para corregir: admite registros.
create function pg_temp.t2(h numeric, est text, lin uuid, pl uuid, je uuid, tab uuid, a uuid, b uuid) returns uuid language plpgsql security definer as $$
declare v uuid := pg_temp.turno(h, est, lin, pl, je, tab, a, b);
begin
  if est = 'cerrado' then update public.turnos_planta set correccion_hasta = now() + interval '6 hours', reabierto_en = now(), motivo_reapertura = 'Prueba 618' where id = v;
  else update public.turnos_planta set fecha = ((now() - interval '8 hours') at time zone 'America/La_Paz')::date where id = v; end if;
  return v;
end $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.usar(:'tab') \gset

-- ═════ A. Apagado: nada cambia ═════
set role authenticated;
select pg_temp.sin_his(:'t') \gset
reset role;
select pg_temp.foto() as f0 \gset
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 8505.2, 'apagado: la soya sigue saliendo del silo fijo');
select pg_temp.verificar(pg_temp.asentar(:'t') ->> 'cambio' = 'false' and pg_temp.foto() = :'f0', 'apagado: recalcular un turno ya asentado no cambia nada');
set role authenticated;
select pg_temp.reg(:'t', :'s4') \gset
select pg_temp.ver(:'t') as v \gset
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0' and :'v'::jsonb ->> 'activo' = 'false' and pg_temp.r(:'t', 'asignado_kg') = 8505.2 and pg_temp.masa(:'t'), 'apagado: confirmar el silo solo simula; las existencias no se mueven');

-- ═════ B. Activación y autorizaciones ═════
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.linea_origen_soya_fijar(%L, true, array[%L]::uuid[], %L)', :'lin', :'s1', 'Prueba de activación')) like '%Gerencia%', 'la tableta no activa el descuento por silo');
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_origen_soya_autorizar(%L, true, %L, %L)', :'t', 'Prueba de permiso', 'x')) like '%Gerencia%', 'ni reasigna un turno ya registrado');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_origen_soya_autorizar(%L, true, %L, %L)', :'t', 'Salió de otro silo', 'vieja')) like '%cambiaron después%', '27 · con un saldo distinto al de la vista previa no se registra');
reset role;
select pg_temp.harina(:'t') as h0, public.soya_huella(:'t') as hue \gset
set role authenticated;
select public.turno_origen_soya_autorizar(:'t', true, 'Salió de otro silo', :'hue') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S4') = 8505.2 and pg_temp.sale(:'t', 'Q-S1') = 0 and pg_temp.saldo('Q-S1') = 50000 and pg_temp.saldo('Q-S4') = 54494.8, '2 · toda la soya sale del otro silo y el fijo recupera la suya');
select pg_temp.verificar(pg_temp.harina(:'t') = :'h0', 'la harina, sus lotes y su análisis no se tocan');
select pg_temp.verificar((select jsonb_agg(x -> 'kg' order by x ->> 'codigo') from public.eventos_turno e, jsonb_array_elements(e.detalle) x where e.turno_id = :'t' and e.clase = 'materia_prima' and e.anulado_en is null) = '[3000, 5505.2]', '21 · agotado un lote sigue el siguiente del mismo silo, del más antiguo al más nuevo');
select pg_temp.foto() as f1 \gset
select pg_temp.verificar(pg_temp.asentar(:'t') ->> 'cambio' = 'false' and pg_temp.foto() = :'f1', '31 · recalcular no duplica descuentos');
select public.soya_reasentar(:'t') \gset
select pg_temp.verificar(pg_temp.foto() = :'f1', '31 · rehacer la salida sin cambios no mueve nada');
select public.soya_huella(:'t') as hue \gset
set role authenticated;
select public.turno_origen_soya_autorizar(:'t', false, 'Vuelve al silo fijo', :'hue') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 8505.2 and pg_temp.saldo('Q-S4') = 63000 and pg_temp.harina(:'t') = :'h0', '24 · anular la reasignación devuelve cada kilo a su silo');

select pg_temp.usar(:'adm') \gset
set role authenticated;
select public.linea_origen_soya_fijar(:'lin', true, array[:'s1', :'s3', :'s4']::uuid[], 'Prueba: activar por línea') \gset
reset role;
update public.linea_origen_soya set desde = now() - interval '10 hours' where linea_id = :'lin';
-- Desde aquí los turnos nacen con el descuento por silo confirmado; el turno anterior conserva el suyo.
select pg_temp.verificar(not public.turno_usa_origen_soya(:'t'), 'la activación no arrastra al turno que Gerencia dejó en el silo fijo');

-- ═════ C. Un turno sin silo confirmado ═════
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as a \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.ingredientes(:'a', :'g1', :'g2', :'g3') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'a', 'Q-S1') = 0 and pg_temp.r(:'a', 'sin_silo_kg') = 3605.2 and pg_temp.masa(:'a'), 'sin silo confirmado no se descuenta de nadie: queda pendiente');
select pg_temp.verificar(pg_temp.rojas(:'a') @> '[{"clave": "soya_sin_silo", "bloquea": true}]', 'y no se puede aprobar');
set role authenticated;
select pg_temp.reg(:'a', :'s1') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'a', 'Q-S1') = 3605.2 and pg_temp.r(:'a', 'sin_silo_kg') = 0 and pg_temp.pend(:'a') = 4900, '1 · toda la soya desde el silo de siempre; el HIS-EXT sin declarar no se cuenta como cero');
select pg_temp.verificar(not pg_temp.rojas(:'a') @> '[{"clave": "soya_sin_silo"}]', 'confirmado el silo, ese aviso desaparece');
set role authenticated;
select public.registrar_his_ext_turno(:'a', gen_random_uuid(), 2000, 'pesado', 'Dos big bags pesados', true) \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'a', 'Q-S1') = 6505.2 and pg_temp.saldo('Q-H1') = 2900, '11 y 13 · con 2.000 kg de HIS-EXT, la soya es el resto');

-- ═════ D. Cambios de silo ═════
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as b \gset
select pg_temp.reloj(:'b', :'eqa', 8, 0, 8), pg_temp.reloj(:'b', :'eqb', 8, 4, 4) \gset
set role authenticated;
select pg_temp.sin_his(:'b') \gset
select pg_temp.reg(:'b', :'s1') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_silo_registrar(%L, gen_random_uuid(), %L, null, %L)', :'b', :'s4', 'agotado')) like '%qué hora%', 'el cambio pide la hora');
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_silo_registrar(%L, gen_random_uuid(), %L, %L)', :'b', :'s4', pg_temp.h(4))) like '%motivo%', 'y el motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_silo_registrar(%L, gen_random_uuid(), %L, %L, %L)', :'b', :'s4', pg_temp.h(4), 'otro')) like '%cuál fue%', '«Otro» se explica');
select pg_temp.reg(:'b', :'s4', pg_temp.h(4), 'decision') \gset
reset role;
-- 8 h y 4 h de extrusora: 10.200 kg. En la primera mitad trabajan las dos (8 h-equipo) y en la segunda una (4): 2/3 y 1/3, no mitad y mitad.
select pg_temp.verificar(abs(pg_temp.sale(:'b', 'Q-S1') - 10515.5 * 2 / 3) < 40 and pg_temp.sale(:'b', 'Q-S1') + pg_temp.sale(:'b', 'Q-S4') = 10515.5 and pg_temp.masa(:'b'), '3, 16 y 17 · se reparte por lo producido con una y dos extrusoras, no por el reloj');
set role authenticated;
select pg_temp.reg(:'b', :'s1', pg_temp.h(2), 'calidad') \gset
select pg_temp.reg(:'b', :'s4', pg_temp.h(1), 'mantenimiento') \gset
select pg_temp.verificar(jsonb_array_length(pg_temp.ver(:'b') -> 'reparto' -> 'tramos') = 4 and pg_temp.masa(:'b'), '4 · varios cambios en la jornada, sin perder kilos');
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_silo_registrar(%L, gen_random_uuid(), %L, %L, %L)', :'b', :'s1', pg_temp.h(3), 'calidad')) like '%posterior a las%', 'no se crean tramos cruzados');
select h ->> 'id' as fila from jsonb_array_elements(pg_temp.ver(:'b') -> 'historial') h where h ->> 'hasta' is null and h ->> 'anulado_en' is null \gset
select public.soya_silo_corregir(:'b', gen_random_uuid(), :'fila', null, null, 'Ese cambio no ocurrió') \gset
reset role;
select pg_temp.verificar((select count(*) from public.turno_silos_soya where turno_id = :'b' and anulado_en is null) = 3 and (select count(*) from public.turno_silos_soya where turno_id = :'b') = 5 and (select count(*) from public.turno_silos_soya where turno_id = :'b' and hasta is null and anulado_en is null) = 1 and pg_temp.r(:'b', 'sin_silo_kg') = 0, '23 · corregir conserva lo anterior y no deja huecos');
set role authenticated;
select h ->> 'id' as fila from jsonb_array_elements(pg_temp.ver(:'b') -> 'historial') h where h ->> 'silo' = 'Q-S4' and h ->> 'anulado_en' is null \gset
select public.soya_silo_corregir(:'b', gen_random_uuid(), :'fila', :'s4', pg_temp.h(5), 'El cambio fue una hora antes') \gset
reset role;
select pg_temp.verificar((select count(distinct z.hasta) from public.turno_silos_soya z where z.turno_id = :'b' and z.anulado_en is null) = 2 and pg_temp.masa(:'b') and pg_temp.r(:'b', 'sin_silo_kg') = 0, '23 · cambiar la hora ajusta también el tramo anterior');

-- ═════ E. Paradas, registro tardío y huecos ═════
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as c \gset
select pg_temp.reloj(:'c', :'eqa', 8, 0, 6), pg_temp.reloj(:'c', :'eqb', 8, 0, 6) \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Parada 618', 995) returning id as mpar \gset
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, equipo_id, parada_inicio, parada_fin, minutos) select :'c', gen_random_uuid(), 'parada', :'mpar', 'no_planificada', q, now() - interval '4 hours', now() - interval '2 hours', 120 from unnest(array[:'eqa', :'eqb']::uuid[]) q;
set role authenticated;
select pg_temp.sin_his(:'c') \gset
select pg_temp.reg(:'c', :'s1') \gset
select pg_temp.reg(:'c', :'s4', pg_temp.h(4), 'agotado') \gset
reset role;
select pg_temp.verificar(abs((public.soya_reparto_turno(:'c') -> 'tramos' -> 0 ->> 'parte_pct')::numeric - 66.7) < 0.5, '18 · dos horas paradas no consumen: 2/3 y 1/3');
select pg_temp.verificar((select registrado_en - desde > interval '3 hours' from public.turno_silos_soya where turno_id = :'c' and hasta is null and anulado_en is null), '22 · un aviso tardío guarda la hora real y la de registro');
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as d \gset
set role authenticated;
select pg_temp.sin_his(:'d') \gset
select pg_temp.reg(:'d', :'s1', pg_temp.h(4)) \gset
reset role;
select pg_temp.verificar(pg_temp.r(:'d', 'sin_silo_kg') between 4700 and 4870 and pg_temp.masa(:'d') and pg_temp.rojas(:'d') @> '[{"clave": "soya_sin_silo"}]', 'un rato sin silo queda señalado y pendiente');

-- ═════ F. Silos que sirven y que no ═════
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as e \gset
set role authenticated;
select pg_temp.sin_his(:'e') \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L)', :'e', :'s2')) like '%autorización de Gerencia%', '9 · la soya de leche sin autorización se rechaza');
reset role;
select pg_temp.lote(:'leche', 'QL-3', 5, 'liberado', 9000, :'s3') \gset
select pg_temp.verificar((select estado from public.soya_silos_turno(:'e') where codigo = 'Q-S3') = 'requiere_autorizacion', '8 · el silo variable con otra soya no sirve');
update public.lotes_producidos set silo_id = null where codigo = 'QL-3';
select pg_temp.lote(:'soya', 'QS3-F', -1, 'liberado', 5000, :'s3') \gset
select pg_temp.verificar((select disponible_kg from public.soya_silos_turno(:'e') where codigo = 'Q-S3') = 0, 'la soya recibida después del turno no respalda su consumo');
select pg_temp.lote(:'soya', 'QS3-R', 4, 'en_analisis', 8000, :'s3') \gset
select pg_temp.lote(:'soya', 'QS3-L', 3, 'liberado', 4000, :'s3') \gset
select pg_temp.verificar((select disponible_kg = 4000 and retenido_kg = 8000 and estado = 'habilitado' from public.soya_silos_turno(:'e') where codigo = 'Q-S3'), '7 y 20 · con la soya de la línea sirve, pero solo lo liberado');
set role authenticated;
select pg_temp.reg(:'e', :'s3') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'e', 'Q-S3') = 4000 and pg_temp.r(:'e', 'falta_kg') = pg_temp.r(:'e', 'total_kg') - 4000, '6 · el silo entrega lo que tiene');
select pg_temp.verificar(pg_temp.sale(:'e', 'Q-S1') = 0 and pg_temp.sale(:'e', 'Q-S4') = 0 and (select kg from public.soya_incidencias where turno_id = :'e' and cerrada_en is null) = pg_temp.r(:'e', 'falta_kg') and pg_temp.r(:'e', 'falta_kg') > 0, '5 · lo que falta es una incidencia: no se saca de otro silo');
select pg_temp.verificar(pg_temp.rojas(:'e') @> '[{"clave": "soya_incidencia", "bloquea": false}]' and pg_temp.masa(:'e'), 'la incidencia pide motivo al aprobar y la masa cierra');
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos where saldo_kg < 0), 'ningún lote queda negativo');

-- ═════ F2. Un camión que llega con el turno en marcha ═════
savepoint camion;
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as c \gset
update public.horas_efectivas_turno set arranque = now() - interval '8 hours', parada = now(), horas = 8 where turno_id = :'c';
insert into public.silos (codigo, tipo) select 'Q-S5', (select tipo from public.silos limit 1) returning id as s5 \gset
update public.lineas_planta set silos_materia_prima = silos_materia_prima || :'s5'::uuid where id = :'lin';
create function pg_temp.camion(c text, k numeric, m interval, p uuid, s uuid) returns void language sql security definer as $$
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values (p, c, ((now() - m) at time zone 'America/La_Paz')::date, 'granel', 'liberado', 'recepcion', 'materia_prima', k, s, now() - m);
  insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo = c and saldo_kg = 0; $$;
select pg_temp.camion('QS5-A', 1000, '3 days', :'soya', :'s5'), pg_temp.camion('QS5-B', 60000, '2 hours', :'soya', :'s5') \gset
insert into public.turno_silos_soya (turno_id, silo_id, desde, uid, motivo) select :'c', :'s5', abierto_en, gen_random_uuid(), 'inicio' from public.turnos_planta where id = :'c';
select public.soya_reparto_turno(:'c') -> 'tramos' -> 0 as r \gset
select pg_temp.verificar((:'r'::jsonb -> 'lotes' -> 0 ->> 'kg')::numeric = 1000 and abs((:'r'::jsonb -> 'lotes' -> 1 ->> 'kg')::numeric - (:'r'::jsonb ->> 'kg')::numeric / 4) < 1, 'el camión que entró dos horas antes del fin respalda solo esas dos horas de ocho');
select pg_temp.verificar(abs((:'r'::jsonb ->> 'falta_kg')::numeric - ((:'r'::jsonb ->> 'kg')::numeric * 0.75 - 1000)) < 1 and pg_temp.masa(:'c'), 'lo producido antes de su llegada queda como incidencia: no se consume soya que todavía no estaba');
rollback to savepoint camion;

-- ═════ G. Otra soya, con autorización y tope ═════
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as g \gset
select gen_random_uuid() as ux \gset
set role authenticated;
select pg_temp.sin_his(:'g') \gset
select public.soya_excepcion_pedir(:'g', :'ux', :'s2', 5000, 'No llegó el camión de soya industria') \gset
select pg_temp.verificar(public.soya_excepcion_pedir(:'g', :'ux', :'s2', 5000, 'No llegó el camión de soya industria') ->> 'estado' = 'repetido', 'pedir dos veces no duplica');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L)', :'g', :'s2')) like '%todavía no se decidió%', 'pedida no es autorizada');
select id as sol, (impacto ->> 'queda_kg')::numeric as queda from public.soya_excepciones where uid = :'ux' \gset
select pg_temp.verificar(:queda = 44000, 'la solicitud dice cuánto le queda a la otra línea');
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_excepcion_decidir(%L, true, 5000, 12, null)', :'sol')) like '%Gerencia%', 'planta no se autoriza sola');
select pg_temp.usar(:'adm') \gset
select public.soya_excepcion_decidir(:'sol', true, 4000, 12, 'Hasta 4.000 kg') \gset
select pg_temp.usar(:'tab') \gset
select pg_temp.reg(:'g', :'s2') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'g', 'Q-S2') = 4000 and pg_temp.saldo('Q-S2') = 36000 and pg_temp.r(:'g', 'falta_kg') > 0, '10 · con autorización sale hasta el tope y ni un kilo más');

-- ═════ H. Doble envío, permisos y dos turnos sobre el mismo saldo ═════
select pg_temp.verificar(pg_temp.error_de(format('select public.soya_silo_admite(%L, %L)', :'g', :'s3')) like '%sin liberar%', '20 · un silo que solo tiene soya retenida no se confirma');
update public.lotes_producidos set silo_id = null where codigo = 'QS3-R';
select pg_temp.t2(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as i \gset
select gen_random_uuid() as ui \gset
set role authenticated;
select pg_temp.sin_his(:'i') \gset
select public.soya_silo_registrar(:'i', :'ui', :'s3') \gset
reset role;
select pg_temp.foto() as f2 \gset
set role authenticated;
select pg_temp.verificar(public.soya_silo_registrar(:'i', :'ui', :'s3') ->> 'estado' = 'repetido' and pg_temp.foto() = :'f2', '25 · la doble confirmación no descuenta dos veces');
reset role;
select pg_temp.verificar(pg_temp.sale(:'i', 'Q-S3') = 0 and pg_temp.r(:'i', 'falta_kg') > 8000 and pg_temp.saldo('Q-S3') = 5000, 'dos turnos no sacan los mismos kilos: el segundo encuentra el silo sin saldo liberado');
select pg_temp.usar(:'com') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L)', :'i', :'s1')) like '%Solo planta%', 'portería no registra');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.turno_silos_soya (turno_id, silo_id, desde) values (%L, %L, now())', :'i', :'s1')) like '%permission denied%', 'nadie escribe la tabla directamente');
select pg_temp.usar(:'tab') \gset
select pg_temp.verificar(public.turno_abastecimiento_ver(:'g') ->> 've_costo' = 'false' and not (public.turno_abastecimiento_ver(:'g') -> 'filas' -> 0 ? 'costo_estado'), 'la tableta no ve costos');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar(public.turno_abastecimiento_ver(:'g') -> 'filas' -> 0 ->> 'costo_estado' = 'sin_precio' and not (public.turno_abastecimiento_ver(:'g') -> 'filas' -> 0 ? 'bs_kg'), '28 · un lote sin precio aprobado no vale cero: figura sin precio');
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(public.turno_abastecimiento_ver(:'a') -> 'filas') x) = 6505.2 + 2000 + 1100
  and not exists (select 1 from jsonb_array_elements(public.turno_abastecimiento_ver(:'a') -> 'filas') x where (x ->> 'antes_kg')::numeric - (x ->> 'kg')::numeric <> (x ->> 'despues_kg')::numeric), '15 y 30 · ingredientes, HIS-EXT y soya cuadran con el balance, lote por lote');
reset role;

-- ═════ I. HIS-EXT compartido, tolva y conteo ═════
select pg_temp.verificar(pg_temp.pend(:'a') = 0 and pg_temp.saldo('Q-H1') = 2900, '14 · lo que un turno declaró de HIS-EXT ya no queda para los otros');
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) select :'a', id, 'cierre', 700 from public.etapas_planta limit 1;
select pg_temp.usar(:'adm') \gset
set role authenticated;
select pg_temp.ver(:'a') -> 'calculo' as cal \gset
reset role;
select pg_temp.verificar((:'cal'::jsonb -> 'mezcla' ->> 'en_proceso_final_kg')::numeric = 700 and (:'cal'::jsonb ->> 'soya_kg')::numeric = 6505.2, '19 y 32 · lo que queda en tolva se muestra en la fórmula propuesta y no cambia el consumo vigente');
select pg_temp.verificar((:'cal'::jsonb ->> 'materia_prima_kg')::numeric = 8505.2, '12 · la fórmula vigente no cambió: (producción − ingredientes) ÷ rendimiento');
select pg_temp.saldo('Q-S1') as antes \gset
insert into public.movimientos_lote (lote_id, tipo, kg, motivo_tipo, motivo) select id, 'ajuste', -120, 'conteo', 'Conteo físico 618' from public.lotes_producidos where codigo = 'QS-613-1';
select pg_temp.asentar(:'a') \gset
select pg_temp.verificar(pg_temp.saldo('Q-S1') = :antes - 120 and pg_temp.sale(:'a', 'Q-S1') = 6505.2, '29 · un conteo físico no altera el consumo del turno ni al revés');

-- ═════ J. Turno abierto: aviso anticipado ═════
update public.lotes_producidos set silo_id = null where codigo like 'QS3-%';
select pg_temp.lote(:'soya', 'QS3-Z', 3, 'liberado', 5000, :'s3') \gset
select pg_temp.t2(4, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as j \gset
delete from public.horas_efectivas_turno where turno_id = :'j';
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.ver(:'j') as v \gset
select pg_temp.verificar(:'v'::jsonb ->> 'sugerido_id' is not null and :'v'::jsonb ->> 'silo_actual' is null, 'al empezar sugiere el último silo y espera la confirmación');
select pg_temp.reg(:'j', :'s3') \gset
select pg_temp.ver(:'j') as v \gset
reset role;
select pg_temp.verificar(:'v'::jsonb -> 'aviso' ->> 'silo' = 'Q-S3' and jsonb_array_length(:'v'::jsonb -> 'aviso' -> 'propuesta') >= 1 and (:'v'::jsonb ->> 'ritmo_kg_h')::numeric > 1000, 'avisa antes de que se agote y propone de dónde seguir');
select pg_temp.verificar(pg_temp.sale(:'j', 'Q-S3') = 0 and pg_temp.sale(:'j', 'Q-S1') = 0, 'con el turno abierto no se descuenta: es una proyección');

-- ═════ K. Turno aprobado ═════
set session_replication_role = replica;
update public.turnos_planta set estado = 'aprobado', aprobado_en = now(), aprobado_por = :'adm' where id = :'b';
set session_replication_role = origin;
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reg(%L, %L, %L, %L)', :'b', :'s3', pg_temp.h(1), 'agotado')) like '%aprobado%', 'un turno aprobado no se toca');
reset role;
rollback;
SQL
} | psql -v ON_ERROR_STOP=1 -q -d "$1"
