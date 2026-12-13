-- Turnos de planta · E3a: harina integral estimada por horas de extrusora (solo se muestra; no mueve el stock).
--
-- Plan v3 aprobado por Ronald (2026-12-12) y diseño D3; decisión del 13-dic: la materia prima de la harina se
-- estima por receta (no se pesa en báscula).
--  * Línea con registro_produccion = 'estimado' (Harina integral): la producción del turno se estima con las horas
--    de marcha de cada extrusora (equipo activo de la línea con capacidad kg/h) × su capacidad × el factor de ajuste
--    de la línea. Horas de marcha = horario del turno − paradas de esa extrusora − paradas de toda la línea.
--  * Materia prima por receta = (producción estimada − aditivos pesados) ÷ rendimiento teórico del producto de la línea
--    (Catálogos → Planta, kg por tonelada). Se reparte primero al HIS-EXT (silos de los motivos HIS-EXT) hasta su saldo
--    de hoy, y el resto es soya.
--  * Proporción de aditivos de la receta (%): sirve de control frente a lo pesado.
--  * E3a solo calcula y muestra; E3b descontará la materia prima y cargará los silos de producto.
--
-- Reversible: revertir/20271211000100_harina_estimado_e3a.sql.

alter table public.lineas_planta
  add column registro_produccion text not null default 'pesado' check (registro_produccion in ('pesado', 'estimado')),
  add column factor_capacidad numeric(4, 2) not null default 1.00 check (factor_capacidad between 0.50 and 1.50),
  add column aditivos_receta_pct numeric(5, 2) check (aditivos_receta_pct is null or aditivos_receta_pct between 0 and 50);
comment on column public.lineas_planta.registro_produccion is
  'E3a: pesado = el turno registra lo que entra y sale; estimado = la producción se estima por horas de extrusora (harina integral).';
comment on column public.lineas_planta.factor_capacidad is 'E3a: factor de ajuste de la capacidad (1,00 = capacidad nominal); lo propone el corte quincenal (E4).';
comment on column public.lineas_planta.aditivos_receta_pct is 'E3a: proporción de aditivos de la receta, en % de la producción (control frente a lo pesado).';

update public.lineas_planta set registro_produccion = 'estimado' where codigo = 'harina';

-- ---------------------------------------------------------------------------
-- Estimado del turno
-- ---------------------------------------------------------------------------
create or replace function public.estimado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz;
  v_fin timestamptz;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso para ver el turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  v_fin := public.fin_turno_planta(t);
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
           at time zone 'America/La_Paz';
  if t.estado = 'abierto' and now() < v_fin then v_fin := greatest(now(), v_ini); end if;
  v_turno_h := round(greatest(0, extract(epoch from v_fin - v_ini) / 3600)::numeric, 2);

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), ex as (
    select q.id, q.nombre, q.capacidad_kg_h as cap,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
     where q.linea_id = l.id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', ex.id, 'nombre', ex.nombre, 'capacidad_kg_h', ex.cap, 'turno_h', v_turno_h, 'paradas_min', ex.paradas_min,
           'marcha_h', round(greatest(0, v_turno_h - ex.paradas_min / 60.0), 2),
           'kg', round(greatest(0, v_turno_h - ex.paradas_min / 60.0) * ex.cap * l.factor_capacidad, 1))
         order by ex.nombre), '[]')
    into v_ext from ex;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', v_ini, 'hasta', v_fin, 'turno_h', v_turno_h,
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'total_kg', round(v_total, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $$;

-- ---------------------------------------------------------------------------
-- Guardar el modo, el factor y la receta de una línea (producción o el administrador).
-- ---------------------------------------------------------------------------
create or replace function public.guardar_estimado_linea(p_linea uuid, p_registro text, p_factor numeric, p_aditivos_pct numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la estimación de la línea.' using errcode = '42501';
  end if;
  if p_registro not in ('pesado', 'estimado') then raise exception 'Elija cómo se registra la producción.'; end if;
  if p_factor is null or p_factor < 0.5 or p_factor > 1.5 then raise exception 'El factor de ajuste va de 0,50 a 1,50.'; end if;
  if p_aditivos_pct is not null and (p_aditivos_pct < 0 or p_aditivos_pct > 50) then
    raise exception 'La proporción de aditivos va de 0 a 50 %%.';
  end if;
  update public.lineas_planta
     set registro_produccion = p_registro, factor_capacidad = round(p_factor, 2), aditivos_receta_pct = round(p_aditivos_pct, 2)
   where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;

revoke execute on function public.estimado_turno(uuid), public.guardar_estimado_linea(uuid, text, numeric, numeric) from public, anon;
grant execute on function public.estimado_turno(uuid), public.guardar_estimado_linea(uuid, text, numeric, numeric) to authenticated;
