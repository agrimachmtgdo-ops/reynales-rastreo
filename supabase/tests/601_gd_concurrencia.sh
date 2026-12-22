#!/usr/bin/env bash
# GD-01 · T01 con cargas a la vez. Ocho sesiones distintas registran el mismo CUF y ocho suben versiones del mismo documento.
# Uso: bash supabase/tests/601_gd_concurrencia.sh <base>   (copia la base, prueba en la copia y la borra)
set -euo pipefail
ORIGEN=$1; DB="${ORIGEN}_gd_simultaneo"
PSQL=(psql -v ON_ERROR_STOP=1 -q -X -tA)
export PGOPTIONS="-c client_min_messages=warning"
TMP=$(mktemp -d)
trap 'psql -q -X -d postgres -c "drop database if exists $DB" >/dev/null 2>&1; rm -r "$TMP"' EXIT
"${PSQL[@]}" -d postgres -c "drop database if exists $DB" -c "create database $DB template $ORIGEN"
"${PSQL[@]}" -d "$DB" <<'SQL'
insert into auth.users (id, email) values ('60100000-0000-4000-8000-000000000001', 'com601@reynales.test');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = '60100000-0000-4000-8000-000000000001';
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';
insert into public.configuracion (clave, valor) values ('gd_respaldo', jsonb_build_object('ensayado_en', current_date));
insert into public.unidades_negocio (id, nombre, orden) values ('60100000-0000-4000-8000-0000000000aa', 'Planta 601', 903);
insert into public.gd_expedientes (id, codigo, titulo, unidad_id, mercado, creado_por)
select ('60100000-0000-4000-8000-0000000001' || lpad(n::text, 2, '0'))::uuid, 'EXP-601-' || n, 'Simultáneo', '60100000-0000-4000-8000-0000000000aa', 'nacional', '60100000-0000-4000-8000-000000000001' from generate_series(1, 8) n;
SQL
SESION="set request.jwt.claims = '{\"sub\":\"60100000-0000-4000-8000-000000000001\",\"role\":\"authenticated\"}'; set role authenticated;"
huella() { "${PSQL[@]}" -d "$DB" -c "select md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.erp_facturas x), '') || coalesce((select string_agg(x::text, '|' order by x::text) from public.erp_libro x), '') || coalesce((select string_agg(x::text, '|' order by x::text) from public.cxc_cuotas x), '') || coalesce((select string_agg(x::text, '|' order by x::text) from public.movimientos_lote x), '') || coalesce((select string_agg(x::text, '|' order by x::text) from public.lotes_producidos x), ''))"; }
ANTES=$(huella)
# Todas esperan a la misma hora para salir juntas; cada una desde su expediente.
# CUF ficticio de un emisor inventado, armado con el algoritmo que publica el SIN.
HORA=$("${PSQL[@]}" -d "$DB" -c "select clock_timestamp() + interval '2 seconds'")
for n in 1 2 3 4 5 6 7 8; do
  "${PSQL[@]}" -d "$DB" -c "$SESION" -c "do \$\$ begin perform pg_sleep_until('$HORA'); end \$\$" \
    -c "select public.gd_factura_registrar(jsonb_build_object('expediente_id', '60100000-0000-4000-8000-00000000010$n', 'emisor_nit', '1000000601', 'cuf', '446C3DC81F2380A306CDD1679995EEE34B97318DA7A19E23EF34124CD', 'numero', '601', 'total', 100))" > "$TMP/f$n" 2>&1 &
done; wait
[ "$("${PSQL[@]}" -d "$DB" -c "select count(*) || '/' || (select count(*) from public.gd_documentos) from public.gd_facturas")" = "1/1" ] || { echo "FALLÓ: T01 simultáneo dejó más de una factura"; cat "$TMP"/f*; exit 1; }
[ "$(grep -l '"repetida": true' "$TMP"/f* | wc -l)" = 7 ] || { echo "FALLÓ: siete de las ocho cargas debían responder «repetida»"; cat "$TMP"/f*; exit 1; }
echo "ok - T01: ocho cargas simultáneas del mismo CUF dejan una sola factura y ningún error"
DOC=$("${PSQL[@]}" -d "$DB" -c "select documento_id from public.gd_facturas")
HORA=$("${PSQL[@]}" -d "$DB" -c "select clock_timestamp() + interval '2 seconds'")
for n in 1 2 3 4 5 6 7 8; do
  "${PSQL[@]}" -d "$DB" -c "$SESION" -c "do \$\$ begin perform pg_sleep_until('$HORA'); end \$\$" \
    -c "select public.gd_factura_registrar(jsonb_build_object('expediente_id', '60100000-0000-4000-8000-00000000010$n', 'emisor_nit', '1000000601', 'cuf', '446C3DC81F2380A306CDD1679995EEE34B97331442A19E23EF34124C$n', 'numero', '602', 'total', 100))" > "$TMP/g$n" 2>&1 &
done; wait
[ "$("${PSQL[@]}" -d "$DB" -c "select count(*) filter (where etapa = 'registrada') || '/' || count(*) filter (where etapa = 'provisional') from public.gd_facturas where numero = '602'")" = "1/7" ] || { echo "FALLÓ: lecturas simultáneas de la misma factura con otro final de CUF"; cat "$TMP"/g*; exit 1; }
echo "ok - ocho lecturas simultáneas que solo difieren al final del CUF dejan una registrada y siete por revisar"
HORA=$("${PSQL[@]}" -d "$DB" -c "select clock_timestamp() + interval '2 seconds'")
for n in 1 2 3 4 5 6 7 8; do
  RUTA="$DOC/60100000-0000-4000-8000-00000000020$n.pdf"
  "${PSQL[@]}" -d "$DB" -c "$SESION" -c "insert into storage.objects (bucket_id, name) values ('gd', '$RUTA')" -c "do \$\$ begin perform pg_sleep_until('$HORA'); end \$\$" \
    -c "select public.gd_version_registrar('$DOC', '$RUTA', encode(sha256('$((n % 4))'), 'hex'), 10, 'application/pdf', 'copia', null, 'Carga simultánea')" > "$TMP/v$n" 2>&1 &
done; wait
[ "$("${PSQL[@]}" -d "$DB" -c "select string_agg(numero::text, ',' order by numero) || '/' || count(distinct sha256) from public.gd_versiones")" = "1,2,3,4/4" ] || { echo "FALLÓ: versiones simultáneas"; cat "$TMP"/v*; exit 1; }
echo "ok - T01: ocho cargas de cuatro archivos distintos dejan cuatro versiones numeradas sin saltos"
[ "$(huella)" = "$ANTES" ] || { echo "FALLÓ: la carga simultánea cambió Finanzas o inventario"; exit 1; }
echo "ok - Finanzas e inventario quedaron idénticos"
