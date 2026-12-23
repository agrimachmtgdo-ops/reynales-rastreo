#!/usr/bin/env bash
# F5 · T07 con dos sesiones reales: dos pedidos de 70 sacos a la vez sobre 100. Borra lo que creó al terminar.
set -euo pipefail
DB="$1"; Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB"); D=$(mktemp -d)
"${Q[@]}" >/dev/null <<'SQL'
insert into auth.users (email) values ('alm577@reynales.test');
update public.usuarios set activo = true, perfiles = '{almacen}' where id = (select id from auth.users where email = 'alm577@reynales.test');
insert into public.clientes (razon_social, pais, nit_ruc) values ('Simultáneo 577', 'BO', '5770001');
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 577', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300);
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 577', 'terminado', 'HI', 'Sacos de 50 kg', 180);
with l as (insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, unidades_producidas, kg_producidos)
  select id, 'HI-577-0' || n, current_date, 'saco_50', 'liberado', 'inventario_inicial', 50, 2500 from public.productos, generate_series(1, 2) n where nombre = 'Harina 577' returning id)
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) select id, 'inventario_inicial', 50, 2500 from l;
insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, presentacion, orden_compra)
select c.id, 'x', p.id, u.id, 'DAP', 'confirmado', 3.5, current_date + 5, 'saco_50', n::text from public.clientes c, public.productos p, public.ubicaciones u, generate_series(1, 2) n
 where c.razon_social = 'Simultáneo 577' and p.nombre = 'Harina 577' and u.nombre = 'Destino 577';
SQL
U=$("${Q[@]}" -c "select id from auth.users where email = 'alm577@reynales.test'"); P=$("${Q[@]}" -c "select id from public.productos where nombre = 'Harina 577'"); C=$("${Q[@]}" -c "select id from public.clientes where razon_social = 'Simultáneo 577'")
limpiar() { "${Q[@]}" >/dev/null <<SQL
begin; set local session_replication_role = replica;
delete from public.exi_eventos where lote_id in (select id from public.lotes_producidos where producto_id = '$P'); delete from public.exi_reservas where producto_id = '$P';
delete from public.movimientos_lote where lote_id in (select id from public.lotes_producidos where producto_id = '$P'); delete from public.lotes_producidos where producto_id = '$P';
delete from public.pedidos where cliente_id = '$C'; delete from public.terceros where id = (select tercero_id from public.clientes where id = '$C'); delete from public.clientes where id = '$C';
delete from public.productos where id = '$P'; delete from public.ubicaciones where nombre = 'Destino 577'; delete from public.usuarios where id = '$U'; delete from auth.users where id = '$U'; commit;
SQL
rm -r "$D"; }
trap limpiar EXIT
reservar() { # pedido, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); select public.exi_reservar(jsonb_build_object('pedido_id', (select id from public.pedidos where cliente_id = '$C' and orden_compra = '$1'), 'cantidad', 70)); select pg_sleep($2); commit" > "$D/$1" 2>&1 || true
}
reservar 1 1 & sleep 0.3; reservar 2 0 & wait
T=$("${Q[@]}" -c "select string_agg(k, '+' order by k desc) from (select (sum(kg) / 50)::int::text as k from public.exi_reservas where producto_id = '$P' group by pedido_id) x")
[ "$T" = "70+30" ] || { echo "FALLÓ: dos reservas simultáneas de 70 sobre 100 debían dar 70+30 y dieron $T"; cat "$D"/*; exit 1; }
grep -q '"faltante_kg": 2000' "$D/2" || { echo "FALLÓ: el segundo pedido no informó su faltante de 40 sacos"; exit 1; }
echo "ok - T07 con dos sesiones: 70 + 30 = 100 y el faltante de 40 se informa"
