#!/usr/bin/env bash
# Reservas y cargas con dos sesiones reales, con la protección de reservas apagada y encendida. Datos inventados.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/667_reservas_simultaneas.sh BASE
set -euo pipefail
COPIA="$1_667"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA"); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
fallo() { echo "FALLÓ ($V): $1"; tail -n 5 "$D"/s* 2>/dev/null; exit 1; }
V=preparación
{ sed '/^select pg_temp.verificar(not (select proteger_reservas/,$d' "$T/666_reservas_y_pedidos_cerrados.sql"; cat <<'SQL'
select tercero_id as ter from public.clientes where id = :'cli' \gset
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
create function pg_temp.nota(p_ter uuid, p_yac uuid, p_prod uuid, p_num int, p_sacos int) returns uuid language plpgsql as $$
declare n uuid; l uuid;
begin
  insert into public.vl_notas (codigo, numero, unidad_id, tercero_id, modalidad, forma_pago, estado, fecha, total_lista, total)
  values ('NV-' || p_num, p_num, p_yac, p_ter, 'retiro', 'contado', 'lista', public.erp__hoy(), 1000, 1000) returning id into n;
  insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
  values (n, 1, p_prod, 'saco_50', 50, p_sacos, 50, 50, 0, 1000) returning id into l;
  return l;
end $$;
-- Por vuelta: seis lotes, pedidos de 70 sacos con su camión y dos notas de venta.
create temp table t as
select v, n, pg_temp.lote('HU-667-' || v || n, :'hi', 100) as lote, p, null::uuid as asig, pg_temp.nota(:'ter', :'yac', :'hi', 667000 + v * 100 + n, 70) as linea
from generate_series(0, 1) v, generate_series(1, 9) n, lateral (select pg_temp.pedido(:'cli', :'hi', :'dst', 70, 10) as p where v is not null and n is not null) x;
update t set asig = pg_temp.camion(p, :'cli', :'org', :'dst', :'tr', :'ch', '667A' || v || n);
create table public.prueba_667 as select * from t;
create table public.prueba_667_u as select :'alm'::uuid as alm, :'ger'::uuid as ger;
commit;
SQL
} | "${Q[@]}" > /dev/null 2> "$D/s0" || fallo "no se pudieron preparar los datos"
ALM=$("${Q[@]}" -c "select alm from prueba_667_u"); GER=$("${Q[@]}" -c "select ger from prueba_667_u")
sesion() { # salida, usuario, consulta, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
# La primera sesión sostiene su transacción un segundo; la segunda llega en el medio.
juntas() { sesion 1 "$1" "$2" 1 & sleep 0.4; sesion 2 "$3" "$4" 0 & wait; ! grep -qi 'deadlock' "$D/s1" "$D/s2" || fallo "se trabaron entre sí"; }
dato() { "${Q[@]}" -c "select $1 from prueba_667 where v = $VN and n = $2"; }
# Sacos de un lote: reservados/disponibles/en carga.
estado() { "${Q[@]}" -c "select concat_ws('/', (reservado_kg / 50)::int, (disponible_kg / 50)::int, (en_carga_kg / 50)::int) from public.exi__lotes(array['$1'::uuid])"; }
reserva() { echo "select public.exi_reservar(jsonb_strip_nulls(jsonb_build_object('pedido_id', '$1', 'lote_id', '$2', 'cantidad', $3, 'uid', nullif('${4:-}', ''))))"; }
carga() { echo "select public.cargar_lotes_camion('$1', jsonb_build_array(jsonb_build_object('lote_id', '$2', 'cantidad', $3)), '$4')"; }
queda() { [ "$(estado "$1")" = "$2" ] || fallo "$3 (hay $(estado "$1") y se esperaba $2)"; echo "ok - $V: $3"; }
dice() { grep -q "$2" "$D/s$1" || fallo "la sesión $1 debía decir: $2"; }
for VN in 0 1; do
  if [ $VN = 0 ]; then V="protección apagada"; else V="protección encendida"; "${Q[@]}" -c "update public.exi_politica set proteger_reservas = true"; fi

  L=$(dato lote 1); P=$(dato p 1)
  juntas "$ALM" "$(reserva "$P" "$L" 40)" "$ALM" "$(reserva "$P" "$L" 40)"
  dice 2 "solo le falta reservar 37 sacos"; queda "$L" 40/60/0 "dos reservas a la vez del mismo pedido no gastan dos veces la tolerancia"

  L=$(dato lote 2); P=$(dato p 2); P2=$(dato p 1)
  "${Q[@]}" -c "update public.pedidos set toneladas = toneladas + 5 where id = '$P2'"
  juntas "$ALM" "$(reserva "$P" "$L" 70)" "$ALM" "$(reserva "$P2" "$L" 70)"
  dice 2 '"faltante_kg": 2000'; queda "$L" 100/0/0 "dos pedidos a la vez sobre 100 sacos reservan 100 y al segundo se le informa lo que falta"

  L=$(dato lote 3); P=$(dato p 3); LIN=$(dato linea 3)
  juntas "$ALM" "$(reserva "$P" "$L" 70)" "$ALM" "select public.exi_reservar(jsonb_build_object('linea_id', '$LIN', 'lote_id', '$L', 'cantidad', 70))"
  dice 2 '"faltante_kg": 2000'; queda "$L" 100/0/0 "exportación y venta local a la vez sobre 100 sacos reservan 100"

  # Cargar y reservar para el mismo pedido, en los dos órdenes: entre camión y reserva nunca más de lo que pide.
  L=$(dato lote 4); P=$(dato p 4); A=$(dato asig 4)
  juntas "$ALM" "$(carga "$A" "$L" 40 "uid-667-$VN-4")" "$ALM" "$(reserva "$P" "$L" 60)"
  dice 2 "solo le falta reservar 37 sacos"; queda "$L" 0/60/40 "reservar mientras se carga el mismo pedido cuenta lo que ya subió"
  L=$(dato lote 5); P=$(dato p 5); A=$(dato asig 5)
  juntas "$ALM" "$(reserva "$P" "$L" 70)" "$ALM" "$(carga "$A" "$L" 40 "uid-667-$VN-5")"
  queda "$L" 30/30/40 "cargar mientras se reserva el mismo pedido usa su reserva"

  # Reserva de una venta contra la carga de otra.
  L=$(dato lote 6); P=$(dato p 6); A=$(dato asig 7)
  juntas "$ALM" "$(reserva "$P" "$L" 70)" "$ALM" "$(carga "$A" "$L" 50 "uid-667-$VN-6")"
  if [ $VN = 1 ]; then queda "$L" 70/30/0 "otra venta no se lleva lo que se está reservando"
  else [ "$("${Q[@]}" -c "select count(*) from public.cargas_lote where asignacion_id = '$A'")" = 1 ] || fallo "apagada, la otra venta carga como hasta ahora"
    "${Q[@]}" -c "select set_config('request.jwt.claims', '{\"sub\":\"$GER\",\"role\":\"authenticated\"}', false); select public.exi_proteccion_revisar() -> 'lotes'" | grep -q "HU-667-06" || fallo "la comprobación debía mostrar el lote sobreasignado"
    echo "ok - $V: la otra venta carga como hasta ahora y la comprobación muestra el lote sobreasignado"; fi

  # La misma solicitud enviada dos veces a la vez.
  L=$(dato lote 7); P=$(dato p 7)
  [ $VN = 1 ] || { L=$(dato lote 8); P=$(dato p 8); }
  juntas "$ALM" "$(reserva "$P" "$L" 30 "uid-667-$VN-r")" "$ALM" "$(reserva "$P" "$L" 30 "uid-667-$VN-r")"
  dice 2 '"repetida": true'; queda "$L" 30/70/0 "la misma reserva enviada dos veces a la vez aparta una sola vez"
  A=$("${Q[@]}" -c "select asig from prueba_667 where p = '$P'")
  juntas "$ALM" "$(carga "$A" "$L" 30 "uid-667-$VN-c")" "$ALM" "$(carga "$A" "$L" 30 "uid-667-$VN-c")"
  dice 2 '"repetida": true'; queda "$L" 0/70/30 "la misma carga enviada dos veces a la vez sube una sola vez"

  # Quitar la carga mientras otra persona cierra el pedido, en los dos órdenes: la reserva no queda viva.
  C=$("${Q[@]}" -c "select id from public.cargas_lote where asignacion_id = '$A'")
  CERRAR="update public.pedidos set estado = 'cumplido', cerrado_en = now(), cierre_motivo = 'otro' where id = '$P'"
  if [ $VN = 0 ]; then juntas "$ALM" "select public.quitar_lote('$C')" "$ALM" "$CERRAR"; else juntas "$ALM" "$CERRAR" "$ALM" "select public.quitar_lote('$C')"; fi
  queda "$L" 0/100/0 "quitar la carga mientras se cierra el pedido no deja viva su reserva"

  # Los últimos sacos: un camión y una nota de venta a la vez.
  L=$(dato lote 9); A=$(dato asig 9); LIN=$(dato linea 9); N=$("${Q[@]}" -c "select nota_id from public.vl_lineas where id = '$LIN'")
  juntas "$ALM" "$(carga "$A" "$L" 60 "uid-667-$VN-9")" "$ALM" "select public.vl_cargar('$N', jsonb_build_array(jsonb_build_object('linea_id', '$LIN', 'lote_id', '$L', 'sacos', 70)))"
  queda "$L" 0/40/60 "un camión y una venta local a la vez no sacan más de lo que hay"
done
