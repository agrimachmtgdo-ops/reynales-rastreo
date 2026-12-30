#!/usr/bin/env bash
# HIS-EXT con respaldo, dos sesiones a la vez: ni dos respaldos del mismo ingreso, ni dos declaraciones que pasen lo que había al cierre.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/661_his_ext_respaldo_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_661"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\""
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
update public.configuracion set valor = to_jsonb(now() - interval '10 hours') where clave = 'turnos_respaldo_desde';
update public.turnos_planta set cerrado_en = now() - interval '1 hour' where id in (:'t', :'t2');
update public.movimientos_lote m set creado_en = now() - interval '3 days' from public.lotes_producidos l where l.id = m.lote_id and l.codigo like 'Q_-613-_';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'his', 'QP-661', (now() at time zone 'America/La_Paz')::date - 1, 'granel', 'liberado', 'recepcion', 'subproducto', 1000, :'h1') returning id as l661 \gset
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', 1000 from public.lotes_producidos where codigo = 'QP-661' and saldo_kg = 0;
select 'IDS', :'t', :'t2', :'tab', :'pro', (select id from public.movimientos_lote where lote_id = :'l661' and kg > 0), to_char((now() - interval '3 hours') at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI');
commit;
SQL
} | "${Q[@]}" 2>/dev/null | grep '^IDS' > "$D/ids" || { echo "FALLÓ: no se pudieron preparar los turnos de prueba"; exit 1; }
IFS='|' read -r _ T1 T2 U P M H < "$D/ids"
fallo() { echo "FALLÓ: $1"; cat "$D"/s*; exit 1; }
sesion() { # salida, usuario, orden, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); select $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true
}
respaldo() { echo "public.his_ext_respaldo_registrar('$1', '$2', '{\"movimiento\":\"$M\",\"hora\":\"$H\",\"kg\":1000,\"documento\":\"Boleta 0661\",\"motivo\":\"Se guardó al volver la luz\"}')"; }
declarar() { echo "public.registrar_his_ext_turno('$1', '$2', $3, 'pesado', 'Balanza de planta', true)"; }
usado() { "${Q[@]}" -c "select coalesce(sum(kg), 0)::int from public.eventos_turno where tipo = 'consumo' and clase = 'subproducto' and anulado_en is null and turno_id in ('$T1', '$T2')"; }
minimo() { "${Q[@]}" -c "select min(saldo_kg)::int from public.lotes_producidos where codigo in ('QP-613-1', 'QP-661')"; }
# 1. Dos personas respaldan el mismo ingreso para dos turnos.
sesion 1 "$P" "$(respaldo "$T1" 00000000-0000-4000-8000-000000661001)" 1 & sleep 0.4; sesion 2 "$P" "$(respaldo "$T2" 00000000-0000-4000-8000-000000661002)" 0 & wait
[ "$("${Q[@]}" -c "select count(*) from public.his_ext_respaldos where anulado_en is null")" = 1 ] && grep -q "ya tiene respaldo" "$D/s2" || fallo "un ingreso debía quedar con un solo respaldo"
echo "ok - dos respaldos a la vez del mismo ingreso: queda uno"
# 2. Había 4.900 + 1.000 kg al cierre y cada turno pide 3.500 a la vez.
sesion 3 "$U" "$(declarar "$T1" 00000000-0000-4000-8000-000000661003 3500)" 1 & sleep 0.4; sesion 4 "$U" "$(declarar "$T2" 00000000-0000-4000-8000-000000661004 3500)" 0 & wait
[ "$(usado)" = 3500 ] && grep -q "Quedan 2.400,0 kg" "$D/s4" || fallo "la segunda declaración debía ver solo 2.400 kg"
echo "ok - dos declaraciones a la vez: la segunda ve lo que dejó la primera"
# 3. El resto exacto entra, y no queda nada en negativo.
sesion 5 "$U" "$(declarar "$T2" 00000000-0000-4000-8000-000000661005 2400)" 0
[ "$(usado)/$(minimo)" = "5900/0" ] || fallo "el resto exacto debía entrar y dejar los lotes en cero"
echo "ok - el resto exacto entra y ningún lote queda en negativo"
