#!/usr/bin/env bash
# HIS-EXT producido el mismo día del cierre pero cargado después: qué hace hoy el sistema. Deja escrita la regla aprobada
# («los que figuraban al cerrar, o producidos ese día o antes y cargados después») y sus límites; no la cambia.
# Usa los datos inventados de la prueba 613 y se deshace al final. Uso: bash supabase/tests/643_his_ext_mismo_dia.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
create function pg_temp.disp(t uuid) returns numeric language sql security definer as $$ select public.his_ext_disponible_turno(t) $$;
create function pg_temp.regla(d timestamptz) returns void language sql security definer as $$ update public.configuracion set valor = to_jsonb(d) where clave = 'turnos_02b_desde' $$;
grant execute on all functions in schema pg_temp to authenticated;
-- El turno cerró hace una hora. Los dos lotes se cargaron después: uno dice «producido hoy»; el otro, «producido mañana».
update public.turnos_planta set cerrado_en = now() - interval '1 hour' where id = :'t';
select (cerrado_en at time zone 'America/La_Paz')::date as dia from public.turnos_planta where id = :'t' \gset
select pg_temp.disp(:'t') as d0 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'his', 'QP-HOY', :'dia', 'granel', 'liberado', 'recepcion', 'subproducto', 700, :'h1'), (:'his', 'QP-MANANA', :'dia'::date + 1, 'granel', 'liberado', 'recepcion', 'subproducto', 900, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo in ('QP-HOY', 'QP-MANANA') and saldo_kg = 0;
select pg_temp.regla(now() + interval '1 day') \gset
select pg_temp.verificar(pg_temp.disp(:'t') = :d0, '1 · un turno anterior a la regla no recibe el lote cargado después de su cierre');
select pg_temp.regla(now() - interval '10 hours') \gset
select pg_temp.verificar(pg_temp.disp(:'t') = :d0 + 700, '2 · con la regla vigente, el lote del mismo día cargado una hora después del cierre SÍ queda disponible para el turno');
select pg_temp.verificar(public.his_ext__saldo_turno(:'t') = pg_temp.disp(:'t'), '2 · y el saldo que se descuenta usa el mismo criterio: el producido al día siguiente no entra');
-- El sistema conserva cuándo se cargó: con eso se puede exigir el respaldo de que existía antes, si Gerencia lo decide.
select pg_temp.verificar((select l.creado_en > t.cerrado_en and l.fecha_produccion = :'dia' from public.lotes_producidos l, public.turnos_planta t where l.codigo = 'QP-HOY' and t.id = :'t'), '3 · la hora de carga queda guardada y es posterior al cierre');
rollback;
SQL
} | psql -X -v ON_ERROR_STOP=1 -q -t -A -d "${1:?Falta la base}" > /dev/null
echo "HIS-EXT del mismo día: correcto"
