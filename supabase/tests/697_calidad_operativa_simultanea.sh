#!/usr/bin/env bash
# Módulo de Calidad con dos sesiones reales de psql, una esperando a la otra:
#   1. Entra producción mientras Calidad libera: la muestra ya no cubre el lote y no se libera.
#   2. Dos personas completan a la vez el mismo avance: queda una sola versión vigente.
#   3. El mismo formulario llega dos veces a la vez: queda un solo registro.
# Trabaja en una copia de la base que recibe y la borra al terminar. Datos inventados.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_697"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; tail -n 5 "$D"/[0-9]*; exit 1; }; echo "ok - $3"; }
{ echo '\set QUIET on'
  echo "insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 697', 'fabrica')) v (n, t) where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));"
  echo '\ir apoyo/salidas_calidad_base.sql'; cat <<'SQL'
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'suplente', 'Prueba 697');
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 697', :'sup', 'otro', 'oficina');
insert into public.productos (nombre, presentacion, control_fisico) values ('Soya 697', 'Granel', true) returning id as soy \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values (:'soy', 'planta', 'Humedad 697', '%', 'numero', 9, 13, true, true, 1) returning id as par \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'soy', 'P697-A', current_date, current_date + 60, 'granel', 'en_analisis', 'produccion', 5000) returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'soy', 'P697-B', current_date, current_date + 60, 'granel', 'en_analisis', 'produccion', 5000) returning id as lb \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'produccion', 5000), (:'lb', 'produccion', 5000);
select pg_temp.como(:'adm'); select public.fijar_control_produccion('calidad_operativa', true, 'Prueba 697');
create table public.prueba_697 (la uuid, lb uuid, par uuid, av uuid, ver text, uid uuid default gen_random_uuid());
insert into public.prueba_697 (la, lb, par) values (:'la', :'lb', :'par');
create function public.prueba_697_datos(p_lote uuid, p_extra jsonb) returns jsonb language sql security definer as $$
  select jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'planta', 'tomada_en', now() - interval '2 minutes', 'cubre_lote', true, 'version_lote', public.calidad_lote_ficha(p_lote) ->> 'version', 'valores', jsonb_build_object(par, 11)) || p_extra from public.prueba_697 $$;
create function public.prueba_697_producir() returns void language sql security definer as $$
  insert into public.movimientos_lote (lote_id, tipo, kg) select la, 'produccion', 500 from public.prueba_697; update public.lotes_producidos set kg_producidos = 5500 where id = (select la from public.prueba_697) $$;
select pg_temp.como(:'pro');
select public.calidad_evaluar_lote(:'la', public.prueba_697_datos(:'la', '{}'));
select public.calidad_evaluar_lote(:'lb', public.prueba_697_datos(:'lb', '{"parcial": true}')) as av \gset
update public.prueba_697 set av = :'av', ver = public.calidad_lote_ficha(:'la') ->> 'version';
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
select la, lb, par, av, ver, uid from public.prueba_697 \gset
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" "$3" 2 & local p=$!; sleep 0.7; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
uno() { "${Q[@]}" -c "$1"; }

a_la_vez 1x alm66 "public.prueba_697_producir()" 1y sup66 "public.calidad_dictaminar(:'la', 'liberar', null, :'ver')"
exigir "$(grep -c 'recibió producción después de abrir' "$D/1y") $(uno "select estado from public.lotes_producidos l, public.prueba_697 p where l.id = p.la")" "1 en_analisis" "entra producción mientras Calidad libera: no se libera"
sesion 1z sup66 "public.calidad_dictaminar(:'la', 'liberar', null, public.calidad_lote_ficha(:'la') ->> 'version')" 0 || true
exigir "$(grep -c 'cubre la producción vigente' "$D/1z")" 1 "ni volviendo a abrir: la muestra anterior no cubre lo nuevo"

a_la_vez 2x pro66 "public.calidad_evaluar_lote(:'lb', public.prueba_697_datos(:'lb', jsonb_build_object('corrige_id', :'av')))" 2y log66 "public.calidad_evaluar_lote(:'lb', public.prueba_697_datos(:'lb', jsonb_build_object('corrige_id', :'av')))"
exigir "$(grep -c ERROR "$D/2x" || true) $(grep -c ERROR "$D/2y") $(uno "select count(*) from public.analisis_lote a, public.prueba_697 p where a.corrige_id = p.av")" "0 1 1" "dos personas completan el mismo avance: queda una sola versión"

DATOS="public.calidad_evaluar_lote(:'la', public.prueba_697_datos(:'la', jsonb_build_object('uid', :'uid', 'corrige_id', (select id from public.analisis_lote where lote_id = :'la' and corrige_id is null), 'correccion_motivo', 'Muestra repetida')))"
a_la_vez 3x pro66 "$DATOS" 3y pro66 "$DATOS"
exigir "$(cat "$D/3x" "$D/3y" | grep -c ERROR || true) $(uno "select count(*) from public.analisis_lote a, public.prueba_697 p where a.uid = p.uid")" "0 1" "el mismo envío repetido a la vez: un solo registro"
