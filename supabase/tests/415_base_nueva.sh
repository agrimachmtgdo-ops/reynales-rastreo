#!/usr/bin/env bash
# Fase 0 · parte C · Base nueva sin rastros de la actual. Lo llama run-local.sh; también corre solo:
#   bash supabase/tests/415_base_nueva.sh        (mismas variables PGHOST/PGPORT/PGUSER/PGPASSWORD)
#
# Arma dos bases DESDE CERO con todas las migraciones en orden (como las aplica Supabase) y con pg_cron, pg_net y
# Vault simulados (411_simular_cron_vault.sql):
#   A. «En uso» (la de Yacuiba): migraciones hasta antes de 20271002000100, un usuario, y luego la migración.
#      412: el resultado es idéntico. Después: reversión (vuelve exactamente a lo de antes) y otra vez la migración.
#   B. «Recién creada» (Monteagudo): todas las migraciones, sin usuarios. 413; luego preparar.sql y 414;
#      preparar.sql por segunda vez debe negarse.
set -euo pipefail
export PGTZ=${PGTZ:-America/La_Paz}
cd "$(dirname "$0")/.."
PSQL=(psql -v ON_ERROR_STOP=1 -q -X)
MIA=20271002000100_base_nueva.sql
A=${DB:-reynales_prueba}_uso
B=${DB:-reynales_prueba}_nueva

# Crea la base $1 y aplica las migraciones en orden; con $2 = «antes», se detiene antes de la migración $MIA.
construir() {
  local db=$1 hasta=${2:-}
  "${PSQL[@]}" -d postgres -c "drop database if exists $db" -c "create database $db"
  "${PSQL[@]}" -d "$db" -f tests/00_simular_supabase.sql
  "${PSQL[@]}" -d "$db" -f tests/411_simular_cron_vault.sql
  for f in migrations/*.sql; do
    if [[ "$hasta" == antes && ! "$(basename "$f")" < "$MIA" ]]; then break; fi
    local salida
    salida=$("${PSQL[@]}" -d "$db" -f "$f" 2>&1) || { echo "$salida"; echo "FALLÓ: $f en la base $db"; exit 1; }
  done
}

echo "→ base nueva A · la base en uso (Yacuiba): resultado idéntico"
construir "$A" antes
# Como en la base actual: la carga inicial de la SUNAT ya terminó (su tarea no existe) y hay usuarios.
"${PSQL[@]}" -d "$A" -c "select cron.unschedule('mercado-sunat-inicial')" \
  -c "create schema prueba" \
  -c "create table prueba.antes as select jobname, schedule, command from cron.job" \
  -c "insert into auth.users (email) values ('en-uso@reynales.test')" >/dev/null
SALIDA=$("${PSQL[@]}" -d "$A" -f "migrations/$MIA" 2>&1)
[[ "$SALIDA" == *'Se guardó la dirección de esta base'* ]] \
  || { echo "$SALIDA"; echo "FALLÓ: la migración no guardó la dirección de la base en uso"; exit 1; }
"${PSQL[@]}" -d "$A" -f tests/412_base_en_uso.sql
echo "→ ida y vuelta de la reversión de la parte C (las tareas vuelven exactamente a lo de antes)"
"${PSQL[@]}" -d "$A" -f "revertir/$MIA"
"${PSQL[@]}" -d "$A" -tAc "select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule or a.command <> j.command" | grep -qx 0 \
  || { echo "FALLÓ: la reversión no dejó las tareas como antes"; exit 1; }
"${PSQL[@]}" -d "$A" -tAc "select to_regclass('public.configuracion_modulos') is null and to_regclass('public.tareas_programadas') is null
    and to_regprocedure('public.url_proyecto()') is null and to_regprocedure('public.programar_tareas()') is null
    and position('tareas_programadas' in pg_get_functiondef('public.mercado_terminar_carga_inicial()'::regprocedure)) = 0" | grep -qx t \
  || { echo "FALLÓ: la reversión no quitó la parte C"; exit 1; }
"${PSQL[@]}" -d "$A" -f "migrations/$MIA" >/dev/null 2>&1
"${PSQL[@]}" -d "$A" -tAc "select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule
       or a.command <> regexp_replace(j.command, 'public\.url_proyecto\(\) \|\| ''', '''' || public.url_proyecto(), 'g')" | grep -qx 0 \
  || { echo "FALLÓ: al volver a aplicar la migración el resultado no es idéntico"; exit 1; }

echo "→ base nueva B · una base recién creada (Monteagudo) desde cero + preparar.sql"
construir "$B"
"${PSQL[@]}" -d "$B" -f tests/413_base_recien_creada.sql
# La tabla empresa la crea la parte B (otro PR). Si todavía no existe, se prueba con una parecida, llena con los
# datos de otra empresa, para ver que preparar.sql la deja vacía.
"${PSQL[@]}" -d "$B" -c "do \$\$ begin
  if to_regclass('public.empresa') is null then
    create table public.empresa (id smallint primary key default 1, razon_social text not null, nombre_corto text, nit text,
      direccion text, telefono text, logo_url text, colores jsonb, tipo text check (tipo in ('planta', 'comercial')),
      actualizado_en timestamptz not null default now());
    alter table public.empresa enable row level security;
    insert into public.empresa (razon_social, nombre_corto, nit, direccion, logo_url, colores, tipo)
    values ('Empresa de antes S.R.L.', 'Antes', '123', 'Calle 1', 'https://ejemplo/logo.png', '{\"primario\": \"#000\"}', 'comercial');
  end if;
end \$\$" >/dev/null
SALIDA=$("${PSQL[@]}" -d "$B" -f nueva-base/preparar.sql 2>&1) || { echo "$SALIDA"; echo "FALLÓ: preparar.sql"; exit 1; }
"${PSQL[@]}" -d "$B" -f tests/414_base_preparada.sql
if "${PSQL[@]}" -d "$B" -f nueva-base/preparar.sql >/dev/null 2>&1; then
  echo "FALLÓ: preparar.sql debía negarse a correr dos veces"; exit 1
fi

"${PSQL[@]}" -d postgres -c "drop database if exists $A" -c "drop database if exists $B"
echo "✔ Base nueva (parte C): pruebas pasaron"
