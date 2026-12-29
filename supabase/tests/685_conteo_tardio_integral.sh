#!/usr/bin/env bash
# Registros tardíos: compensación integral, revisión independiente, alertas por lo acumulado y su alarma. Con dos personas a la vez.
# Usa la preparación de la prueba 674 (datos inventados). La primera parte se deshace; la segunda trabaja en una copia que se elimina.
# Uso: bash supabase/tests/685_conteo_tardio_integral.sh BASE
set -euo pipefail
T=$(cd "$(dirname "$0")" && pwd); COPIA="$1_685"; D=$(mktemp -d)
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\"" 2>/dev/null' EXIT
preparar() { sed '/^-- ═════ 1 · /,$d' "$T/674_conteo_y_registros_tardios.sql"; cat <<'SQL'
create function pg_temp.alarma() returns jsonb language sql as $$ select to_jsonb(f) from public.alarmas_fuentes(false) f where f.tipo = 'conteo_tardio_excede' $$;
create function pg_temp.resolver(p_h text, p_dec text, p_motivo text default null) returns text language plpgsql as $$
begin perform public.conciliacion_conteo_resolver(p_h::uuid, p_dec, p_motivo); return ''; exception when others then return sqlerrm; end $$;
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '10 hours', '0 hours') as t2 \gset
SQL
}
{ preparar; cat <<'SQL'
-- Turnos de 4 horas (4.000 kg de soya cada uno), terminados antes de contar.
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '5 hours', '1 hour') as a1 \gset
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '5 hours', '1 hour') as a2 \gset
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '5 hours', '1 hour') as a3 \gset
select pg_temp.conteo(:'s1', 100000, 90000, now() - interval '1 hour', :'pla') as c1 \gset
select pg_temp.confirmar();
savepoint base;

-- ═════ 1 · Varios registros pequeños: ninguno supera el ajuste (-10.000), juntos sí ═════
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.como(:'pla');
select pg_temp.consumo(:'a1', :'s1', :'l1', 4000, now() - interval '3 hours') \g /dev/null
select pg_temp.consumo(:'a2', :'s1', :'l1', 4000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'rev');
select pg_temp.verificar((select count(*) = 2 and bool_and((x ->> 'acumulado_kg')::numeric = -8000 and x ->> 'supera_ajuste' = 'false' and x ->> 'sentido_contrario' = 'false') from jsonb_array_elements(pg_temp.pend(:'s1')) x) and pg_temp.alarma() is null, '1 · dos de 4.000 frente a un ajuste de 10.000: se muestra lo acumulado, sin alerta');
savepoint dos;
select pg_temp.verificar(pg_temp.resolver(pg_temp.pend(:'s1') -> 0 ->> 'id', 'compensar') = '', '1 · sin alerta, compensar no exige motivo');
select pg_temp.verificar((select ajuste_original_kg = -10000 and acumulado_kg = -8000 and not supera_ajuste and not sentido_contrario from public.conciliaciones_conteo where estado = 'compensada'), '1 · y queda guardado lo que se midió al resolver');
select pg_temp.como(:'pla');
select pg_temp.consumo(:'a3', :'s1', :'l2', 4000, now() - interval '2 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'rev');
select pg_temp.verificar((select count(*) = 2 and bool_and((x ->> 'acumulado_kg')::numeric = -12000 and x ->> 'supera_ajuste' = 'true') from jsonb_array_elements(pg_temp.pend(:'s1')) x), '1 · el tercero sí dispara la alerta: cuenta también lo ya compensado');
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.cuadra(:'s1') and (select kg_contado = 90000 and kg_sistema = 100000 from public.conteos_silo where id = :'c1'), '1 · el saldo sigue en lo contado y el conteo original no cambia');
select pg_temp.verificar(pg_temp.alarma() ->> 'titulo' = 'Registros tardíos en S-674: superan el ajuste del conteo' and pg_temp.alarma() ->> 'detalle' like '%ajuste original -10.000,0 kg · tardío acumulado -12.000,0 kg · 2 por resolver%' and pg_temp.alarma() ->> 'quien' like 'Revisa: producción, gerencia%', '1 · una sola alarma por conteo, dirigida a quien revisa');
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'conteo_tardio_excede' and estado = 'abierta' and nivel = 'decidir'), '1 · llega a Pendientes');
set local role authenticated;
select pg_temp.verificar(public.ve_alarma('conteo_tardio_excede'), '1 · Producción la ve');
select pg_temp.como(:'alm');
select pg_temp.verificar(not public.ve_alarma('conteo_tardio_excede'), '1 · Almacén no');
reset role;
select pg_temp.como(:'rev');

-- ═════ 2 · Revisión independiente y motivo ═════
select pg_temp.pend(:'s1') -> 0 ->> 'id' as h \gset
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.resolver(:'h', 'compensar', 'Revisado con el parte del turno') like 'Usted aprobó el ajuste%' and pg_temp.resolver(:'h', 'no_incluido', 'Revisado con el parte del turno') like 'Usted aprobó el ajuste%' and pg_temp.pend(:'s1') -> 0 ->> 'puede_resolver' = 'false' and pg_temp.pend(:'s1') -> 0 ->> 'aprobo_ajuste' = 'true', '2 · quien aprobó el ajuste no la resuelve en ningún sentido');
savepoint registro;
update public.usuarios set perfiles = '{administrador}' where id = :'pla';
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.resolver(:'h', 'compensar', 'Revisado con el parte del turno') like '%persona distinta%', '2 · quien guardó el registro tampoco, aunque sea administrador');
rollback to registro;
select pg_temp.como(:'rev');
select pg_temp.verificar(pg_temp.resolver(:'h', 'compensar') like '%escriba el motivo%' and pg_temp.resolver(:'h', 'compensar', 'ok') like '%escriba el motivo%', '2 · con alerta, compensar exige motivo');
-- Si una resulta no incluida, deja de sumar: la otra ya no supera el ajuste.
savepoint uno;
select pg_temp.verificar(pg_temp.resolver(:'h', 'no_incluido', 'La tolva no había descargado') = '', '2 · la revisa otra persona');
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 86000 and (pg_temp.pend(:'s1') -> 0 ->> 'acumulado_kg')::numeric = -8000 and pg_temp.pend(:'s1') -> 0 ->> 'supera_ajuste' = 'false' and pg_temp.alarma() is null, '2 · lo que el conteo no incluía deja de contar en lo acumulado y la alarma se va');
rollback to uno;
select pg_temp.verificar(pg_temp.resolver(x ->> 'id', 'compensar', 'Revisado con el parte del turno') = '', '2 · compensada con motivo') from jsonb_array_elements(pg_temp.pend(:'s1')) x;
select pg_temp.confirmar();
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and (select count(*) = 2 and bool_and(ajuste_original_kg = -10000 and acumulado_kg = -12000 and supera_ajuste and motivo = 'Revisado con el parte del turno' and resuelto_por = :'rev') from public.conciliaciones_conteo where estado = 'compensada' and supera_ajuste)
  and not exists (select 1 from public.alarmas where tipo = 'conteo_tardio_excede' and estado <> 'resuelta') and (select count(*) = 1 from public.alarmas where tipo = 'conteo_tardio_excede' and resuelta_como = 'origen'), '2 · resueltas todas, la alarma se cierra sola y queda guardado ajuste, acumulado, alerta y motivo');
rollback to base;

-- ═════ 3 · Sentido contrario ═════
update public.conteos_silo set kg_contado = 105000 where id = :'c1';
select public.aprobar_ajuste_silo(:'c1', 'Sobrante del conteo') \g /dev/null
select pg_temp.como(:'pla');
select pg_temp.consumo(:'a1', :'s1', :'l1', 4000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'rev');
select pg_temp.verificar(public.saldo_silo(:'s1') = 105000 and pg_temp.pend(:'s1') -> 0 ->> 'sentido_contrario' = 'true' and pg_temp.pend(:'s1') -> 0 ->> 'supera_ajuste' = 'false' and pg_temp.alarma() ->> 'titulo' like '%van en sentido contrario al ajuste', '3 · un consumo tardío de 4.000 frente a un sobrante de 5.000: se admite y avisa que va en sentido contrario');
select pg_temp.verificar(pg_temp.resolver(pg_temp.pend(:'s1') -> 0 ->> 'id', 'compensar') like '%escriba el motivo%', '3 · también exige motivo');
rollback to base;

-- ═════ 4 · Compensación integral: el consumo pesa más que el ajuste y lo que quedó ═════
-- La tableta anota lo que salió antes de contar; el turno, como si siguiera abierto.
set local session_replication_role = replica;
update public.turnos_planta set estado = 'abierto', cerrado_en = null, jefe_cierre_id = null, fecha = ((now() - interval '10 hours') at time zone 'America/La_Paz')::date where id = :'t';
delete from public.movimientos_lote where lote_id = :'l2'; delete from public.lotes_producidos where id = :'l2';
update public.lotes_producidos set saldo_kg = 3000 where id = :'l1'; update public.movimientos_lote set kg = 3000 where lote_id = :'l1';
set local session_replication_role = origin;
create function pg_temp.anotar(p_turno uuid, p_silo uuid, p_en timestamptz, p_kg numeric) returns text language sql as $$
  select format('select public.registrar_evento_turno(%L, %L)', p_turno, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'materia_prima', 'silo_id', p_silo, 'kg', p_kg, 'hora_real', to_char(p_en at time zone 'America/La_Paz', 'HH24:MI'))) $$;
savepoint cuatro;
update public.conteos_silo set kg_sistema = 3000, kg_contado = 1000 where id = :'c1';
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '3 hours', 9000)) = '', '4 · 9.000 kg de antes del conteo, con ajuste de -2.000 y 1.000 en el silo: se guardan enteros');
select pg_temp.confirmar();
select pg_temp.como(:'rev');
select pg_temp.verificar(public.saldo_silo(:'s1') = 1000 and pg_temp.cuadra(:'s1') and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 9000 and (pg_temp.pend(:'s1') -> 0 ->> 'sin_aplicar_kg')::numeric = 0 and pg_temp.pend(:'s1') -> 0 ->> 'supera_ajuste' = 'true', '4 · se compensan los 9.000, el silo sigue en lo contado y sale la alerta');
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '10 minutes', 1500)) like '%no alcanza para 1.500 kg%', '4 · lo ocurrido después de contar sigue sin poder pasar de lo que hay');
rollback to cuatro;
update public.conteos_silo set kg_sistema = 3000, kg_contado = 3500 where id = :'c1';
select public.aprobar_ajuste_silo(:'c1', 'Sobrante del conteo') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '3 hours', 9000)) = '', '4 · con un ajuste a favor, también');
select pg_temp.confirmar();
select pg_temp.como(:'rev');
select pg_temp.verificar(public.saldo_silo(:'s1') = 3500 and pg_temp.pend(:'s1') -> 0 ->> 'sentido_contrario' = 'true' and pg_temp.pend(:'s1') -> 0 ->> 'supera_ajuste' = 'true' and pg_temp.alarma() ->> 'titulo' like '%superan el ajuste del conteo y van en sentido contrario al ajuste', '4 · el silo sigue en lo contado, con las dos alertas');
rollback to cuatro;
-- Silo que el conteo dejó en cero.
update public.conteos_silo set kg_sistema = 3000, kg_contado = 0 where id = :'c1';
select public.aprobar_ajuste_silo(:'c1', 'Silo barrido y vacío') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '3 hours', 9000)) = '', '4 · y con el silo contado en cero');
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 0 and pg_temp.cuadra(:'s1'), '4 · que sigue en cero');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.conteo_tardio__alerta(uuid)', 'execute') and not has_function_privilege('anon', 'public.conteo_tardio__alarmas()', 'execute') and not has_table_privilege('authenticated', 'public.conciliaciones_conteo', 'select'), 'las funciones internas y la tabla siguen cerradas');
rollback;
SQL
} > "$D/a.sql"
psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f "$D/a.sql" > "$D/s" 2>&1 || { tail -n 8 "$D/s"; exit 1; }
sed -n 's/.*NOTICE:  \(ok - .*\)/\1/p' "$D/s"

# ═════ 5 · Dos registros tardíos de personas y turnos distintos, a la vez ═════
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
{ preparar; cat <<'SQL'
select pg_temp.conteo(:'s1', 100000, 94000, now() - interval '4 hours', :'pla') as cs \gset
select public.aprobar_ajuste_silo(:'cs', 'Faltante del conteo') \g /dev/null
select 'IDS', :'rev', :'pla', :'s1', :'t', :'t2';
commit;
SQL
} | psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA" 2> "$D/s0" | grep '^IDS' > "$D/ids" || { tail -n 5 "$D/s0"; exit 1; }
IFS='|' read -r _ REV PLA S1 T1 T2 < "$D/ids"
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
cerrar() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$PLA\",\"role\":\"authenticated\"}', true); select public.asentar_estimado_turno('$1'); select pg_sleep($2); commit" > "$D/c$1" 2>&1 || true; }
cerrar "$T1" 1 & sleep 0.3; cerrar "$T2" 0 & wait
R=$("${Q[@]}" -c "select public.saldo_silo('$S1')::int || ' ' || count(*) || ' ' || bool_and(a.supera) || ' ' || min(a.acumulado_kg)::int from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id cross join lateral public.conteo_tardio__alerta(h.id) a where k.silo_id = '$S1' and h.estado = 'pendiente'")
[ "$R" = "86000 2 true -12000" ] || { echo "FALLÓ: dos tardíos a la vez: $R"; tail -n 4 "$D"/c*; exit 1; }
echo "ok - 5 · dos turnos tardíos a la vez, de 6.000 cada uno frente a un ajuste de 6.000: los dos salen con la alerta de lo acumulado"
