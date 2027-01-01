#!/usr/bin/env bash
# Fase 0 · parte C · Base nueva sin rastros de la actual. Lo llama run-local.sh; también corre solo:
#   bash supabase/tests/415_base_nueva.sh        (mismas variables PGHOST/PGPORT/PGUSER/PGPASSWORD)
#
# Arma dos bases DESDE CERO con todas las migraciones en orden (como las aplica Supabase) y con pg_cron, pg_net y
# Vault simulados (411_simular_cron_vault.sql):
#   A. «En uso» (la de Yacuiba): migraciones hasta antes de 20271002000100, un usuario y DATOS DE TRABAJO (una misión),
#      y luego la migración. 412: el resultado es idéntico. Después: reversión (vuelve exactamente a lo de antes) y
#      otra vez la migración.
#   B. «Recién creada» (Monteagudo) CON USUARIOS: migraciones hasta antes de 20271002000100, un administrador y una
#      sesión anónima del chofer (sin datos de trabajo), y luego el resto. 413: no se guarda la dirección de Yacuiba
#      ni queda ninguna tarea con ella. 417: preparar.sql se niega si el secreto tiene la dirección de Yacuiba.
#      Luego preparar.sql y 414 (también: preparar.sql por segunda vez se niega).
set -euo pipefail
export PGTZ=${PGTZ:-America/La_Paz}
cd "$(dirname "$0")/.."
PSQL=(psql -v ON_ERROR_STOP=1 -q -X)
MIA=20271002000100_base_nueva.sql
# Horario de la SUNAT: cambia la lista de tareas. En la base A se aplica después de la ida y vuelta de la parte C
# (que compara con las tareas de antes); en la base B va con el resto, como en Supabase.
HORARIO=20271005000100_mercado_sunat_horario.sql
# Revisor del cierre de turno (IA1): agrega una tarea (apagada) a la lista. En la base A se aplica al final.
IA1=20280420000100_revisor_turno_ia1.sql
# Producción (23-dic-2026): redefinen funciones que crea o cambia IA1; en la base A van después de ella.
TRAS_IA1="20280515000100_aprobacion_excepcional_turno.sql 20280517000100_dispositivos_en_servicio.sql 20280518000100_extrusion_continua.sql 20280519000100_soya_leche_balance.sql 20280521000100_his_ext_por_registro.sql 20280522000100_inventario_al_corte.sql 20280523000100_his_ext_provisional.sql 20280526000100_origen_horas_produccion.sql 20280528000100_silos_harina_conteo_reparto.sql 20280529000100_confiabilidad_planta.sql 20280530000100_calidad_rechazo_reproceso.sql 20280531000100_conteo_detallado.sql 20280607000100_cierre_dia_captura.sql"
# Los registros tardíos del conteo leen las tablas del conteo detallado: van después de él.
TRAS_IA1+=" 20280730000100_conteo_registros_tardios.sql"
A=${DB:-reynales_prueba}_uso
B=${DB:-reynales_prueba}_nueva
# La revisión de turnos de harina redefine una función de HIS-EXT: en la base A va después de todas las anteriores.
TRAS_IA1+=" 20280716000100_revision_turno_hise.sql"
# Las de silos de harina van después, en su orden: usan el reparto por hora, que redefine la misma función que las anteriores.
TRAS_IA1+=" 20280720000100_existencias_silos_harina.sql 20280721000100_silos_rebalse_simulacion.sql 20280722000100_envasado_horarios.sql 20280723000100_silos_capacidad_medida.sql"
TRAS_IA1+=" 20280723000200_harina_no_se_mueve_al_corregir.sql"
TRAS_IA1+=" 20280724000100_origen_soya_turno.sql"
TRAS_IA1+=" 20280731000100_silos_espacio_planificacion.sql"
TRAS_IA1+=" 20280801000100_respaldo_ajustes_vaciado_corte.sql"

# Crea la base $1 y aplica en orden las migraciones anteriores a $MIA.
construir() {
  local db=$1 f salida
  "${PSQL[@]}" -d postgres -c "drop database if exists $db" -c "create database $db"
  "${PSQL[@]}" -d "$db" -f tests/00_simular_supabase.sql
  "${PSQL[@]}" -d "$db" -f tests/411_simular_cron_vault.sql
  for f in migrations/*.sql; do
    [[ "$(basename "$f")" < "$MIA" ]] || break
    salida=$("${PSQL[@]}" -d "$db" -f "$f" 2>&1) || { echo "$salida"; echo "FALLÓ: $f en la base $db"; exit 1; }
  done
}
# La corrección estructural de turnos (etapa 02-B) ajusta funciones de todas las anteriores: va al final de la lista.
TRAS_IA1+=" 20280812000100_turnos_correccion_estructural.sql"
# Cancelar un turno ajusta funciones de varias de las anteriores: va al final.
TRAS_IA1+=" 20280813000100_cancelar_turno.sql"
# La operación de turno usa el conteo detallado, el origen de la soya y las revisiones de turno.
TRAS_IA1+=" 20280813000200_operacion_turno.sql"
TRAS_IA1+=" 20280813000300_cancelar_con_operacion.sql"
# Inventario, una sola vez: ajusta la reserva y el ajuste del conteo ya definidos arriba.
TRAS_IA1+=" 20280814000100_inventario_una_sola_vez.sql"
# El aviso de Calidad ajusta las funciones de Portería (F6): va después.
TRAS_IA1+=" 20280816000100_porteria_aviso_calidad.sql"
# Finanzas 07 ajusta funciones de tesorería y del consolidado: va al final de la lista.
TRAS_IA1+=" 20280817000100_finanzas_saldos_al_corte.sql"
# Portería dice lo que falta de Calidad también con el viaje iniciado.
TRAS_IA1+=" 20280818000100_porteria_calidad_viaje_iniciado.sql"
# La carga local se definió después de la 20280519000100, que aquí se aplica al final: se repite para dejar la función vigente que ajusta el último bulto.
TRAS_IA1+=" 20280531210000_carga_local_disponible.sql"
TRAS_IA1+=" 20280819000100_turnos_respaldo_y_firma.sql"
TRAS_IA1+=" 20280820000100_calidad_excepciones_y_salidas.sql"
TRAS_IA1+=" 20280821000100_reservas_y_pedidos_cerrados.sql"
TRAS_IA1+=" 20280821000200_ultimo_saco_peso_real.sql"
TRAS_IA1+=" 20280822000100_cobro_rechazado_periodo_cerrado.sql"
TRAS_IA1+=" 20280823000100_cotizaciones_vencidas.sql"
TRAS_IA1+=" 20280824000100_conteo_y_registros_tardios.sql"
TRAS_IA1+=" 20280825000100_calidad_regla_unica.sql"
TRAS_IA1+=" 20280826000100_ultimo_saco_igual_o_superior.sql"
TRAS_IA1+=" 20280826000200_contado_rechazado_impago.sql"
TRAS_IA1+=" 20280826000300_conciliacion_peso_venta.sql"
TRAS_IA1+=" 20280827000100_conteo_tardio_revision_integral.sql"
TRAS_IA1+=" 20280827000200_pedido_nuevo_desde_cancelado.sql"
TRAS_IA1+=" 20280828000100_evidencias_fuera_de_finanzas.sql"
TRAS_IA1+=" 20280901000100_almacenes_v2.sql"
TRAS_IA1+=" 20280829000100_conteo_sin_diferencia.sql 20280829000200_produccion_propia_sin_vinculo.sql"
TRAS_IA1+=" 20280831000100_calidad_operativa.sql"
TRAS_IA1+=" 20280902000100_almacenes_v22.sql"
TRAS_IA1+=" 20280903000100_analisis_an08.sql"
TRAS_IA1+=" 20280904000100_analisis_an081.sql"

# Aplica en la base $1 la migración $MIA y las que vengan después, salvo las de $2 (separadas por espacios) si se
# indican; imprime lo que dijeron.
resto() {
  local db=$1 saltar=${2:-} f
  for f in migrations/*.sql; do
    [[ "$(basename "$f")" < "$MIA" ]] && continue
    [[ -n "$saltar" && " $saltar " == *" $(basename "$f") "* ]] && continue
    "${PSQL[@]}" -d "$db" -f "$f" 2>&1 || { echo "FALLÓ: $f en la base $db"; return 1; }
  done
}

echo "→ base nueva A · la base en uso (Yacuiba): resultado idéntico"
construir "$A"
# Como en la base actual: la carga inicial de la SUNAT ya terminó (su tarea no existe), hay usuarios y hay datos de
# trabajo (aquí, una misión).
"${PSQL[@]}" -d "$A" >/dev/null <<'SQL'
select cron.unschedule('mercado-sunat-inicial');
create schema prueba;
create table prueba.antes as select jobname, schedule, command from cron.job;
insert into auth.users (email) values ('en-uso@reynales.test');
with c as (insert into public.clientes (razon_social, pais) values ('Cliente en uso', 'BO') returning id),
     o as (insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Planta en uso', 'fabrica', -21.9, -63.6) returning id),
     d as (insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino en uso', 'PE', 'destino', -15.8, -70.0) returning id)
insert into public.misiones (cliente_id, origen_id, destino_id) select c.id, o.id, d.id from c, o, d;
SQL
SALIDA=$(resto "$A" "$HORARIO $IA1 $TRAS_IA1") || { echo "$SALIDA"; exit 1; }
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
    and to_regprocedure('public.base_con_datos_de_trabajo()') is null
    and position('tareas_programadas' in pg_get_functiondef('public.mercado_terminar_carga_inicial()'::regprocedure)) = 0
    and position('tareas_programadas' in pg_get_functiondef('public.mercado_crudo_terminar_barrido()'::regprocedure)) = 0" | grep -qx t \
  || { echo "FALLÓ: la reversión no quitó la parte C"; exit 1; }
# Solo esta migración: las que vienen después ya están aplicadas (no todas se pueden aplicar dos veces).
"${PSQL[@]}" -d "$A" -f "migrations/$MIA" >/dev/null
"${PSQL[@]}" -d "$A" -tAc "select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule
       or a.command <> regexp_replace(j.command, 'public\.url_proyecto\(\) \|\| ''', '''' || public.url_proyecto(), 'g')" | grep -qx 0 \
  || { echo "FALLÓ: al volver a aplicar la migración el resultado no es idéntico"; exit 1; }
echo "→ base nueva A · horario de la SUNAT con pg_cron (martes cada 2 horas y rezago el miércoles)"
"${PSQL[@]}" -d "$A" -f "migrations/$HORARIO" >/dev/null
"${PSQL[@]}" -d "$A" -f tests/424_mercado_sunat_horario.sql
"${PSQL[@]}" -d "$A" -f "revertir/$HORARIO" >/dev/null
"${PSQL[@]}" -d "$A" -tAc "select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule
       or a.command <> regexp_replace(j.command, 'public\.url_proyecto\(\) \|\| ''', '''' || public.url_proyecto(), 'g')" | grep -qx 0 \
  || { echo "FALLÓ: la reversión del horario de la SUNAT no dejó las tareas como antes"; exit 1; }
"${PSQL[@]}" -d "$A" -f "migrations/$HORARIO" >/dev/null
"${PSQL[@]}" -d "$A" -f "migrations/$IA1" >/dev/null
for f in $TRAS_IA1; do "${PSQL[@]}" -d "$A" -f "migrations/$f" >/dev/null 2>&1 || { echo "FALLÓ: $f en la base en uso"; exit 1; }; done
"${PSQL[@]}" -d "$A" -tAc "select not encendida from public.tareas_programadas where nombre = 'revisor-turno-5-min'
    and not exists (select 1 from cron.job where jobname = 'revisor-turno-5-min')" | grep -qx t \
  || { echo "FALLÓ: el revisor del cierre de turno debía quedar apagado y sin programar en la base en uso"; exit 1; }

echo "→ base nueva B · una base recién creada (Monteagudo) con usuarios, desde cero + preparar.sql"
construir "$B"
# Antes de la migración ya hay un administrador y una sesión anónima del chofer, pero ningún dato de trabajo.
"${PSQL[@]}" -d "$B" >/dev/null <<'SQL'
create schema prueba;
create table prueba.url_vieja as
  select distinct substring(command from 'https://[a-z0-9]+\.supabase\.co') as url from cron.job where command ~ 'supabase\.co';
insert into auth.users (email) values ('admin-antes@planta.test');
insert into auth.users (is_anonymous) values (true);
SQL
SALIDA=$(resto "$B") || { echo "$SALIDA"; exit 1; }
[[ "$SALIDA" == *'Base nueva (sin datos de trabajo)'* && "$SALIDA" != *'Se guardó la dirección'* ]] \
  || { echo "$SALIDA"; echo "FALLÓ: con usuarios y sin datos de trabajo, la migración debía tratarla como base nueva"; exit 1; }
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
"${PSQL[@]}" -d "$B" -f tests/417_preparar_secreto_yacuiba.sql
SALIDA=$("${PSQL[@]}" -d "$B" -f nueva-base/preparar.sql 2>&1) || { echo "$SALIDA"; echo "FALLÓ: preparar.sql"; exit 1; }
"${PSQL[@]}" -d "$B" -f tests/414_base_preparada.sql
if "${PSQL[@]}" -d "$B" -f nueva-base/preparar.sql >/dev/null 2>&1; then
  echo "FALLÓ: preparar.sql debía negarse a correr dos veces"; exit 1
fi

"${PSQL[@]}" -d postgres -c "drop database if exists $A" -c "drop database if exists $B"
echo "✔ Base nueva (parte C): pruebas pasaron"
