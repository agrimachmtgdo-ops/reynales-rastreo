#!/usr/bin/env bash
# Prueba de scripts/aplicar-migraciones.sh y scripts/comparar-migraciones.mjs con la CLI REAL de Supabase
# (npx --yes supabase@3.6.0) contra un Postgres LOCAL Y DESECHABLE. Nunca se conecta a Supabase.
#
# Uso:
#   PRUEBA_PG_BASE=postgresql://postgres:<clave>@127.0.0.1:5432 bash scripts/aplicar-migraciones.cli-real.test.sh
#
#   PRUEBA_PG_BASE  Servidor Postgres de prueba, SIN base al final. Solo se acepta 127.0.0.1 o localhost.
#                   La prueba crea una base nueva «prueba_aplicar_<número>» y la borra al terminar.
#
# Lo único simulado son «link» y «projects list», que necesitan la API de supabase.com: el envoltorio escribe
# supabase/.temp/project-ref y devuelve un nombre de proyecto. «migration list», «db push» (simulación y real) y
# «migration repair» los corre la CLI real, cambiando «--remote» por «--remote=<base local>».
set -uo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION_CLI="3.6.0"
: "${PRUEBA_PG_BASE:?Falta PRUEBA_PG_BASE (por ejemplo postgresql://postgres:clave@127.0.0.1:5432)}"
case "$PRUEBA_PG_BASE" in
  postgresql://*@127.0.0.1:*|postgresql://*@localhost:*|postgres://*@127.0.0.1:*|postgres://*@localhost:*) ;;
  *) echo "✖ PRUEBA_PG_BASE debe apuntar a 127.0.0.1 o localhost (un Postgres desechable)." >&2; exit 64 ;;
esac
[[ "${PRUEBA_PG_BASE#*://}" != */* ]] || { echo "✖ PRUEBA_PG_BASE va sin base al final (…@127.0.0.1:5432)." >&2; exit 64; }
command -v psql >/dev/null || { echo "✖ Falta psql." >&2; exit 64; }

BASE_NOMBRE="prueba_aplicar_$$"
URL_DB="$PRUEBA_PG_BASE/$BASE_NOMBRE?sslmode=disable"
TMP="$(mktemp -d)"
limpiar() { psql "$PRUEBA_PG_BASE/postgres?sslmode=disable" -qc "drop database if exists $BASE_NOMBRE" >/dev/null 2>&1; rm -rf "$TMP"; }
trap limpiar EXIT
psql "$PRUEBA_PG_BASE/postgres?sslmode=disable" -qc "create database $BASE_NOMBRE" || { echo "✖ No pude crear la base de prueba." >&2; exit 1; }
sql() { psql "$URL_DB" -qAt -c "$1"; }

fallos=0
ok() { echo "ok - $1"; }
mal() { echo "FALLÓ: $1" >&2; fallos=$((fallos + 1)); }
espera() { # descripción, código esperado, texto esperado (regex)
  if [ "$CODIGO" -eq "$2" ] && grep -Eq -- "$3" <<< "$SALIDA"; then ok "$1"; else mal "$1 (código $CODIGO)"; echo "$SALIDA" | sed 's/^/    | /' >&2; fi
}

# --- Repositorio de prueba ----------------------------------------------------------------------------------------
REPO="$TMP/repo"
mkdir -p "$REPO/scripts" "$REPO/supabase/migrations"
cp "$AQUI/aplicar-migraciones.sh" "$AQUI/comparar-migraciones.mjs" "$AQUI/leer-cli-supabase.mjs" "$REPO/scripts/"
cp "$AQUI/../supabase/config.toml" "$REPO/supabase/"
VERSIONES=(20260101000100 20260102000100 20260103000100 20260104000100 20260105000100)
i=0
for v in "${VERSIONES[@]}"; do i=$((i + 1)); echo "create table public.t$i (id int);" > "$REPO/supabase/migrations/${v}_tabla_$i.sql"; done
printf 'supabase/.temp/\n' > "$REPO/.gitignore"
git -C "$REPO" init -q -b main
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba add -A
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba commit -q -m inicial

# --- Envoltorio: CLI real salvo link y projects list ---------------------------------------------------------------
cat > "$TMP/cli.sh" <<ENVOLTORIO
#!/usr/bin/env bash
set -eu
case "\$1 \${2:-}" in
  "link --project-ref")
    mkdir -p supabase/.temp && echo "\$3" > supabase/.temp/project-ref && echo "Finished supabase link. (simulado)" ;;
  "projects list")
    printf '{"projects":[{"id":"%s","ref":"%s","name":"Prueba Local","linked":true}]}\n' "\$(cat supabase/.temp/project-ref)" "\$(cat supabase/.temp/project-ref)" ;;
  *)
    args=()
    for a in "\$@"; do if [ "\$a" = "--remote" ]; then args+=("--remote=$URL_DB"); else args+=("\$a"); fi; done
    exec npx --yes supabase@$VERSION_CLI "\${args[@]}" ;;
esac
ENVOLTORIO
export SUPABASE_CLI="bash $TMP/cli.sh"
export SUPABASE_ACCESS_TOKEN="valor-de-ejemplo" SUPABASE_DB_PASSWORD="valor-de-ejemplo" SUPABASE_TELEMETRY_DISABLED=1
unset SUPABASE_PROJECT_ID SUPABASE_YES
REF="abcdefghijklmnopqrst"
real() { (cd "$REPO" && npx --yes "supabase@$VERSION_CLI" "$@" --remote="$URL_DB"); }
correr() {
  local entrada="$1"; shift
  SALIDA="$(cd "$TMP" && printf '%b' "$entrada" | bash "$REPO/scripts/aplicar-migraciones.sh" "$@" 2>&1)"
  CODIGO=$?
}
registradas() { sql "select count(*) from supabase_migrations.schema_migrations" 2>/dev/null || echo 0; }

echo "CLI: $(npx --yes "supabase@$VERSION_CLI" --version)"

# 1. Base vacía.
correr "" "$REF"
espera "base vacía sin --base-vacia: se niega (JSON real)" 6 "no tiene ninguna migración registrada"
correr "" "$REF" --base-vacia --solo-mostrar
espera "base vacía, solo mostrar: lista las 5 con la CLI real" 0 "Would push these migrations"
grep -q "20260105000100_tabla_5.sql" <<< "$SALIDA" && ok "la simulación real nombra los archivos" || mal "la simulación no nombró los archivos"
[ "$(registradas)" = 0 ] && ok "solo mostrar: la base sigue vacía" || mal "solo mostrar cambió la base"

# 2. Aplicar todo con la confirmación (nombre del proyecto).
correr "Prueba Local\n" "$REF" --base-vacia
espera "base vacía confirmada: aplica todo con la CLI real" 0 "Prueba Local: al día \\(5 de 5"
[ "$(registradas)" = 5 ] && ok "quedaron 5 versiones registradas" || mal "no quedaron 5 versiones registradas"
[ "$(sql "select count(*) from information_schema.tables where table_schema='public' and table_name like 't_'")" = 5 ] && ok "las 5 tablas existen" || mal "faltan tablas"

# 3. Formatos reales: la tabla de texto (comillas invertidas) y el JSON dicen lo mismo.
(cd "$REPO" && npx --yes "supabase@$VERSION_CLI" migration list --remote="$URL_DB" --agent no > "$TMP/texto.txt" 2>/dev/null)
(cd "$REPO" && npx --yes "supabase@$VERSION_CLI" migration list --remote="$URL_DB" --agent yes > "$TMP/agente.txt" 2>/dev/null)
grep -q '`20260101000100`' "$TMP/texto.txt" && ok "la tabla de texto real trae comillas invertidas" || mal "la tabla real no trae comillas invertidas (¿cambió el formato?)"
grep -q '^{"migrations"' "$TMP/agente.txt" && ok "en modo agente la CLI imprime JSON" || mal "el modo agente no imprimió JSON"
for f in texto agente; do
  SALIDA="$(cd "$REPO" && node scripts/comparar-migraciones.mjs "$f=$TMP/$f.txt" 2>&1)"; CODIGO=$?
  espera "comparar lee la salida real ($f)" 0 "$f: al día \\(5 de 5"
done

# 4. Migración nueva fusionada: se aplica solo esa.
echo "create table public.t6 (id int);" > "$REPO/supabase/migrations/20260106000100_tabla_6.sql"
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba add -A
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba commit -q -m sexta
correr "" "$REF" --solo-mostrar
espera "una pendiente: quedó atrás, faltan 1 de 6" 0 "quedó atrás\\. Le faltan 1 de 6"
correr "Prueba Local\n" "$REF"
espera "una pendiente confirmada: queda al día" 0 "al día \\(6 de 6"

# 5. Versión desconocida en la base.
sql "insert into supabase_migrations.schema_migrations (version, name, statements) values ('20991231000100', 'a_mano', '{}')"
correr "Prueba Local\n" "$REF"
espera "versión desconocida (registro real): se detiene" 3 "no conoce: 20991231000100"
sql "delete from supabase_migrations.schema_migrations where version = '20991231000100'"

# 6. Falta una anterior a la última.
sql "delete from supabase_migrations.schema_migrations where version = '20260103000100'"
correr "Prueba Local\n" "$REF"
espera "falta una anterior: se detiene" 4 "repita con --incluir-anteriores"
correr "" "$REF" --incluir-anteriores --solo-mostrar
espera "con --incluir-anteriores la CLI real la simula" 0 "20260103000100_tabla_3.sql"

# 7. Misma migración registrada con otra versión (como si se hubiera aplicado con el SQL Editor o el conector):
#    comparar la detecta por el nombre y el repair que propone deja la base al día.
sql "insert into supabase_migrations.schema_migrations (version, name, statements) values ('20261212101010', 'tabla_3', '{}')"
psql "$URL_DB" -c "select version, name from supabase_migrations.schema_migrations order by 1" > "$TMP/editor.txt"
SALIDA="$(cd "$REPO" && node scripts/comparar-migraciones.mjs "base=$TMP/editor.txt" 2>&1)"; CODIGO=$?
espera "otra versión con el mismo nombre: propone migration repair" 3 "tabla_3: en la base 20261212101010, en el repositorio 20260103000100"
revertir="$(grep -o 'migration repair --remote --status reverted [0-9 ]*' <<< "$SALIDA" | sed 's/.*reverted //')"
aplicar="$(grep -o 'migration repair --remote --status applied [0-9 ]*' <<< "$SALIDA" | sed 's/.*applied //')"
# shellcheck disable=SC2086
real migration repair --status reverted $revertir --yes >/dev/null 2>&1 && real migration repair --status applied $aplicar --yes >/dev/null 2>&1 \
  && ok "la CLI real acepta el migration repair propuesto" || mal "la CLI real rechazó el migration repair propuesto"
correr "" "$REF" --solo-mostrar
espera "después del repair la base queda al día" 0 "No hay nada que aplicar"

if [ "$fallos" -gt 0 ]; then
  echo "✖ $fallos prueba(s) con la CLI real fallaron" >&2
  exit 1
fi
echo "ok - aplicar-migraciones con la CLI real $VERSION_CLI (Postgres local desechable)"
