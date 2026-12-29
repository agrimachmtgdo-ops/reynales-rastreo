#!/usr/bin/env bash
# F5 · T07, T08 y saldo compartido con dos sesiones reales y las dos protecciones encendidas. Datos inventados.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/645_existencias_simultaneas.sh BASE
set -euo pipefail
COPIA="$1_645"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA"); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 5 "$D"/s* 2>/dev/null; exit 1; }
{ sed '/^select pg_temp.verificar(not has_table_privilege/,$d' "$T/576_existencias_reservas.sql"; cat <<'SQL'
update public.exi_politica set proteger_reservas = true, calidad_obligatoria = true;
select pg_temp.lote('HI-645-' || n, :'hi', 100, public.erp__hoy() + 90) from generate_series(1, 4) n;
-- Un pedido de 70 sacos por lote y cliente, con su camión.
create function pg_temp.camion(p_ped uuid, p_cli uuid, p_org uuid, p_dst uuid, p_tr uuid, p_ch uuid, p_placa text) returns uuid language plpgsql as $$
declare e uuid; m uuid; v uuid; a uuid;
begin
  insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (p_ped, 1, 3.5, public.erp__hoy(), public.erp__hoy() + 3, 'pendiente', 1) returning id into e;
  insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (p_cli, p_org, p_dst, e) returning id into m;
  insert into public.vehiculos (transportista_id, placa) values (p_tr, p_placa) returning id into v;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (m, p_tr, p_ch, v, 1) returning id into a;
  return a;
end $$;
select pg_temp.pedido(:'ca', :'hi', :'dst', 70, 5) as pa \gset
select pg_temp.pedido(:'cb', :'hi', :'dst', 70, 6) as pb \gset
select pg_temp.camion(:'pa', :'ca', :'org', :'dst', :'tr', :'ch', '645AAA') as aa \gset
select pg_temp.camion(:'pb', :'cb', :'org', :'dst', :'tr', :'ch', '645BBB') as ab \gset
-- Un silo con harina liberada para envasar dos veces al mismo lote de sacos.
insert into auth.users (email) values ('adm645@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_simultanea', 'Harina 645', 645, false, :'hi', 1000, 'estimado', 0.70) returning id as lin \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-645', 'Harina 645', :'hi', :'lin') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'hi', 'HI-645-G', public.erp__hoy() - 1, 'granel', 'en_produccion', 'produccion', 'terminado', 5000, :'silo') returning id as g \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'g', 'produccion', 5000);
select pg_temp.como(:'adm');
select public.guardar_jefe_turno(null, 'Jefe 645', '645123', true) as jefe \gset
create function pg_temp.envasar(p_silo uuid, p_prod uuid, p_jefe uuid) returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', p_silo, 'producto_id', p_prod, 'presentacion', 'saco_50', 'unidades', 10, 'jefe_id', p_jefe, 'pin', '645123')) $$;
select pg_temp.envasar(:'silo', :'hi', :'jefe') as v1 \gset
select pg_temp.envasar(:'silo', :'hi', :'jefe') as v2 \gset
select 'IDS', :'alm', :'adm', :'pa', :'pb', :'aa', :'ab', :'v1'::jsonb ->> 'id', :'v2'::jsonb ->> 'id', :'v2'::jsonb -> 'partes' -> 0 ->> 'lote_id', :'g', (:'v1'::jsonb -> 'partes' -> 0 ->> 'lote_id') = (:'v2'::jsonb -> 'partes' -> 0 ->> 'lote_id');
commit;
SQL
} | "${Q[@]}" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ ALM ADM PA PB AA AB ENV1 ENV2 LSACOS LSILO MISMO < "$D/ids"
[ "$MISMO" = t ] || fallo "los dos envasados debían ir al mismo lote de sacos"
sesion() { # salida, usuario, consulta, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
lote() { "${Q[@]}" -c "select id from public.lotes_producidos where codigo = 'HI-645-$1'"; }
# Sacos de un lote: retenidos/reservados/disponibles/en carga.
estado() { "${Q[@]}" -c "select concat_ws('/', (retenido_kg / 50)::int, (reservado_kg / 50)::int, (disponible_kg / 50)::int, (en_carga_kg / 50)::int) from public.exi__lotes(array['$1'::uuid])"; }
reserva() { echo "select public.exi_reservar(jsonb_build_object('pedido_id', '$1', 'lote_id', '$2', 'cantidad', $3))"; }
L=$(lote 1)
sesion 1 "$ALM" "$(reserva "$PA" "$L" 70)" 1 & sleep 0.4; sesion 2 "$ALM" "$(reserva "$PB" "$L" 70)" 0 & wait
[ "$(estado "$L")" = "0/100/0/0" ] && grep -q '"faltante_kg": 2000' "$D/s2" || fallo "T07: 70 y 70 sobre 100 debían reservar 100 en total e informar 40 de faltante ($(estado "$L"))"
echo "ok - T07: dos pedidos de 70 a la vez reservan 100 y al segundo se le informan 40 de faltante"
# Los dos camiones cargan a la vez. Quedan 60 en el piso, pero 30 son del primero: el segundo solo puede llevar sus 30.
sesion 1 "$ALM" "select public.cargar_lote_producido('$AA', '$L', 40)" 1 & sleep 0.4; sesion 2 "$ALM" "select public.cargar_lote_producido('$AB', '$L', 31)" 0 & wait
[ "$(estado "$L")" = "0/60/0/40" ] && grep -q "solo se cargan 30 sacos" "$D/s2" || fallo "protección encendida: el segundo camión debía quedar en 30 sacos ($(estado "$L"))"
echo "ok - C18: protección encendida, dos camiones a la vez: el primero carga 40 de sus 70 y el otro no pasa de sus 30"
# Los pedidos se agrandan para seguir usándolos con otros lotes.
"${Q[@]}" -c "update public.pedidos set toneladas = 100 where id in ('$PA', '$PB')"

# Calidad retiene 60 mientras Almacén reserva 70: se reserva lo que quedó liberado.
L=$(lote 2)
sesion 1 "$ALM" "select public.exi_retener('$L', 60, 'Muestra dudosa')" 1 & sleep 0.4; sesion 2 "$ALM" "$(reserva "$PB" "$L" 70)" 0 & wait
[ "$(estado "$L")" = "60/40/0/0" ] || fallo "T08: retener 60 y reservar 70 a la vez debía dejar 60 retenidos y 40 reservados ($(estado "$L"))"
echo "ok - T08: retener y reservar a la vez no ofrece lo retenido"
# Dos personas liberan la misma retención: 50 y 50 sobre 60. La segunda no puede pasar de lo que queda.
R=$("${Q[@]}" -c "select id from public.exi_retenciones where lote_id = '$L'")
sesion 1 "$ALM" "select public.exi_retencion_decidir('$R', 'liberar', 50, 'Segundo análisis conforme')" 1 & sleep 0.4; sesion 2 "$ALM" "select public.exi_retencion_decidir('$R', 'liberar', 50, 'Segundo análisis conforme')" 0 & wait
[ "$(estado "$L")" = "10/40/50/0" ] && grep -q "Solo quedan 10 sacos retenidos" "$D/s2" || fallo "T08: dos liberaciones a la vez debían liberar 50 una vez ($(estado "$L"))"
echo "ok - T08: dos liberaciones parciales a la vez liberan una sola vez"

# Se anulan a la vez los dos envasados de un mismo lote (10 y 10 sacos): no puede quedar ninguno.
sesion 1 "$ADM" "select public.anular_envasado_silo('$ENV1', 'Envasado repetido')" 1 & sleep 0.4; sesion 2 "$ADM" "select public.anular_envasado_silo('$ENV2', 'Envasado repetido')" 0 & wait
for x in "$LSACOS" "$LSILO"; do
  S=$("${Q[@]}" -c "select l.saldo_kg::int || ' en el saldo y ' || (select sum(kg)::int from public.movimientos_lote where lote_id = l.id) || ' en los movimientos' from public.lotes_producidos l where l.id = '$x'")
  case "$S" in "0 en el saldo y 0 en los movimientos" | "5000 en el saldo y 5000 en los movimientos") ;; *) fallo "dos movimientos a la vez: el saldo debía ser la suma de los movimientos y hay $S (kg)" ;; esac
done
echo "ok - dos anulaciones a la vez sobre un lote: el saldo es la suma de sus movimientos"
