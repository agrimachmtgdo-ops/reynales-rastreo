#!/usr/bin/env bash
# Decisión 7 · Rechazar un cobro de un mes cerrado con dos sesiones a la vez.
#   1. El mismo cobro rechazado desde dos sesiones: una sola reversión; la segunda recibe el aviso.
#   2. Rechazar un cobro mientras otra sesión confirma otro del mismo cliente, en los dos órdenes: la factura queda pagada una vez.
#   3. Rechazar un cobro con saldo a favor mientras otra sesión lo aplica a una factura nueva: ninguna aplicación queda vigente.
#   4. Confirmar y rechazar el mismo cobro a la vez: se atienden en orden, sin trabarse.
# Usa sesiones reales de psql (una espera a la otra). Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
DB="$1_671"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
"${Q[@]}" >/dev/null <<'SQL'
select date_trunc('month', public.erp__hoy() - interval '1 month')::date as mp \gset
insert into auth.users (email) values ('gg671@prueba.test'), ('jaf671@prueba.test');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = (select id from auth.users where email = 'gg671@prueba.test');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = (select id from auth.users where email = 'jaf671@prueba.test');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) select id, case email when 'gg671@prueba.test' then 'gerente_general' else 'jefe_adm_financiero' end from auth.users where email like '%671@prueba.test';
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 671', 'BOB', 'corriente', 'banco', '0671');
insert into public.terceros (nombre, documento) select 'Cliente ' || n || ' 671', '671000' || n from generate_series(1, 5) n;
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) select 'F671-' || n, t.id, :'mp', 'BOB', 1, 100, true, :'mp' from generate_series(1, 4) n join public.terceros t on t.documento = '671000' || n;
-- El mes pasado se cobró y se confirmó todo; el cliente 4 pagó 100 de más.
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, referencia, estado, registrado_por, confirmado_en)
select 'cobro', t.id, :'mp'::date + 2, 'BOB', 1, x.monto, 'transferencia', c.id, x.ref, 'confirmado', u.id, :'mp'::date + interval '2 days 12 hours'
  from (values ('6710001', '1a', 100), ('6710002', '2a', 100), ('6710003', '3a', 100), ('6710004', '4a', 200)) x (doc, ref, monto) join public.terceros t on t.documento = x.doc, public.cuentas_bancarias c, auth.users u where c.banco = 'Banco 671' and u.email = 'jaf671@prueba.test';
select public.erp__aplicar_cobros(id, 'BOB') from public.terceros where documento like '671000%';
insert into public.erp_meses (mes, estado) select g::date, 'cerrado' from generate_series(public.erp__primer_mes(), :'mp'::date, interval '1 month') g on conflict (mes) do update set estado = 'cerrado' where erp_meses.estado <> 'cerrado';
create table public.t671 as select public.erp__cierre_paquete(:'mp') - 'generado_en' p;
-- Este mes: otros cobros por confirmar y una factura nueva del cliente 4, todavía sin aplicar.
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, referencia, estado, registrado_por)
select 'cobro', t.id, public.erp__hoy(), 'BOB', 1, 100, 'transferencia', c.id, x.ref, 'registrado', u.id
  from (values ('6710002', '2b'), ('6710003', '3b'), ('6710005', '5a')) x (doc, ref) join public.terceros t on t.documento = x.doc, public.cuentas_bancarias c, auth.users u where c.banco = 'Banco 671' and u.email = 'jaf671@prueba.test';
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) select 'F671-4N', id, public.erp__hoy(), 'BOB', 1, 100, true, public.erp__hoy() from public.terceros where documento = '6710004';
SQL
# $1: archivo de salida; $2: instrucción; $3: segundos con la transacción abierta; $4: rol (vacío: el dueño de la base, como las tareas internas).
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = 'gg671@prueba.test'), 'role', 'authenticated')::text, true);
${4-set local role authenticated;}
select $2;
select pg_sleep($3);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" 2 "${5-set local role authenticated;}" & local p=$!; sleep 0.7; sesion "$3" "$4" 0 || true; wait $p; }
cobro() { echo "(select id from public.erp_cobros where referencia = '$1')"; }
rechazar() { echo "public.erp_cobro_revertir($(cobro "$1"), 'El banco lo devolvió', null, null)"; }
confirmar() { echo "public.erp_cobro_confirmar($(cobro "$1"))"; }
saldo() { "${Q[@]}" -c "select public.erp__saldo_factura(id) from public.erp_facturas where numero = '$1'"; }
salidas() { "${Q[@]}" -c "select count(*) || ' ' || coalesce(sum(monto), 0) from public.erp__movimientos() where origen_tipo = 'cobro_revertido' and origen_id = $(cobro "$1")"; }
vigentes() { "${Q[@]}" -c "select coalesce(string_agg(k.referencia || ' ' || a.monto, ', ' order by k.referencia), 'ninguna') from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id join public.terceros t on t.id = k.tercero_id where a.activa and t.documento = '$1'"; }

a_la_vez 1x "$(rechazar 1a)" 1y "$(rechazar 1a)"
exigir "$(grep -c 'ya está rechazado' "$D/1y")" 1 "el mismo cobro: la segunda sesión recibe el aviso"
sesion 1z "$(rechazar 1a)" 0 || true
exigir "$(grep -c 'ya está rechazado' "$D/1z") $(salidas 1a) $(saldo F671-1)" "1 1 -100.00 100.00" "ni el reintento: una sola salida de 100 y la deuda vuelve una vez"

a_la_vez 2x "$(rechazar 2a)" 2y "$(confirmar 2b)"
exigir "$(saldo F671-2) $(vigentes 6710002)" "0.00 2b 100.00" "rechazar y, a la vez, confirmar otro: la factura queda pagada una vez, por el nuevo"
a_la_vez 3x "$(confirmar 3b)" 3y "$(rechazar 3a)"
exigir "$(saldo F671-3) $(vigentes 6710003) $(salidas 3a)" "0.00 3b 100.00 1 -100.00" "en el otro orden, lo mismo"

a_la_vez 4x "public.erp__aplicar_cobros((select id from public.terceros where documento = '6710004'), 'BOB')" 4y "$(rechazar 4a)" ""
exigir "$(vigentes 6710004) $(saldo F671-4) $(saldo F671-4N)" "ninguna 100.00 100.00" "rechazar mientras otra sesión lo aplica: ninguna aplicación queda vigente y se deben las dos facturas"

a_la_vez 5x "$(confirmar 5a)" 5y "$(rechazar 5a)"
exigir "$(grep -ci 'deadlock' "$D/5x" "$D/5y" | cut -d: -f2 | paste -sd+ | bc) $("${Q[@]}" -c "select estado from public.erp_cobros where referencia = '5a'") $(vigentes 6710005)" "0 rechazado ninguna" "confirmar y rechazar el mismo cobro a la vez: en orden y sin trabarse"

exigir "$("${Q[@]}" -c "select public.erp__cierre_paquete(date_trunc('month', public.erp__hoy() - interval '1 month')::date) - 'generado_en' = p from public.t671")" t "después de todo, el paquete del mes cerrado es idéntico"
