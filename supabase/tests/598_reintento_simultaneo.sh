#!/usr/bin/env bash
# Venta local a crédito: el mismo formulario enviado dos veces a la vez, en dos sesiones, deja una sola nota. Borra lo que creó al terminar.
set -euo pipefail
DB="$1"; Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB"); D=$(mktemp -d)
"${Q[@]}" >/dev/null <<'SQL'
insert into auth.users (email) values ('ven598@reynales.test');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = (select id from auth.users where email = 'ven598@reynales.test');
insert into public.clientes (razon_social, pais, nit_ruc) values ('Simultáneo 598', 'BO', '5980001');
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 598', 'terminado', 'HI', 'Sacos de 50 kg', 180);
insert into public.vl_precios (unidad_id, producto_id, precio_saco, vigente_desde) select u.id, p.id, 230, public.erp__hoy() from public.unidades_negocio u, public.productos p where u.nombre = 'Yacuiba' and p.nombre = 'Harina 598';
SQL
U=$("${Q[@]}" -c "select id from auth.users where email = 'ven598@reynales.test'"); P=$("${Q[@]}" -c "select id from public.productos where nombre = 'Harina 598'")
C=$("${Q[@]}" -c "select tercero_id from public.clientes where razon_social = 'Simultáneo 598'"); Y=$("${Q[@]}" -c "select id from public.unidades_negocio where nombre = 'Yacuiba'")
N=$("${Q[@]}" -c "select siguiente from public.vl_plantas where unidad_id = '$Y'")
limpiar() { "${Q[@]}" >/dev/null <<SQL
begin; set local session_replication_role = replica;
delete from public.vl_lineas where producto_id = '$P'; delete from public.vl_notas where tercero_id = '$C'; delete from public.vl_precios where producto_id = '$P'; delete from public.productos where id = '$P';
delete from public.clientes where tercero_id = '$C'; delete from public.erp_tercero_roles where tercero_id = '$C'; delete from public.terceros where id = '$C';
update public.vl_plantas set siguiente = $N where unidad_id = '$Y'; delete from public.usuarios where id = '$U'; delete from auth.users where id = '$U'; commit;
SQL
rm -r "$D"; }
trap limpiar EXIT
enviar() { # salida, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); select public.vl_nota_registrar(jsonb_build_object('unidad_id', '$Y', 'tercero_id', '$C', 'forma_pago', 'credito', 'plazo_dias', 30, 'clave', 'bbbbbbbb-0000-4000-8000-000000000598', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', '$P', 'sacos', 31)))); select pg_sleep($2); commit" 2>&1 | grep -oE '^[0-9a-f-]{36}$|ERROR.*' > "$D/$1" || true
}
enviar 1 1 & sleep 0.3; enviar 2 0 & wait
[ "$("${Q[@]}" -c "select count(*) from public.vl_notas where tercero_id = '$C'")" = 1 ] && cmp -s "$D/1" "$D/2" && [ -s "$D/1" ] || { echo "FALLÓ: dos envíos simultáneos debían dar la misma nota"; cat "$D"/*; exit 1; }
echo "ok - dos envíos simultáneos del mismo formulario: una sola nota"
