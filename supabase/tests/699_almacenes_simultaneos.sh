#!/usr/bin/env bash
# Almacenes v2.0 con dos sesiones reales de psql a la vez:
#   1. Dos traslados del mismo sector que juntos pasan lo que hay: pasa uno solo.
#   2. Dos personas reciben el mismo envasado: queda una sola recepción.
#   3. El mismo formulario llega dos veces a la vez: queda una sola operación.
# Trabaja en una copia de la base que recibe y la borra al terminar. Datos inventados.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_699"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; tail -n 5 "$D"/[0-9]*; exit 1; }; echo "ok - $3"; }
"${Q[@]}" > "$D/base.log" 2>&1 <<'SQL' || { cat "$D/base.log"; exit 1; }
insert into auth.users (email) values ('alm699@ficticio.test'), ('log699@ficticio.test'), ('pro699@ficticio.test');
update public.usuarios u set activo = true, perfiles = case a.email when 'alm699@ficticio.test' then '{almacen}'::text[] when 'log699@ficticio.test' then '{logistica}' else '{produccion}' end from auth.users a where a.id = u.id and a.email like '%699@ficticio.test';
update public.conteos_corte set estado = 'cerrado', cerrado_en = now() where estado = 'abierto';
insert into public.productos (nombre, presentacion) values ('Harina 699', 'Sacos de 50 kg') returning id as prod \gset
insert into public.alm_sectores (nave, sector, creado_en) values ('Nave 699', 'A', now() - interval '1 hour') returning id as sa \gset
insert into public.alm_sectores (nave, sector) values ('Nave 699', 'B') returning id as sb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, unidades_producidas, kg_producidos) values (:'prod', 'P699-A', current_date, 'saco_50', 'liberado', 100, 5000) returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, creado_en) values (:'la', 'produccion', 100, 5000, now() - interval '2 days');
insert into public.lineas_planta (codigo, nombre, registro_produccion) values ('harina_simultanea', 'Harina 699', 'estimado') returning id as lin \gset
insert into public.silos (codigo, nombre, tipo, linea_id) select 'S699', 'Silo 699', tipo, :'lin' from public.silos where tipo is not null limit 1 returning id as silo \gset
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, registrado_por)
  values (gen_random_uuid(), :'silo', :'lin', :'prod', 'saco_50', 10, 500, now(), (select id from auth.users where email = 'pro699@ficticio.test')) returning id as env \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, unidades_producidas, kg_producidos) values (:'prod', 'P699-B', current_date, 'saco_50', 'liberado', 10, 500) returning id as lb \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (:'lb', 'produccion', 10, 500, :'env');
create table public.prueba_699 (la uuid, lb uuid, sa uuid, sb uuid, env uuid, uid uuid default gen_random_uuid());
insert into public.prueba_699 values (:'la', :'lb', :'sa', :'sb', :'env');
grant select on public.prueba_699 to authenticated;
SQL
# $1: archivo; $2: persona; $3: expresión; $4: segundos con la transacción abierta.
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = '$2699@ficticio.test'), 'role', 'authenticated')::text, true);
select la, lb, sa, sb, env, uid from public.prueba_699 \gset
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" "$3" 1 & local p=$!; sleep 0.4; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
uno() { "${Q[@]}" -c "$1"; }
T="public.alm_transferir(jsonb_build_object('uid', gen_random_uuid(), 'lote_id', :'la', 'sector_id', :'sb', 'completos', 60))"
a_la_vez 1x alm "$T" 1y log "$T"
exigir "$(grep -c 'hay 40 envases' "$D/1y") $(uno "select count(*) || ' ' || sum(kg)::int from public.movimientos_lote m, public.prueba_699 p where m.lote_id = p.la and tipo = 'traslado'")" "1 2 0" "dos traslados simultáneos de 60 sacos con 100 en el origen: pasa uno"
R="public.alm_recibir(jsonb_build_object('uid', gen_random_uuid(), 'documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sa', 'metodo', 'nominal', 'completos', 10, 'modalidad', 'dos'))"
a_la_vez 2x alm "$R" 2y log "$R"
exigir "$(grep -c 'ya quedó ubicado' "$D/2y") $(uno "select count(*) from public.alm_operaciones o, public.prueba_699 p where o.documento_id = p.env") $(uno "select saldo_kg::int from public.lotes_producidos l, public.prueba_699 p where l.id = p.lb")" "1 1 500" "dos recepciones simultáneas del mismo envasado: queda una y el lote sigue en 500 kg"
U="public.alm_transferir(jsonb_build_object('uid', :'uid', 'lote_id', :'la', 'sector_id', :'sa', 'completos', 5)) ->> 'estado'"
a_la_vez 3x alm "$U" 3y alm "$U"
exigir "$(grep -c '^ok$' "$D/3x") $(grep -c '^repetida$' "$D/3y") $(uno "select count(*) from public.alm_operaciones o, public.prueba_699 p where o.uid = p.uid")" "1 1 1" "el mismo envío dos veces a la vez: una sola operación"
