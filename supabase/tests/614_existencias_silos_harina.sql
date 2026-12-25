-- Existencias en silos de harina: permisos, balance, control físico, exceso y conteo a ciegas. Se deshace al final.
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
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm614@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro614@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger614@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) select x || '614@reynales.test' from unnest(array['planta', 'comercial', 'almacen', 'logistica', 'tesoreria']) x;
update public.usuarios u set activo = true, perfiles = array[split_part(a.email, '614', 1)] from auth.users a where a.id = u.id and a.email ~ '^(planta|comercial|almacen|logistica|tesoreria)614@';
create function pg_temp.soy(p uuid) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 614', 'terminado', 'HX', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 614', 'materia_prima', 'SX') returning id as psoya \gset
create temp table his_activos_614 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_614);
select pg_temp.soy(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 614', '6141', true) as jefe \gset
reset role;

-- Una línea de 1.000 kg/h con cuatro silos de 10.000 kg.
create temp table s614 (l text, n int, silo uuid);
create temp table l614 (l text, lin uuid, ext uuid, t1 uuid, t2 uuid);
do $$
declare x text; v_lin uuid; v_e uuid; v_s uuid; v_ss uuid; a uuid; b uuid; v_l uuid; i int;
  v_prod uuid := (select id from public.productos where nombre = 'Harina 614'); v_soya uuid := (select id from public.productos where nombre = 'Soya 614');
begin
  foreach x in array array['A'] loop
    insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
    values ('harina_existencias_' || lower(x), 'Harina 614 ' || x, 614, true, v_prod, 1000, 'estimado', 1.00) returning id into v_lin;
    insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (v_lin, 'Extrusora 614 ' || x, 1000) returning id into v_e;
    for i in 1 .. 4 loop
      insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values (format('Z%s-614-%s', x, i), 'Harina 614', 10000, v_prod, v_lin) returning id into v_s;
      insert into s614 values (x, i, v_s);
    end loop;
    insert into public.silos (codigo, nombre) values ('SV-614-' || x, 'Soya 614') returning id into v_ss;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
    values (v_soya, 'SV-614-' || x, current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 400000, v_ss) returning id into v_l;
    insert into public.movimientos_lote (lote_id, tipo, kg) values (v_l, 'inventario_inicial', 400000);
    update public.lineas_planta set silo_llenado_id = (select silo from s614 where l = x and n = 1), silo_materia_prima_id = v_ss where id = v_lin;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 614' || x, '03:00', '15:00', 1, v_lin) returning id into a;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 614' || x, '15:00', '03:00', 2, v_lin) returning id into b;
    insert into l614 values (x, v_lin, v_e, a, b);
  end loop;
end $$;
update public.controles_produccion set activo = true where clave in ('envasado_ajuste_controlado', 'cierre_con_datos_reales');
update public.controles_produccion set activo = false where clave in ('envasado_tope_silo', 'exigir_arranque_parada');

select (now() at time zone 'America/La_Paz')::date - 3 as d \gset
create function pg_temp.ts(p_dia int, p_h text) returns timestamptz language sql as
$$ select ((now() at time zone 'America/La_Paz')::date - 3 + p_dia + p_h::time) at time zone 'America/La_Paz' $$;
-- Carga un turno (1 mañana, 2 tarde) del día indicado, con su arranque y su parada, ahora mismo.
create function pg_temp.cargar(p_l text, p_dia int, p_t int, p_horas text default '12', p_a text default null, p_p text default null) returns uuid language plpgsql as $$
declare v l614; v_id uuid; v_ini text := case p_t when 1 then '03:00' else '15:00' end; v_fin text := case p_t when 1 then '15:00' else '03:00' end; r jsonb;
begin
  select * into v from l614 where l = p_l;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (v.lin, (now() at time zone 'America/La_Paz')::date - 3 + p_dia, case p_t when 1 then v.t1 else v.t2 end,
          (select id from public.jefes_turno where nombre = 'Jefe 614'), pg_temp.ts(p_dia, v_ini), 'abierto', v_ini::time, v_fin::time, true, true) returning id into v_id;
  r := public.cerrar_turno_con_horas(v_id, (select id from public.jefes_turno where nombre = 'Jefe 614'), '6141', null, '[]', null, null, false, null,
         jsonb_build_array(jsonb_build_object('equipo_id', v.ext, 'horas', p_horas, 'arranque', coalesce(p_a, v_ini), 'parada', coalesce(p_p, v_fin), 'motivo', null)));
  if r ->> 'estado' <> 'ok' then raise exception 'no cerró: %', r; end if;
  return v_id;
end $$;
create function pg_temp.envasar(p_l text, p_n int, p_u int, p_en timestamptz, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select silo from s614 where l = p_l and n = p_n),
    'producto_id', (select id from public.productos where nombre = 'Harina 614'), 'presentacion', 'saco_50', 'unidades', p_u, 'envasado_en', p_en,
    'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 614'), 'pin', '6141') || p_mas) $$;
create function pg_temp.saldos(p_l text) returns text language sql as $$
  select string_agg(trim_scale(round(public.saldo_silo(silo)))::text, '/' order by n) from s614 where l = p_l $$;
create function pg_temp.silo(p_l text, p_n int) returns uuid language sql as $$ select silo from s614 where l = p_l and n = p_n $$;

-- Lo que ve gerencia de un silo de la prueba, y las comprobaciones que valen en todo momento.
create function pg_temp.ex(p_n int) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.existencias_silos_harina() -> 'silos') x where (x ->> 'id')::uuid = pg_temp.silo('A', p_n) $$;
create function pg_temp.b(p_n int) returns text language sql as $$
  select concat_ws('/', trim_scale((b ->> 'inicial_kg')::numeric), trim_scale((b ->> 'produccion_kg')::numeric), trim_scale((b ->> 'recibidas_kg')::numeric), trim_scale((b ->> 'envasados_kg')::numeric),
                   trim_scale((b ->> 'realizadas_kg')::numeric), trim_scale((b ->> 'ajustes_kg')::numeric)) from (select pg_temp.ex(p_n) -> 'balance' as b) q $$;
create function pg_temp.cuadra() returns boolean language sql as $$
  select count(*) = 4 and bool_and(abs((b ->> 'inicial_kg')::numeric + (b ->> 'produccion_kg')::numeric + (b ->> 'recibidas_kg')::numeric - (b ->> 'envasados_kg')::numeric - (b ->> 'realizadas_kg')::numeric
                                       + (b ->> 'ajustes_kg')::numeric - (x ->> 'saldo_kg')::numeric) < 0.2
                                   and (b ->> 'suma_kg')::numeric = (x ->> 'saldo_kg')::numeric and (x ->> 'saldo_kg')::numeric = round(public.saldo_silo((x ->> 'id')::uuid), 1)
                                   and (x ->> 'saldo_kg')::numeric = (select coalesce(sum((l ->> 'saldo_kg')::numeric), 0) from jsonb_array_elements(x -> 'lotes') l))
    from (select x, x -> 'balance' as b from jsonb_array_elements(public.existencias_silos_harina() -> 'silos') x where x ->> 'codigo' like 'ZA-614-%') q $$;
create function pg_temp.huella() returns text language sql as $$
  select md5(concat((select string_agg(l::text, '|' order by l.id) from public.lotes_producidos l), (select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m),
                    (select string_agg(e::text, '|' order by e.id) from public.eventos_turno e), (select string_agg(v::text, '|' order by v.id) from public.envasados_silo v),
                    (select string_agg(c::text, '|' order by c.clave) from public.controles_produccion c))) $$;

-- 1 · Quién consulta. Se decide en la base, no en la pantalla.
create function pg_temp.denegado(p uuid) returns boolean language plpgsql as $$
begin
  perform pg_temp.soy(p);
  return not public.ve_existencias_silos() and pg_temp.error_de('select public.existencias_silos_harina()') like 'Las existencias en silos las consultan gerencia%';
end $$;
select pg_temp.verificar(count(*) = 6 and bool_and(pg_temp.denegado(a.id)), 'producción, planta, comercial, almacén, logística y tesorería no reciben existencias')
  from auth.users a where a.email ~ '^(pro|planta|comercial|almacen|logistica|tesoreria)614@';
select set_config('request.jwt.claims', '{"role":"anon"}', false) \gset
select pg_temp.verificar(pg_temp.error_de('select public.existencias_silos_harina()') is not null and not has_function_privilege('anon', 'public.existencias_silos_harina(timestamptz)', 'execute')
                     and not has_function_privilege('authenticated', 'public.existencias_silo__movimientos(uuid, timestamptz)', 'execute') and has_function_privilege('authenticated', 'public.existencias_silos_harina(timestamptz)', 'execute'),
  'sin sesión no se consulta y la función interna no se llama desde la aplicación');
select pg_temp.soy(:'adm') \gset
select pg_temp.verificar(public.ve_existencias_silos() and (select count(*) = 4 from jsonb_array_elements(public.existencias_silos_harina() -> 'silos') x where x ->> 'codigo' like 'ZA-614-%'), 'el administrador ve los cuatro silos');
select pg_temp.verificar((pg_temp.ex(1) ->> 'movimientos')::int = 0 and pg_temp.ex(1) -> 'control' = 'null' and pg_temp.ex(1) -> 'ultimo_ingreso' = 'null', 'un silo sin historia llega sin movimientos ni control, no como vacío');

-- 2 · Producción, y corrección de horas (el estimado se recalcula).
select pg_temp.cargar('A', 0, 1) as t1, pg_temp.cargar('A', 0, 2) as t2 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '10000/10000/4000/0' and pg_temp.b(1) = '0/10000/0/0/0/0' and pg_temp.b(3) = '0/4000/0/0/0/0' and pg_temp.cuadra(), 'producción: 24.000 kg en tres silos y el balance cuadra');
update public.horas_efectivas_turno set horas = 11 where turno_id = :'t2';
select public.asentar_estimado_turno(:'t2') \g /dev/null
select pg_temp.verificar(pg_temp.saldos('A') = '10000/10000/3000/0' and pg_temp.b(3) = '0/3000/0/0/0/0' and pg_temp.cuadra()
                     and (select count(*) = 1 and sum((d ->> 'kg')::numeric) = 3000 from jsonb_array_elements(pg_temp.ex(3) -> 'detalle') d), 'lo recalculado no se cuenta dos veces: el detalle muestra solo lo vigente');

-- 3 · Envasado: sale del silo una sola vez y no es otra producción. La anulación lo devuelve.
select pg_temp.envasar('A', 2, 60, pg_temp.ts(1, '09:00')) \g /dev/null
select pg_temp.verificar(pg_temp.b(2) = '0/10000/0/3000/0/0' and (pg_temp.ex(2) ->> 'saldo_kg')::numeric = 7000 and pg_temp.cuadra()
                     and (pg_temp.ex(2) -> 'ultimo_envasado' ->> 'unidades')::int = 60 and (pg_temp.ex(2) -> 'ultimo_envasado' ->> 'en')::timestamptz = pg_temp.ts(1, '09:00'), 'envasado: 3.000 kg menos en el silo, a la hora en que se envasó');
select public.anular_envasado_silo((select id from public.envasados_silo where silo_id = pg_temp.silo('A', 2)), 'Se contó dos veces') \g /dev/null
select pg_temp.verificar(pg_temp.b(2) = '0/10000/0/0/0/0' and pg_temp.ex(2) -> 'ultimo_envasado' = 'null' and not exists (select 1 from jsonb_array_elements(pg_temp.ex(2) -> 'detalle') d where d ->> 'clase' = 'envasado') and pg_temp.cuadra(), 'un envasado anulado no queda en el balance ni como último envasado');

-- 4 · Vaciado comprobado al envasar y producción posterior: el balance empieza en ese control.
select gen_random_uuid() as u \gset
select pg_temp.envasar('A', 1, 200, pg_temp.ts(1, '17:00'), jsonb_build_object('uid', :'u', 'silo_vacio', true)) \g /dev/null
select public.cerrar_lote_al_envasar(:'u') \g /dev/null
select pg_temp.verificar((pg_temp.ex(1) ->> 'saldo_kg')::numeric = 0 and pg_temp.ex(1) -> 'control' ->> 'tipo' = 'cierre' and pg_temp.ex(1) -> 'control' ->> 'comprobado' = 'false' and (pg_temp.ex(1) -> 'control' ->> 'en')::timestamptz = pg_temp.ts(1, '17:00')
                     and (pg_temp.ex(1) -> 'control' ->> 'posteriores')::int = 0 and pg_temp.cuadra(), 'declarado vacío al envasar: queda a su hora, pero no cuenta como comprobado');

-- 5 · Conteo físico con diferencia, a mitad de un turno: el turno entra por partes.
select public.registrar_conteo_silo(pg_temp.silo('A', 3), jsonb_build_object('kg', 2050, 'jefe_id', :'jefe', 'pin', '6141', 'medido_en', pg_temp.ts(1, '02:00'))) ->> 'estado' as e3 \gset
select pg_temp.verificar(:'e3' = 'ok' and pg_temp.ex(3) -> 'control' ->> 'tipo' = 'conteo' and (pg_temp.ex(3) -> 'control' ->> 'fisico_kg')::numeric = 2050 and pg_temp.cuadra(), 'conteo físico: queda como punto de partida del balance');
select pg_temp.verificar((pg_temp.ex(3) -> 'balance' ->> 'inicial_kg')::numeric > 0 and (pg_temp.ex(3) -> 'balance' ->> 'inicial_kg')::numeric = (pg_temp.ex(3) -> 'control' ->> 'libros_kg')::numeric, 'el saldo inicial es el que había en libros a la hora del conteo');
select public.registrar_conteo_silo(pg_temp.silo('A', 2), jsonb_build_object('kg', 5000, 'jefe_id', :'jefe', 'pin', '6141')) ->> 'estado' as e2 \gset
select pg_temp.verificar(:'e2' = 'por_aprobar' and (pg_temp.ex(2) -> 'conteo_por_aprobar' ->> 'contado_kg')::numeric = 5000 and pg_temp.ex(2) -> 'control' = 'null' and (pg_temp.ex(2) ->> 'saldo_kg')::numeric = 10000,
  'un conteo con diferencia queda por aprobar: no cambia el saldo ni cuenta como comprobado');

-- 5b · El conteo semanal no entrega el saldo a quien puede contar; lo muestra después de registrar.
create function pg_temp.fila(p_n int) returns jsonb language sql as $$ select x from jsonb_array_elements(public.conteo_silos() -> 'silos') x where (x ->> 'id')::uuid = pg_temp.silo('A', p_n) $$;
select pg_temp.verificar((pg_temp.fila(4) ->> 'a_ciegas')::boolean and pg_temp.fila(4) -> 'saldo_kg' = 'null' and pg_temp.fila(4) -> 'desde_cierre' = 'null'
                     and not (pg_temp.fila(2) ->> 'a_ciegas')::boolean and (pg_temp.fila(2) ->> 'saldo_kg')::numeric = 10000, 'conteo semanal: sin saldo antes de contar (tampoco el administrador) y con saldo después');
select pg_temp.soy(:'pro') \gset
select pg_temp.verificar((pg_temp.fila(4) ->> 'a_ciegas')::boolean and pg_temp.fila(4) -> 'saldo_kg' = 'null' and pg_temp.fila(4)::text !~ '"saldo_kg": [0-9]', 'conteo semanal: producción tampoco lo recibe en los lotes');
select pg_temp.soy(:'ger') \gset
select pg_temp.verificar(not (pg_temp.fila(4) ->> 'a_ciegas')::boolean and pg_temp.fila(4) -> 'saldo_kg' <> 'null', 'conteo semanal: gerencia, que no cuenta, supervisa con saldos');
select pg_temp.soy(:'adm') \gset

-- 6 · Exceso sobre la capacidad: queda en su silo, sin repartirse ni ocultarse.
select pg_temp.cargar('A', 1, 1), pg_temp.cargar('A', 1, 2) \g /dev/null
select pg_temp.cargar('A', 2, 1) \g /dev/null
select pg_temp.verificar((select max((x ->> 'saldo_kg')::numeric) > 10000 and count(*) = 4 from jsonb_array_elements(public.existencias_silos_harina() -> 'silos') x where x ->> 'codigo' like 'ZA-614-%') and pg_temp.cuadra(), 'un silo pasa su capacidad en libros y el balance de los cuatro cuadra');

-- 6b · Saldos a una fecha y hora: cada hecho a su hora, un turno a medias por partes, y el balance también cuadra.
create function pg_temp.al(p_en timestamptz) returns boolean language sql as $$
  select count(*) = 4 and bool_and(abs((x ->> 'saldo_kg')::numeric - public.saldo_silo_a_la_hora((x ->> 'id')::uuid, p_en)) < 0.1 and abs((b ->> 'suma_kg')::numeric - (x ->> 'saldo_kg')::numeric) < 0.3
           and abs((b ->> 'inicial_kg')::numeric + (b ->> 'produccion_kg')::numeric - (b ->> 'envasados_kg')::numeric + (b ->> 'ajustes_kg')::numeric - (x ->> 'saldo_kg')::numeric) < 0.4 and x -> 'lotes' = 'null')
    from (select x, x -> 'balance' as b from jsonb_array_elements(public.existencias_silos_harina(p_en) -> 'silos') x where x ->> 'codigo' like 'ZA-614-%') q $$;
select pg_temp.verificar(pg_temp.al(pg_temp.ts(0, '09:00')) and pg_temp.al(pg_temp.ts(0, '20:00')) and pg_temp.al(pg_temp.ts(1, '02:00')) and pg_temp.al(pg_temp.ts(1, '16:59')) and pg_temp.al(pg_temp.ts(1, '17:00')) and pg_temp.al(pg_temp.ts(2, '08:00')), 'a una hora dada: saldo y balance coinciden en seis cortes');
select pg_temp.verificar(pg_temp.error_de('select public.existencias_silos_harina(now() + interval ''1 day'')') like '%no puede ser futura%', 'no se consulta el futuro');

-- 7 · Calidad: la harina que entró después de liberar el lote no figura como controlada.
select id as lote, saldo_kg as kl from public.lotes_producidos where silo_id = pg_temp.silo('A', 4) and saldo_kg > 0 order by fecha_produccion limit 1 \gset
set local session_replication_role = replica;
update public.lotes_producidos set estado = 'liberado', creado_en = now() - interval '2 hours' where id = :'lote';
set local session_replication_role = origin;
select pg_temp.verificar((select l ->> 'estado' = 'liberado' and (l ->> 'sin_control_kg')::numeric = :kl from jsonb_array_elements(pg_temp.ex(4) -> 'lotes') l where l ->> 'id' = :'lote') and pg_temp.cuadra(),
  'un lote liberado al que después le entró harina lo dice, kilo por kilo');

-- 8 · Conteo a ciegas: con un conteo abierto, quien puede contar no recibe saldos (el administrador tampoco).
select public.conteo_corte_abrir(now() - interval '1 minute', 'Prueba 614') as co \gset
select pg_temp.verificar(public.existencias_silos_harina() -> 'silos' = 'null' and public.existencias_silos_harina() ->> 'conteo_abierto' is not null and public.existencias_silos_harina()::text !~ 'saldo_kg', 'conteo abierto: el administrador no recibe ningún saldo');
select pg_temp.soy(:'ger') \gset
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.existencias_silos_harina() -> 'silos') >= 4 and public.existencias_silos_harina() ->> 'conteo_abierto' is not null, 'gerencia, que no cuenta, sí consulta y ve que hay un conteo abierto');
reset role;
update public.conteos_corte set estado = 'anulado', cerrado_en = now(), motivo_anulacion = 'Prueba terminada' where id = :'co';
select pg_temp.soy(:'adm') \gset
select pg_temp.verificar(pg_temp.cuadra(), 'terminado el conteo, el administrador vuelve a consultar');

-- 9 · Solo lectura.
select pg_temp.huella() as antes \gset
select public.existencias_silos_harina() \g /dev/null
select pg_temp.verificar(pg_temp.huella() = :'antes' and (select bool_and(provolatile = 's') from pg_proc where proname in ('existencias_silos_harina', 've_existencias_silos', 'existencias_silo__movimientos', 'conteo_silo_a_ciegas')),
  'consultar no cambia lotes, movimientos, turnos, envasados ni controles');
rollback;
\echo ''
\echo '614 · existencias en silos de harina: todo bien'
