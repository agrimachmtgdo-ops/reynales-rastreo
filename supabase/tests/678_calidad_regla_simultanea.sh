#!/usr/bin/env bash
# Cuarta ronda · La regla única de Calidad con dos sesiones reales de psql, una esperando a la otra:
#   1. Una persona registra su envasado y a la vez libera ese mismo lote: no lo libera.
#   2. La excepción vence mientras la carga espera el lote: ya no ampara la carga.
#   3. Calidad rechaza el lote mientras otro lo carga con excepción: no se carga.
#   4. El control se enciende por los dos nombres a la vez: queda un solo valor.
# Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_678"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; tail -n 5 "$D"/[0-9]*; exit 1; }; echo "ok - $3"; }
{ echo '\set QUIET on'; echo '\ir apoyo/salidas_calidad_base.sql'; cat <<'SQL'
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'cal', 'titular', 'Prueba 678'), (:'sup', 'suplente', 'Prueba 678');
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave) values (:'prod', 'P66-ENV', current_date, current_date + 60, 'saco_50', 'en_analisis', 'produccion', 10, 500, 'Nave 1') returning id as env \gset
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos) values (:'env', 'laboratorio', 'Laboratorio de prueba 66', 'INF-66', '{}');
create table public.prueba_678 as select :'a1'::uuid as a1, :'a2'::uuid as a2, :'ana'::uuid as ana, :'ret'::uuid as ret, :'env'::uuid as env;
-- Las sesiones entran por funciones que hacen el trabajo de la base con la identidad de cada persona.
create function public.prueba_678_envasar() returns void language sql security definer as $$ insert into public.movimientos_lote (lote_id, tipo, unidades, kg, registrado_por) select env, 'produccion', 10, 500, auth.uid() from public.prueba_678 $$;
create function public.prueba_678_ocupar() returns void language sql security definer as $$ update public.lotes_producidos set nave = 'Nave 2' where id = (select ana from public.prueba_678) $$;
create function public.prueba_678_rechazar() returns void language sql security definer as $$ update public.lotes_producidos set estado = 'rechazado' where id = (select ret from public.prueba_678) $$;
update public.exi_politica set calidad_obligatoria = false;
select pg_temp.como(:'alm');
select public.calidad_excepcion_pedir(:'a1', null, :'ana', 'Falta solo la firma del dictamen') as x1, public.calidad_excepcion_pedir(:'a2', null, :'ret', 'Falta solo la firma del dictamen') as x2 \gset
select pg_temp.como(:'ger');
select public.calidad_excepcion_decidir(:'x2', true, jsonb_build_object('motivo', 'Análisis conforme, falta la firma', 'condiciones', 'Descarga separada', 'referencia', 'Acta de prueba', 'vence_en', now() + interval '20 hours'));
select public.calidad_excepcion_decidir(:'x1', true, jsonb_build_object('motivo', 'Análisis conforme, falta la firma', 'condiciones', 'Descarga separada', 'referencia', 'Acta de prueba', 'vence_en', now() + interval '20 hours'));
update public.exi_politica set calidad_obligatoria = true;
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
select a1, a2, ana, ret, env from public.prueba_678 \gset
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" "$3" 2 & local p=$!; sleep 0.7; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
uno() { "${Q[@]}" -c "$1"; }

a_la_vez 1x alm66 "public.prueba_678_envasar()" 1y alm66 "public.decidir_lote(:'env', 'liberar', null, 'Todo conforme')"
exigir "$(grep -c 'nadie libera su propia producción' "$D/1y") $(uno "select estado from public.lotes_producidos l, public.prueba_678 p where l.id = p.env")" "1 en_analisis" "registrar el envasado y liberar a la vez: no lo libera"
sesion 1z sup66 "public.decidir_lote(:'env', 'liberar', null, 'Todo conforme')" 0
exigir "$(uno "select estado from public.lotes_producidos l, public.prueba_678 p where l.id = p.env")" liberado "otra persona sí"

uno "begin; set local session_replication_role = replica; update public.calidad_excepciones set vence_en = clock_timestamp() + interval '1500 milliseconds' where lote = 'P66-ANA'; commit" > /dev/null
a_la_vez 2x sup66 "public.prueba_678_ocupar()" 2y alm66 "public.cargar_lote_producido(:'a1', :'ana', 10)"
exigir "$(grep -c 'Calidad no lo liberó' "$D/2y") $(uno "select count(*) from public.cargas_lote c, public.prueba_678 p where c.asignacion_id = p.a1")" "1 0" "la excepción venció mientras la carga esperaba: no se carga"

a_la_vez 3x sup66 "public.prueba_678_rechazar()" 3y alm66 "public.cargar_lote_producido(:'a2', :'ret', 10)"
exigir "$(grep -c 'está rechazado' "$D/3y") $(uno "select count(*) from public.cargas_lote c, public.prueba_678 p where c.asignacion_id = p.a2")" "1 0" "rechazado mientras se cargaba con excepción: no se carga"

a_la_vez 4x adm66 "public.fijar_lotes_bloquear_no_liberado(false)" 4y ger66 "public.exi_politica_guardar(null, true)"
exigir "$(uno "select calidad_obligatoria || ' ' || public.lotes_bloquear_no_liberado() || ' ' || (select valor from public.configuracion where clave = 'lotes_bloquear_no_liberado') from public.exi_politica")" "true true true" "los dos nombres del control terminan con el mismo valor"
