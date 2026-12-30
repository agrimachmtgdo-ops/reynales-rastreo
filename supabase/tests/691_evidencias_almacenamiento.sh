#!/usr/bin/env bash
# Evidencias de punta a punta con el almacenamiento de verdad (storage-api): subir, leer con enlace firmado, huella SHA-256, tipos y tamaños,
# permisos por perfil, sin sobrescribir ni borrar, archivo que falta, y respaldo, pérdida y recuperación. Datos y claves inventados; apaga todo al terminar.
# Necesita Docker encendido y las imágenes de apoyo/691_almacenamiento.sh; no va en run-local.sh. Uso: bash supabase/tests/691_evidencias_almacenamiento.sh BASE
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"; BASE="${1:?Falta la base}"; export NODE_NO_WARNINGS=1
source "$AQUI/apoyo/691_almacenamiento.sh"; trap apagar EXIT
levantar "$BASE"
# Si BASE aún no la tiene, se aplica en la copia (la regla de lectura de Finanzas).
[ "$("${P691[@]}" -c "select qual like '%evidencias-turno%' from pg_policies where policyname = 'erp_archivo_leer'")" = t ] || "${P691[@]}" -f "$AQUI/../migrations/20280828000100_evidencias_fuera_de_finanzas.sql"
(cd "$AQUI" && { echo '\set QUIET on'; echo "insert into public.ubicaciones (nombre, tipo, lat, lon, pais) select x.* from (values ('Puno', 'destino'::public.tipo_ubicacion, -15.84, -70.02, 'PE'), ('Planta de prueba', 'fabrica', -22.0, -63.7, 'BO')) x (n, t, la, lo, p) where not exists (select 1 from public.ubicaciones u where u.nombre = x.n or (x.t = 'fabrica' and u.tipo = 'fabrica'));"
  sed 's#^\\ir #\\i #' apoyo/salidas_calidad_base.sql; cat <<'SQL'
insert into public.erp_cargos (usuario_id, cargo) values (:'tes', 'contadora');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'ana', 20), public.cargar_lote_producido(:'a2', :'lib', 20);
update public.asignaciones set liberado_en = now() - interval '2 hours', liberado_motivo = 'Prueba 691' where id in (:'a1', :'a2');
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
  values (:'cli', :'ped', 1, 'pedido', 'BOB', 500, 'anticipado', 'fecha', current_date + 1, '691', current_date - 3);
commit;
SQL
} | "${P691[@]}" > "$DIR691/datos.log" 2>&1) || { echo "FALLÓ: datos"; tail -3 "$DIR691/datos.log"; exit 1; }
node "$AQUI/apoyo/691_evidencias.mjs"

# ── Respaldo, pérdida y recuperación ──
EV=(node "$AQUI/apoyo/691_evidencias.mjs"); huellas() { "${EV[@]}" huellas; }
duenos() { "${P691[@]}" -c "select bucket_id, name, owner_id, created_at, metadata ->> 'mimetype' from storage.objects order by 1, 2"; }
antes="$(huellas)"; antes_d="$(duenos)"; N=$(wc -l <<< "$antes"); [ "$N" -ge 8 ] && ! grep -q 'NO SE LEE' <<< "$antes" || { echo "FALLÓ: evidencias de partida"; exit 1; }
pg_dump -d "$BD691" -a -t storage.buckets -t storage.objects | grep -v '^\\\(un\)\?restrict' > "$DIR691/registro.sql"
"${EV[@]}" respaldar "$DIR691/archivos"
# Pérdida total: archivos y registro.
docker exec "$NOM691-archivos" sh -c 'rm -rf /objetos/*'
"${P691[@]}" -c "set session_replication_role = replica; delete from storage.objects; delete from storage.buckets" > /dev/null
[ -z "$(huellas)" ] || { echo "FALLÓ: quedó algo tras la pérdida"; exit 1; }
# Solo la base: vuelve el registro, pero no los archivos. Es lo que devuelve el respaldo de la base de Supabase.
registro() { { echo "set session_replication_role = replica;"; echo "$1"; cat "$DIR691/registro.sql"; } | "${P691[@]}" > /dev/null; }
registro ""
[ "$(huellas | grep -c 'NO SE LEE')" = "$N" ] && echo "ok - con solo el respaldo de la base vuelven los $N registros y ningún archivo" || { echo "FALLÓ: se esperaba el registro sin archivos"; exit 1; }
"${EV[@]}" faltan
# Los archivos se reponen desde su propia copia; al final se comprueba huella, tipo, dueño y fecha.
"${EV[@]}" recuperar "$DIR691/archivos"
[ "$antes" = "$(huellas)" ] || { echo "FALLÓ: lo recuperado no es igual a lo respaldado"; diff <(echo "$antes") <(huellas) | head; exit 1; }
[ "$antes_d" = "$(duenos)" ] || { echo "FALLÓ: cambió el dueño, la fecha o el tipo"; diff <(echo "$antes_d") <(duenos) | head -4; exit 1; }
echo "ok - recuperación: $N archivos repuestos sobre su registro, con la misma huella SHA-256, tipo, dueño y fecha"
echo "Evidencias en el almacenamiento: correcto"
