#!/usr/bin/env bash
# F6 (T18, A06, A07) · Dos personas liquidan a la vez el mismo viaje, una por quincena y otra por viaje: la obligación nace una sola vez.
# Usa sesiones reales (una espera a la otra). Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
DB="$1_578"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
"${Q[@]}" >/dev/null <<'SQL'
set client_min_messages = warning;
create table public.prueba_578 (asignacion_id uuid, tercero_id uuid, monto_bs numeric);
insert into public.terceros (nombre, documento) values ('Transporte 578', '5780001'), ('Cuadrilla 578', '5780002');
-- Dos viajes de Bs 406 y dos cargas de estiba, con las consultas de pendientes reducidas a esos datos: aquí se prueba la espera, no el costo.
insert into public.prueba_578 select a.id, (select id from public.terceros where documento = '5780001'), 406 from public.asignaciones a
 where not exists (select 1 from public.erp_flete_viajes v where v.asignacion_id = a.id) and not exists (select 1 from public.erp_estiba_cargas x where x.asignacion_id = a.id) order by a.id limit 2;
create or replace function public.erp_liquida_fletes() returns boolean language sql stable security definer set search_path = public as 'select true';
create or replace function public.erp_fletes_pendientes() returns table (asignacion_id uuid, tercero_id uuid, transportista text, mision text, placa text, conductor text, fecha date, toneladas numeric, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select p.asignacion_id, p.tercero_id, null::text, null::text, null::text, null::text, current_date, 29::numeric, p.monto_bs from public.prueba_578 p
   where not exists (select 1 from public.erp_flete_viajes v join public.erp_fletes f on f.id = v.liquidacion_id where v.asignacion_id = p.asignacion_id and f.estado in ('registrada', 'aprobada')) $$;
insert into public.cuadrillas (nombre, jefe, tercero_id) select 'Cuadrilla 578', 'Jefe 578', id from public.terceros where documento = '5780002';
create or replace function public.erp_estiba_pendientes() returns table (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select p.asignacion_id, c.id, c.tercero_id, c.nombre, current_date, null::text, null::text, p.monto_bs from public.prueba_578 p, public.cuadrillas c
   where c.nombre = 'Cuadrilla 578' and not exists (select 1 from public.erp_estiba_cargas x join public.erp_estiba e on e.id = x.liquidacion_id
     where x.asignacion_id = p.asignacion_id and x.cuadrilla_id = c.id and e.estado in ('registrada', 'aprobada')) $$;
SQL
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
V=($("${Q[@]}" -c "select asignacion_id from public.prueba_578 order by 1")); C=$("${Q[@]}" -c "select id from public.cuadrillas where nombre = 'Cuadrilla 578'")
[ "${#V[@]}" = 2 ] || { echo "FALLÓ: faltan camiones para la prueba"; exit 1; }
sesion() { "${Q[@]}" -c "begin; $2; select pg_sleep($3); commit" > "$D/$1" 2>&1 || true; }
fletes() { "${Q[@]}" -c "select coalesce(sum(v.monto), 0) from public.erp_flete_viajes v join public.erp_fletes f on f.id = v.liquidacion_id where f.estado in ('registrada', 'aprobada') and v.asignacion_id in (select asignacion_id from public.prueba_578)"; }
estiba() { "${Q[@]}" -c "select coalesce(sum(v.monto), 0) from public.erp_estiba_cargas v join public.erp_estiba f on f.id = v.liquidacion_id where f.estado in ('registrada', 'aprobada') and v.cuadrilla_id = '$C'"; }
pendiente() { "${Q[@]}" -c "select coalesce(sum(monto_bs), 0) from public.erp_$1_pendientes()"; }
exigir "$(pendiente fletes)" 812 "dos viajes de Bs 406 por liquidar"
sesion a "select public.erp_flete_liquidar('quincena', array['${V[0]}', '${V[1]}']::uuid[], null)" 1 & sleep 0.4
sesion b "select public.erp_flete_liquidar('viaje', array['${V[1]}']::uuid[], null)" 0 & wait
exigir "$(fletes)" 812.00 "el viaje de la quincena no se liquida otra vez por separado"
grep -q "ya está liquidado" "$D/b" || { echo "FALLÓ: el segundo debía explicar que ya está liquidado"; cat "$D/b"; exit 1; }
exigir "$(pendiente fletes)" 0 "lo que sale de pendientes es lo que entra a la deuda"
sesion c "select public.erp_estiba_liquidar('acumulada', '[{\"asignacion_id\":\"${V[0]}\",\"cuadrilla_id\":\"$C\"}]', null)" 1 & sleep 0.4
sesion d "select public.erp_estiba_liquidar('acumulada', '[{\"asignacion_id\":\"${V[0]}\",\"cuadrilla_id\":\"$C\"}]', null)" 0 & wait
exigir "$(estiba)" 406.00 "una carga de estiba de Bs 406 pasa a liquidada una sola vez"
exigir "$(pendiente estiba)" 406 "los pendientes bajan Bs 406"
