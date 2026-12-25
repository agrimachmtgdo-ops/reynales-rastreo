-- Envasado con horario real: un silo a la vez, borradores sin descontar, doble envío, dos usuarios y vacío comprobado. Se deshace al final.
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

insert into auth.users (email) values ('adm616@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro616@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger616@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) select x || '616@reynales.test' from unnest(array['planta', 'comercial', 'almacen', 'logistica', 'tesoreria']) x;
update public.usuarios u set activo = true, perfiles = array[split_part(a.email, '616', 1)] from auth.users a where a.id = u.id and a.email ~ '^(planta|comercial|almacen|logistica|tesoreria)616@';
create function pg_temp.soy(p uuid) returns text language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 616', 'terminado', 'HX', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 616', 'materia_prima', 'SX') returning id as psoya \gset
create temp table his_activos_616 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_616);
select pg_temp.soy(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 616', '6161', true) as jefe \gset
reset role;

-- Una línea de 1.000 kg/h con cuatro silos de 10.000 kg.
create temp table s616 (l text, n int, silo uuid);
create temp table l616 (l text, lin uuid, ext uuid, t1 uuid, t2 uuid);
do $$
declare x text; v_lin uuid; v_e uuid; v_s uuid; v_ss uuid; a uuid; b uuid; v_l uuid; i int;
  v_prod uuid := (select id from public.productos where nombre = 'Harina 616'); v_soya uuid := (select id from public.productos where nombre = 'Soya 616');
begin
  foreach x in array array['A'] loop
    insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
    values ('harina_horarios_' || lower(x), 'Harina 616 ' || x, 616, true, v_prod, 1000, 'estimado', 1.00) returning id into v_lin;
    insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (v_lin, 'Extrusora 616 ' || x, 1000) returning id into v_e;
    for i in 1 .. 4 loop
      insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values (format('Z%s-616-%s', x, i), 'Harina 616', 10000, v_prod, v_lin) returning id into v_s;
      insert into s616 values (x, i, v_s);
    end loop;
    insert into public.silos (codigo, nombre) values ('SV-616-' || x, 'Soya 616') returning id into v_ss;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
    values (v_soya, 'SV-616-' || x, current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 400000, v_ss) returning id into v_l;
    insert into public.movimientos_lote (lote_id, tipo, kg) values (v_l, 'inventario_inicial', 400000);
    update public.lineas_planta set silo_llenado_id = (select silo from s616 where l = x and n = 1), silo_materia_prima_id = v_ss where id = v_lin;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 616' || x, '03:00', '15:00', 1, v_lin) returning id into a;
    insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 616' || x, '15:00', '03:00', 2, v_lin) returning id into b;
    insert into l616 values (x, v_lin, v_e, a, b);
  end loop;
end $$;
update public.controles_produccion set activo = true where clave in ('envasado_ajuste_controlado', 'cierre_con_datos_reales');
update public.controles_produccion set activo = false where clave in ('envasado_tope_silo', 'exigir_arranque_parada');

select (now() at time zone 'America/La_Paz')::date - 3 as d \gset
create function pg_temp.ts(p_dia int, p_h text) returns timestamptz language sql as
$$ select ((now() at time zone 'America/La_Paz')::date - 3 + p_dia + p_h::time) at time zone 'America/La_Paz' $$;
-- Carga un turno (1 mañana, 2 tarde) del día indicado, con su arranque y su parada, ahora mismo.
create function pg_temp.cargar(p_l text, p_dia int, p_t int, p_horas text default '12', p_a text default null, p_p text default null) returns uuid language plpgsql as $$
declare v l616; v_id uuid; v_ini text := case p_t when 1 then '03:00' else '15:00' end; v_fin text := case p_t when 1 then '15:00' else '03:00' end; r jsonb;
begin
  select * into v from l616 where l = p_l;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica)
  values (v.lin, (now() at time zone 'America/La_Paz')::date - 3 + p_dia, case p_t when 1 then v.t1 else v.t2 end,
          (select id from public.jefes_turno where nombre = 'Jefe 616'), pg_temp.ts(p_dia, v_ini), 'abierto', v_ini::time, v_fin::time, true, true) returning id into v_id;
  r := public.cerrar_turno_con_horas(v_id, (select id from public.jefes_turno where nombre = 'Jefe 616'), '6161', null, '[]', null, null, false, null,
         jsonb_build_array(jsonb_build_object('equipo_id', v.ext, 'horas', p_horas, 'arranque', coalesce(p_a, v_ini), 'parada', coalesce(p_p, v_fin), 'motivo', null)));
  if r ->> 'estado' <> 'ok' then raise exception 'no cerró: %', r; end if;
  return v_id;
end $$;
create function pg_temp.envasar(p_l text, p_n int, p_u int, p_en timestamptz, p_mas jsonb default '{}') returns jsonb language sql as $$
  select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', (select silo from s616 where l = p_l and n = p_n),
    'producto_id', (select id from public.productos where nombre = 'Harina 616'), 'presentacion', 'saco_50', 'unidades', p_u, 'envasado_en', p_en,
    'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 616'), 'pin', '6161') || p_mas) $$;
create function pg_temp.saldos(p_l text) returns text language sql as $$
  select string_agg(trim_scale(round(public.saldo_silo(silo)))::text, '/' order by n) from s616 where l = p_l $$;
create function pg_temp.silo(p_l text, p_n int) returns uuid language sql as $$ select silo from s616 where l = p_l and n = p_n $$;

create function pg_temp.huella() returns text language sql as $$
  select md5(concat((select string_agg(l::text, '|' order by l.id) from public.lotes_producidos l), (select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m),
                    (select string_agg(e::text, '|' order by e.id) from public.eventos_turno e), (select string_agg(v::text, '|' order by v.id) from public.envasados_silo v),
                    (select string_agg(c::text, '|' order by c.clave) from public.controles_produccion c))) $$;


create function pg_temp.d(p_n int, p_u int, p_a timestamptz, p_b timestamptz, p_mas jsonb default '{}') returns jsonb language sql volatile as $$
  select jsonb_build_object('uid', gen_random_uuid(), 'silo_id', pg_temp.silo('A', p_n), 'producto_id', (select id from public.productos where nombre = 'Harina 616'), 'presentacion', 'saco_50', 'unidades', p_u,
    'iniciado_en', p_a, 'envasado_en', p_b, 'jefe_id', (select id from public.jefes_turno where nombre = 'Jefe 616'), 'pin', '6161') || p_mas $$;
create function pg_temp.err(p_datos jsonb) returns text language sql as $$ select pg_temp.error_de(format('select public.confirmar_envasado_silo(%L)', p_datos)) $$;
create function pg_temp.abrir(p_id uuid, p_n int, p_en timestamptz default now()) returns jsonb language sql as $$
  select public.iniciar_envasado_silo(jsonb_build_object('id', p_id, 'silo_id', pg_temp.silo('A', p_n), 'producto_id', (select id from public.productos where nombre = 'Harina 616'), 'presentacion', 'saco_50', 'iniciado_en', p_en)) $$;

select pg_temp.soy(:'adm') \gset
select pg_temp.cargar('A', 0, 1) as t1, pg_temp.cargar('A', 0, 2) as t2 \gset
select pg_temp.saldos('A') as s0, pg_temp.huella() as h0 \gset

-- 1 · Permisos.
create function pg_temp.denegado(p uuid) returns boolean language plpgsql as $$
begin
  perform pg_temp.soy(p);
  return pg_temp.err(pg_temp.d(1, 1, now() - interval '1 hour', now())) like 'Solo la tableta%' and pg_temp.error_de($q$select public.iniciar_envasado_silo('{}')$q$) like 'Solo la tableta%'
     and pg_temp.error_de($q$select public.avanzar_envasado_silo(gen_random_uuid(), '{}')$q$) like 'Solo la tableta%';
end $$;
select pg_temp.verificar(bool_and(pg_temp.denegado(a.id)), 'gerencia, comercial, almacén, logística y tesorería no envasan') from auth.users a where a.email ~ '^(ger|comercial|almacen|logistica|tesoreria)616@';
select pg_temp.verificar(not has_function_privilege('anon', 'public.confirmar_envasado_silo(jsonb)', 'execute') and not has_table_privilege('authenticated', 'public.envasados_abiertos', 'insert')
  and not has_table_privilege('authenticated', 'public.envasados_abiertos', 'update') and not has_table_privilege('anon', 'public.envasados_abiertos', 'select'), 'nadie escribe el borrador sin pasar por las funciones');

-- 2 · Borrador: no descuenta. Un silo a la vez, también con dos usuarios (casos 10 y 23).
select pg_temp.soy(:'pro') \gset
select gen_random_uuid() as b1, gen_random_uuid() as b2 \gset
select pg_temp.verificar(pg_temp.abrir(:'b1', 1, now() - interval '3 hours') ->> 'estado' = 'ok' and pg_temp.abrir(:'b1', 1) ->> 'estado' = 'repetido', 'se inicia una vez aunque se toque dos veces');
select pg_temp.soy((select id from auth.users where email = 'planta616@reynales.test')) \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.abrir(%L, 2)', :'b2')) like 'Ya se está envasando de ZA-616-1 desde las %', 'caso 23: otra persona no puede empezar otro silo mientras tanto');
do $$ begin
  insert into public.envasados_abiertos (id, linea_id, silo_id, producto_id, presentacion, iniciado_en)
  select gen_random_uuid(), linea_id, pg_temp.silo('A', 2), producto_id, presentacion, now() from public.envasados_abiertos limit 1;
  raise exception 'FALLÓ: entraron dos envasados abiertos';
exception when unique_violation then raise notice 'ok - la base misma impide dos envasados abiertos en la línea';
end $$;
select public.avanzar_envasado_silo(:'b1', '{"unidades": 30}') \g /dev/null
select public.avanzar_envasado_silo(:'b1', jsonb_build_object('unidades', 40, 'terminado_en', now() - interval '1 hour')) \g /dev/null
select pg_temp.verificar(pg_temp.saldos('A') = :'s0' and pg_temp.huella() = :'h0' and (select unidades = 40 from public.envasados_abiertos where id = :'b1'), 'iniciar, guardar avance y terminar no descuentan nada');
select pg_temp.verificar(pg_temp.abrir(:'b2', 2, now() - interval '30 minutes') ->> 'estado' = 'ok', 'caso 10: terminado el primero, se puede empezar en otro silo aunque falte contar');
select pg_temp.verificar(pg_temp.error_de(format('select public.avanzar_envasado_silo(%L, %L)', :'b2', '{"descartar": true}')) like 'Escriba por qué%', 'descartar pide el motivo');
select public.avanzar_envasado_silo(:'b2', '{"descartar": true, "motivo": "Silo equivocado"}') \g /dev/null

-- 3 · Confirmar: una sola transferencia (casos 5 y 22), con lo que ve cada quien.
select pg_temp.d(1, 40, now() - interval '3 hours', now() - interval '1 hour', jsonb_build_object('abierto_id', :'b1')) as d1 \gset
select public.confirmar_envasado_silo(:'d1') as r1 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '8000/10000/4000/0' and (select iniciado_en = now() - interval '3 hours' and envasado_en = now() - interval '1 hour' from public.envasados_silo where id = (:'r1'::jsonb ->> 'id')::uuid)
  and (select envasado_id = (:'r1'::jsonb ->> 'id')::uuid from public.envasados_abiertos where id = :'b1'), 'caso 5: confirmar descuenta una vez y guarda inicio y fin');
select public.confirmar_envasado_silo(:'d1') ->> 'estado' as e2 \gset
select pg_temp.verificar(:'e2' = 'repetido' and pg_temp.saldos('A') = '8000/10000/4000/0', 'caso 22: el segundo envío no descuenta otra vez');
select pg_temp.verificar(pg_temp.err(pg_temp.d(1, 40, now() - interval '3 hours', now() - interval '1 hour', jsonb_build_object('abierto_id', :'b1'))) like 'Este envasado ya se registró desde otro equipo%', 'caso 23: dos equipos no registran el mismo envasado');
select pg_temp.verificar(not (:'r1'::jsonb ?| array['saldo_silo_kg', 'saldo_sistema_kg', 'diferencia_kg', 'otros_silos_kg', 'ajuste_kg']), 'el operador no recibe ningún saldo, ni después de registrar');
select pg_temp.soy(:'adm') \gset
select pg_temp.verificar(pg_temp.err(pg_temp.d(2, 10, now() - interval '2 hours', now() - interval '30 minutes')) like 'A esa hora ya se envasaba de ZA-616-1 (%', 'dos silos no se envasan a la misma hora');
select public.confirmar_envasado_silo(pg_temp.d(2, 10, now() - interval '1 hour', now() - interval '40 minutes')) as r2 \gset
select pg_temp.verificar((:'r2'::jsonb ->> 'saldo_silo_kg')::numeric = 9500 and pg_temp.saldos('A') = '8000/9500/4000/0', 'uno puede empezar cuando el otro termina; el administrador sí recibe el saldo');
select pg_temp.verificar(pg_temp.err(pg_temp.d(2, 10, null, now())) like 'Escriba a qué hora empezó%' and pg_temp.err(pg_temp.d(2, 10, now(), now() - interval '10 minutes')) like 'La hora de fin%'
  and pg_temp.err(pg_temp.d(2, 10, now() - interval '30 hours', now())) like 'Son más de 24 horas%', 'exige un horario posible');

-- 4 · Vacío: sin comprobación física no se da por vacío, y con harina entrando tampoco (caso 18).
create function pg_temp.vac(p_flujo text, p_en timestamptz default now()) returns jsonb language sql as $$ select jsonb_build_object('silo_vacio', true, 'comprobacion', jsonb_build_object('en', p_en, 'metodo', 'visual', 'flujo', p_flujo, 'nota', 'Compuerta abierta')) $$;
select pg_temp.huella() as h1 \gset
select pg_temp.verificar(pg_temp.err(pg_temp.d(1, 160, now() - interval '20 minutes', now(), '{"silo_vacio": true}')) like 'Para dar el silo por vacío%' and pg_temp.err(pg_temp.d(1, 160, now() - interval '20 minutes', now(), pg_temp.vac('entrando'))) like 'Con harina entrando%'
  and pg_temp.err(pg_temp.d(1, 160, now() - interval '20 minutes', now(), pg_temp.vac('sin_ingreso', now() - interval '10 minutes'))) like 'El vacío se comprueba al terminar%' and pg_temp.huella() = :'h1', 'vacío sin comprobar, con harina entrando o antes de terminar: no se registra nada');
select factor_capacidad as f0 from public.lineas_planta where id = (select lin from l616) \gset
select public.confirmar_envasado_silo(pg_temp.d(1, 150, now() - interval '20 minutes', now(), pg_temp.vac('sin_ingreso'))) as r3 \gset
select pg_temp.verificar(pg_temp.saldos('A') = '0/9500/4000/0' and (select comprobacion ->> 'metodo' = 'visual' and comprobacion ->> 'flujo' = 'sin_ingreso' and comprobacion ? 'jefe_id' and diferencia_kg = -500 from public.cierres_lote_silo where id = (:'r3'::jsonb -> 'cierre' ->> 'cierre_id')::uuid),
  'vacío comprobado: cierra el lote con la diferencia a la vista, quién lo comprobó, cuándo y cómo');
select pg_temp.verificar((select factor_capacidad = :f0 from public.lineas_planta where id = (select lin from l616)) and not exists (select 1 from public.historial_factores where linea_id = (select lin from l616) and estado = 'aplicado'), 'el factor de producción en uso no cambia con el vaciado');

-- 5 · Anulado: libera la hora y devuelve los kilos (caso 24).
select public.anular_envasado_silo((:'r2'::jsonb ->> 'id')::uuid, 'Se contó dos veces') \g /dev/null
select pg_temp.verificar(pg_temp.saldos('A') = '0/10000/4000/0' and pg_temp.err(pg_temp.d(3, 5, now() - interval '58 minutes', now() - interval '45 minutes')) is null and pg_temp.saldos('A') = '0/10000/3750/0', 'caso 24: el envasado anulado devuelve los kilos y ya no ocupa ese horario');
update public.lotes_producidos set estado = 'retenido' where silo_id = pg_temp.silo('A', 3);
select public.confirmar_envasado_silo(pg_temp.d(3, 5, now() - interval '44 minutes', now() - interval '41 minutes')) ->> 'estado' as er \gset
-- 6 · Producto sin análisis: envasar no libera nada (caso 26).
select pg_temp.verificar(:'er' = 'ok' and (select bool_and(l.estado in ('en_analisis', 'retenido')) and bool_or(l.estado = 'retenido') from public.lotes_producidos l join public.movimientos_lote m on m.lote_id = l.id join public.envasados_silo v on v.id = m.envasado_silo_id where v.linea_id = (select lin from l616) and l.presentacion = 'saco_50'), 'caso 26: lo envasado queda en análisis, y retenido si sale de un lote retenido; nunca liberado');
rollback;
