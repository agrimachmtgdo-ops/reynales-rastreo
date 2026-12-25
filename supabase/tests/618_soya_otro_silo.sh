#!/usr/bin/env bash
# La soya de un turno de harina puede salir de otro silo. Usa los datos inventados de la prueba 613 y se deshace al final.
# Uso: bash supabase/tests/618_soya_otro_silo.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya leche 618', 'materia_prima', 'QL') returning id as leche \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Q-S2','Q-S3']) x;
select id as s2 from public.silos where codigo = 'Q-S2' \gset
select id as s3 from public.silos where codigo = 'Q-S3' \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'QS-618-2', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 20000, :'s2'),
  (:'leche', 'QL-618-3', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 9000, :'s3');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo in ('QS-618-2', 'QL-618-3') and saldo_kg = 0;
create function pg_temp.sale(t uuid, c text) returns numeric language sql security definer as $$
  select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.silos s on s.id = e.silo_id where e.turno_id = t and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.anulado_en is null and s.codigo = c $$;
create function pg_temp.falta(t uuid) returns numeric language sql security definer as $$ select (public.his_ext__foto(t) ->> 'faltante_kg')::numeric $$;
create function pg_temp.harina(t uuid) returns numeric language sql security definer as $$ select sum(kg) from public.eventos_turno where turno_id = t and tipo = 'llenado' and anulado_en is null $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.verificar((select string_agg(codigo, ',' order by codigo) from public.silos_soya_linea(:'lin')) = 'Q-S1,Q-S2', '1 · sirven el silo de la línea y el que guarda la misma soya; el de otra soya no');

-- 2. Toda la soya calculada salió de otro silo
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.confirmar_his_ext_turno(:'t', 'Big bags contados, sin movimiento') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 8505.2 and pg_temp.sale(:'t', 'Q-S2') = 0, '2 · sin indicar nada sigue saliendo del silo de la línea');
select pg_temp.foto() as f0 \gset
select pg_temp.verificar(pg_temp.asentar(:'t') ->> 'cambio' = 'false' and pg_temp.foto() = :'f0', '2 · un turno ya asentado no cambia al recalcularlo');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_soya_declarar(%L, gen_random_uuid(), %L, null, %L)', :'t', :'s3', 'Lo vio el jefe')) like '%Q-S1, Q-S2%', '2 · un silo con otra soya se rechaza y dice cuáles sirven');
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_soya_declarar(%L, gen_random_uuid(), %L, null, %L)', :'t', :'s2', 'sí')) like '%cómo se sabe%', '2 · hay que decir cómo se sabe');
select pg_temp.verificar(public.turno_soya_declarar(:'t', gen_random_uuid(), :'s2', null, 'Lo abrió el jefe al empezar') ->> 'estado' = 'ok', '2 · el jefe indica el otro silo');
select public.turno_soya_ver(:'t') as v \gset
select pg_temp.verificar(public.turno_soya_declarar(:'t', gen_random_uuid(), :'s2', null, 'Lo abrió el jefe al empezar') ->> 'estado' = 'repetido', '2 · repetirlo no hace nada');
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 0 and pg_temp.sale(:'t', 'Q-S2') = 8505.2, '2 · los 8.505,2 kg salen del otro silo');
select pg_temp.verificar(pg_temp.saldo('Q-S1') = 50000 and pg_temp.saldo('Q-S2') = 11494.8, '2 · el silo de la línea recupera su saldo y el otro lo entrega');
select pg_temp.verificar(pg_temp.harina(:'t') = 9350 and pg_temp.falta(:'t') = 0, '2 · la harina producida no cambia');
select pg_temp.verificar(:'v'::jsonb ->> 'silo' = 'Q-S2' and :'v'::jsonb -> 'indicado' ->> 'nota' like 'Lo abrió%' and jsonb_array_length(:'v'::jsonb -> 'salidas') = 1 and not (:'v'::jsonb -> 'salidas' -> 0 ->> 'siguio')::boolean, '2 · el turno muestra el silo indicado');
set role authenticated;
select public.turno_soya_declarar(:'t', gen_random_uuid(), :'s1', null, 'Fue un error de silo') \gset
reset role;
select pg_temp.verificar(pg_temp.saldo('Q-S1') = 41494.8 and pg_temp.saldo('Q-S2') = 20000 and (select count(*) from public.turno_soya_silo where turno_id = :'t') = 2, '2 · se corrige y queda el historial');

-- 3. Una parte salió de otro silo
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_soya_declarar(%L, gen_random_uuid(), %L, 9000, %L)', :'t', :'s2', 'Balanza de planta')) like '%8.505,2%', '3 · no se declara más soya que la calculada');
select gen_random_uuid() as u \gset
select public.turno_soya_declarar(:'t', :'u', :'s2', 2000, 'Balanza de planta') ->> 'evento_id' as ev \gset
select pg_temp.verificar(public.turno_soya_declarar(:'t', :'u', :'s2', 2000, 'Balanza de planta') ->> 'estado' = 'repetido', '3 · el mismo envío no se registra dos veces');
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S2') = 2000 and pg_temp.sale(:'t', 'Q-S1') = 6505.2 and pg_temp.saldo('Q-S2') = 18000 and pg_temp.saldo('Q-S1') = 43494.8, '3 · 2.000 kg de un silo y el resto del otro');
set role authenticated;
select public.anular_evento_turno(:'ev', 'No fue ese silo') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 8505.2 and pg_temp.saldo('Q-S2') = 20000, '3 · al anularlo todo vuelve al silo indicado');

-- 4. El silo queda en cero: sigue en el siguiente
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) select id, 'ajuste', 'otro', -40494.8, 'Prueba 618' from public.lotes_producidos where codigo = 'QS-613-1';
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
set role authenticated;
select pg_temp.ingredientes(:'t2', :'g1', :'g2', :'g3') \gset
select public.confirmar_his_ext_turno(:'t2', 'Big bags contados, sin movimiento') \gset
select public.turno_soya_ver(:'t2') as v \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t2', 'Q-S1') = 1000 and pg_temp.sale(:'t2', 'Q-S2') = 7505.2 and pg_temp.falta(:'t2') = 0, '4 · salen los últimos 1.000 kg y los 7.505,2 kg que faltan, del otro silo');
select pg_temp.verificar(pg_temp.saldo('Q-S1') = 0 and pg_temp.saldo('Q-S2') = 12494.8, '4 · ningún silo queda en negativo');
select pg_temp.verificar((:'v'::jsonb -> 'salidas' -> 1 ->> 'siguio')::boolean and :'v'::jsonb -> 'salidas' -> 1 ->> 'silo' = 'Q-S2', '4 · el turno avisa que siguió solo en el otro silo');
select pg_temp.verificar(pg_temp.sale(:'t', 'Q-S1') = 8505.2, '4 · el turno anterior no cambia');

-- 5. No alcanza entre todos: queda como faltante, no se inventa
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) select id, 'ajuste', 'otro', -12000, 'Prueba 618' from public.lotes_producidos where codigo = 'QS-618-2';
select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t3 \gset
set role authenticated;
select pg_temp.ingredientes(:'t3', :'g1', :'g2', :'g3') \gset
select public.confirmar_his_ext_turno(:'t3', 'Big bags contados, sin movimiento') \gset
reset role;
select pg_temp.verificar(pg_temp.sale(:'t3', 'Q-S2') = 494.8 and pg_temp.falta(:'t3') = 8010.4, '5 · lo que no hay en ningún silo queda como faltante');

-- 6. Permisos y estados
select pg_temp.usar(:'com') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_soya_declarar(%L, gen_random_uuid(), %L, null, %L)', :'t', :'s2', 'Balanza de planta')) like 'Solo planta%', '6 · otro perfil no lo registra');
select pg_temp.verificar(pg_temp.error_de('insert into public.turno_soya_silo (turno_id, silo_id, nota) values (gen_random_uuid(), gen_random_uuid(), ''directo'')') like '%permission denied%', '6 · la tabla no se escribe directamente');
reset role;
set session_replication_role = replica;
update public.turnos_planta set estado = 'aprobado', aprobado_en = now(), aprobado_por = :'adm' where id = :'t';
set session_replication_role = origin;
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_soya_declarar(%L, gen_random_uuid(), %L, null, %L)', :'t', :'s2', 'Balanza de planta')) like '%aprobado%', '6 · un turno aprobado no cambia de silo');
rollback;
SQL
} | psql -v ON_ERROR_STOP=1 -q -X -d "$1"
