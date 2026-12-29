#!/usr/bin/env bash
# El último bulto de un lote con dos sesiones reales: una sola declaración, una sola salida y un solo ajuste. Datos inventados.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/669_ultimo_saco_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_669"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA"); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 5 "$D"/s* 2>/dev/null; exit 1; }
{ cat "$T/apoyo/666_base.sql"; cat <<'SQL'
select pg_temp.lote('HU-669-' || n, :'hi', 20) from generate_series(1, 3) n;
select pg_temp.pedido(:'cli', :'hi', :'dst', 700, 0) as p \gset
select pg_temp.camion(:'p', :'cli', :'org', :'dst', :'tr', :'ch', '669AAA') as aa \gset
select pg_temp.camion(:'p', :'cli', :'org', :'dst', :'tr', :'ch', '669BBB') as ab \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_ultimo_doble', 'Harina 669', 669, false, :'hi', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-669', 'Harina 669', :'hi', :'lin') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'hi', 'HU-669-G', public.erp__hoy() - 1, 'granel', 'en_produccion', 'produccion', 'terminado', 5000, :'silo') returning id as g \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'g', 'produccion', 5000);
select public.guardar_jefe_turno(null, 'Jefe 669', '669123', true) as jefe \gset
select 'IDS', :'alm', :'adm', :'ger', :'aa', :'ab', :'silo', :'hi', :'jefe';
commit;
SQL
} | "${Q[@]}" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ ALM ADM GER AA AB SILO PROD JEFE < "$D/ids"
sesion() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
juntas() { sesion 1 "$1" "$2" 1 & sleep 0.4; sesion 2 "$3" "$4" 0 & wait; ! grep -qi 'deadlock' "$D/s1" "$D/s2" || fallo "se trabaron entre sí"; }
dice() { grep -q "$2" "$D/s$1" || fallo "la sesión $1 debía decir: $2"; }
lote() { "${Q[@]}" -c "select id from public.lotes_producidos where codigo = 'HU-669-$1'"; }
saldo() { "${Q[@]}" -c "select saldo_unidades || '/' || saldo_kg::float8 from public.lotes_producidos where id = '$1'"; }
sacos() { "${Q[@]}" -c "select count(*) from public.lotes_ultimo_saco where lote_id = '$1' and anulado_en is null"; }
saco() { "${Q[@]}" -c "select id from public.lotes_ultimo_saco where lote_id = '$1' and anulado_en is null"; }
carga() { echo "select public.cargar_lotes_camion('$1', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('lote_id', '$2', 'cantidad', $3, 'kg_ultimo', nullif('$4', ''), 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 669'))), gen_random_uuid()::text)"; }

L=$(lote 1)
juntas "$ALM" "$(carga "$AA" "$L" 20 30)" "$ALM" "$(carga "$AB" "$L" 20 25)"
dice 2 "quedan 0"; [ "$(saldo "$L")" = 0/20 ] && [ "$(sacos "$L")" = 1 ] || fallo "dos camiones por el mismo último bulto: debía salir una vez ($(saldo "$L"))"
echo "ok - dos camiones a la vez por el mismo último bulto: sale una vez y se declara una vez"

U=$(saco "$L")
juntas "$ALM" "select public.saco_pedir_ajuste('$U')" "$ALM" "select public.saco_pedir_ajuste('$U')"
dice 2 "esperando aprobación"; [ "$("${Q[@]}" -c "select count(*) from public.ajustes_lote_solicitudes where lote_id = '$L'")" = 1 ] || fallo "debía quedar un solo ajuste pedido"
echo "ok - dos personas piden a la vez el ajuste: queda uno"
S=$("${Q[@]}" -c "select id from public.ajustes_lote_solicitudes where lote_id = '$L'")
juntas "$GER" "select public.aprobar_ajuste_lote('$S')" "$ADM" "select public.saco_conciliar('$U', 'Revisado con el ticket')"
[ "$(saldo "$L")" = 0/0 ] || fallo "aprobado el ajuste, el lote debía quedar en cero ($(saldo "$L"))"
[ "$("${Q[@]}" -c "select count(*) from public.movimientos_lote where lote_id = '$L' and tipo = 'ajuste'")" = 1 ] || fallo "debía haber un solo movimiento de ajuste"
echo "ok - aprobar el ajuste y conciliar a la vez deja un solo ajuste y el lote en cero"

# El último bulto y una carga parcial a la vez: el segundo ve que ya no es todo el lote.
L=$(lote 2)
juntas "$ALM" "$(carga "$AA" "$L" 5 "")" "$ALM" "$(carga "$AB" "$L" 20 30)"
dice 2 "quedan 15"; [ "$(saldo "$L")" = 15/750 ] && [ "$(sacos "$L")" = 0 ] || fallo "con una carga parcial en curso el último bulto debía rechazarse ($(saldo "$L"))"
echo "ok - si otra carga se lleva parte del lote, el último bulto no se declara sobre una cuenta vieja"

# Dos envasados a la vez, cada uno con su bulto incompleto, al mismo lote de sacos.
envasar() { echo "select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', '$SILO', 'producto_id', '$PROD', 'presentacion', 'saco_50', 'unidades', 10, 'jefe_id', '$JEFE', 'pin', '669123', 'kg_ultimo', '$1', 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 669'))"; }
juntas "$ADM" "$(envasar 20)" "$ADM" "$(envasar 35)"
dice 2 "solo puede haber uno"
[ "$("${Q[@]}" -c "select count(*) || '/' || sum(kg)::float8 from public.envasados_silo where silo_id = '$SILO'")" = 1/470 ] && [ "$("${Q[@]}" -c "select saldo_kg::float8 from public.lotes_producidos where codigo = 'HU-669-G'")" = 4530 ] || fallo "debía quedar un envasado de 470 kg"
echo "ok - dos envasados a la vez con bulto incompleto al mismo lote: queda uno y el silo descuenta una vez"
