#!/usr/bin/env bash
# Todo turno cerrado con PIN está firmado, aunque no tenga registros: no se cancela, no se elimina, no se reabre ni pierde la firma,
# y lo que se corrige queda en el historial. Completa la 660. Datos inventados (base de la 642); se deshace. Uso: bash supabase/tests/687_turno_cerrado_con_pin.sh BASE
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"; BASE="${1:?Falta la base}"
{ sed '/^-- ═════ 1\. /,$d' "$AQUI/642_cancelar_con_operacion.sql"; cat <<'SQL'
create function pg_temp.sql(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlerrm; end $$;
grant execute on all functions in schema pg_temp to authenticated, service_role;
grant select, update, delete on public.turnos_planta to service_role;
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.verificar((select estado = 'cerrado' and jefe_cierre_id is not null and cerrado_en is not null from public.turnos_planta where id = :'t'), '1 · cerrado con el PIN del jefe');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno where turno_id = :'t' and tipo not in ('inicio', 'cierre') and anulado_en is null) and not exists (select 1 from public.turno_relevos where turno_id = :'t'), '1 · sin producción ni entrega registradas');
select to_jsonb(x) - 'actualizado_en' as antes from public.turnos_planta x where id = :'t' \gset
select pg_temp.soy('produccion') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.cancela(:'t') like 'El turno ya se entregó con la firma del jefe%', '2 · la función no lo cancela');
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t')) <> 'ok' or exists (select 1 from public.turnos_planta where id = :'t'), '2 · una sesión del panel no lo elimina');
reset role;
set role service_role;
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t')) like '%no se elimina%', '3 · con la clave de servicio no se elimina');
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''cancelado'' where id = %L', :'t')) like '%no se cancela%', '3 · ni se cancela');
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''abierto'' where id = %L', :'t')) like '%no vuelve a abrirse%', '3 · ni se reabre');
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set jefe_cierre_id = null where id = %L', :'t')) like '%firmas no se cambian%' and pg_temp.sql(format('update public.turnos_planta set cerrado_en = null where id = %L', :'t')) <> 'ok', '3 · ni pierde la firma o la hora');
reset role;
select pg_temp.verificar((select to_jsonb(x) - 'actualizado_en' = :'antes'::jsonb from public.turnos_planta x where id = :'t'), '3 · el turno quedó igual');
-- Una corrección permitida deja el dato anterior.
select cerrado_en as c0 from public.turnos_planta where id = :'t' \gset
update public.turnos_planta set cerrado_en = cerrado_en - interval '2 minutes' where id = :'t';
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial h where h.turno_id = :'t' and h.accion = 'correccion' and h.datos ->> 'tabla' = 'turnos_planta' and (h.datos #>> '{antes,cerrado_en}')::timestamptz = :'c0'::timestamptz), '4 · corregir la hora de cierre deja la anterior en el historial');
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_historial where turno_id = %L', :'t')) like '%no se borra%', '4 · y el historial no se borra');
rollback;
SQL
} | (cd "$AQUI" && psql -X -v ON_ERROR_STOP=1 -q -t -A -d "$BASE" 2>&1) | sed -n 's/.*NOTICE:  \(ok - [1-4] · .*\)/\1/p; /ERROR/p; /ERROR/q1'
echo "Turno cerrado con PIN sin registros: correcto"
