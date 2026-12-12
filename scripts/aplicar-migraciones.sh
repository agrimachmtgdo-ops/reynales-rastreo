#!/usr/bin/env bash
# Aplica a UNA base de Supabase las migraciones de supabase/migrations que todavía no tiene.
#
# Uso (desde cualquier carpeta del repositorio, en la rama main actualizada):
#   bash scripts/aplicar-migraciones.sh <identificador-del-proyecto> [--solo-mostrar] [--incluir-anteriores] [--base-vacia] [--fuera-de-main]
#
#   <identificador-del-proyecto>  Las 20 letras que aparecen en la dirección del proyecto:
#                                 https://supabase.com/dashboard/project/<identificador>
#   --solo-mostrar                Muestra qué se aplicaría y termina sin cambiar nada.
#   --incluir-anteriores          Aplica también migraciones con fecha ANTERIOR a la última que ya tiene la base
#                                 (pasa --include-all a la CLI). Úsela solo después de revisar que no chocan.
#   --base-vacia                  Confirma que es una base RECIÉN CREADA sin ninguna migración. Sin esta opción el
#                                 script se niega si la base no tiene ninguna migración registrada (podría ser una
#                                 base en uso cuyas migraciones se aplicaron a mano, sin registrarse).
#   --fuera-de-main               Permite correrlo fuera de la rama main o con main distinta de la de GitHub.
#                                 Normalmente NO se usa: las migraciones se aplican desde main, después de fusionar.
#
# Necesita dos variables de entorno (no las escriba en ningún archivo del repositorio):
#   SUPABASE_ACCESS_TOKEN  Token personal de supabase.com (Account → Access Tokens).
#   SUPABASE_DB_PASSWORD   Contraseña de la base de ESE proyecto (la que eligió al crearlo).
# Usa la CLI de Supabase 3.6.0 con «npx --yes supabase@3.6.0» (versión fijada; no usa otra que esté instalada).
#
# Qué hace, en orden:
#   1. Revisa los datos y la rama (main, igual a la de GitHub, sin migraciones sin commit) y se niega si falta algo.
#   2. Vincula la carpeta con el proyecto (supabase link), comprueba que quedó vinculada a ese mismo proyecto y
#      muestra su NOMBRE (supabase projects list).
#   3. Lee lo aplicado en la base (supabase migration list --remote --output-format json), lo compara con el
#      repositorio (scripts/comparar-migraciones.mjs) y se detiene si la base tiene migraciones que el repositorio no
#      conoce, si faltan anteriores a la última sin --incluir-anteriores o si no hay ninguna registrada sin --base-vacia.
#   4. Muestra lo que aplicaría (supabase db push --remote --dry-run).
#   5. Pide escribir el NOMBRE del proyecto para confirmar.
#   6. Aplica (supabase db push --remote --yes: la confirmación es la del paso 5, porque en Git Bash la CLI no puede
#      preguntar) y vuelve a comparar.
#
# Nunca se corre solo: no está en el CI ni en ninguna tarea programada.
# Códigos de salida: 0 bien (o nada que aplicar) · 1 falló la CLI · 3 la base tiene migraciones desconocidas ·
#                    4 faltan migraciones anteriores sin --incluir-anteriores · 5 no se confirmó ·
#                    6 la base no tiene ninguna migración registrada y no se indicó --base-vacia ·
#                    7 no está en main o main no es igual a la de GitHub · 64 uso incorrecto.
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_CLI="3.6.0"

uso() {
  sed -n '4,22p' "$RAIZ/scripts/aplicar-migraciones.sh" | sed 's/^# \{0,1\}//' >&2
}
falla() { # código, mensaje
  echo "✖ $2" >&2
  exit "$1"
}

REF=""
SOLO_MOSTRAR=0
INCLUIR_ANTERIORES=0
BASE_VACIA=0
FUERA_DE_MAIN=0
for arg in "$@"; do
  case "$arg" in
    --solo-mostrar) SOLO_MOSTRAR=1 ;;
    --incluir-anteriores) INCLUIR_ANTERIORES=1 ;;
    --base-vacia) BASE_VACIA=1 ;;
    --fuera-de-main) FUERA_DE_MAIN=1 ;;
    -h|--ayuda) uso; exit 0 ;;
    -*) uso; falla 64 "Opción desconocida: $arg" ;;
    *)
      [ -z "$REF" ] || { uso; falla 64 "Indique un solo proyecto (recibí «$REF» y «$arg»)."; }
      REF="$arg"
      ;;
  esac
done

# 1 · Datos -------------------------------------------------------------------------------------------------------
[ -n "$REF" ] || { uso; falla 64 "Falta el identificador del proyecto."; }
[[ "$REF" =~ ^[a-z]{20}$ ]] || falla 64 "«$REF» no parece un identificador de proyecto de Supabase (20 letras minúsculas, sin https:// ni .supabase.co)."

faltan=()
[ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || faltan+=("SUPABASE_ACCESS_TOKEN (token personal de supabase.com)")
[ -n "${SUPABASE_DB_PASSWORD:-}" ] || faltan+=("SUPABASE_DB_PASSWORD (contraseña de la base de ese proyecto)")
if [ "${#faltan[@]}" -gt 0 ]; then
  for f in "${faltan[@]}"; do echo "  · Falta la variable $f" >&2; done
  falla 64 "No se hizo nada. Defina las variables en la terminal (no en un archivo del repositorio) y vuelva a correrlo."
fi
# La CLI usa SUPABASE_PROJECT_ID antes que el proyecto vinculado: si apunta a otro, trabajaría en esa otra base.
if [ -n "${SUPABASE_PROJECT_ID:-}" ] && [ "$SUPABASE_PROJECT_ID" != "$REF" ]; then
  falla 64 "La variable SUPABASE_PROJECT_ID apunta a «$SUPABASE_PROJECT_ID», no a «$REF». Quítela (unset SUPABASE_PROJECT_ID) y vuelva a correrlo."
fi

command -v node >/dev/null 2>&1 || falla 64 "Falta Node.js (se usa para comparar las migraciones)."

if [ -n "${SUPABASE_CLI:-}" ]; then
  read -r -a CLI <<< "$SUPABASE_CLI"   # solo para las pruebas (CLI simulada o envoltorio de prueba)
elif command -v npx >/dev/null 2>&1; then
  CLI=(npx --yes "supabase@$VERSION_CLI")
else
  falla 64 "No encontré npx. Instale Node.js 22 LTS (trae npx) y vuelva a intentarlo."
fi
export SUPABASE_TELEMETRY_DISABLED=1

cd "$RAIZ"
[ -d supabase/migrations ] || falla 64 "No encontré supabase/migrations en $RAIZ."

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || falla 7 "Esta carpeta no es un repositorio git: corra el script desde la carpeta del repositorio."
if [ -n "$(git status --porcelain -- supabase/migrations)" ]; then
  falla 64 "Hay cambios sin guardar (commit) en supabase/migrations. Aplique solo migraciones fusionadas en main."
fi
rama="$(git rev-parse --abbrev-ref HEAD)"
echo "Repositorio: rama $rama, commit $(git rev-parse --short HEAD)."
if [ "$rama" != "main" ]; then
  [ "$FUERA_DE_MAIN" -eq 1 ] || falla 7 "No está en main (está en «$rama»). Las migraciones se aplican desde main: git checkout main && git pull. Si de verdad hace falta otra rama, repita con --fuera-de-main."
  echo "⚠ --fuera-de-main: las migraciones de esta rama quedarán en la base aunque la rama no se fusione."
elif git remote get-url origin >/dev/null 2>&1; then
  if git fetch --quiet origin main 2>/dev/null; then
    if [ "$(git rev-parse HEAD)" != "$(git rev-parse FETCH_HEAD)" ]; then
      [ "$FUERA_DE_MAIN" -eq 1 ] || falla 7 "Su main no es igual a la de GitHub. Actualícela con «git pull» (sin commits propios en main) antes de aplicar."
      echo "⚠ --fuera-de-main: main no es igual a la de GitHub."
    fi
  else
    [ "$FUERA_DE_MAIN" -eq 1 ] || falla 7 "No pude consultar GitHub para comprobar que main está al día (¿sin internet?). No se hizo nada."
    echo "⚠ --fuera-de-main: no se comprobó que main esté al día con GitHub."
  fi
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 2 · Vincular y mostrar el proyecto ------------------------------------------------------------------------------
echo "Vinculando con el proyecto $REF (CLI de Supabase $VERSION_CLI)…"
rm -f supabase/.temp/project-ref
"${CLI[@]}" link --project-ref "$REF" || falla 1 "La CLI no pudo vincular el proyecto $REF. Revise el identificador, el token y la contraseña."
[ -f supabase/.temp/project-ref ] || falla 1 "La CLI no dejó supabase/.temp/project-ref, así que no puedo comprobar a qué proyecto quedó vinculada la carpeta. No se aplicó nada."
vinculado="$(tr -d '[:space:]' < supabase/.temp/project-ref)"
[ "$vinculado" = "$REF" ] || falla 1 "La carpeta quedó vinculada a «$vinculado», no a «$REF». No se aplicó nada."

if ! "${CLI[@]}" projects list --output-format json > "$TMP/proyectos.json"; then
  cat "$TMP/proyectos.json" >&2
  falla 1 "La CLI no pudo listar sus proyectos. No se aplicó nada."
fi
NOMBRE="$(node scripts/leer-cli-supabase.mjs proyecto "$REF" "$TMP/proyectos.json")" || falla 1 "No pude leer el nombre del proyecto $REF. No se aplicó nada."
echo
echo "Proyecto: «$NOMBRE» ($REF)"
echo "Revise que sea la base que quiere tocar."
echo

# 3 · Comparar ----------------------------------------------------------------------------------------------------
comparar() {
  if ! "${CLI[@]}" migration list --remote --output-format json > "$TMP/lista.json"; then
    cat "$TMP/lista.json" >&2
    falla 1 "La CLI no pudo leer las migraciones del proyecto $REF."
  fi
  local codigo=0
  node scripts/comparar-migraciones.mjs --resumen="$TMP/resumen.json" "$NOMBRE=$TMP/lista.json" > "$TMP/informe.txt" || codigo=$?
  cat "$TMP/informe.txt"
  return "$codigo"
}
dato() { node scripts/leer-cli-supabase.mjs resumen "$TMP/resumen.json" "$NOMBRE" "$1"; }

estado=0
comparar || estado=$?
case "$estado" in
  0) echo "No hay nada que aplicar."; exit 0 ;;
  1) ;;
  2|3) falla 3 "La base tiene migraciones que el repositorio no conoce. No se aplicó nada: aclárelo primero (docs/NUEVA-BASE.md, «Mantener las bases iguales»)." ;;
  *) falla 1 "No se pudo comparar la base con el repositorio. No se aplicó nada." ;;
esac

registradas="$(dato registradas)" || falla 1 "No pude leer el resumen de la comparación. No se aplicó nada."
anteriores="$(dato anteriores)" || falla 1 "No pude leer el resumen de la comparación. No se aplicó nada."
if [ "$registradas" -eq 0 ] && [ "$BASE_VACIA" -eq 0 ]; then
  falla 6 "La base «$NOMBRE» no tiene ninguna migración registrada. Si es una base RECIÉN CREADA, repita con --base-vacia. Si es una base en uso, no siga: sus migraciones se aplicaron sin registrarse y hay que alinear el historial primero."
fi
if [ "$registradas" -gt 0 ] && [ "$BASE_VACIA" -eq 1 ]; then
  falla 6 "Indicó --base-vacia, pero la base «$NOMBRE» ya tiene $registradas migración(es) registradas. Repita sin --base-vacia. No se aplicó nada."
fi
if [ "$anteriores" -gt 0 ] && [ "$INCLUIR_ANTERIORES" -eq 0 ]; then
  falla 4 "Faltan $anteriores migración(es) con fecha anterior a la última de la base. Revise que no choquen y repita con --incluir-anteriores."
fi

EXTRA=()
[ "$INCLUIR_ANTERIORES" -eq 1 ] && EXTRA+=(--include-all)

# 4 · Mostrar -----------------------------------------------------------------------------------------------------
echo
echo "Esto es lo que se aplicaría en «$NOMBRE» (simulación, no cambia nada):"
"${CLI[@]}" db push --remote --dry-run --agent no ${EXTRA[@]+"${EXTRA[@]}"} || falla 1 "La simulación de la CLI falló. No se aplicó nada."

if [ "$SOLO_MOSTRAR" -eq 1 ]; then
  echo
  echo "Modo solo mostrar: no se aplicó nada."
  exit 0
fi

# 5 · Confirmar ---------------------------------------------------------------------------------------------------
echo
echo "Para aplicar estas migraciones en «$NOMBRE» ($REF), escriba el NOMBRE del proyecto tal como aparece arriba"
printf 'y pulse Enter (cualquier otra cosa cancela): '
respuesta=""
read -r respuesta || true
[ "$respuesta" = "$NOMBRE" ] || falla 5 "No coincide con «$NOMBRE». No se aplicó nada."

# 6 · Aplicar -----------------------------------------------------------------------------------------------------
echo "Aplicando en «$NOMBRE»…"
"${CLI[@]}" db push --remote --yes --agent no ${EXTRA[@]+"${EXTRA[@]}"} || falla 1 "La CLI no terminó. Revise su mensaje: si alguna migración alcanzó a aplicarse, ya quedó en la base."

echo
echo "Estado después de aplicar:"
estado=0
comparar || estado=$?
[ "$estado" -eq 0 ] || echo "⚠ La base todavía no está al día; revise el informe de arriba."
exit 0
