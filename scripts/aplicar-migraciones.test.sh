#!/usr/bin/env bash
# Prueba de scripts/aplicar-migraciones.sh con una CLI de Supabase SIMULADA: no se conecta a ninguna base.
# La CLI simulada imprime lo mismo que la CLI real 3.6.0 (JSON de «migration list --output-format json», el aviso
# «Confirmation required» de «db push» sin --yes, etc.). La prueba contra la CLI real y un Postgres desechable está
# en scripts/aplicar-migraciones.cli-real.test.sh.
# Uso: bash scripts/aplicar-migraciones.test.sh
set -uo pipefail

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fallos=0
ok() { echo "ok - $1"; }
mal() { echo "FALLÓ: $1" >&2; fallos=$((fallos + 1)); }

# --- Repositorio de prueba: los scripts y 5 migraciones -----------------------------------------------------------
REPO="$TMP/repo"
mkdir -p "$REPO/scripts" "$REPO/supabase/migrations"
cp "$AQUI/aplicar-migraciones.sh" "$AQUI/comparar-migraciones.mjs" "$AQUI/leer-cli-supabase.mjs" "$REPO/scripts/"
VERSIONES=(20260101000100 20260102000100 20260103000100 20260104000100 20260105000100)
for v in "${VERSIONES[@]}"; do echo "select 1;" > "$REPO/supabase/migrations/${v}_prueba.sql"; done
printf 'supabase/.temp/\n' > "$REPO/.gitignore"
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
remota() { [[ " $* " == *" --remote "* ]] || { echo "Cannot connect to the local database (falta --remote)" >&2; exit 1; }; }
case "$1 ${2:-}" in
  "link --project-ref")
    [ -n "${SUPABASE_DB_PASSWORD:-}" ] || { echo "falta la contraseña" >&2; exit 1; }
    mkdir -p supabase/.temp
    [ -n "${FALSA_SIN_PROJECT_REF:-}" ] || echo "${FALSA_VINCULAR_A:-$3}" > supabase/.temp/project-ref
    echo "Finished supabase link." ;;
  "projects list")
    ref="$(cat supabase/.temp/project-ref)"
    printf '{"projects":[{"id":"%s","ref":"%s","organization_id":"org","name":"%s","region":"sa-east-1","status":"ACTIVE_HEALTHY","linked":true},{"id":"zzzzzzzzzzzzzzzzzzzz","ref":"zzzzzzzzzzzzzzzzzzzz","name":"otra base","linked":false}]}\n' "$ref" "$ref" "${FALSA_NOMBRE:-Planta Prueba}" ;;
  "migration list")
    remota "$@"
    [[ " $* " == *" --output-format json "* ]] || { echo "se esperaba --output-format json" >&2; exit 1; }
    primero=1
    printf '{"migrations":['
    sort -u <(locales) "$FALSA_APLICADAS" | while read -r v; do
      [ -n "$v" ] || continue
      l=""; r=""
      grep -qx "$v" <(locales) && l="$v"
      grep -qx "$v" "$FALSA_APLICADAS" && r="$v"
      [ "$primero" = 1 ] || printf ','
      primero=0
      printf '{"local":"%s","remote":"%s","time":"2026-01-01 00:01:00"}' "$l" "$r"
    done
    printf '],"message":"Migrations listed","target":{"kind":"linked","project_ref":"%s"}}\n' "$(cat supabase/.temp/project-ref)" ;;
  "db push")
    remota "$@"
    if [[ " $* " == *" --dry-run "* ]]; then
      echo "DRY RUN: migrations will *not* be pushed to the database."
      echo "Would push these migrations:"
      pendientes | sed 's/^/ • /;s/$/_prueba.sql/'
    elif [[ " $* " != *" --yes "* ]]; then
      echo "Confirmation required: Apply migrations. This run can't ask because stdout is not a terminal. Nothing was changed." >&2
      exit 1
    elif [ -n "${FALSA_PUSH_FALLA:-}" ]; then
      echo "ERROR: syntax error at or near" >&2
      exit 1
    else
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
NOMBRE="Planta Prueba"
CLAVE_PRUEBA="x9prueba"
unset SUPABASE_PROJECT_ID

# correr <entrada> <args...>: deja la salida en $SALIDA y el código en $CODIGO.
correr() {
  local entrada="$1"; shift
  : > "$FALSA_REGISTRO"
  rm -rf "$REPO/supabase/.temp"
  SALIDA="$(cd "$TMP" && printf '%b' "$entrada" | bash "$REPO/scripts/aplicar-migraciones.sh" "$@" 2>&1)"
  CODIGO=$?
}
aplicadas() { if [ "$#" -gt 0 ]; then printf '%s\n' "$@" > "$FALSA_APLICADAS"; else : > "$FALSA_APLICADAS"; fi; }
hubo_push() { grep '^db push' "$FALSA_REGISTRO" | grep -vq -- '--dry-run'; }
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

correr "" "abcdefghij0123456789"
espera "identificador con números: se niega (son 20 letras)" 64 "no parece un identificador"

correr "" "$REF" --sin-preguntar
espera "opción desconocida: se niega" 64 "Opción desconocida: --sin-preguntar"

correr "" "$REF" otroproyectootroproy
espera "dos proyectos: se niega" 64 "Indique un solo proyecto"

SALIDA="$(cd "$TMP" && env -u SUPABASE_ACCESS_TOKEN -u SUPABASE_DB_PASSWORD bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" 2>&1)"; CODIGO=$?
espera "faltan las dos variables: se niega" 64 "Falta la variable SUPABASE_ACCESS_TOKEN"
grep -q "Falta la variable SUPABASE_DB_PASSWORD" <<< "$SALIDA" && ok "nombra también la contraseña que falta" || mal "no nombró SUPABASE_DB_PASSWORD"

SALIDA="$(cd "$TMP" && SUPABASE_DB_PASSWORD="" bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" 2>&1)"; CODIGO=$?
espera "variable vacía cuenta como faltante" 64 "Falta la variable SUPABASE_DB_PASSWORD"

: > "$FALSA_REGISTRO"
SALIDA="$(cd "$TMP" && SUPABASE_PROJECT_ID=otroproyectootroproy bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" --solo-mostrar 2>&1)"; CODIGO=$?
espera "SUPABASE_PROJECT_ID de otro proyecto: se niega" 64 "SUPABASE_PROJECT_ID apunta a «otroproyectootroproy»"
[ ! -s "$FALSA_REGISTRO" ] && ok "SUPABASE_PROJECT_ID de otro proyecto: no llama a la CLI" || mal "llamó a la CLI con SUPABASE_PROJECT_ID de otro proyecto"

# --- Solo mostrar -------------------------------------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
correr "" "$REF" --solo-mostrar
espera "solo mostrar: muestra lo pendiente" 0 "Modo solo mostrar: no se aplicó nada"
grep -q "Proyecto: «$NOMBRE» ($REF)" <<< "$SALIDA" && ok "muestra el nombre del proyecto" || mal "no mostró el nombre del proyecto"
grep -q "quedó atrás. Le faltan 2 de 5" <<< "$SALIDA" && ok "solo mostrar: informa que la base quedó atrás (lee el JSON de la CLI)" || mal "no informó el atraso"
grep -q " • 20260105000100" <<< "$SALIDA" && ok "solo mostrar: lista la simulación de la CLI" || mal "no mostró la simulación"
hubo_push && mal "solo mostrar aplicó migraciones" || ok "solo mostrar: no aplica nada"
[ "$(wc -l < "$FALSA_APLICADAS")" -eq 3 ] && ok "solo mostrar: la base simulada no cambió" || mal "la base simulada cambió"
grep -q "^link --project-ref $REF$" "$FALSA_REGISTRO" && ok "vincula el proyecto indicado" || mal "no vinculó $REF"
grep -q "^migration list --remote --output-format json$" "$FALSA_REGISTRO" && ok "lee las migraciones en JSON con --remote" || mal "no usó migration list --remote --output-format json"
grep -q -- "--linked" "$FALSA_REGISTRO" && mal "usó --linked (obsoleto en la CLI 3)" || ok "no usa --linked"
grep -q "$CLAVE_PRUEBA" <<< "$SALIDA" && mal "la contraseña apareció en pantalla" || ok "la contraseña no aparece en pantalla"
grep -q "$CLAVE_PRUEBA" "$FALSA_REGISTRO" && mal "la contraseña se pasó como argumento" || ok "la contraseña no va en la línea de comandos"

# --- Al día / desconocidas / anteriores ---------------------------------------------------------------------------
aplicadas "${VERSIONES[@]}"
correr "" "$REF"
espera "al día: no hay nada que aplicar" 0 "No hay nada que aplicar"
grep -q -- '^db push' "$FALSA_REGISTRO" && mal "al día llamó a db push" || ok "al día: ni siquiera simula"

aplicadas "${VERSIONES[@]:0:3}" 20991231000100
correr "$NOMBRE\n" "$REF"
espera "migración desconocida en la base: se detiene" 3 "que el repositorio no conoce: 20991231000100"
hubo_push && mal "aplicó con migraciones desconocidas" || ok "desconocidas: no aplica"

aplicadas 20260101000100 20260102000100 20260104000100
correr "$NOMBRE\n" "$REF"
espera "faltan anteriores sin la opción: se detiene" 4 "repita con --incluir-anteriores"
hubo_push && mal "aplicó anteriores sin la opción" || ok "anteriores: no aplica sin la opción"

correr "" "$REF" --incluir-anteriores --solo-mostrar
espera "anteriores con la opción: simula con --include-all" 0 "Modo solo mostrar"
grep -q -- "--dry-run --agent no --include-all" "$FALSA_REGISTRO" && ok "pasa --include-all a la CLI" || mal "no pasó --include-all"

# --- Confirmación -------------------------------------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
correr "si\n" "$REF"
espera "confirmación equivocada: cancela" 5 "No coincide con «$NOMBRE». No se aplicó nada"
hubo_push && mal "aplicó sin confirmación correcta" || ok "confirmación equivocada: no aplica"

correr "$REF\n" "$REF"
espera "escribir el identificador en vez del nombre: cancela" 5 "No coincide"
hubo_push && mal "aplicó con el identificador como confirmación" || ok "con el identificador: no aplica"

correr "" "$REF"
espera "sin respuesta (fin de la entrada): cancela" 5 "No coincide"
hubo_push && mal "aplicó sin respuesta" || ok "sin respuesta: no aplica"

correr "$NOMBRE\n" "$REF"
espera "confirmado con el nombre: aplica y queda al día" 0 "$NOMBRE: al día \\(5 de 5"
hubo_push && ok "confirmado: llama a db push" || mal "confirmado no llamó a db push"
grep -q -- "^db push --remote --yes --agent no$" "$FALSA_REGISTRO" && ok "aplica con --remote --yes (la CLI no puede preguntar en Git Bash)" || mal "no aplicó con --remote --yes"
grep -q -- "--include-all" "$FALSA_REGISTRO" && mal "pasó --include-all sin pedirlo" || ok "sin la opción no pasa --include-all"

aplicadas "${VERSIONES[@]:0:3}"
FALSA_PUSH_FALLA=1 correr "$NOMBRE\n" "$REF"
espera "si la CLI falla al aplicar, informa el error" 1 "La CLI no terminó"

# --- Base sin ninguna migración registrada ---------------------------------------------------------------------
aplicadas
correr "$NOMBRE\n" "$REF"
espera "base sin migraciones y sin --base-vacia: se niega" 6 "repita con --base-vacia"
grep -q "no tiene ninguna migración registrada. Le faltan las 5" <<< "$SALIDA" && ok "base sin historial: lo dice con claridad (no «quedó atrás»)" || mal "no explicó que la base no tiene historial"
hubo_push && mal "aplicó en una base sin historial sin --base-vacia" || ok "sin historial: no aplica"

aplicadas
correr "$NOMBRE\n" "$REF" --base-vacia
espera "base recién creada con --base-vacia: aplica todo" 0 "$NOMBRE: al día \\(5 de 5"
[ "$(wc -l < "$FALSA_APLICADAS")" -eq 5 ] && ok "base recién creada: quedan las 5" || mal "no quedaron las 5"

aplicadas "${VERSIONES[@]:0:3}"
correr "" "$REF" --base-vacia --solo-mostrar
espera "--base-vacia en una base con historial: se niega" 6 "ya tiene 3 migración"

# --- Seguridad del vínculo y del repositorio ----------------------------------------------------------------------
aplicadas "${VERSIONES[@]:0:3}"
FALSA_VINCULAR_A="otroproyectootroproy" correr "$NOMBRE\n" "$REF"
espera "vinculado a otro proyecto: se detiene" 1 "quedó vinculada a «otroproyectootroproy»"
hubo_push && mal "aplicó en otro proyecto" || ok "vinculado a otro proyecto: no aplica"

FALSA_SIN_PROJECT_REF=1 correr "$NOMBRE\n" "$REF"
espera "la CLI no deja supabase/.temp/project-ref: se detiene" 1 "no dejó supabase/.temp/project-ref"
grep -q '^migration list' "$FALSA_REGISTRO" && mal "siguió sin project-ref" || ok "sin project-ref: no sigue"

mkdir -p "$REPO/supabase/.temp"; echo "$REF" > "$REPO/supabase/.temp/project-ref"
: > "$FALSA_REGISTRO"
SALIDA="$(cd "$TMP" && FALSA_SIN_PROJECT_REF=1 bash "$REPO/scripts/aplicar-migraciones.sh" "$REF" --solo-mostrar 2>&1)"; CODIGO=$?
espera "un project-ref viejo no sirve como comprobación: se borra antes de vincular" 1 "no dejó supabase/.temp/project-ref"

echo "select 2;" > "$REPO/supabase/migrations/20260106000100_sin_guardar.sql"
correr "" "$REF" --solo-mostrar
espera "migración sin commit: se niega" 64 "cambios sin guardar"
rm "$REPO/supabase/migrations/20260106000100_sin_guardar.sql"

git -C "$REPO" checkout -q -b otra-rama
correr "" "$REF" --solo-mostrar
espera "fuera de main: se niega" 7 "No está en main"
[ ! -s "$FALSA_REGISTRO" ] && ok "fuera de main: no llama a la CLI" || mal "fuera de main llamó a la CLI"
correr "" "$REF" --solo-mostrar --fuera-de-main
espera "fuera de main con --fuera-de-main: avisa y sigue" 0 "--fuera-de-main: las migraciones de esta rama"
git -C "$REPO" checkout -q main

# main distinta de la de GitHub (origen simulado con un repositorio local).
git clone -q --bare "$REPO" "$TMP/origen.git"
git -C "$REPO" remote add origin "$TMP/origen.git"
correr "" "$REF" --solo-mostrar
espera "main igual a la del origen: sigue" 0 "Modo solo mostrar"
git clone -q "$TMP/origen.git" "$TMP/otro"
echo "select 3;" > "$TMP/otro/supabase/migrations/20260107000100_de_otro.sql"
git -C "$TMP/otro" -c user.email=prueba@ejemplo.test -c user.name=prueba add -A
git -C "$TMP/otro" -c user.email=prueba@ejemplo.test -c user.name=prueba commit -q -m otra
git -C "$TMP/otro" push -q origin main
correr "" "$REF" --solo-mostrar
espera "main desactualizada: se niega" 7 "no es igual a la de GitHub"
[ ! -s "$FALSA_REGISTRO" ] && ok "main desactualizada: no llama a la CLI" || mal "main desactualizada llamó a la CLI"
git -C "$REPO" remote set-url origin "$TMP/no-existe.git"
correr "" "$REF" --solo-mostrar
espera "sin acceso al origen: se niega" 7 "No pude consultar GitHub"
git -C "$REPO" remote remove origin

if [ "$fallos" -gt 0 ]; then
  echo "✖ $fallos prueba(s) de aplicar-migraciones fallaron" >&2
  exit 1
fi
echo "ok - aplicar-migraciones (CLI simulada)"
