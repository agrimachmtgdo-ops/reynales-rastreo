-- Control de producción · T2c: paradas con hora y OEE (hallazgos 17, 29 y 30; plan T2 aprobado 2026-12-04).
--  * Cada parada lleva hora de inicio, de fin (puede quedar abierta) y tipo: planificada, no planificada o externa.
--    No puede empezar antes de abrir el turno, ni pasar del cierre o de ahora, ni cruzarse con otra parada.
--  * Al cerrar el turno, una parada abierta se termina a la hora del cierre.
--  * Capacidad de envasado por línea (kg/h) para el desempeño.
--  * OEE = disponibilidad × desempeño × calidad, por turno, día y semana (balance del turno y balance oficial).
--  * La tolerancia por etapa deja de mostrarse (la columna queda hasta que el panel nuevo esté publicado).
-- Reversión: supabase/revertir/20270429000100_paradas_oee_t2c.sql

-- ---------------------------------------------------------------------------
-- Columnas
-- ---------------------------------------------------------------------------
alter table public.eventos_turno
  add column parada_inicio timestamptz,
  add column parada_fin timestamptz,
  add column parada_tipo text check (parada_tipo is null or parada_tipo in ('planificada', 'no_planificada', 'externa'));
comment on column public.eventos_turno.parada_inicio is 'T2c: hora de inicio de la parada.';
comment on column public.eventos_turno.parada_fin is 'T2c: hora de fin; vacía mientras la línea sigue parada.';
comment on column public.eventos_turno.parada_tipo is 'T2c: planificada (no resta disponibilidad), no planificada o externa (luz, agua, materia prima).';

-- Las paradas ya registradas solo tienen minutos: quedan como no planificadas.
update public.eventos_turno set parada_tipo = 'no_planificada' where tipo = 'parada';

alter table public.eventos_turno drop constraint eventos_turno_parada;
alter table public.eventos_turno add constraint eventos_turno_parada
  check (tipo <> 'parada' or (motivo_id is not null and parada_tipo is not null and (minutos is not null or parada_inicio is not null)));
alter table public.eventos_turno add constraint eventos_turno_parada_horas
  check ((tipo = 'parada' or (parada_inicio is null and parada_fin is null and parada_tipo is null))
         and (parada_fin is null or (parada_inicio is not null and parada_fin > parada_inicio)));
alter table public.eventos_turno drop constraint eventos_turno_minutos_check;
alter table public.eventos_turno add constraint eventos_turno_minutos_check check (minutos is null or minutos between 1 and 720);

-- Una sola parada abierta por turno.
create unique index eventos_turno_parada_abierta on public.eventos_turno (turno_id)
  where tipo = 'parada' and parada_inicio is not null and parada_fin is null and anulado_en is null;

alter table public.lineas_planta
  add column capacidad_kg_h numeric(10, 1) check (capacidad_kg_h is null or capacidad_kg_h between 1 and 1000000);
comment on column public.lineas_planta.capacidad_kg_h is 'T2c: capacidad de envasado de producto terminado (kg/h) para el desempeño del OEE.';

comment on column public.etapas_planta.tolerancia_pct is 'Sin uso desde T1a (la tolerancia es por línea); se quita en una migración posterior.';

-- ---------------------------------------------------------------------------
-- Horas de la parada
-- ---------------------------------------------------------------------------
-- «09:15» → la hora de La Paz dentro del turno (un turno de noche pasa al día siguiente).
create or replace function public.hora_en_turno(t public.turnos_planta, p_hora text)
returns timestamptz language plpgsql stable
set search_path = public as $$
declare
  v_h integer; v_m integer; v timestamptz;
begin
  if p_hora is null or btrim(p_hora) !~ '^[0-9]{1,2}:[0-9]{2}$' then raise exception 'Escriba la hora como 09:15.'; end if;
  v_h := split_part(btrim(p_hora), ':', 1)::integer;
  v_m := split_part(btrim(p_hora), ':', 2)::integer;
  if v_h > 23 or v_m > 59 then raise exception 'La hora % no existe.', p_hora; end if;
  v := (((t.abierto_en at time zone 'America/La_Paz')::date + make_time(v_h, v_m, 0)) at time zone 'America/La_Paz');
  if v < t.abierto_en - interval '1 hour' then v := v + interval '1 day'; end if;
  return v;
end $$;
revoke execute on function public.hora_en_turno(public.turnos_planta, text) from public, anon, authenticated;

create or replace function public.validar_parada(t public.turnos_planta, p_excluir uuid, p_ini timestamptz, p_fin timestamptz)
returns void language plpgsql stable
set search_path = public as $$
declare
  v_tope timestamptz := case when t.estado = 'abierto' then now() else t.cerrado_en end;
  o record;
  hm constant text := 'HH24:MI';
begin
  if p_ini < date_trunc('minute', t.abierto_en) then
    raise exception 'La parada no puede empezar antes de que se abriera el turno (%).', to_char(t.abierto_en at time zone 'America/La_Paz', hm);
  end if;
  if p_ini > v_tope + interval '1 minute' then
    raise exception '%', case when t.estado = 'abierto' then 'La hora de inicio es después de ahora: revísela.'
                              else format('La hora de inicio es después del cierre del turno (%s).', to_char(t.cerrado_en at time zone 'America/La_Paz', hm)) end;
  end if;
  if t.estado <> 'abierto' and p_fin is null then
    raise exception 'El turno ya está cerrado: escriba también la hora de fin.';
  end if;
  if p_fin is not null then
    if p_fin <= p_ini then raise exception 'La hora de fin debe ser después de la de inicio.'; end if;
    if p_fin > v_tope + interval '1 minute' then
      raise exception '%', case when t.estado = 'abierto' then 'La hora de fin es después de ahora: si la línea sigue parada, deje el fin vacío.'
                                else format('La hora de fin es después del cierre del turno (%s).', to_char(t.cerrado_en at time zone 'America/La_Paz', hm)) end;
    end if;
    if p_fin - p_ini > interval '12 hours' then raise exception 'Una parada va hasta 12 horas.'; end if;
  end if;
  select e.parada_inicio, e.parada_fin, m.nombre into o
    from public.eventos_turno e left join public.motivos_planta m on m.id = e.motivo_id
   where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null and e.parada_inicio is not null
     and e.id is distinct from p_excluir
     and tstzrange(e.parada_inicio, coalesce(e.parada_fin, 'infinity')) && tstzrange(p_ini, coalesce(p_fin, 'infinity'))
   order by e.parada_inicio limit 1;
  if found then
    raise exception 'Se cruza con la parada «%» de % a %.', o.nombre, to_char(o.parada_inicio at time zone 'America/La_Paz', hm),
      coalesce(to_char(o.parada_fin at time zone 'America/La_Paz', hm), 'ahora (sigue abierta)');
  end if;
end $$;
revoke execute on function public.validar_parada(public.turnos_planta, uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- Terminar una parada abierta (hora escrita o ahora).
create or replace function public.terminar_parada(p_evento uuid, p_fin text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  v_fin timestamptz;
  v_min integer;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null or e.tipo <> 'parada' then raise exception 'La parada no existe.'; end if;
  if e.anulado_en is not null then raise exception 'La parada está anulada.'; end if;
  if e.parada_inicio is null or e.parada_fin is not null then raise exception 'La parada ya está terminada.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  v_fin := case when nullif(btrim(coalesce(p_fin, '')), '') is null then date_trunc('minute', now()) else public.hora_en_turno(t, p_fin) end;
  if v_fin <= e.parada_inicio and nullif(btrim(coalesce(p_fin, '')), '') is null then v_fin := e.parada_inicio + interval '1 minute'; end if;
  perform public.validar_parada(t, e.id, e.parada_inicio, v_fin);
  v_min := greatest(1, round(extract(epoch from v_fin - e.parada_inicio) / 60))::integer;
  update public.eventos_turno set parada_fin = v_fin, minutos = v_min where id = e.id;
  return jsonb_build_object('estado', 'ok', 'minutos', v_min);
end $$;
revoke execute on function public.terminar_parada(uuid, text) from public, anon;
grant execute on function public.terminar_parada(uuid, text) to authenticated;

-- Al cerrar el turno, la parada que siguiera abierta termina a la hora del cierre.
create or replace function public.cerrar_paradas_abiertas()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  update public.eventos_turno
     set parada_fin = greatest(parada_inicio + interval '1 minute', new.cerrado_en),
         minutos = least(720, greatest(1, round(extract(epoch from greatest(parada_inicio + interval '1 minute', new.cerrado_en) - parada_inicio) / 60)))::integer
   where turno_id = new.id and tipo = 'parada' and parada_inicio is not null and parada_fin is null and anulado_en is null;
  return new;
end $$;
revoke execute on function public.cerrar_paradas_abiertas() from public, anon, authenticated;
create trigger turnos_planta_cerrar_paradas
  after update of estado on public.turnos_planta
  for each row when (old.estado = 'abierto' and new.estado <> 'abierto' and new.cerrado_en is not null)
  execute function public.cerrar_paradas_abiertas();

-- ---------------------------------------------------------------------------
-- Capacidad de la línea
-- ---------------------------------------------------------------------------
create or replace function public.guardar_capacidad_linea(p_linea uuid, p_kg_h numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la capacidad de la línea.' using errcode = '42501';
  end if;
  if p_kg_h is not null and p_kg_h not between 1 and 1000000 then raise exception 'La capacidad va de 1 a 1.000.000 kg/h.'; end if;
  update public.lineas_planta set capacidad_kg_h = round(p_kg_h, 1) where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;
revoke execute on function public.guardar_capacidad_linea(uuid, numeric) from public, anon;
grant execute on function public.guardar_capacidad_linea(uuid, numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- OEE de un grupo de turnos (uno, un día o una semana)
-- ---------------------------------------------------------------------------
-- Tiempo planificado = turno real (apertura → cierre, o ahora) menos paradas planificadas.
-- Disponibilidad = en marcha ÷ planificado (no planificadas y externas restan).
-- Desempeño = kg envasados ÷ (capacidad de la línea × horas en marcha). Sin capacidad, no hay desempeño ni OEE.
-- Calidad = kg envasados ÷ (kg envasados + mermas a descarte o reproceso).
create or replace function public.oee_turnos(p_turnos uuid[])
returns jsonb language sql stable security definer
set search_path = public as $$
  with tt as (
    select t.id, t.estado, t.abierto_en, coalesce(t.cerrado_en, now()) as fin, l.capacidad_kg_h as cap
      from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
     where t.id = any (coalesce(p_turnos, '{}'))
  ), par as (
    select tt.id,
           coalesce(e.parada_tipo, 'no_planificada') as ptipo,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, tt.fin), tt.fin) - greatest(e.parada_inicio, tt.abierto_en)) / 60) end as min,
           (e.parada_inicio is not null and e.parada_fin is null) as abierta
      from tt join public.eventos_turno e on e.turno_id = tt.id and e.tipo = 'parada' and e.anulado_en is null
  ), por_turno as (
    select tt.id, tt.cap,
           greatest(0, extract(epoch from tt.fin - tt.abierto_en) / 60) as real_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'planificada'), 0) as plan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'no_planificada'), 0) as noplan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'externa'), 0) as ext_min,
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and tipo = 'envasado' and anulado_en is null), 0) as env_kg,
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and tipo = 'merma' and anulado_en is null
                                                         and destino in ('descarte', 'reproceso')), 0) as nc_kg
      from tt
  ), calc as (
    select *, greatest(0, real_min - plan_min) as planif_min,
           greatest(0, real_min - plan_min - noplan_min - ext_min) as marcha_min
      from por_turno
  ), tot as (
    select count(*) as n, sum(real_min) as real_min, sum(plan_min) as plan_min, sum(noplan_min) as noplan_min, sum(ext_min) as ext_min,
           sum(planif_min) as planif_min, sum(marcha_min) as marcha_min, sum(env_kg) as env_kg, sum(nc_kg) as nc_kg,
           sum(cap * marcha_min / 60) as posible_kg, bool_and(cap is not null) as con_cap,
           case when count(distinct cap) = 1 then max(cap) end as cap
      from calc
  ), r as (
    select tot.*,
           case when planif_min > 0 then marcha_min / planif_min end as disp,
           case when con_cap and posible_kg > 0 then env_kg / posible_kg end as desemp,
           case when env_kg + nc_kg > 0 then env_kg / (env_kg + nc_kg) end as cal
      from tot
  )
  select case when r.n = 0 then null else jsonb_build_object(
    'turnos', r.n,
    'en_curso', exists (select 1 from tt where tt.estado = 'abierto'),
    'parada_abierta', exists (select 1 from par where par.abierta),
    'real_min', round(r.real_min), 'planificada_min', round(r.plan_min), 'no_planificada_min', round(r.noplan_min),
    'externa_min', round(r.ext_min), 'planificado_min', round(r.planif_min), 'marcha_min', round(r.marcha_min),
    'envasado_kg', round(r.env_kg, 1), 'no_conforme_kg', round(r.nc_kg, 1),
    'capacidad_kg_h', r.cap, 'con_capacidad', r.con_cap, 'posible_kg', case when r.con_cap then round(r.posible_kg) end,
    'disponibilidad_pct', round(r.disp * 100, 1), 'desempeno_pct', round(r.desemp * 100, 1), 'calidad_pct', round(r.cal * 100, 1),
    'oee', round(r.disp * r.desemp * r.cal * 100, 1)) end
    from r
$$;
revoke execute on function public.oee_turnos(uuid[]) from public, anon, authenticated;

-- Balance del turno con su OEE (resto igual que T1a).
create or replace function public.balance_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return public.calcular_balance_planta(t.linea_id, array[t.id], 'turno')
         || jsonb_build_object('oee', public.oee_turnos(array[t.id]));
end $$;

-- Balance del día (parte diario) con el OEE de cada línea (resto igual que T1a).
create or replace function public.balance_dia(p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(public.calcular_balance_planta(q.linea_id, q.turnos, 'dia') || jsonb_build_object('oee', public.oee_turnos(q.turnos)) order by q.orden), '[]')
            from (select t.linea_id, min(l.orden) as orden, array_agg(t.id) as turnos
                    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
                   where t.fecha = p_fecha
                   group by t.linea_id) q);
end $$;


-- Paradas de un turno para la pantalla de registro (las ve quien lee planta).
create or replace function public.paradas_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', e.id, 'motivo', m.nombre, 'equipo', q.nombre, 'tipo', coalesce(e.parada_tipo, 'no_planificada'),
             'inicio', e.parada_inicio, 'fin', e.parada_fin, 'minutos', e.minutos, 'nota', e.nota)
           order by coalesce(e.parada_inicio, e.registrado_en))
      from public.eventos_turno e
      left join public.motivos_planta m on m.id = e.motivo_id
      left join public.equipos_planta q on q.id = e.equipo_id
     where e.turno_id = p_turno and e.tipo = 'parada' and e.anulado_en is null), '[]');
end $$;
revoke execute on function public.paradas_turno(uuid) from public, anon;
grant execute on function public.paradas_turno(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Registrar evento: parada con hora (resto igual que T1a)
-- ---------------------------------------------------------------------------
create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text; v_destino text;
  v_previo uuid;
  v_ptipo text; v_ini timestamptz; v_fin timestamptz;
  v_id uuid;
  v_silo_codigo text;
  v_disponible numeric;
  v_falta numeric;
  v_sale numeric;
  v_detalle jsonb := '[]';
  l record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_tipo := p_evento ->> 'tipo';
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_etapa := nullif(p_evento ->> 'etapa_id', '')::uuid;
    v_equipo := nullif(p_evento ->> 'equipo_id', '')::uuid;
    v_motivo := nullif(p_evento ->> 'motivo_id', '')::uuid;
    v_minutos := nullif(p_evento ->> 'minutos', '')::numeric::integer;
    v_valor := round(nullif(p_evento ->> 'valor', '')::numeric, 1);
    v_estimada := coalesce(nullif(p_evento ->> 'estimada', '')::boolean, false);
    v_nota := nullif(btrim(coalesce(p_evento ->> 'nota', '')), '');
    v_destino := nullif(p_evento ->> 'destino', '');
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;

  -- Envío repetido desde la tableta (también dos envíos al mismo tiempo): no se registra dos veces.
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;

  if v_tipo = 'consumo' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que salen del silo.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
    if v_clase is null or v_clase not in ('materia_prima', 'aditivo', 'subproducto') then
      raise exception 'Indique si es soya, aditivo o subproducto.';
    end if;
    select codigo into v_silo_codigo from public.silos where id = v_silo and activo;
    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;

    if v_lote is not null then
      -- Lote elegido a mano.
      select * into l from public.lotes_producidos where id = v_lote and silo_id = v_silo for update;
      if l.id is null or l.clase <> v_clase then raise exception 'Ese lote no está en el silo %.', v_silo_codigo; end if;
      if l.estado <> 'liberado' then
        raise exception 'El lote % no está liberado (%): no se consume.', l.codigo,
          case l.estado when 'en_analisis' then 'en cuarentena' when 'rechazado' then 'rechazado' else l.estado end;
      end if;
      if l.saldo_kg < v_kg then
        raise exception 'El lote % tiene % kg: no alcanza para % kg.', l.codigo, replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    else
      -- Se bloquean los lotes antes de sumar: dos consumos a la vez no sacan más de lo que hay.
      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0
               order by id for update) q;
      if v_disponible < v_kg then
        raise exception 'El silo % tiene % kg disponibles para consumir; no alcanza para % kg.', v_silo_codigo, replace(to_char(v_disponible, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    end if;

    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, clase, nota)
    values (t.id, v_uid, 'consumo', v_kg, v_silo, v_lote, v_clase, v_nota)
    returning id into v_id;

    -- El más antiguo primero (o solo el elegido).
    v_falta := v_kg;
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where (v_lote is not null and id = v_lote)
                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_id, 'Consumo turno ' || t.fecha);
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo_codigo, replace(to_char(v_falta, 'FM999,999,990'), ',', '.');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;

  elsif v_tipo = 'merma' then
    if v_kg is null or v_kg <= 0 or v_kg > 50000 then raise exception 'Escriba los kg de la merma (hasta 50.000).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'merma' and activo) then
      raise exception 'Elija el motivo de la merma.';
    end if;
    -- T1a: a dónde va la merma. Sin destino (envío de una versión anterior) se toma el del motivo.
    if v_destino is not null and v_destino not in ('descarte', 'alimento_animal', 'reproceso', 'harina') then
      raise exception 'Elija a dónde va la merma: descarte, alimento animal o reproceso.';
    end if;
    v_destino := coalesce(v_destino, (select destino from public.motivos_planta where id = v_motivo), 'descarte');
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota, destino)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota, v_destino)
    returning id into v_id;

  elsif v_tipo = 'parada' then
    -- T2c: hora de inicio y de fin (el fin puede quedar vacío: la línea sigue parada) y tipo.
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    v_ptipo := coalesce(nullif(p_evento ->> 'parada_tipo', ''), 'no_planificada');
    if v_ptipo not in ('planificada', 'no_planificada', 'externa') then raise exception 'Elija el tipo de parada.'; end if;
    if nullif(p_evento ->> 'inicio', '') is not null then
      v_ini := public.hora_en_turno(t, p_evento ->> 'inicio');
      if nullif(p_evento ->> 'fin', '') is not null then v_fin := public.hora_en_turno(t, p_evento ->> 'fin'); end if;
    else
      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
      if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
      if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
      v_fin := date_trunc('minute', least(now(), coalesce(t.cerrado_en, now())));
      v_ini := greatest(v_fin - v_minutos * interval '1 minute', date_trunc('minute', t.abierto_en));
    end if;
    perform public.validar_parada(t, null, v_ini, v_fin);
    v_minutos := case when v_fin is not null then round(extract(epoch from v_fin - v_ini) / 60)::integer end;
    if v_fin is not null and v_minutos < 10 then
      raise exception 'Se registran paradas de 10 minutos o más (esta dura % min).', v_minutos;
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin, parada_tipo)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota, v_ini, v_fin, v_ptipo)
    returning id into v_id;

  elsif v_tipo = 'humedad' then
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Elija la etapa donde midió la humedad.';
    end if;
    if v_valor is null or v_valor < 2 or v_valor > 30 then raise exception 'La humedad va de 2 a 30 %%.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, nota)
    values (t.id, v_uid, 'humedad', v_etapa, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'energia' then
    if not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and medidor_energia) then
      raise exception 'Elija un equipo de esta línea con medidor de energía.';
    end if;
    if v_valor is null or v_valor < 0 then raise exception 'Escriba la lectura del medidor.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, valor, nota)
    values (t.id, v_uid, 'energia', v_equipo, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'nota' then
    if v_nota is null or length(v_nota) < 2 then raise exception 'Escriba la nota.'; end if;
    if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, nota)
    values (t.id, v_uid, 'nota', v_nota)
    returning id into v_id;

  else
    raise exception 'Tipo de evento no válido.';
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id);
end $$;

-- ---------------------------------------------------------------------------
-- Balance oficial con OEE y kWh/t por día (resto igual que T1b)
-- ---------------------------------------------------------------------------
create or replace function public.balance_oficial(p_linea uuid, p_fecha date, p_periodo text default 'dia')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_turnos uuid[];
  v_lunes date;
  v_dia date;
  v_dias jsonb := '[]';
  v_incl uuid[] := '{}';
  v_excl jsonb := '[]';
  b jsonb;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then raise exception 'La línea no existe.'; end if;

  if p_periodo = 'semana' then
    -- Semana de lunes a domingo. Un día que no se puede calcular queda fuera de la cifra de la semana.
    v_lunes := p_fecha - (extract(isodow from p_fecha)::integer - 1);
    for v_dia in select generate_series(v_lunes, v_lunes + 6, interval '1 day')::date loop
      select array_agg(id order by abierto_en) into v_turnos
        from public.turnos_planta where linea_id = p_linea and fecha = v_dia;
      if v_turnos is null then
        v_dias := v_dias || jsonb_build_object('fecha', v_dia, 'turnos', 0);
        continue;
      end if;
      b := public.calcular_balance_planta(p_linea, v_turnos, 'dia');
      v_dias := v_dias || jsonb_build_object(
        'fecha', v_dia, 'turnos', cardinality(v_turnos),
        'por_aprobar', (select count(*) from public.turnos_planta where id = any (v_turnos) and estado <> 'aprobado'),
        'semaforo', b ->> 'semaforo', 'tolerancia_pct', b -> 'tolerancia_pct',
        'kwh_t', (b ->> 'kwh_t')::numeric, 'oee', public.oee_turnos(v_turnos),
        'diferencia_pct', coalesce(b ->> 'diferencia_ms_pct', b ->> 'diferencia_pct')::numeric,
        'aviso', (select a ->> 'texto' from jsonb_array_elements(b -> 'avisos') a
                   where a ->> 'tipo' in ('error_datos', 'sin_consumo', 'sin_humedad', 'sin_humedad_salida') limit 1));
      if b ->> 'semaforo' in ('verde', 'amarillo', 'rojo') then
        v_incl := v_incl || v_turnos;
      else
        v_excl := v_excl || to_jsonb(v_dia);
      end if;
    end loop;
    return jsonb_build_object('periodo', 'semana', 'linea_id', l.id, 'linea', l.nombre, 'desde', v_lunes, 'hasta', v_lunes + 6,
      'dias', v_dias, 'excluidos', v_excl,
      'oee', public.oee_turnos((select array_agg(id) from public.turnos_planta where linea_id = p_linea and fecha between v_lunes and v_lunes + 6)),
      'balance', case when cardinality(v_incl) > 0 then public.calcular_balance_planta(p_linea, v_incl, 'semana') end);
  end if;

  select array_agg(id order by abierto_en) into v_turnos
    from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;
  return jsonb_build_object('periodo', 'dia', 'linea_id', l.id, 'linea', l.nombre, 'fecha', p_fecha,
    'balance', case when v_turnos is not null then public.calcular_balance_planta(p_linea, v_turnos, 'dia') end,
    'oee', case when v_turnos is not null then public.oee_turnos(v_turnos) end,
    'turnos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'nombre', tp.nombre, 'hora_inicio', tp.hora_inicio, 'hora_fin', tp.hora_fin, 'estado', t.estado,
               'registro', ua.nombre, 'aprobo', ub.nombre,
               'entradas_kg', (x.b -> 'entradas' ->> 'total_kg')::numeric,
               'descarte_kg', (x.b -> 'merma_destino' ->> 'descarte_kg')::numeric,
               'recuperado_kg', (x.b -> 'merma_destino' ->> 'recuperado_kg')::numeric,
               'envasado_kg', (x.b ->> 'envasado_kg')::numeric,
               'semaforo', x.b ->> 'semaforo',
               'oee', (public.oee_turnos(array[t.id]) ->> 'oee')::numeric,
               'diferencia_pct', coalesce(x.b ->> 'diferencia_ms_pct', x.b ->> 'diferencia_pct')::numeric)
             order by t.abierto_en)
        from public.turnos_planta t
        join public.turnos_plantilla tp on tp.id = t.turno_id
        left join public.usuarios ua on ua.id = t.abierto_por
        left join public.usuarios ub on ub.id = t.aprobado_por
        cross join lateral (select public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') as b) x
       where t.id = any (v_turnos)), '[]'));
end $$;

