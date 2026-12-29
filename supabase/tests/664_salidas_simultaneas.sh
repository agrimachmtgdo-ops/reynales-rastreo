#!/usr/bin/env bash
# Decisión 10 · Dos guardias a la vez, con sesiones reales de psql (una espera a la otra):
#   1. Los dos registran la misma salida irregular: un registro, un pendiente y ningún movimiento de inventario.
#   2. Uno la marca con el botón de siempre y el otro con la hora efectiva: también uno solo.
#   3. Dos personas de Gerencia deciden la misma excepción, y dos la piden a la vez: entra una.
#   4. Gerencia anula la excepción mientras Portería da salida: nunca queda anulada y usada.
#   5. El administrador designa a dos titulares a la vez: queda uno.
# Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_664"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
{ echo '\set QUIET on'; echo '\ir apoyo/salidas_calidad_base.sql'; cat <<'SQL'
create table public.prueba_664 as select :'a1'::uuid as a1, :'a2'::uuid as a2, :'a3'::uuid as a3, :'ana'::uuid as ana, :'cal'::uuid as cal, :'sup'::uuid as sup;
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'lib', 10), public.cargar_lote_producido(:'a2', :'lib', 10), public.cargar_lote_producido(:'a3', :'ana', 10);
update public.asignaciones set liberado_en = now() - interval '2 hours', liberado_motivo = 'Prueba 664' where id = :'a1' or id = :'a3';
update public.exi_politica set calidad_obligatoria = true;
insert into auth.users (email) values ('gub66@salidas.test'), ('alb66@salidas.test');
update public.usuarios set activo = true, nombre = 'Persona Gub66', perfiles = '{porteria}' where id = (select id from auth.users where email = 'gub66@salidas.test');
update public.usuarios set activo = true, nombre = 'Persona Alb66', perfiles = '{almacen}' where id = (select id from auth.users where email = 'alb66@salidas.test');
commit;
SQL
} > "$D/base.sql"
sed -i "s#\\\\ir apoyo#\\\\i $PWD/apoyo#" "$D/base.sql"
"${Q[@]}" -f "$D/base.sql" > "$D/base.log" 2>&1 || { cat "$D/base.log"; exit 1; }
# $1: archivo; $2: persona; $3: expresión; $4: segundos con la transacción abierta.
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = '$2@salidas.test'), 'role', 'authenticated')::text, true);
select a1, a2, a3, ana, cal, sup from public.prueba_664 \gset
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" "$3" 2 & local p=$!; sleep 0.7; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
uno() { "${Q[@]}" -c "$1"; }
registrar() { echo "public.salida_irregular_registrar(jsonb_build_object('asignacion_id', $1, 'salida_efectiva', now() - interval '$2 minutes', 'motivo', 'Salida vista por la garita $2', 'responsable', 'Encargado de turno'))"; }

movs=$(uno "select count(*) || ' ' || sum(kg) from public.movimientos_lote")
a_la_vez 1x gua66 "$(registrar ":'a1'" 30)" 1y gub66 "$(registrar ":'a1'" 20)"
exigir "$(grep -c '"repetida": true' "$D/1y")" 1 "el segundo guardia recibe el registro que ya existe"
exigir "$(uno "select count(*) || ' ' || min(motivo) from public.salidas_irregulares s, public.prueba_664 p where s.asignacion_id = p.a1")" "1 Salida vista por la garita 30" "un solo pendiente, con lo que anotó el primero"
exigir "$(uno "select count(*) from public.eventos e, public.prueba_664 p where e.asignacion_id = p.a1 and e.etapa_nueva = 'en_ruta'")" 1 "un solo cambio de etapa"

a_la_vez 2x gua66 "public.porteria_marcar_salida(:'a2', 'Salió durante el relevo')" 2y gub66 "$(registrar ":'a2'" 10)"
exigir "$(grep -c '"repetida": true' "$D/2y") $(uno "select count(*) from public.salidas_irregulares s, public.prueba_664 p where s.asignacion_id = p.a2")" "1 1" "botón de siempre y hora efectiva a la vez: uno solo"
exigir "$(uno "select count(*) || ' ' || sum(kg) from public.movimientos_lote")" "$movs" "ningún movimiento de inventario nuevo"

a_la_vez 3x alm66 "public.calidad_excepcion_pedir(:'a3', null, :'ana', 'Pedido del primer turno')" 3y alb66 "public.calidad_excepcion_pedir(:'a3', null, :'ana', 'Pedido del segundo turno')"
exigir "$(grep -c 'Ya hay una solicitud' "$D/3y") $(uno "select count(*) from public.calidad_excepciones x, public.prueba_664 p where x.asignacion_id = p.a3")" "1 1" "dos pedidos a la vez: una solicitud"
datos="jsonb_build_object('motivo', 'Análisis preliminar conforme', 'condiciones', 'Descarga separada', 'referencia', 'Acta de prueba', 'vence_en', now() + interval '1 day')"
decidir="public.calidad_excepcion_decidir((select id from public.calidad_excepciones_lista() where lote = 'P66-ANA' order by solicitada_en desc limit 1), true, $datos)"
a_la_vez 4x ger66 "$decidir" 4y geb66 "$decidir"
exigir "$(grep -c 'ya se decidió' "$D/4y") $(uno "select count(*) from public.calidad_excepciones where lote = 'P66-ANA' and estado = 'otorgada'")" "1 1" "dos decisiones a la vez: vale la primera"

a_la_vez 5x geb66 "public.calidad_excepcion_anular((select id from public.calidad_excepciones_lista() where lote = 'P66-ANA' limit 1), 'El laboratorio pidió esperar')" 5y gua66 "public.porteria_marcar_salida(:'a3')"
exigir "$(grep -c 'Falta: Calidad' "$D/5y") $(uno "select count(*) from public.asignaciones a, public.prueba_664 p where a.id = p.a3 and a.salida_porteria is not null")" "1 0" "anulada mientras se daba salida: Portería ya no autoriza"

a_la_vez 6x adm66 "public.calidad_cargo_asignar(:'cal', 'titular', 'Primera designación')" 6y adm66 "public.calidad_cargo_asignar(:'sup', 'titular', 'Segunda designación')"
exigir "$(grep -c 'retírelo antes' "$D/6y") $(uno "select count(*) from public.calidad_autorizados where cargo = 'titular' and retirado_en is null")" "1 1" "dos titulares a la vez: queda uno"
