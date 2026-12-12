#!/usr/bin/env bash
# Prueba de scripts/aplicar-migraciones.sh con una CLI de Supabase SIMULADA: no se conecta a ninguna base.
# Uso: bash scripts/aplicar-migraciones.test.sh
set -uo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fallos=0
ok() { echo "ok - $1"; }
mal() { echo "FALLÓ: $1" >&2; fallos=$((fallos + 1)); }

# --- Repositorio de prueba: los dos scripts y 5 migraciones -----------------------------------------------------
REPO="$TMP/repo"
mkdir -p "$REPO/scripts" "$REPO/supabase/migrations"
cp "$AQUI/aplicar-migraciones.sh" "$AQUI/comparar-migraciones.mjs" "$REPO/scripts/"
VERSIONES=(20260101000100 20260102000100 20260103000100 20260104000100 20260105000100)
for v in "${VERSIONES[@]}"; do echo "select 1;" > "$REPO/supabase/migrations/${v}_prueba.sql"; done
git -C "$REPO" init -q -b main
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba add -A
git -C "$REPO" -c user.email=prueba@ejemplo.test -c user.name=prueba commit -q -m inicial

# --- CLI simulada -------------------------------------------------------------------------------------------------
# Registra cada llamada en $FALSA_REGISTRO. Las migraciones «aplicadas» están en $FALSA_APLICADAS (una por línea).
cat > "$TMP/supabase-falsa.sh" <<'FALSA'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$FALSA_REGISTRO"
locales() { ls supabase/migrations | cut -d_ -f1 | sort; }
pendientes() { comm -23 <(locales) <(sort "$FALSA_APLICADAS"); }
case "$1 ${2:-}" in
  "link --project-ref")
    [ -n "${SUPABASE_DB_PASSWORD:-}" ] || { echo "falta la contraseña" >&2; exit 1; }
    mkdir -p supabase/.temp
    echo "${FALSA_VINCULAR_A:-$3}" > supabase/.temp/project-ref
    echo "Finished supabase link." ;;
  "migration list")
    echo "   Local          | Remote         | Time (UTC)"
    echo "  ----------------|----------------|---------------------"
    sort -u <(locales) "$FALSA_APLICADAS" | while read -r v; do
      l=""; r=""
      grep -qx "$v" <(locales) && l="$v"
      grep -qx "$v" "$FALSA_APLICADAS" && r="$v"
      printf '   %-14s | %-14s | x\n' "$l" "$r"
    done ;;
  "db push")
    if [[ " $* " == *" --dry-run "* ]]; then
      echo "DRY RUN: migrations will *not* be pushed to the database."
      echo "Would push these migrations:"
      pendientes | sed 's/^/ • /'
    else
      echo "Do you want to push these migrations? [Y/n]"
      read -r r || r=""
      [ "$r" = "Y" ] || { echo "Cancelado."; exit 1; }
      pendientes >> "$FALSA_APLICADAS"
      echo "Finished supabase db push."
    fi ;;
  *) echo "orden no simulada: $*" >&2; exit 1 ;;
esac
FALSA

export SUPABASE_CLI="bash $TMP/supabase-falsa.sh"
export FALSA_REGISTRO="$TMP/registro.txt"
export FALSA_APLICADAS="$TMP/aplicadas.txt"
REF="abcdefghijklmnopqrst"
CLAVE_PRUEBA="x9prueba"

# correr <entrada> <args...>: deja la salida en $SALIDA y el código en $CODIGO.
correr() {
  local entrada="$1"; shift
  : > "$FALSA_REGISTRO"
  rm -rf "$REPO/supabase/.temp"
  SALIDA="$(cd "$TMP" && printf '%b' "$entrada" | bash "$REPO/scripts/aplicar-migraciones.sh" "$@" 2>&1)"
  CODIGO=$?
}
aplicadas() { printf '%s\n' "$@" > "$FALSA_APLICADAS"; }
hubo_push() { grep -q '^db push --linked' "$FALSA_REGISTRO" && grep '^db push --linked' "$FALSA_REGISTRO" | grep -vq -- '--dry-run'; }
espera() { # descripción, código esperado, texto esperado (regex)
  if [ "$CODIGO" -eq "$2" ] && grep -Eq -- "$3" <<< "$SALIDA"; then ok "$1"; else mal "$1 (código $CODIGO)"; echo "$SALIDA" | sed 's/^/    | /' >&2; fi
}

export SUPABASE_ACCESS_TOKEN="tokenprueba" SUPABASE_DB_PASSWORD="$CLAVE_PRUEBA"

# --- Se niega sin datos -------------------------------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
correr ""
espera "sin identificador: uso incorrecto" 64 "Falta el identificador del proyecto"
[ ! -s "$FALSA_REGISTRO" ] && ok "sin identificador: no llama a la CLI" || mal "sin identificador llamó a la CLI"

correr "" "https://$REF.supabase.co"
espera "identificador con formato de dirección: se niega" 64 "no parece un identificador"

correr "" "$REF" --sin-preguntar
espera "opción desconocida: se niega" 64 "Opción desconocida: --sin-preguntar"

correr "" "$REF" otroproyectootroproy
espera "dos proyectos: se niega" 64 "Indique un solo proyecto"

SALIDA="$(cd "$TMP" && env -u SUPABASE_ACCESS_TOKEN -u SUPABASE_DB_PASSWORD bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" 2>&1)"; CODIGO=$?
espera "faltan las dos variables: se niega" 64 "Falta la variable SUPABASE_ACCESS_TOKEN"
grep -q "Falta la variable SUPABASE_DB_PASSWORD" <<< "$SALIDA" && ok "nombra también la contraseña que falta" || mal "no nombró SUPABASE_DB_PASSWORD"

SALIDA="$(cd "$TMP" && SUPABASE_DB_PASSWORD="" bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" 2>&1)"; CODIGO=$?
espera "variable vacía cuenta como faltante" 64 "Falta la variable SUPABASE_DB_PASSWORD"

# --- Solo mostrar -------------------------------------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
correr "" "$REF" --solo-mostrar
espera "solo mostrar: muestra lo pendiente" 0 "Modo solo mostrar: no se aplicó nada"
grep -q "quedó atrás. Le faltan 2 de 5" <<< "$SALIDA" && ok "solo mostrar: informa que la base quedó atrás" || mal "no informó el atraso"
grep -q " • 20260105000100" <<< "$SALIDA" && ok "solo mostrar: lista la simulación de la CLI" || mal "no mostró la simulación"
hubo_push && mal "solo mostrar aplicó migraciones" || ok "solo mostrar: no aplica nada"
[ "$(wc -l < "$FALSA_APLICADAS")" -eq 3 ] && ok "solo mostrar: la base simulada no cambió" || mal "la base simulada cambió"
grep -q "^link --project-ref $REF$" "$FALSA_REGISTRO" && ok "vincula el proyecto indicado" || mal "no vinculó $REF"
grep -q "$CLAVE_PRUEBA" <<< "$SALIDA" && mal "la contraseña apareció en pantalla" || ok "la contraseña no aparece en pantalla"
grep -q "$CLAVE_PRUEBA" "$FALSA_REGISTRO" && mal "la contraseña se pasó como argumento" || ok "la contraseña no va en la línea de comandos"

# --- Al día / desconocidas / anteriores ---------------------------------------------------------------------------
aplicadas "${VERSIONES[@]}"
correr "" "$REF"
espera "al día: no hay nada que aplicar" 0 "No hay nada que aplicar"
grep -q -- '^db push' "$FALSA_REGISTRO" && mal "al día llamó a db push" || ok "al día: ni siquiera simula"

aplicadas "${VERSIONES[@]:0:3}" 20991231000100
correr "$REF\nY\n" "$REF"
espera "migración desconocida en la base: se detiene" 3 "que el repositorio no conoce: 20991231000100"
hubo_push && mal "aplicó con migraciones desconocidas" || ok "desconocidas: no aplica"

aplicadas 20260101000100 20260102000100 20260104000100
correr "$REF\nY\n" "$REF"
espera "faltan anteriores sin la opción: se detiene" 4 "repita con --incluir-anteriores"
hubo_push && mal "aplicó anteriores sin la opción" || ok "anteriores: no aplica sin la opción"

correr "" "$REF" --incluir-anteriores --solo-mostrar
espera "anteriores con la opción: simula con --include-all" 0 "Modo solo mostrar"
grep -q -- "--dry-run --include-all" "$FALSA_REGISTRO" && ok "pasa --include-all a la CLI" || mal "no pasó --include-all"

# --- Confirmación -------------------------------------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
correr "si\n" "$REF"
espera "confirmación equivocada: cancela" 5 "No coincide. No se aplicó nada"
hubo_push && mal "aplicó sin confirmación correcta" || ok "confirmación equivocada: no aplica"

correr "" "$REF"
espera "sin respuesta (fin de la entrada): cancela" 5 "No coincide"
hubo_push && mal "aplicó sin respuesta" || ok "sin respuesta: no aplica"

correr "$REF\nY\n" "$REF"
espera "confirmado: aplica y queda al día" 0 "$REF: al día \\(5 de 5"
hubo_push && ok "confirmado: llama a db push" || mal "confirmado no llamó a db push"
grep -q -- "--include-all" "$FALSA_REGISTRO" && mal "pasó --include-all sin pedirlo" || ok "sin la opción no pasa --include-all"

aplicadas "${VERSIONES[@]:0:3}"
correr "$REF\nn\n" "$REF"
espera "si la CLI no recibe Y, informa el error" 1 "La CLI no terminó"

# --- Base sin ninguna migración registrada ---------------------------------------------------------------------
: > "$FALSA_APLICADAS"
correr "$REF\nY\n" "$REF"
espera "base sin migraciones y sin --base-vacia: se niega" 6 "repita con --base-vacia"
hubo_push && mal "aplicó en una base sin historial sin --base-vacia" || ok "sin historial: no aplica"

: > "$FALSA_APLICADAS"
correr "$REF\nY\n" "$REF" --base-vacia
espera "base recién creada con --base-vacia: aplica todo" 0 "$REF: al día \\(5 de 5"
[ "$(wc -l < "$FALSA_APLICADAS")" -eq 5 ] && ok "base recién creada: quedan las 5" || mal "no quedaron las 5"

aplicadas "${VERSIONES[@]:0:3}"
correr "" "$REF" --base-vacia --solo-mostrar
espera "--base-vacia en una base con historial: se niega" 6 "ya tiene 3 migración"

# --- Seguridad del vínculo y del repositorio ----------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
FALSA_VINCULAR_A="otroproyectootroproy" correr "$REF\nY\n" "$REF"
espera "vinculado a otro proyecto: se detiene" 1 "quedó vinculada a «otroproyectootroproy»"
hubo_push && mal "aplicó en otro proyecto" || ok "vinculado a otro proyecto: no aplica"

echo "select 2;" > "$REPO/supabase/migrations/20260106000100_sin_guardar.sql"
correr "" "$REF" --solo-mostrar
espera "migración sin commit: se niega" 64 "cambios sin guardar"
rm "$REPO/supabase/migrations/20260106000100_sin_guardar.sql"

git -C "$REPO" checkout -q -b otra-rama
correr "" "$REF" --solo-mostrar
espera "fuera de main: avisa" 0 "No está en main"
git -C "$REPO" checkout -q main

if [ "$fallos" -gt 0 ]; then
  echo "✖ $fallos prueba(s) de aplicar-migraciones fallaron" >&2
  exit 1
fi
echo "ok - aplicar-migraciones (CLI simulada)"
