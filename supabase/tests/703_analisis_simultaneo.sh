#!/usr/bin/env bash
# Análisis con dos sesiones reales a la vez y, al final, su reversión con datos adentro:
#   1. El mismo informe se registra dos veces: queda uno.
#   2. Dos personas dictaminan el mismo lote: decide la primera y la otra vuelve a revisar.
#   3. El certificado se emite dos veces: queda uno vigente.
#   4. Se dictamina mientras entra producción: el lote no queda liberado sin cobertura.
#   5. Revertir conserva lotes, movimientos, análisis y estados, y deja copia de lo registrado.
# Trabaja en una copia de la base que recibe y la borra al terminar. Datos inventados.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_703"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; tail -n 5 "$D"/[0-9]*; exit 1; }; echo "ok - $3"; }
cat > "$D/base.sql" <<SQL
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 703', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\i $PWD/apoyo/salidas_calidad_base.sql
SQL
cat >> "$D/base.sql" <<'SQL'
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'titular', 'Prueba 703'), (:'log', 'suplente', 'Prueba 703');
update public.trabajadores set activo = false; update public.jefes_turno set activo = false;
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 703', 'x') returning id as j1 \gset
insert into public.trabajadores (nombre, usuario_id, jefe_turno_id, categoria, area) values ('Ficha Cal 703', :'cal', :'j1', 'supervisor', 'planta');
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 703', :'sup', 'otro', 'oficina'), ('Ficha Log 703', :'log', 'otro', 'oficina'), ('Ficha Pro 703', :'pro', 'otro', 'oficina');
insert into public.productos (nombre, presentacion) values ('Harina 703', 'Sacos de 50 kg') returning id as har \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values
  (:'har', 'planta', 'Humedad 703', '%', 'numero', null, 9, true, false, 1), (:'har', 'laboratorio', 'Proteína 703', '%', 'numero', 30, null, true, false, 2), (:'har', 'laboratorio', 'Ureasa 703', 'ΔpH', 'numero', 0.05, 0.20, true, true, 3);
select max(id::text) filter (where nombre like 'Hum%') as p_hum, max(id::text) filter (where nombre like 'Pro%') as p_pro, max(id::text) filter (where nombre like 'Ure%') as p_ure from public.parametros_analisis where producto_id = :'har' \gset
create function pg_temp.lote_kg(p_codigo text, p_producto uuid, p_kg numeric) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave) values (p_producto, p_codigo, current_date - 1, public.erp__hoy() + 90, 'saco_50', 'en_analisis', 'inventario_inicial', p_kg / 50, p_kg, 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_kg / 50, p_kg); return v;
end $$;

create table public.prueba_703 as select :'sup'::uuid sup, :'log'::uuid log, :'pro'::uuid pro, :'har'::uuid har, :'p_hum'::text p_hum, :'p_pro'::text p_pro, :'p_ure'::text p_ure, pg_temp.lote_kg('D1-703', :'har', 20000) d1, pg_temp.lote_kg('D2-703', :'har', 6000) d2, null::uuid m1, null::uuid m2, null::text h1, null::text h2;
grant select on public.prueba_703 to authenticated;
commit;
SQL
"${Q[@]}" -f "$D/base.sql" > "$D/base.log" 2>&1 || { tail -5 "$D/base.log"; exit 1; }
VARS='select * from public.prueba_703 \gset'
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
$VARS
select set_config('request.jwt.claims', json_build_object('sub', :'$2', 'role', 'authenticated')::text, true);
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
uno() { "${Q[@]}" -c "$1"; }
a_la_vez() { sesion "$1" "$2" "$3" 1 & local p=$!; sleep 0.4; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
haz() { sesion 0 "$1" "$2" 0 || { cat "$D/0"; exit 1; }; }
HOY="(now() at time zone 'America/La_Paz')::date"
for n in 1 2; do
  haz sup "public.ana_muestra_registrar(:'d$n', jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'REF $n', 'tomada_en', now() - interval '5 minutes', 'version_lote', public.ana_lote(:'d$n') ->> 'version'))"
  uno "update public.prueba_703 p set m$n = (select id from public.ana_muestras where lote_id = p.d$n)"
  haz sup "public.ana_envio_registrar(:'m$n', jsonb_build_object('uid', gen_random_uuid(), 'laboratorio', 'Laboratorio 703', 'enviado_en', $HOY, 'entrega_prevista', $HOY + 2))"
  haz sup "public.ana_analisis_planta(:'d$n', jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'PL', 'tomada_en', now() - interval '5 minutes', 'cubre_lote', true, 'version_lote', public.ana_lote(:'d$n') ->> 'version', 'valores', jsonb_build_object(:'p_hum', 8)))"
done
INF="public.ana_informe_registrar(jsonb_build_object('uid', gen_random_uuid(), 'numero', 'INF 703', 'fecha', $HOY, 'alcance', true, 'archivos', jsonb_build_array('calidad/' || :'d1' || '/i.pdf'), 'muestras', jsonb_build_array(jsonb_build_object('muestra_id', :'m1', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)), jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)))))"
a_la_vez 1x sup "$INF" 1y pro "$INF"
exigir "$(grep -c 'ya tiene informe\|ya registrado' "$D/1y") $(uno "select count(*) || ' ' || (select count(*) from public.ana_resultados) from public.ana_informes")" "1 1 2" "el mismo informe a la vez: uno solo, para sus dos muestras"
haz sup "public.ana_informe_validar((select id from public.ana_informes), true)"
exigir "$(uno "select count(*) from public.analisis_lote a, public.prueba_703 p where a.numero_informe = 'INF 703' and a.lote_id in (p.d1, p.d2)")" "2" "un documento respalda dos lotes"
haz sup "set_config('x.y', '1', true)"
for n in 1 2; do sesion h$n sup "'H' || (public.ana_lote(:'d$n') ->> 'huella')" 0; uno "update public.prueba_703 set h$n = '$(grep '^H' "$D/h$n" | cut -c2-)'"; done
DIC() { echo "public.ana_dictaminar(:'d$1', jsonb_build_object('uid', gen_random_uuid(), 'decision', '$2', 'motivo', 'Decisión simultánea', 'estado', 'en_analisis', 'version_lote', public.ana_lote(:'d$1') ->> 'version', 'evidencia', :'h$1'))"; }
a_la_vez 2x sup "$(DIC 1 liberado)" 2y log "$(DIC 1 retenido)"
exigir "$(grep -c 'Cambió la evidencia' "$D/2y") $(uno "select estado from public.lotes_producidos l, public.prueba_703 p where l.id = p.d1") $(uno "select count(*) from public.ana_dictamenes")" "1 liberado 1" "dos dictámenes a la vez: vale el primero y el segundo vuelve a revisar"
CER="public.ana_certificado_emitir(:'d1', jsonb_build_object('uid', gen_random_uuid(), 'confirma', true, 'evidencia', public.ana_certificado_ver(:'d1') ->> 'huella'))"
a_la_vez 3x sup "$CER" 3y log "$CER"
exigir "$(grep -c 'ya tiene un certificado vigente' "$D/3y") $(uno "select count(*) from public.ana_certificados")" "1 1" "el certificado se emite una vez"
# Producción que entra mientras se dictamina: al terminar las dos, el lote no queda liberado.
( "${Q[@]}" > "$D/4x" 2>&1 <<SQL
begin; $VARS
select set_config('request.jwt.claims', json_build_object('sub', :'sup', 'role', 'authenticated')::text, true); set local role authenticated;
select $(DIC 2 liberado); select pg_sleep(1); commit;
SQL
) & p=$!; sleep 0.4
"${Q[@]}" > "$D/4y" 2>&1 <<SQL
begin; $VARS
update public.lotes_producidos set kg_producidos = kg_producidos + 1000 where id = :'d2';
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'d2', 'produccion', 20, 1000); commit;
SQL
wait $p
exigir "$(uno "select estado from public.lotes_producidos l, public.prueba_703 p where l.id = p.d2")" "en_analisis" "producción nueva durante el dictamen: el lote vuelve a análisis"
HUELLA="select md5(string_agg(t::text, '' order by t::text)) from (select 'l' as t, id::text, saldo_kg::text, estado from public.lotes_producidos union all select 'm', id::text, kg::text, tipo from public.movimientos_lote union all select 'a', id::text, valores::text, coalesce(numero_informe, '-') from public.analisis_lote union all select 'c', id::text, estado_nuevo, coalesce(motivo, '-') from public.cambios_estado_lote) t"
antes=$(uno "$HUELLA")
"${Q[@]}" -f ../revertir/20280903000100_analisis_an08.sql > "$D/5" 2>&1 || { tail -5 "$D/5"; exit 1; }
exigir "$(uno "$HUELLA") $(uno "select count(*) >= 13 from pg_tables where schemaname = 'respaldos' and tablename like 'ana%'")" "$antes t" "la reversión con datos conserva lotes, libro, análisis y estados, y deja copia"
