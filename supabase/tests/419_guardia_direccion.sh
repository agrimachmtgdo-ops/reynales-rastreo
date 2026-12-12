#!/usr/bin/env bash
# Fase 0 · parte C · Guardia: la dirección de la base actual (Yacuiba) no vuelve a escribirse en el código.
# Falla si aparece en una migración o reversión desde 20271002000100 (las anteriores ya están aplicadas y no se
# editan), o en el código de las aplicaciones, de packages, de las funciones del servidor o de supabase/nueva-base.
# En su lugar: public.url_proyecto() en la base; EXPO_PUBLIC_SUPABASE_URL / NEXT_PUBLIC_SUPABASE_URL en las apps;
# SUPABASE_URL en las funciones del servidor.
# Uso: bash supabase/tests/419_guardia_direccion.sh   (lo llama run-local.sh)
set -euo pipefail
RAIZ=$(cd "$(dirname "$0")/../.." && pwd)
REF=senprobwnznwtmhqcnry
DESDE=20271002000100

# Imprime los archivos de la carpeta del repositorio $1 que tienen la dirección (uno por línea).
revisar() {
  local raiz=$1 f
  for f in "$raiz"/supabase/migrations/*.sql "$raiz"/supabase/revertir/*.sql; do
    [[ -f "$f" ]] || continue
    [[ "$(basename "$f")" < "$DESDE" ]] && continue
    grep -q "$REF" "$f" && echo "${f#"$raiz"/}"
  done
  local d
  for d in apps packages supabase/functions supabase/nueva-base; do
    [[ -d "$raiz/$d" ]] || continue
    # apps/chofer/eas.json es la excepción: allí va la dirección de cada base, un perfil por base.
    grep -rl --exclude-dir=node_modules --exclude-dir=.expo --exclude-dir=.next --exclude-dir=dist "$REF" "$raiz/$d" \
      | sed "s#^$raiz/##" | grep -vx 'apps/chofer/eas.json' || true
  done
}

# La guardia misma se prueba: una migración nueva o una app con la dirección se marcan; una migración vieja y eas.json, no.
PRUEBA=$(mktemp -d)
trap 'rm -rf "$PRUEBA"' EXIT
mkdir -p "$PRUEBA/supabase/migrations" "$PRUEBA/apps/x"
echo "select 'https://$REF.supabase.co';" > "$PRUEBA/supabase/migrations/20270101000100_vieja.sql"
echo "select 'https://$REF.supabase.co';" > "$PRUEBA/supabase/migrations/20991231000100_nueva.sql"
echo "const u = 'https://$REF.supabase.co';" > "$PRUEBA/apps/x/a.ts"
mkdir -p "$PRUEBA/apps/chofer"
echo "{\"EXPO_PUBLIC_SUPABASE_URL\": \"https://$REF.supabase.co\"}" > "$PRUEBA/apps/chofer/eas.json"
[[ "$(revisar "$PRUEBA" | sort | tr '\n' ' ')" == "apps/x/a.ts supabase/migrations/20991231000100_nueva.sql " ]] \
  || { echo "FALLÓ: la guardia de la dirección no marca lo que debe"; exit 1; }

HALLADOS=$(revisar "$RAIZ")
if [[ -n "$HALLADOS" ]]; then
  echo "FALLÓ: la dirección de la base actual ($REF) está escrita en:"
  echo "$HALLADOS" | sed 's/^/  - /'
  echo "Use public.url_proyecto() en la base y las variables de entorno en las aplicaciones (ver 20271002000100_base_nueva.sql)."
  exit 1
fi
echo "✔ Guardia de la dirección: ninguna migración nueva ni aplicación escribe la dirección de la base actual"
