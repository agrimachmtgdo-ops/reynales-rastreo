#!/usr/bin/env bash
# Aplica a UNA base de Supabase las migraciones de supabase/migrations que todavía no tiene.
#
# Uso (desde cualquier carpeta del repositorio):
#   bash scripts/aplicar-migraciones.sh <identificador-del-proyecto> [--solo-mostrar] [--incluir-anteriores] [--base-vacia]
#
#   <identificador-del-proyecto>  Las 20 letras que aparecen en la dirección del proyecto:
#                                 https://supabase.com/dashboard/project/<identificador>
#   --solo-mostrar                Muestra qué se aplicaría y termina sin cambiar nada.
#   --incluir-anteriores          Aplica también migraciones con fecha ANTERIOR a la última que ya tiene la base
#                                 (pasa --include-all a la CLI). Úsela solo después de revisar que no chocan.
#   --base-vacia                  Confirma que es una base RECIÉN CREADA sin ninguna migración. Sin esta opción el
#                                 script se niega si la base no tiene ninguna migración registrada (podría ser una
#                                 base en uso cuyas migraciones se aplicaron a mano, sin registrarse).
#
# Necesita dos variables de entorno (no las escriba en ningún archivo del repositorio):
#   SUPABASE_ACCESS_TOKEN  Token personal de supabase.com (Account → Access Tokens).
#   SUPABASE_DB_PASSWORD   Contraseña de la base de ESE proyecto (la que eligió al crearlo).
# Opcional: SUPABASE_CLI con el comando de la CLI (por defecto «supabase» o, si no está, «npx supabase»).
#
# Qué hace, en orden:
#   1. Revisa los datos y se niega si falta algo.
#   2. Vincula la carpeta con el proyecto (supabase link) y comprueba que quedó vinculada a ese mismo proyecto.
#   3. Compara lo aplicado en la base con el repositorio (scripts/comparar-migraciones.mjs) y se detiene si la base
#      tiene migraciones que el repositorio no conoce.
#   4. Muestra lo que aplicaría (supabase db push --dry-run).
#   5. Pide escribir el identificador del proyecto para confirmar. La CLI vuelve a preguntar «[Y/n]» antes de aplicar.
#   6. Aplica (supabase db push) y vuelve a comparar.
#
# Nunca se corre solo: no está en el CI ni en ninguna tarea programada.
# Códigos de salida: 0 bien (o nada que aplicar) · 1 falló la CLI · 3 la base tiene migraciones desconocidas ·
#                    4 faltan migraciones anteriores sin --incluir-anteriores · 5 no se confirmó ·
#                    6 la base no tiene ninguna migración registrada y no se indicó --base-vacia · 64 uso incorrecto.
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

uso() {
  sed -n '4,20p' "$RAIZ/scripts/aplicar-migraciones.sh" | sed 's/^# \{0,1\}//' >&2
}
falla() { # código, mensaje
  echo "✖ $2" >&2
  exit "$1"
}

REF=""
SOLO_MOSTRAR=0
INCLUIR_ANTERIORES=0
BASE_VACIA=0
for arg in "$@"; do
  case "$arg" in
    --solo-mostrar) SOLO_MOSTRAR=1 ;;
    --incluir-anteriores) INCLUIR_ANTERIORES=1 ;;
    --base-vacia) BASE_VACIA=1 ;;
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
[[ "$REF" =~ ^[a-z0-9]{20}$ ]] || falla 64 "«$REF» no parece un identificador de proyecto de Supabase (20 letras minúsculas, sin https:// ni .supabase.co)."

faltan=()
[ -n "${SUPABASE_ACCESS_TOKEN:-}" ] || faltan+=("SUPABASE_ACCESS_TOKEN (token personal de supabase.com)")
[ -n "${SUPABASE_DB_PASSWORD:-}" ] || faltan+=("SUPABASE_DB_PASSWORD (contraseña de la base de ese proyecto)")
if [ "${#faltan[@]}" -gt 0 ]; then
  for f in "${faltan[@]}"; do echo "  · Falta la variable $f" >&2; done
  falla 64 "No se hizo nada. Defina las variables en la terminal (no en un archivo del repositorio) y vuelva a correrlo."
fi

command -v node >/dev/null 2>&1 || falla 64 "Falta Node.js (se usa para comparar las migraciones)."

if [ -n "${SUPABASE_CLI:-}" ]; then
  read -r -a CLI <<< "$SUPABASE_CLI"
elif command -v supabase >/dev/null 2>&1; then
  CLI=(supabase)
elif command -v npx >/dev/null 2>&1; then
  CLI=(npx supabase)
else
  falla 64 "No encontré la CLI de Supabase ni npx. Instale Node.js 22 (trae npx) y vuelva a intentarlo."
fi

cd "$RAIZ"
[ -d supabase/migrations ] || falla 64 "No encontré supabase/migrations en $RAIZ."

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  rama="$(git rev-parse --abbrev-ref HEAD)"
  commit="$(git rev-parse --short HEAD)"
  if [ -n "$(git status --porcelain -- supabase/migrations)" ]; then
    falla 64 "Hay cambios sin guardar (commit) en supabase/migrations. Aplique solo migraciones fusionadas en main."
  fi
  echo "Repositorio: rama $rama, commit $commit."
  [ "$rama" = "main" ] || echo "⚠ No está en main: las migraciones de esta rama quedarían en la base aunque la rama no se fusione."
else
  echo "⚠ Esta carpeta no es un repositorio git: no puedo revisar la rama."
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 2 · Vincular ----------------------------------------------------------------------------------------------------
echo "Vinculando con el proyecto $REF…"
"${CLI[@]}" link --project-ref "$REF" || falla 1 "La CLI no pudo vincular el proyecto $REF. Revise el identificador, el token y la contraseña."
if [ -f supabase/.temp/project-ref ]; then
  vinculado="$(tr -d '[:space:]' < supabase/.temp/project-ref)"
  [ "$vinculado" = "$REF" ] || falla 1 "La carpeta quedó vinculada a «$vinculado», no a «$REF». No se aplicó nada."
fi

# 3 · Comparar ----------------------------------------------------------------------------------------------------
comparar() {
  "${CLI[@]}" migration list --linked > "$TMP/lista.txt" || falla 1 "La CLI no pudo leer las migraciones del proyecto $REF."
  local codigo=0
  node scripts/comparar-migraciones.mjs "$REF=$TMP/lista.txt" > "$TMP/informe.txt" || codigo=$?
  cat "$TMP/informe.txt"
  return "$codigo"
}

estado=0
comparar || estado=$?
case "$estado" in
  0) echo "No hay nada que aplicar."; exit 0 ;;
  1) ;;
  2|3) falla 3 "La base tiene migraciones que el repositorio no conoce. No se aplicó nada: aclárelo primero." ;;
  *) falla 1 "No se pudo comparar la base con el repositorio." ;;
esac

# Versiones registradas en la base (columna Remote de la tabla de la CLI).
registradas="$(awk -F'|' '{ gsub(/[[:space:]]/, "", $2); if ($2 ~ /^[0-9]{14}$/) n++ } END { print n + 0 }' "$TMP/lista.txt")"
if [ "$registradas" -eq 0 ] && [ "$BASE_VACIA" -eq 0 ]; then
  falla 6 "La base $REF no tiene ninguna migración registrada. Si es una base RECIÉN CREADA, repita con --base-vacia. Si es una base en uso, no siga: sus migraciones se aplicaron sin registrarse y hay que alinear el historial primero."
fi
if [ "$registradas" -gt 0 ] && [ "$BASE_VACIA" -eq 1 ]; then
  falla 6 "Indicó --base-vacia, pero la base $REF ya tiene $registradas migración(es) registradas. No se aplicó nada."
fi

if grep -q 'anteriores a la última' "$TMP/informe.txt" && [ "$INCLUIR_ANTERIORES" -eq 0 ]; then
  falla 4 "Faltan migraciones con fecha anterior a la última de la base. Revise que no choquen y repita con --incluir-anteriores."
fi

EXTRA=()
[ "$INCLUIR_ANTERIORES" -eq 1 ] && EXTRA+=(--include-all)

# 4 · Mostrar -----------------------------------------------------------------------------------------------------
echo
echo "Esto es lo que se aplicaría en $REF (simulación, no cambia nada):"
"${CLI[@]}" db push --linked --dry-run ${EXTRA[@]+"${EXTRA[@]}"} || falla 1 "La simulación de la CLI falló. No se aplicó nada."

if [ "$SOLO_MOSTRAR" -eq 1 ]; then
  echo
  echo "Modo solo mostrar: no se aplicó nada."
  exit 0
fi

# 5 · Confirmar ---------------------------------------------------------------------------------------------------
echo
echo "Para aplicar estas migraciones en el proyecto $REF, escriba su identificador y pulse Enter"
printf '(cualquier otra cosa cancela): '
respuesta=""
read -r respuesta || true
[ "$respuesta" = "$REF" ] || falla 5 "No coincide. No se aplicó nada."

# 6 · Aplicar -----------------------------------------------------------------------------------------------------
echo "Aplicando… (la CLI pregunta una vez más: responda Y)"
"${CLI[@]}" db push --linked ${EXTRA[@]+"${EXTRA[@]}"} || falla 1 "La CLI no terminó (error o cancelación). Revise su mensaje: si alguna migración alcanzó a aplicarse, ya quedó en la base."

echo
echo "Estado después de aplicar:"
estado=0
comparar || estado=$?
[ "$estado" -eq 0 ] || echo "⚠ La base todavía no está al día; revise el informe de arriba."
exit 0
