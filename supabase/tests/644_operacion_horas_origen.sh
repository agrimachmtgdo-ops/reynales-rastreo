#!/usr/bin/env bash
# La ficha, el cierre, el revisor y la operación de turno calculan las mismas horas y el mismo silo de origen (20280813000300).
# Usa los datos inventados de las pruebas 613 y 640, y se deshace al final. Uso: bash supabase/tests/644_operacion_horas_origen.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"
  sed -n "/<<'SQL'\$/,/^-- ═════ 1 · /p" "$(dirname "$0")/640_turnos_correccion_estructural.sh" | sed '1d;$d'
  cat <<'SQL'
reset role;
create function pg_temp.hh(h numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
create function pg_temp.marcha(t uuid, eq uuid, acc text, h numeric, extra jsonb default '{}') returns jsonb language sql as $$
  select public.op_turno_registrar(t, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'op_marcha', 'equipo_id', eq, 'accion', acc, 'hora_real', pg_temp.hh(h)) || extra) $$;
create function pg_temp.reloj(t uuid, eq uuid) returns numeric language sql security definer as $$ select round((sum(extract(epoch from hasta - desde)) / 3600)::numeric, 2) from public.op_turno__tramos(t) where equipo_id = eq and en_marcha $$;
create function pg_temp.ficha(t uuid, n text) returns numeric language sql security definer as $$ select (x ->> 'marcha_h')::numeric from jsonb_array_elements(public.horas_equipos_turno(t) -> 'equipos') x where x ->> 'nombre' = n $$;
create function pg_temp.niveles(t uuid) returns jsonb language sql security definer as $$ select public.op_turno__controles(t) $$;
create function pg_temp.silos(t uuid) returns text language sql security definer as $$ select public.turno__silos_texto(t) $$;
create function pg_temp.est(t uuid) returns jsonb language sql security definer as $$ select public.calcular_estimado_turno(t) $$;
create function pg_temp.fin(t uuid, je uuid) returns void language sql security definer as $$ update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = je where id = t $$;
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Atasco 644', 996) returning id as mot \gset
select pg_temp.turno(8, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
delete from public.horas_efectivas_turno where turno_id = :'t2';
select pg_temp.origen(:'t2', :'s4') \gset
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.usar(:'adm') \gset
set role authenticated;
select public.fijar_control_produccion('operacion_turno_v2', true, 'Ensayo en copia aislada') \gset
select pg_temp.usar(:'tab') \gset
-- A: de hace 7 h a hace 0,5 h con una hora parada = 5,5 h. B: 5,5 h seguidas.
select pg_temp.marcha(:'t2', :'eqa', 'inicio', 7), pg_temp.marcha(:'t2', :'eqb', 'inicio', 7) \gset
select pg_temp.marcha(:'t2', :'eqa', 'parada', 5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'no_planificada')) \gset
select pg_temp.marcha(:'t2', :'eqa', 'reanudacion', 4) \gset
select pg_temp.marcha(:'t2', :'eqa', 'fin', 0.5), pg_temp.marcha(:'t2', :'eqb', 'fin', 1.5) \gset
select pg_temp.verificar(pg_temp.reloj(:'t2', :'eqa') = 5.5 and pg_temp.reloj(:'t2', :'eqb') = 5.5, '1 · la marcha declarada suma 5,5 h en cada extrusora');
-- El cierre recibe solo el arranque y la parada: las horas las calcula la base.
select public.fijar_horas_efectivas_turno(:'t2', jsonb_build_array(jsonb_build_object('equipo_id', :'eqa', 'arranque', pg_temp.hh(7), 'parada', pg_temp.hh(0.5)), jsonb_build_object('equipo_id', :'eqb', 'arranque', pg_temp.hh(7), 'parada', pg_temp.hh(1.5)))) \gset
select pg_temp.verificar(pg_temp.ficha(:'t2', 'Extrusora A613') = 5.5 and pg_temp.ficha(:'t2', 'Extrusora B613') = 5.5, '1 · el cierre y la ficha llegan a las mismas 5,5 h, sin sumar la hora parada');
select pg_temp.verificar((select bool_and((x ->> 'maximo_h')::numeric = 5.5 and (x ->> 'horas')::numeric = 5.5 and (x ->> 'exceso_h')::numeric = 0 and (x ->> 'sin_explicar_h')::numeric = 0) from unnest(array[pg_temp.max(:'t2', 'Extrusora A613'), pg_temp.max(:'t2', 'Extrusora B613')]) x), '1 · las horas posibles son las mismas: nada sobra ni queda sin explicar');
select pg_temp.verificar((pg_temp.est(:'t2') ->> 'total_kg')::numeric = 9350, '1 · y la producción estimada sale de esas 11 h: 9.350 kg');
reset role;
-- La misma parada anotada también en la bitácora no se descuenta dos veces.
select pg_temp.parada(:'t2', :'eqa', 3, 4) \gset
select pg_temp.verificar((pg_temp.max(:'t2', 'Extrusora A613') ->> 'maximo_h')::numeric between 5.48 and 5.5, '2 · la misma parada en la marcha y en la bitácora cuenta una sola vez');
-- Origen de la soya: todas las consultas nombran el silo que confirmó el turno.
set role authenticated;
select pg_temp.ingredientes(:'t2', :'g1', :'g2', :'g3') \gset
select pg_temp.verificar(pg_temp.silos(:'t2') = 'Q-S4' and public.turno_his_ext_ver(:'t2') ->> 'silos_soya' = 'Q-S4', '3 · la ficha y el cierre toman la soya del silo confirmado, no del fijo de la línea');
select pg_temp.verificar((public.op_turno_mezcla(:'t2') ->> 'soya_calculada_kg')::numeric = (pg_temp.est(:'t2') ->> 'soya_kg')::numeric and (public.op_turno_mezcla(:'t2') ->> 'incorporado_kg')::numeric = 1100, '3 · la mezcla de la operación usa la misma soya y los mismos 1.100 kg de ingredientes');
select pg_temp.verificar((public.turno_his_ext_ver(:'t2') ->> 'pendiente_kg')::numeric = 4900 and (public.op_turno_mezcla(:'t2') -> 'his_ext' ->> 'saldo_kg')::numeric = (public.turno_his_ext_ver(:'t2') ->> 'saldo_kg')::numeric and pg_temp.con(pg_temp.niveles(:'t2'), 'clave', 'his_ext_pendiente') ->> 'ok' = 'false', '3 · el HIS-EXT pendiente y su saldo son los mismos en las dos pantallas');
reset role;
select pg_temp.fin(:'t2', :'jefe') \gset
select pg_temp.verificar(pg_temp.con(pg_temp.niveles(:'t2'), 'clave', 'horas_imposibles') ->> 'ok' = 'true' and pg_temp.con(pg_temp.niveles(:'t2'), 'clave', 'horas_y_marcha') is null and pg_temp.con(pg_temp.niveles(:'t2'), 'clave', 'silo_sin_confirmar') ->> 'ok' = 'true', '4 · cerrado, el revisor no encuentra diferencia de horas ni de origen');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(public.alertas_rojas_turno_interna(:'t2')) a where a ->> 'clave' ~ 'hora|marcha'), '4 · ni la aprobación tiene una alerta roja de horas');
rollback;
SQL
} | psql -X -v ON_ERROR_STOP=1 -q -t -A -d "${1:?Falta la base}" > /dev/null
echo "Mismas horas y mismo origen: correcto"
