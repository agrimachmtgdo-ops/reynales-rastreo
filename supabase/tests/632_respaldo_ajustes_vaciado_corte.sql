-- Control «ajuste_con_respaldo» encendido: declarar vacío un silo ya contado y aprobar el corte quincenal. Se deshace al final.
begin;
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return null; exception when others then return sqlerrm; end $$;
create function pg_temp.soy(p text) returns text language sql security definer as $$ select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p || '632@reynales.test'), 'role', 'authenticated')::text, false) $$;

insert into auth.users (email) select x || '632@reynales.test' from unnest(array['administrador', 'produccion', 'gerencia', 'planta', 'almacen']) x;
update public.usuarios u set activo = true, nombre = split_part(a.email, '632', 1), perfiles = array[split_part(a.email, '632', 1)] from auth.users a where a.id = u.id and a.email like '%632@reynales.test';
select pg_temp.soy('administrador') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 632', '6321', true) as jefe \gset
reset role;
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 632', 'terminado', 'HV', true, 90, 1000) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_respaldo', 'Harina 632', 632, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
-- Seis silos con 5.000 kg: V1 a V3 se vacían, C1 y C2 van al corte, A1 se ajusta por conteo.
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) select x || '-632', 'Harina 632', 20000, :'prod', :'lin' from unnest(array['V1', 'V2', 'V3', 'C1', 'C2', 'A1']) x;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
select :'prod', codigo, current_date - 1, 'granel', 'liberado', 'produccion', 'terminado', 5000, id from public.silos where codigo like '%-632';
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) select id, 'produccion', 5000, now() - interval '1 day' from public.lotes_producidos where codigo like '%-632';
create temp table s632 as select left(codigo, 2) as n, id from public.silos where codigo like '%-632';
grant select on s632 to authenticated;
create function pg_temp.saldo(p text) returns numeric language sql security definer as $$ select sum(l.saldo_kg) from public.lotes_producidos l join pg_temp.s632 s on s.id = l.silo_id where s.n = p $$;
create function pg_temp.conteo(p text) returns public.conteos_silo language sql security definer as $$ select k from public.conteos_silo k join pg_temp.s632 s on s.id = k.silo_id where s.n = p $$;
-- El conteo de la semana, sin ajuste aprobado: por aprobar (V1, C1, A1), conforme (V2) y por recontar (C2). V3 no se contó.
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_por, contado_en)
select public.lunes_de((now() at time zone 'America/La_Paz')::date), s.id, 5000, v.kg, (v.kg - 5000) / 50, v.estado, (select id from auth.users where email = 'produccion632@reynales.test'), now() - interval '3 hours'
  from (values ('V1', 4800, 'por_aprobar'), ('V2', 5000, 'ok'), ('C1', 4700, 'por_aprobar'), ('C2', 4000, 'recontar'), ('A1', 4900, 'por_aprobar')) v(n, kg, estado) join s632 s on s.n = v.n;
update public.controles_produccion set activo = true where clave = 'ajuste_con_respaldo';

-- 1 · Vacío al envasar: el operador lo declara, el envasado se guarda y el silo queda en cero con su cierre.
create function pg_temp.envasar(p text, p_sacos int, p_uid uuid) returns jsonb language sql security definer as $$
  select jsonb_build_object('silo_id', (select id from pg_temp.s632 where n = p), 'producto_id', (select id from public.productos where nombre = 'Harina 632'), 'presentacion', 'saco_50', 'unidades', p_sacos, 'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 632'), 'pin', '6321', 'uid', p_uid,
    'iniciado_en', now() - case p when 'V1' then interval '40 minutes' else interval '15 minutes' end, 'envasado_en', now() - case p when 'V1' then interval '20 minutes' else interval '5 minutes' end,
    'silo_vacio', true, 'comprobacion', jsonb_build_object('en', now(), 'metodo', 'visual', 'flujo', 'sin_ingreso')) $$;
set role authenticated;
select pg_temp.soy('planta') \gset
select gen_random_uuid() as u1 \gset
select public.confirmar_envasado_silo(pg_temp.envasar('V1', 90, :'u1')) as r1 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and pg_temp.saldo('V1') = 0 and (select kg = 4500 from public.envasados_silo where uid = :'u1'), 'encendido: el operador envasa y declara vacío un silo con conteo por aprobar, y se guardan los dos');
select pg_temp.verificar((select count(*) = 1 and min(diferencia_kg) = -500 and bool_and(registrado_por = (select id from auth.users where email = 'planta632@reynales.test') and comprobacion ->> 'metodo' = 'visual' and conteo_antes ->> 'kg_contado' is not null) from public.cierres_lote_silo where silo_id = (select id from s632 where n = 'V1')), 'el cierre guarda la diferencia, quién lo declaró, cómo lo comprobó y el conteo que había');
set role authenticated;
select public.confirmar_envasado_silo(pg_temp.envasar('V1', 90, :'u1')) ->> 'estado' as rep \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from public.envasados_silo where uid = :'u1') and (select count(*) = 1 from public.cierres_lote_silo where silo_id = (select id from s632 where n = 'V1')), 'un doble envío no repite el envasado ni el cierre');
-- Desde Producción › Silos, con el conteo conforme y sin conteo.
set role authenticated;
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_lote_silo(%L, ''Silo vacío y barrido'')', (select id from s632 where n = 'V2'))) like 'Solo producción%', 'almacén sigue sin poder cerrar el lote de un silo');
select pg_temp.soy('produccion') \gset
select public.registrar_cierre_lote_silo((select id from s632 where n = 'V2'), 'Silo vacío y barrido') \g /dev/null
select public.registrar_cierre_lote_silo((select id from s632 where n = 'V3'), 'Silo vacío y barrido') \g /dev/null
reset role;
select pg_temp.verificar(pg_temp.saldo('V2') = 0 and pg_temp.saldo('V3') = 0 and (pg_temp.conteo('V2')).estado = 'aprobado', 'producción declara vacío un silo ya contado igual que uno sin contar');
-- Anular el cierre devuelve los kilos y el conteo, y ese conteo vuelve a pedir respaldo.
select pg_temp.soy('administrador') \gset
select id as k1 from public.cierres_lote_silo where silo_id = (select id from s632 where n = 'V1') and anulado_en is null \gset
set role authenticated;
select public.anular_cierre_lote_silo(:'k1', 'No estaba vacío') \g /dev/null
reset role;
select pg_temp.verificar(pg_temp.saldo('V1') = 500 and (pg_temp.conteo('V1')).estado = 'por_aprobar', 'anular el cierre devuelve los kilos y el conteo por aprobar');

-- 2 · Corte quincenal con un conteo por aprobar y otro por recontar.
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, medido_en, factor_actual, registrado_por, silos)
select :'lin', q.desde, q.hasta, now() - interval '15 days', now() - interval '1 hour', 1.00, (select id from auth.users where email = 'planta632@reynales.test'),
       (select jsonb_agg(jsonb_build_object('silo_id', id, 'rol', 'producto', 'ajusta', n = 'C1', 'diferencia_kg', case n when 'C1' then -250 else 0 end, 'motivo', 'Medido por altura') order by n) from s632 where n in ('C1', 'C2'))
  from public.quincena_de(current_date) q returning id as corte \gset
set role authenticated;
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, false)', :'corte')) like 'Solo producción%', 'almacén sigue sin poder aprobar el corte');
select pg_temp.soy('produccion') \gset
select public.aprobar_corte_quincena(:'corte', false) ->> 'estado' as rc \gset
reset role;
select pg_temp.verificar(:'rc' = 'aprobado' and pg_temp.saldo('C1') = 4750 and pg_temp.saldo('C2') = 5000, 'encendido: el corte se aprueba y ajusta solo lo que midió');
select pg_temp.verificar((select bool_and(k.estado = 'aprobado' and k.motivo like 'Resuelto por el corte quincenal%' and not exists (select 1 from public.movimientos_lote m where m.conteo_silo_id = k.id)) from public.conteos_silo k join s632 s on s.id = k.silo_id where s.n in ('C1', 'C2')), 'los dos conteos quedan resueltos por el corte, sin ajustar dos veces');

-- 3 · Lo demás sigue igual de estricto: aprobar el ajuste de un conteo pide documento, Gerencia y otra persona.
select (pg_temp.conteo('A1')).id as ka \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Planilla 7'')', :'ka')) is not null, 'producción no aprueba el ajuste de su conteo');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Faltante del conteo'')', :'ka')) like 'Cite en el motivo%', 'sin documento no se aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Resuelto por el corte quincenal de diciembre'')', :'ka')) like 'Cite en el motivo%'
  and pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Cierre de lote: Silo vacío y barrido'')', :'ka')) like 'Cite en el motivo%', 'copiar el texto del corte o del vaciado no evita citar el documento');
select pg_temp.verificar(pg_temp.saldo('A1') = 5000, 'los intentos rechazados no mueven existencias');
select public.aprobar_ajuste_silo(:'ka', 'Faltante, planilla 7') ->> 'estado' as ra \gset
reset role;
select pg_temp.verificar(:'ra' = 'aprobado' and pg_temp.saldo('A1') = 4900, 'con documento lo aprueba Gerencia');
select id as la from public.lotes_producidos where codigo = 'A1-632' \gset
set role authenticated;
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.ajustar_lote(%L, -10, ''merma'', ''Barrido del silo'')', :'la')) like 'Cite en el motivo%' and public.ajustar_lote(:'la', -10, 'merma', 'Barrido, planilla 8') ->> 'estado' = 'pendiente', 'los ajustes de lote siguen pidiendo documento y aprobación');
reset role;
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos l where l.codigo like '%-632' and (l.saldo_kg < 0 or l.saldo_kg <> (select sum(m.kg) from public.movimientos_lote m where m.lote_id = l.id))), 'cada saldo es la suma de sus movimientos y ninguno queda negativo');
rollback;
