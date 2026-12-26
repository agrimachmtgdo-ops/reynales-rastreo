#!/usr/bin/env bash
# Corregir la materia prima de un turno no mueve su harina, con datos inventados.
# Usa los datos de la prueba 613 y se deshace al final. Uso: bash supabase/tests/621_harina_no_se_mueve.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
create function pg_temp.kg(t uuid, c text) returns numeric language sql security definer as $$
  select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.silos s on s.id = e.silo_id where e.turno_id = t and e.tipo = 'llenado' and e.anulado_en is null and s.codigo = c $$;
-- Todo lo del producto terminado: llenados, movimientos, lotes, análisis, certificados, reservas, estados y silo en llenado.
create function pg_temp.producto() returns text language sql security definer as $$
  select md5(concat_ws('|',
    (select string_agg(e.id::text || e.kg || e.silo_id || e.lote_id || coalesce(e.anulado_en::text, ''), ',' order by e.id) from public.eventos_turno e where e.tipo = 'llenado'),
    (select string_agg(m.id::text || m.kg, ',' order by m.id) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.clase = 'terminado'),
    (select string_agg(concat_ws(':', l.id, l.codigo, l.estado, l.saldo_kg, l.kg_producidos, l.silo_id, l.saldo_unidades, l.fecha_produccion), ',' order by l.id) from public.lotes_producidos l where l.clase = 'terminado'),
    (select string_agg(a::text, ',' order by a.id) from public.analisis_lote a), (select string_agg(c::text, ',' order by c::text) from public.coa_lotes c),
    (select string_agg(r::text, ',' order by r::text) from public.exi_reservas r), (select string_agg(c::text, ',' order by c::text) from public.cambios_estado_lote c),
    (select string_agg(li.id::text || li.silo_llenado_id, ',' order by li.id) from public.lineas_planta li where li.silo_llenado_id is not null))) $$;
create function pg_temp.masa(t uuid) returns boolean language sql security definer as $$
  select abs((d ->> 'materia_prima_kg')::numeric - (d ->> 'soya_kg')::numeric - (d ->> 'faltante_kg')::numeric - coalesce((d ->> 'his_ext_pendiente_kg')::numeric, 0)) < 0.05
     and (d ->> 'soya_kg')::numeric = pg_temp.soya(t)
    from (select e.detalle -> 0 as d from public.eventos_turno e where e.turno_id = t and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null and e.detalle -> 0 ? 'materia_prima_kg') x $$;
create function pg_temp.horas(t uuid, h numeric) returns void language sql security definer as $$ update public.horas_efectivas_turno set horas = h where turno_id = t; $$;
grant execute on all functions in schema pg_temp to authenticated;

-- El turno se registró sin HIS-EXT y su lote ya tiene análisis. Después entraron tres turnos más al mismo silo.
set role authenticated;
select public.confirmar_his_ext_turno(:'t', 'Big bags contados, sin movimiento') \gset
reset role;
select id as lote from public.lotes_producidos where silo_id = :'e1' and clase = 'terminado' \gset
insert into public.analisis_lote (lote_id, tipo, valores, archivos) values (:'lote', 'planta', '{}', '{}');
update public.lotes_producidos set estado = 'liberado' where id = :'lote';
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t3 \gset
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t4 \gset
select pg_temp.asentar(:'t2') \gset
select pg_temp.asentar(:'t3') \gset
select pg_temp.asentar(:'t4') \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Q-E2', (select tipo from public.silos limit 1), :'lin', :'prod', 21700 returning id as e2 \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Q-E3', (select tipo from public.silos limit 1), :'lin', :'prod', 21700 returning id as e3 \gset
select pg_temp.verificar(pg_temp.saldo('Q-E1') = 37400 and pg_temp.saldo('Q-E2') = 0 and pg_temp.soya(:'t') = 8505.2, 'preparación: el silo del turno siguió llenándose y otro silo quedó vacío, como el 25-dic');
select pg_temp.producto() as p0 \gset
select pg_temp.usar(:'tab') \gset

-- ═════ A. Recalcular sin cambios ═════
select pg_temp.foto() as f0 \gset
select pg_temp.verificar(pg_temp.asentar(:'t') ->> 'cambio' = 'false' and pg_temp.foto() = :'f0', 'recalcular un turno sin cambios no hace nada, aunque hoy su silo pase la capacidad');

-- ═════ B. El caso del 25-dic: anular la constancia de HIS-EXT ═════
savepoint b;
set role authenticated;
select public.anular_confirmacion_his_ext(:'t', 'Sí se usó HIS-EXT') \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p0', 'anular la constancia no mueve la harina: mismos llenados, silos, lotes, análisis, certificados, reservas y silo en llenado');
select pg_temp.verificar(pg_temp.pend(:'t') = 4900 and pg_temp.soya(:'t') = 3605.2 and pg_temp.masa(:'t'), 'y la materia prima sí se rehace: vuelve lo pendiente y la soya se devuelve');
select pg_temp.verificar((select sum(m.kg) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.codigo = 'QS-613-1' and m.evento_turno_id in (select id from public.eventos_turno where turno_id = :'t')) = -3605.2, 'cada consumo anulado se devuelve al mismo lote');
select pg_temp.foto() as f1 \gset
select pg_temp.verificar(pg_temp.asentar(:'t') ->> 'cambio' = 'false' and pg_temp.foto() = :'f1', 'recalcular otra vez no cambia nada');

-- ═════ C. Declarar HIS-EXT después, en dos turnos ═════
set role authenticated;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}') as p \gset
select pg_temp.verificar((select jsonb_object_agg(m ->> 'silo', (m ->> 'kg')::numeric) from jsonb_array_elements(:'p'::jsonb -> 'movimientos') m) = '{"Q-H1": -2700, "Q-S1": -2200}', 'la vista previa de la declaración ya no anuncia movimientos de harina');
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}', :'p'::jsonb ->> 'huella') \gset
select public.confirmar_his_ext_turno(:'t2', 'Big bags contados, sin movimiento') \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p0' and pg_temp.saldo('Q-H1') = 2200 and pg_temp.soya(:'t') = 5805.2 and pg_temp.soya(:'t2') = 9639.2 and pg_temp.masa(:'t') and pg_temp.masa(:'t2'), 'declarar en dos turnos seguidos ajusta HIS-EXT y soya; la harina de los cuatro turnos queda igual');
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos where saldo_kg < 0), 'ningún lote queda negativo');
rollback to savepoint b;

-- ═════ D. Corregir un ingrediente o un consumo ═════
savepoint d;
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 97)) as ev \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p0' and pg_temp.soya(:'t') = 8405.2 and pg_temp.masa(:'t'), 'un ingrediente más baja la soya calculada y no toca la harina');
set role authenticated;
select public.anular_evento_turno((select id from public.eventos_turno where turno_id = :'t' and kg = 97 and anulado_en is null), 'Se contó mal') \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p0' and pg_temp.soya(:'t') = 8505.2, 'anularlo deja la soya y la harina como al principio');
rollback to savepoint d;

-- ═════ E. Con parte o toda la harina ya envasada ═════
savepoint e;
create function pg_temp.sacos(lote uuid, silo uuid, lin uuid, prod uuid, n int) returns uuid language plpgsql security definer as $$
declare v uuid; e uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos) values (prod, 'QH-621-S' || n, current_date, 'saco_50', 'liberado', 'produccion', 'terminado', n, n * 50) returning id into v;
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en, detalle) values (gen_random_uuid(), silo, lin, prod, 'saco_50', n, n * 50, 'nominal', now(), '{}') returning id into e;
  insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id) values (lote, 'consumo', -n * 50, e);
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (v, 'produccion', n, n * 50, e);
  return v;
end $$;
select pg_temp.sacos(id, :'e1', :'lin', :'prod', (saldo_kg / 50)::int) as s from public.lotes_producidos where id = :'lote' \gset
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'lote') = 0, 'preparación: toda la harina de ese lote ya salió en sacos');
select pg_temp.producto() as p1 \gset
set role authenticated;
select public.anular_confirmacion_his_ext(:'t', 'Sí se usó HIS-EXT') \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p1' and pg_temp.soya(:'t') = 3605.2, 'con toda la harina envasada, la materia prima se corrige y los sacos no cambian');
rollback to savepoint e;

-- ═════ F. Si la producción sí cambia, solo se mueve la diferencia ═════
savepoint f;
select pg_temp.horas(:'t', 6) \gset
select pg_temp.asentar(:'t') \gset
select pg_temp.verificar(pg_temp.kg(:'t', 'Q-E1') = 9350 and pg_temp.kg(:'t', 'Q-E2') = 850 and (select saldo_kg from public.lotes_producidos where id = :'lote') >= 9350, 'más horas: los 9.350 kg quedan en su silo y su lote; solo los 850 kg nuevos siguen al otro silo');
select pg_temp.verificar(pg_temp.kg(:'t2', 'Q-E1') + pg_temp.kg(:'t3', 'Q-E1') + pg_temp.kg(:'t4', 'Q-E1') = 28050, 'la harina de los otros turnos no se toca');
rollback to savepoint f;
savepoint f;
select pg_temp.horas(:'t', 5) \gset
select pg_temp.asentar(:'t') \gset
select pg_temp.verificar(pg_temp.kg(:'t', 'Q-E1') = 8500 and pg_temp.kg(:'t', 'Q-E2') = 0 and pg_temp.saldo('Q-E1') = 36550, 'menos horas: su silo baja 850 kg y no se abre otro');
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'liberado' and (select count(*) from public.analisis_lote where lote_id = :'lote') = 1, 'el lote conserva su estado y su análisis');
rollback to savepoint f;

-- ═════ G. Turno repartido en dos silos ═════
update public.lineas_planta set silo_llenado_id = :'e3' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'prod', 'QH-621-G', current_date - 5, 'granel', 'liberado', 'inventario_inicial', 'terminado', 16700, :'e3') returning id as lg \gset
insert into public.movimientos_lote (lote_id, tipo, kg) select :'lg', 'produccion', 16700 where (select saldo_kg from public.lotes_producidos where id = :'lg') = 0;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t5 \gset
select pg_temp.asentar(:'t5') \gset
select pg_temp.verificar(pg_temp.kg(:'t5', 'Q-E3') = 5000 and pg_temp.kg(:'t5', 'Q-E2') = 4350, 'preparación: un turno nuevo sigue llenando en cascada, 5.000 kg en un silo y 4.350 en el siguiente');
select pg_temp.producto() as p2 \gset
set role authenticated;
select public.confirmar_his_ext_turno(:'t5', 'Big bags contados, sin movimiento') \gset
reset role;
select pg_temp.verificar(pg_temp.producto() = :'p2' and pg_temp.masa(:'t5') and pg_temp.soya(:'t5') = 9639.2, 'su corrección conserva los dos silos y los dos lotes');
rollback;
SQL
} | psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f -
