#!/usr/bin/env bash
# F7 (A16) · Dos personas cancelan a la vez la misma cuota de un préstamo: entra un solo pago y la segunda recibe el aviso.
# Usa sesiones reales (una espera a la otra). Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
DB="$1_584"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
"${Q[@]}" >/dev/null <<'SQL'
insert into auth.users (email) values ('jaf584@prueba.test');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = (select id from auth.users where email = 'jaf584@prueba.test');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) select id, 'jefe_adm_financiero' from auth.users where email = 'jaf584@prueba.test';
insert into public.terceros (nombre, documento) values ('Acreedor 584', '5840001');
insert into public.cuentas_bancarias (banco, moneda, tipo, clase) values ('Caja 584', 'BOB', 'efectivo', 'caja');
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) select id, public.erp__hoy() - 5, 5000, 'aprobado' from public.cuentas_bancarias where banco = 'Caja 584';
insert into public.tes_prestamos (tercero_id, moneda, capital, capital_original, fecha, contrato, inicial, desembolsado_en, corte, estado) select id, 'BOB', 1000, 1000, public.erp__hoy() - 5, 'C-584', true, public.erp__hoy() - 5, public.erp__hoy() - 1, 'aprobado' from public.terceros where documento = '5840001';
insert into public.tes_prestamo_planes (prestamo_id, numero, estado, motivo) select id, 1, 'vigente', 'Plan' from public.tes_prestamos where contrato = 'C-584';
insert into public.tes_prestamo_cuotas (prestamo_id, plan_id, numero, vence, capital, interes) select prestamo_id, id, 1, public.erp__hoy(), 1000, 50 from public.tes_prestamo_planes;
SQL
U=$("${Q[@]}" -c "select id from auth.users where email = 'jaf584@prueba.test'"); C=$("${Q[@]}" -c "select id from public.tes_prestamo_cuotas where prestamo_id = (select id from public.tes_prestamos where contrato = 'C-584')")
K=$("${Q[@]}" -c "select id from public.cuentas_bancarias where banco = 'Caja 584'")
pagar() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); select public.tes_prestamo_pagar('$C', '$K', public.erp__hoy(), '{\"capital\":1000,\"interes\":50}', 'R-$1'); select pg_sleep($2); commit" > "$D/$1" 2>&1 || true; }
pagar a 1 & sleep 0.4; pagar b 0 & wait
exigir "$("${Q[@]}" -c "select count(*) || ' ' || sum(monto) from public.tes_prestamo_movs where estado = 'hecho'")" "1 1050.00" "una sola aplicación válida"
grep -q "ya está pagada" "$D/b" || { echo "FALLÓ: la segunda persona debía recibir el aviso"; cat "$D/b"; exit 1; }
echo "ok - la segunda persona recibe el aviso de que la cuota ya está pagada"
exigir "$("${Q[@]}" -c "select public.erp__saldo_cuenta('$K', null)")" 3950.00 "la caja baja una sola vez"
