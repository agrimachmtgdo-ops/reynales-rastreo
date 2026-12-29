#!/usr/bin/env bash
# HIS-EXT con respaldo: solo se declara lo que estaba en el silo antes del cierre del turno; lo guardado después necesita un respaldo de otra
# persona. Datos inventados de la prueba 613; se deshace al final. Uso: bash supabase/tests/659_his_ext_respaldo.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
insert into auth.users (email) values ('pr2659@ficticio.test') returning id as pr2 \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pr2';
create function pg_temp.disp(t uuid) returns numeric language sql security definer as $$ select public.his_ext_disponible_turno(t) $$;
create function pg_temp.saldo_t(t uuid) returns numeric language sql security definer as $$ select public.his_ext__saldo_turno(t) $$;
create function pg_temp.regla(d timestamptz) returns void language sql security definer as $$ update public.configuracion set valor = to_jsonb(d) where clave = 'turnos_respaldo_desde' $$;
create function pg_temp.declarar(t uuid, kg numeric, u uuid default gen_random_uuid()) returns text language plpgsql as $$
begin return public.registrar_his_ext_turno(t, u, kg, 'pesado', 'Balanza de planta', true)::text; exception when others then return 'ERROR ' || sqlerrm; end $$;
create function pg_temp.respaldar(t uuid, i uuid, d jsonb) returns text language plpgsql as $$
begin return public.his_ext_respaldo_registrar(t, i, d) ->> 'estado'; exception when others then return 'ERROR ' || sqlerrm; end $$;
create function pg_temp.mov(c text) returns uuid language sql security definer as $$ select m.id from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.codigo = c and m.kg > 0 order by m.creado_en limit 1 $$;
create function pg_temp.hora(i interval) returns text language sql as $$ select to_char((now() - i) at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI') $$;
create function pg_temp.detalle(t uuid) returns jsonb language sql security definer as $$ select detalle from public.eventos_turno where turno_id = t and tipo = 'consumo' and clase = 'subproducto' and anulado_en is null and not asiento_estimado order by registrado_en desc limit 1 $$;
grant execute on all functions in schema pg_temp to authenticated;
-- El turno abrió hace 8 h y cerró hace una. El lote QP-613-1 (4.900 kg) está desde hace tres días; QP-TARDE se guardó recién.
update public.turnos_planta set cerrado_en = now() - interval '1 hour' where id = :'t';
update public.movimientos_lote m set creado_en = now() - interval '3 days' from public.lotes_producidos l where l.id = m.lote_id and l.codigo like 'Q_-613-_';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'his', 'QP-TARDE', (now() at time zone 'America/La_Paz')::date - 1, 'granel', 'liberado', 'recepcion', 'subproducto', 700, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) select id, 'recepcion', 700, now() - interval '10 minutes' from public.lotes_producidos where codigo = 'QP-TARDE' and saldo_kg = 0;
update public.movimientos_lote set creado_en = now() - interval '10 minutes' where id = pg_temp.mov('QP-TARDE');

-- ═════ 1. Desde cuándo ═════
select pg_temp.regla(now()) \gset
select pg_temp.verificar(pg_temp.saldo_t(:'t') = 5600 and (public.turno_his_ext_respaldos(:'t') ->> 'aplica')::boolean is false, '1 · un turno abierto antes de la regla conserva la anterior');
select pg_temp.regla(now() - interval '10 hours') \gset
select pg_temp.verificar(pg_temp.saldo_t(:'t') = 4900 and pg_temp.disp(:'t') = 4900, '1 · con la regla, el lote del mismo día guardado después del cierre no se cuenta');

-- ═════ 2. Sin respaldo no se declara ═════
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.declarar(:'t', 5200) as m \gset
select pg_temp.verificar(:'m' like 'ERROR Quedan 4.900,0 kg%Falta el respaldo%QP-TARDE en Q-H1%guardado el%hora en que entró%documento%motivo%', '2 · no alcanza: dice qué lote, dónde, cuándo se guardó y qué falta — ' || :'m');
select pg_temp.verificar(jsonb_array_length(public.turno_his_ext_respaldos(:'t') -> 'tardios') = 1 and not (public.turno_his_ext_respaldos(:'t') ->> 'puede')::boolean, '2 · planta ve el ingreso que falta respaldar y no puede respaldarlo');
select pg_temp.verificar(public.turno_his_ext_ver(:'t') -> 'respaldo' = public.turno_his_ext_respaldos(:'t'), '2 · la pantalla de planta y la de revisión reciben lo mismo');
select jsonb_build_object('movimiento', pg_temp.mov('QP-TARDE'), 'hora', pg_temp.hora('3 hours'), 'kg', 700, 'documento', 'Boleta de balanza 0659', 'motivo', 'La computadora de planta estaba apagada') as ok \gset
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok') like 'ERROR El respaldo lo da una persona de Producción o Gerencia%', '2 · quien no es de Producción o Gerencia no lo da');

-- ═════ 3. Datos del respaldo ═════
select pg_temp.usar(:'pro') \gset
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb || jsonb_build_object('hora', pg_temp.hora('30 minutes'))) like '%la hora de ingreso debe ser anterior%', '3 · una hora posterior al cierre no sirve');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb - 'hora') like '%día y la hora%', '3 · la hora es obligatoria');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb || '{"documento":" "}') like '%documento%', '3 · el documento es obligatorio');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb || '{"motivo":"tarde"}') like '%por qué%', '3 · el motivo es obligatorio');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb || '{"kg":701}') like '%700,0 kg%', '3 · no más kilos que el ingreso');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok'::jsonb || jsonb_build_object('hora', pg_temp.hora('72 hours'))) like '%no pudo entrar antes%', '3 · no antes de que el lote existiera');
select pg_temp.verificar(pg_temp.respaldar(:'t', '00000000-0000-4000-8000-000000659001', :'ok'::jsonb || '{"kg":500}') = 'ok', '3 · con todo completo se registra');
select pg_temp.verificar(pg_temp.respaldar(:'t', '00000000-0000-4000-8000-000000659001', :'ok'::jsonb || '{"kg":500}') = 'repetido', '3 · el reenvío no lo duplica');
select pg_temp.verificar(pg_temp.respaldar(:'t', gen_random_uuid(), :'ok') like '%ya tiene respaldo%', '3 · un ingreso, un respaldo vigente');
select pg_temp.verificar(pg_temp.saldo_t(:'t') = 5400 and pg_temp.disp(:'t') = 5400, '3 · se cuentan los 500 kg respaldados, no los 700');

-- ═════ 4. Otra persona declara, y queda la trazabilidad ═════
select pg_temp.verificar(pg_temp.declarar(:'t', 5200) like 'ERROR Usted dio el respaldo de QP-TARDE%', '4 · quien dio el respaldo no declara con él');
select pg_temp.usar(:'tab') \gset
select pg_temp.verificar(pg_temp.declarar(:'t', 5450) like 'ERROR Quedan 5.400,0 kg%', '4 · no se pasa de lo que había a esa hora');
select pg_temp.verificar(pg_temp.declarar(:'t', 5200) not like 'ERROR%', '4 · otra persona declara hasta lo respaldado');
select pg_temp.detalle(:'t') as d \gset
select pg_temp.verificar(jsonb_array_length(:'d') = 2 and (select bool_and(x ? 'lote_id' and x ->> 'silo' = 'Q-H1' and (x ->> 'kg')::numeric > 0 and x ? 'ingreso_en' and x ? 'hasta') from jsonb_array_elements(:'d') x), '4 · cada lote usado guarda silo, kilos y hora de ingreso');
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) = 5200 and count(*) filter (where x -> 'respaldos' ? '00000000-0000-4000-8000-000000659001') = 1 from jsonb_array_elements(:'d') x), '4 · y el respaldo con el que se aceptó');
reset role;
select pg_temp.verificar((select min(saldo_kg) from public.lotes_producidos where silo_id = :'h1') >= 0, '4 · ningún lote queda en negativo');
select pg_temp.verificar(not pg_temp.rojas(:'t') @> '[{"clave":"his_ext_sin_respaldo"}]', '4 · respaldado, la revisión no lo marca');

-- ═════ 5. No se edita ni se borra; se anula con motivo y frena la aprobación ═════
select pg_temp.verificar(pg_temp.error_de('update public.his_ext_respaldos set kg = 700') like '%no se cambia%' and pg_temp.error_de('delete from public.his_ext_respaldos') like '%no se borra%', '5 · ni la base deja cambiarlo o borrarlo');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.his_ext_respaldos') like '%permission denied%', '5 · la tabla no se lee directamente');
select pg_temp.verificar(pg_temp.error_de($$select public.his_ext_respaldo_anular('00000000-0000-4000-8000-000000659001', 'La boleta es de otro silo')$$) like '%Producción o Gerencia%', '5 · planta no anula');
select pg_temp.usar(:'pr2') \gset
select pg_temp.verificar(pg_temp.error_de($$select public.his_ext_respaldo_anular('00000000-0000-4000-8000-000000659001', 'no')$$) like '%por qué%', '5 · anular exige motivo');
select public.his_ext_respaldo_anular('00000000-0000-4000-8000-000000659001', 'La boleta es de otro silo') \gset
select public.turno_his_ext_respaldos(:'t') as v \gset
select pg_temp.verificar(:'v'::jsonb -> 'respaldos' -> 0 ->> 'motivo_anulacion' = 'La boleta es de otro silo' and (:'v'::jsonb -> 'respaldos' -> 0 ->> 'kg')::numeric = 500 and jsonb_array_length(:'v'::jsonb -> 'tardios') = 1, '5 · el anulado sigue a la vista y el ingreso vuelve a faltar');
reset role;
select pg_temp.verificar(pg_temp.rojas(:'t') @> '[{"clave":"his_ext_sin_respaldo","bloquea":true}]', '5 · lo ya declarado con él frena la aprobación');
select pg_temp.verificar(pg_temp.rojas(:'t')::text like '%QP-TARDE 300,0 kg%', '5 · y dice cuántos kilos quedan sin respaldo');
rollback;
SQL
} | psql -X -v ON_ERROR_STOP=1 -q -t -A -d "${1:?Falta la base}" 2>&1 | { grep -v 'NOTICE:  ok' || true; }
echo "HIS-EXT con respaldo: correcto"
