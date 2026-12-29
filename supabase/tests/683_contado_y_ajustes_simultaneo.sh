#!/usr/bin/env bash
# Contado rechazado y ajustes por peso con dos sesiones reales: rechazar, cobrar, cargar, salir, autorizar y confirmar a la vez. Datos inventados.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/683_contado_y_ajustes_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_683"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA"); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 6 "$D"/s* 2>/dev/null; exit 1; }
cp "$T/apoyo/666_base.sql" "$D/666_base.sql"; cp "$T/apoyo/682_contado.sql" "$D/682_contado.sql"
# Un cliente por nota: los cobros se aplican a la deuda más antigua del mismo cliente.
cat > "$D/datos.sql" <<'SQL'
\ir 682_contado.sql
select pg_temp.lote('HU-683-1', :'hi', 200) as l \gset
insert into public.terceros (nombre, documento) select 'Cliente 683 ' || n, '683000' || n from generate_series(1, 6) n;
select pg_temp.como(:'gg');
select pg_temp.cobrar(pg_temp.nota(t.id, :'yac', :'hi', 683000 + right(t.documento, 1)::int, 10), :'bs') from public.terceros t where t.documento like '683000%';
-- Las 2, 3, 4 y 6 ya tienen el cobro rechazado; la 1 y la 5 todavía no.
select public.erp_cobro_rechazar(cobro_id, 'Devuelto') from public.vl_notas where numero in (683002, 683003, 683004, 683006);
select pg_temp.como(:'con');
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', t.id, 'recibido', 500, 'medio', 'transferencia', 'cuenta_id', :'bs', 'referencia', 'B' || t.documento)) from public.terceros t where t.documento in ('6830002', '6830003');
-- Un viaje por tonelada facturado con otro peso, y otro de menos.
select tercero_id as tc from public.clientes where id = :'cli' \gset
select pg_temp.pedido(:'cli', :'hi', :'dst', 100, 10) as pe \gset
insert into public.erp_ventas (tipo, documento, tercero_id, pedido_id, producto_id, toneladas, moneda, precio_t, forma_pago, plazo_dias, estado) values ('nacional', 'pedido', :'tc', :'pe', :'hi', 5, 'BOB', 1000, 'credito', 30, 'aprobada') returning id as ve \gset
select pg_temp.como(:'alm');
select pg_temp.camion(:'pe', :'cli', :'org', :'dst', :'tr', :'ch', '683AAA') as ca \gset
select pg_temp.camion(:'pe', :'cli', :'org', :'dst', :'tr', :'ch', '683BBB') as cb \gset
select pg_temp.camion(:'pe', :'cli', :'org', :'dst', :'tr', :'ch', '683CCC') as cc \gset
select pg_temp.cargar(:'ca', :'l', 20, gen_random_uuid()::text), pg_temp.cargar(:'cb', :'l', 20, gen_random_uuid()::text), pg_temp.cargar(:'cc', :'l', 20, gen_random_uuid()::text);
update public.asignaciones set fin_carga = now() where id in (:'ca', :'cb', :'cc');
select pg_temp.como(:'gg');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '683-MAS', 'camiones', jsonb_build_array(:'ca'), 'kg', 1010, 'sacos', 20)), public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '683-MENOS', 'camiones', jsonb_build_array(:'cb'), 'kg', 990, 'sacos', 20)), public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '683-NC', 'camiones', jsonb_build_array(:'cc'), 'kg', 1010, 'sacos', 20));
select 'IDS', :'alm', :'con', :'gg', :'ger', :'l', :'bs';
commit;
SQL
"${Q[@]}" -f "$D/datos.sql" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ ALM CON GG GER L BS < "$D/ids"
sesion() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
juntas() { sesion 1 "$1" "$2" 1 & sleep 0.4; sesion 2 "$3" "$4" 0 & wait; ! grep -qi 'deadlock' "$D/s1" "$D/s2" || fallo "se trabaron entre sí"; }
dice() { grep -q "$2" "$D/s$1" || fallo "la sesión $1 debía decir: $2"; }
bien() { ! grep -q ERROR "$D/s$1" || fallo "la sesión $1 debía terminar bien"; }
uno() { "${Q[@]}" -c "$1"; }
nota() { uno "select id from public.vl_notas where numero = 68300$1"; }
estado() { uno "select n.estado || '/' || (select count(*) from public.vl_cargas c where c.nota_id = n.id and not devuelta) from public.vl_notas n where numero = 68300$1"; }
cargar() { echo "select public.vl_cargar('$(nota "$1")', (select jsonb_agg(jsonb_build_object('linea_id', id, 'lote_id', '$L', 'sacos', sacos)) from public.vl_lineas where nota_id = '$(nota "$1")'))"; }
rechazar() { echo "select public.erp_cobro_rechazar('$(uno "select cobro_id from public.vl_notas where numero = 68300$1")', 'Devuelto')"; }
confirmar() { echo "select public.erp_cobro_confirmar('$(uno "select id from public.erp_cobros where referencia = 'B683000$1'")')"; }
autorizar() { echo "select public.contado_autorizar('nota', '$(nota "$1")', 'Paga contra entrega, contrato vigente', 'Contrato 683')"; }

juntas "$GG" "$(rechazar 1)" "$ALM" "$(cargar 1)"
bien 1; dice 2 "no se carga"; [ "$(estado 1)" = lista/0 ] || fallo "se cargó con el cobro rechazado ($(estado 1))"
echo "ok - se rechaza el cobro mientras otra persona carga: la carga espera y se detiene"
juntas "$ALM" "$(cargar 5)" "$GG" "$(rechazar 5)"
bien 1; bien 2; [ "$(estado 5)" = cargada/1 ] || fallo "la carga que llegó primero vale ($(estado 5))"
sesion 1 "$ALM" "update public.vl_notas set estado = 'salio' where numero = 683005" 0; dice 1 "no puede salir"; [ "$(estado 5)" = cargada/1 ] || fallo "no debía salir"
echo "ok - si la carga llegó primero, el rechazo entra después y Portería no la deja salir"
juntas "$GG" "$(confirmar 2)" "$ALM" "$(cargar 2)"
bien 1; bien 2; [ "$(estado 2)" = cargada/1 ] || fallo "con el cobro confirmado debía cargarse ($(estado 2))"
echo "ok - se confirma el nuevo cobro mientras otra persona carga: se habilita sola"
juntas "$ALM" "$(cargar 3)" "$GG" "$(confirmar 3)"
dice 1 "no se carga"; bien 2; [ "$(estado 3)" = lista/0 ] || fallo "cargó antes de confirmarse"
juntas "$ALM" "$(cargar 3)" "$ALM" "$(cargar 3)"
bien 1; dice 2 "ERROR"; [ "$(estado 3)" = cargada/1 ] || fallo "dos personas cargan la misma nota: debía cargarse una vez ($(estado 3))"
echo "ok - dos personas cargan la misma nota: sale una vez, y el reintento avisa"
juntas "$GG" "$(autorizar 4)" "$GER" "$(autorizar 4)"
bien 1; bien 2; [ "$(uno "select count(*) from public.contado_autorizaciones where nota_id = '$(nota 4)'")" = 1 ] || fallo "debía quedar una autorización"
echo "ok - dos personas de Gerencia autorizan a la vez: queda una"
juntas "$GG" "$(autorizar 6)" "$ALM" "$(cargar 6)"
bien 1; bien 2; [ "$(estado 6)" = cargada/1 ] && [ "$(uno "select count(*) from public.contado_autorizacion_usos u join public.contado_autorizaciones a on a.id = u.autorizacion_id where a.nota_id = '$(nota 6)' and u.uso = 'carga'")" = 1 ] || fallo "autorizada, debía cargarse y anotar el uso"
echo "ok - quien carga mientras se autoriza espera, carga y queda anotado"

factura() { uno "select id from public.erp_facturas where numero = '683-$1'"; }
proponer() { echo "select public.conciliacion_ajuste_proponer('$(factura "$1")', $2, $3, 'Peso real de la carga')"; }
ajuste() { uno "select id from public.ventas_ajustes_peso where factura_id = '$(factura "$1")'"; }
juntas "$CON" "$(proponer MAS -10 null)" "$CON" "$(proponer MAS -10 null)"
bien 1; bien 2; [ "$(uno "select (select count(*) from public.ventas_ajustes_peso) || '/' || (select count(*) from public.erp_notas_credito where factura_id = '$(factura MAS)')")" = 1/1 ] || fallo "debía quedar una propuesta"
J=$(ajuste MAS)
juntas "$GG" "select public.conciliacion_ajuste_decidir('$J', true, null)" "$GG" "select public.conciliacion_ajuste_decidir('$J', true, null)"
bien 1; dice 2 "no está esperando"; [ "$(uno "select public.erp__saldo_factura('$(factura MAS)')::float8")" = 1000 ] || fallo "la nota de crédito debía restar una vez"
echo "ok - dos propuestas y dos confirmaciones a la vez: una nota de crédito y un solo descuento"
juntas "$CON" "$(proponer MENOS 10 "'683-C'")" "$CON" "$(proponer MENOS 10 "'683-C'")"
J=$(ajuste MENOS)
juntas "$GG" "select public.conciliacion_ajuste_decidir('$J', true, null)" "$GG" "select public.conciliacion_ajuste_decidir('$J', true, null)"
bien 1; dice 2 "no está esperando"; [ "$(uno "select count(*) || '/' || sum(importe)::float8 from public.erp_facturas where numero = '683-C'")" = 1/10 ] || fallo "debía emitirse una factura complementaria"
echo "ok - lo mismo por cobrar: una sola factura complementaria"
sesion 1 "$CON" "$(proponer NC -10 null)" 0; bien 1; J=$(ajuste NC)
juntas "$GG" "select public.erp_nc_decidir((select nota_credito_id from public.ventas_ajustes_peso where id = '$J'), true, null)" "$GG" "select public.conciliacion_ajuste_decidir('$J', false, 'No corresponde')"
bien 1; dice 2 "no está esperando"; [ "$(uno "select public.erp__saldo_factura('$(factura NC)')::float8")" = 1000 ] || fallo "vale la decisión que llegó primero"
echo "ok - decidida en Cobros y en la conciliación a la vez: vale la primera"
[ "$(uno "select count(*) from public.lotes_producidos where saldo_kg < 0 or saldo_unidades < 0")" = 0 ] || fallo "quedó un lote en negativo"
echo "ok - ningún lote queda en negativo"
