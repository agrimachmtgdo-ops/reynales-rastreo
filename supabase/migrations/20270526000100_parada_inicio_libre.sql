-- Control de producción · Parada con hora de inicio libre (pedido de Ronald, 2026-12-05).
-- Las paradas se anotan al terminar el turno, y a veces el turno se abre en el sistema
-- después de que empezó de verdad. Antes, una hora anterior a la apertura se tomaba como
-- «mañana» y salía «La hora de inicio es después de ahora».
-- Ahora: la hora escrita es la última vez que ese reloj marcó esa hora hasta ahora (o hasta
-- el cierre del turno). Se quita el límite «no antes de abrir el turno». Siguen: no en el
-- futuro, fin después del inicio, hasta 12 horas, sin cruzarse con otra parada.
-- El OEE cuenta el turno desde la apertura o desde la parada más temprana, lo que sea antes.

create or replace function public.hora_en_turno(t public.turnos_planta, p_hora text)
returns timestamptz language plpgsql stable
set search_path = public as $$
declare
  v_h integer; v_m integer; v timestamptz;
  v_tope timestamptz := date_trunc('minute', case when t.estado = 'abierto' then now() else coalesce(t.cerrado_en, now()) end);
begin
  if p_hora is null or btrim(p_hora) !~ '^[0-9]{1,2}:[0-9]{2}$' then raise exception 'Escriba la hora como 09:15.'; end if;
  v_h := split_part(btrim(p_hora), ':', 1)::integer;
  v_m := split_part(btrim(p_hora), ':', 2)::integer;
  if v_h > 23 or v_m > 59 then raise exception 'La hora % no existe.', p_hora; end if;
  v := (((v_tope at time zone 'America/La_Paz')::date + make_time(v_h, v_m, 0)) at time zone 'America/La_Paz');
  if v > v_tope + interval '1 minute' then
    -- Una hora apenas por delante de ahora es un error de tipeo, no «ayer».
    if v <= v_tope + interval '2 hours' then
      raise exception '%', case when t.estado = 'abierto' then format('La hora %s es después de ahora: revísela.', btrim(p_hora))
                                else format('La hora %s es después del cierre del turno (%s).', btrim(p_hora), to_char(t.cerrado_en at time zone 'America/La_Paz', 'HH24:MI')) end;
    end if;
    v := v - interval '1 day';
  end if;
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
  if p_ini > v_tope + interval '1 minute' then
    raise exception '%', case when t.estado = 'abierto' then 'La hora de inicio es después de ahora: revísela.'
                              else format('La hora de inicio es después del cierre del turno (%s).', to_char(t.cerrado_en at time zone 'America/La_Paz', hm)) end;
  end if;
  if t.estado <> 'abierto' and p_fin is null then
    raise exception 'El turno ya está cerrado: escriba también la hora de fin.';
  end if;
  if p_fin is not null then
    if p_fin <= p_ini then
      if p_fin + interval '1 day' > v_tope + interval '1 minute' then
        raise exception '%', case when t.estado = 'abierto' then 'La hora de fin es después de ahora: si la línea sigue parada, deje el fin vacío.'
                                  else format('La hora de fin es después del cierre del turno (%s).', to_char(t.cerrado_en at time zone 'America/La_Paz', hm)) end;
      end if;
      raise exception 'La hora de fin debe ser después de la de inicio.';
    end if;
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

-- OEE: el tiempo real del turno empieza en la apertura o en la parada más temprana.
create or replace function public.oee_turnos(p_turnos uuid[])
returns jsonb language sql stable security definer
set search_path = public as $$
  with tt as (
    select t.id, t.estado,
           least(t.abierto_en, coalesce((select min(e.parada_inicio) from public.eventos_turno e
                                         where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null), t.abierto_en)) as abierto_en,
           coalesce(t.cerrado_en, now()) as fin, l.capacidad_kg_h as cap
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


