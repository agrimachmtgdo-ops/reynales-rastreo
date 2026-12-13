-- Harina integral · horas por horómetro, energía por potencia, aditivos pesados y envasado desde silo
-- (plan «Flujo de registro de la harina integral», aprobado por Ronald el 13-dic-2026, diseño Subframe H1–H3).
--  1 · Horómetro: equipos_planta.horometro; al cerrar el turno se escribe la lectura de cada extrusora con horómetro
--      (la de apertura sale del cierre anterior). Con lectura, las horas de marcha salen del horómetro; sin ella,
--      del horario menos las paradas (como antes).
--  2 · Energía: equipos_planta.potencia_kw; kWh = potencia × horas de marcha × factor de carga de la planta
--      (configuracion «factor_carga_energia», se ajusta con la factura). El medidor pasa a ser opcional.
--  3 · Aditivos: se pesan y se registran en el turno; ya no se descuentan por receta (la receta queda de referencia).
--  4 · Envasado desde silo sin turno de producción: envasados_silo + envasar_desde_silo / anular_envasado_silo.
--      Sale primero el lote más antiguo del silo; cada saco lleva el lote y la fecha de producción de su día.
--  5 · Factor de la línea: mínimo 0,30 (antes 0,50), para que el corte pueda proponer factores menores.
-- Reversión: supabase/revertir/20271226000100_harina_horometro_envasado.sql

-- ---------------------------------------------------------------------------
-- 5 · Factor de la línea de 0,30 a 1,50.
-- ---------------------------------------------------------------------------
alter table public.lineas_planta drop constraint if exists lineas_planta_factor_capacidad_check;
alter table public.lineas_planta add constraint lineas_planta_factor_capacidad_check
  check (factor_capacidad >= 0.30 and factor_capacidad <= 1.50);

CREATE OR REPLACE FUNCTION public.guardar_estimado_linea(p_linea uuid, p_registro text, p_factor numeric, p_aditivos_pct numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la estimación de la línea.' using errcode = '42501';
  end if;
  if p_registro not in ('pesado', 'estimado') then raise exception 'Elija cómo se registra la producción.'; end if;
  if p_factor is null or p_factor < 0.3 or p_factor > 1.5 then raise exception 'El factor de ajuste va de 0,30 a 1,50.'; end if;
  if p_aditivos_pct is not null and (p_aditivos_pct < 0 or p_aditivos_pct > 50) then
    raise exception 'La proporción de aditivos va de 0 a 50 %%.';
  end if;
  update public.lineas_planta
     set registro_produccion = p_registro, factor_capacidad = round(p_factor, 2), aditivos_receta_pct = round(p_aditivos_pct, 2)
   where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $function$;

-- ---------------------------------------------------------------------------
-- 1 y 2 · Equipos: potencia y horómetro.
-- ---------------------------------------------------------------------------
alter table public.equipos_planta add column if not exists potencia_kw numeric;
alter table public.equipos_planta add column if not exists horometro boolean not null default false;
alter table public.equipos_planta drop constraint if exists equipos_planta_potencia_kw_check;
alter table public.equipos_planta add constraint equipos_planta_potencia_kw_check
  check (potencia_kw is null or (potencia_kw > 0 and potencia_kw <= 5000));

create table if not exists public.lecturas_horometro_turno (
  turno_id uuid not null references public.turnos_planta(id) on delete cascade,
  equipo_id uuid not null references public.equipos_planta(id),
  apertura numeric not null check (apertura >= 0),
  cierre numeric not null check (cierre >= 0),
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid(),
  primary key (turno_id, equipo_id),
  constraint lecturas_horometro_orden check (cierre >= apertura)
);
create index if not exists lecturas_horometro_equipo on public.lecturas_horometro_turno (equipo_id, registrado_en desc);
alter table public.lecturas_horometro_turno enable row level security;
drop policy if exists lecturas_horometro_turno_leer on public.lecturas_horometro_turno;
create policy lecturas_horometro_turno_leer on public.lecturas_horometro_turno for select to authenticated using (public.lee_planta());
revoke all on public.lecturas_horometro_turno from anon;
revoke insert, update, delete on public.lecturas_horometro_turno from authenticated;

-- Factor de carga de la planta (energía calculada ÷ energía de la factura).
insert into public.configuracion (clave, valor) values ('factor_carga_energia', '{"factor": 1.00}')
on conflict (clave) do nothing;

-- Horas de marcha de cada equipo activo de la línea en el turno: horómetro si se leyó; si no, horario − paradas
-- (paradas del equipo y de toda la línea). Interna: la usan el estimado y la energía.
CREATE OR REPLACE FUNCTION public.horas_equipos_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_ini timestamptz;
  v_ini_horario timestamptz;
  v_fin timestamptz;
  v_turno_h numeric;
  v_eq jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  v_fin := public.fin_turno_planta(t);
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
           at time zone 'America/La_Paz';
  v_ini_horario := v_ini;
  if t.marcha_desde is not null then v_ini := least(greatest(v_ini, t.marcha_desde), v_fin); end if;
  if t.estado = 'abierto' and now() < v_fin then v_fin := greatest(now(), v_ini); end if;
  v_turno_h := round(greatest(0, extract(epoch from v_fin - v_ini) / 3600)::numeric, 2);

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), eq as (
    select q.id, q.nombre, q.capacidad_kg_h as cap, q.potencia_kw, q.horometro, h.apertura, h.cierre,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
      left join public.lecturas_horometro_turno h on h.turno_id = t.id and h.equipo_id = q.id
     where q.linea_id = t.linea_id and q.activo
  ), calc as (
    select eq.*, round(greatest(0, v_turno_h - eq.paradas_min / 60.0), 2) as horario_h,
           case when eq.cierre is not null then round(eq.cierre - eq.apertura, 2) end as horometro_h
      from eq
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'nombre', c.nombre, 'capacidad_kg_h', c.cap, 'potencia_kw', c.potencia_kw, 'horometro', c.horometro,
           'turno_h', v_turno_h, 'paradas_min', c.paradas_min, 'horario_h', c.horario_h,
           'horometro_apertura', c.apertura, 'horometro_cierre', c.cierre, 'horometro_h', c.horometro_h,
           'fuente', case when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h, 'equipos', v_eq);
end $function$;
revoke execute on function public.horas_equipos_turno(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Lecturas del turno: el medidor de energía es opcional (dato para comparar); al cerrar se exige el horómetro
-- de cada equipo que lo tiene. p_lecturas: [{equipo_id, lectura?, horometro?, horometro_apertura?}].
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guardar_lecturas_turno(p_turno uuid, p_linea uuid, p_momento text, p_lecturas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e record;
  v numeric;
  inicio numeric;
  t public.turnos_planta;
  v_a numeric;
  v_c numeric;
  v_dur numeric;
  x jsonb;
begin
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and medidor_energia order by nombre loop
    begin
      v := (select (x2 ->> 'lectura')::numeric from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2
             where x2 ->> 'equipo_id' = e.id::text limit 1);
    exception when data_exception then
      raise exception 'La lectura del medidor de % está mal escrita (solo números).', e.nombre;
    end;
    -- Plan harina: la energía se calcula con la potencia; la lectura del medidor es opcional.
    continue when v is null;
    if v < 0 then
      raise exception 'La lectura de % no puede ser negativa.', e.nombre;
    end if;
    if p_momento = 'cierre' then
      select lectura into inicio from public.lecturas_energia_turno where turno_id = p_turno and equipo_id = e.id and momento = 'apertura';
      if inicio is not null and v < inicio then
        raise exception 'La lectura final de % (%) es menor que la de inicio (%).', e.nombre, v, inicio;
      end if;
    end if;
    insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura)
    values (p_turno, e.id, p_momento, v)
    on conflict (turno_id, equipo_id, momento) do update set lectura = excluded.lectura;
  end loop;

  if p_momento <> 'cierre' then return; end if;
  select * into t from public.turnos_planta where id = p_turno;
  v_dur := extract(epoch from public.fin_turno_planta(t)
             - (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
               at time zone 'America/La_Paz') / 3600;
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and horometro order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    begin
      v_c := round((x ->> 'horometro')::numeric, 2);
      v_a := round((x ->> 'horometro_apertura')::numeric, 2);
    exception when data_exception then
      raise exception 'La lectura del horómetro de % está mal escrita (solo números, con coma decimal).', e.nombre;
    end;
    if v_c is null then raise exception 'Falta la lectura del horómetro de % al cerrar.', e.nombre; end if;
    if v_a is null then
      -- La lectura de apertura es la del cierre anterior de ese equipo.
      select h.cierre into v_a
        from public.lecturas_horometro_turno h join public.turnos_planta tp on tp.id = h.turno_id
       where h.equipo_id = e.id and h.turno_id <> p_turno
       order by tp.fecha desc, h.registrado_en desc limit 1;
    end if;
    if v_a is null then
      raise exception 'Escriba también la lectura del horómetro de % al abrir: es su primer turno con horómetro.', e.nombre;
    end if;
    if v_c < 0 or v_a < 0 then raise exception 'El horómetro de % no puede ser negativo.', e.nombre; end if;
    if v_c < v_a then
      raise exception 'El horómetro de % al cerrar (%) es menor que al abrir (%). Si se cambió o reinició, escriba también la lectura al abrir.',
        e.nombre, replace(v_c::text, '.', ','), replace(v_a::text, '.', ',');
    end if;
    if v_c - v_a > v_dur + 0.5 then
      raise exception 'Revise el horómetro de %: marca % h de marcha y el turno dura % h.',
        e.nombre, replace(round(v_c - v_a, 1)::text, '.', ','), replace(round(v_dur, 1)::text, '.', ',');
    end if;
    insert into public.lecturas_horometro_turno (turno_id, equipo_id, apertura, cierre)
    values (p_turno, e.id, v_a, v_c)
    on conflict (turno_id, equipo_id) do update
      set apertura = excluded.apertura, cierre = excluded.cierre, registrado_en = now(), registrado_por = auth.uid();
  end loop;
end $function$;
revoke execute on function public.guardar_lecturas_turno(uuid, uuid, text, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Energía calculada del turno. Interna (balance y costo) y pública (pantallas).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.energia_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  h jsonb;
  v_factor numeric;
  v_eq jsonb;
  v_kwh numeric;
  v_sin integer;
  v_medidor numeric;
begin
  h := public.horas_equipos_turno(p_turno);
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  select coalesce(jsonb_agg(x || jsonb_build_object('kwh', round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1))
                            order by x ->> 'nombre'), '[]'),
         sum(round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1))
    into v_eq, v_kwh
    from jsonb_array_elements(h -> 'equipos') x
   where x ->> 'potencia_kw' is not null;
  select count(*) into v_sin from jsonb_array_elements(h -> 'equipos') x where x ->> 'potencia_kw' is null;
  select sum(c.lectura - a.lectura) into v_medidor
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = p_turno and a.momento = 'apertura';
  return jsonb_build_object('turno_h', h -> 'turno_h', 'factor_carga', v_factor, 'equipos', v_eq,
                            'kwh', round(v_kwh, 1), 'equipos_sin_potencia', v_sin, 'kwh_medidor', v_medidor);
end $function$;
revoke execute on function public.energia_turno_interna(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.energia_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return public.energia_turno_interna(p_turno);
end $function$;
revoke execute on function public.energia_turno(uuid) from public, anon;
grant execute on function public.energia_turno(uuid) to authenticated;

-- Energía calculada de un período (sin el factor de carga) para proponer el factor con la factura del mes.
CREATE OR REPLACE FUNCTION public.energia_periodo(p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_factor numeric;
  v_kwh numeric;
  v_turnos integer;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción ven la energía del período.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  select count(*), sum((public.energia_turno_interna(t.id) ->> 'kwh')::numeric)
    into v_turnos, v_kwh
    from public.turnos_planta t
   where t.fecha between p_desde and p_hasta and t.estado in ('cerrado', 'aprobado');
  return jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'turnos', v_turnos, 'factor_actual', v_factor,
                            'kwh_calculado', round(v_kwh, 1),
                            'kwh_placa', case when v_factor > 0 then round(v_kwh / v_factor, 1) end);
end $function$;
revoke execute on function public.energia_periodo(date, date) from public, anon;
grant execute on function public.energia_periodo(date, date) to authenticated;

CREATE OR REPLACE FUNCTION public.fijar_factor_carga(p_factor numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción cambian el factor de carga.' using errcode = '42501';
  end if;
  if p_factor is null or p_factor < 0.1 or p_factor > 2 then raise exception 'El factor de carga va de 0,10 a 2,00.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('factor_carga_energia', jsonb_build_object('factor', round(p_factor, 2)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $function$;
revoke execute on function public.fijar_factor_carga(numeric) from public, anon;
grant execute on function public.fijar_factor_carga(numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- 1 y 3 · Estimado del turno: horas por horómetro (si se leyó) y aditivos solo pesados (la receta es referencia).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.calcular_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  h jsonb;
  v_ini_horario timestamptz;
  v_adit_receta numeric;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_base numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
  v_pct numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  -- Plan harina: horas de cada extrusora desde el horómetro (si se leyó al cerrar) o horario − paradas.
  h := public.horas_equipos_turno(t.id);
  v_turno_h := (h ->> 'turno_h')::numeric;
  v_ini_horario := (h ->> 'inicio_horario')::timestamptz;
  select coalesce(jsonb_agg(x || jsonb_build_object(
           'kg', round((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric * l.factor_capacidad, 1))
         order by x ->> 'nombre'), '[]')
    into v_ext
    from jsonb_array_elements(h -> 'equipos') x
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  -- Plan harina (Ronald, 13-dic): los aditivos varían de turno a turno: cuentan solo los pesados y registrados.
  -- La receta queda como referencia (aviso si la proporción se aleja más de 3 puntos).
  if l.aditivos_receta_pct is not null then
    v_adit_receta := round(v_total * l.aditivos_receta_pct / 100, 1);
  end if;
  v_pct := case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', h -> 'desde', 'hasta', h -> 'hasta', 'turno_h', v_turno_h,
    'inicio_horario', v_ini_horario, 'abierto_en', t.abierto_en, 'marcha_desde', t.marcha_desde,
    'abierto_tarde', t.abierto_en > v_ini_horario + interval '1 hour',
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'con_horometro', exists (select 1 from jsonb_array_elements(v_ext) x where (x ->> 'horometro')::boolean),
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', v_pct,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'aditivos_receta_kg', v_adit_receta, 'aditivos_por_receta_kg', 0,
    'aditivos_fuera_receta', l.aditivos_receta_pct is not null and v_pct is not null and abs(v_pct - l.aditivos_receta_pct) > 3,
    'silo_aditivos', (select codigo from public.silos where id = l.silo_aditivos_id),
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $function$;

-- 2 · Balance: la energía del período es la calculada.
CREATE OR REPLACE FUNCTION public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text DEFAULT 'turno'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0; v_his_ext numeric := 0; v_partido numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
  -- T1b: producto en proceso, envasado con su peso real y rendimiento en tres cifras.
  v_primero uuid; v_ultimo uuid;
  v_proc_ini numeric; v_proc_fin numeric; v_ini_reg boolean; v_fin_reg boolean; v_disp numeric;
  v_env_nom numeric := 0; v_env_est numeric := 0;
  v_teorico numeric; v_kg_t numeric; v_rend_ms numeric; v_ms_env numeric;
  -- E2 (A4): línea con producción estimada (harina): sale de la línea el llenado del silo.
  v_est boolean; v_llenado numeric := 0; v_prod numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  -- T1a: tolerancia según el periodo (el turno es informativo; día y semana, el oficial).
  v_tol := case p_periodo when 'dia' then l.tolerancia_dia_pct when 'semana' then l.tolerancia_balance_pct
                          else l.tolerancia_turno_pct end;

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- T1b: lo que había dentro de la línea al abrir el primer turno y lo que quedó al cerrar el último.
  select id into v_primero from public.turnos_planta where id = any (p_turnos) order by abierto_en, id limit 1;
  select id into v_ultimo from public.turnos_planta where id = any (p_turnos) order by abierto_en desc, id desc limit 1;
  v_proc_ini := public.en_proceso_kg(v_primero, 'apertura');
  v_proc_fin := public.en_proceso_kg(v_ultimo, 'cierre');
  v_ini_reg := v_proc_ini is not null; v_fin_reg := v_proc_fin is not null;
  v_proc_ini := coalesce(v_proc_ini, 0); v_proc_fin := coalesce(v_proc_fin, 0);
  v_disp := v_entradas + v_proc_ini - v_proc_fin;

  -- Humedad de entrada (T1a): la medida en el turno en la alimentación de la extrusora (etapa marcada
  -- «humedad de entrada»); si no se midió, la de la recepción de cada lote consumido (dato del mismo grano).
  select round(avg(e.valor), 2), count(*) into v_h_e, v_h_e_medidas
    from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
   where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_entrada;
  if v_h_e is not null then
    v_h_e_origen := 'medida';
  else
    select coalesce(sum((d ->> 'kg')::numeric), 0),
           coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
      into v_kg_h, v_ms_h
      from public.eventos_turno e
      cross join lateral jsonb_array_elements(e.detalle) d
      join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
     where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
    if v_kg_h > 0 then
      v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
      v_h_e_origen := 'recepcion';
      if v_kg_h < v_entradas - 0.5 then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
          'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
      end if;
    end if;
  end if;

  -- Mermas por grupo (M1): el reproceso vuelve a la línea y no es pérdida; HIS-EXT, grano partido y
  -- «pasa a harina» salen de la línea pero se aprovechan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('his_ext', 'partido', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'his_ext'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'partido'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_his_ext, v_partido, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  -- T1b: el envasado cuenta con su peso real (big bag de balanza; sacos corregidos con la muestra de 5).
  select coalesce(sum(kg_balance), 0), coalesce(sum(kg_balance) filter (where origen = 'nominal'), 0),
         coalesce(sum(kg_balance) filter (where origen = 'estimado'), 0)
    into v_env, v_env_nom, v_env_est
    from public.envasado_balance(p_turnos);
  v_est := l.registro_produccion = 'estimado';
  select coalesce(sum(kg), 0) into v_llenado from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'llenado' and anulado_en is null;
  -- E2 (A4): en la harina lo envasado sale del silo (puede ser de otro turno): la salida de la línea es el llenado.
  v_prod := case when v_est then v_llenado else v_env end;
  v_salidas := v_prod + v_trans;
  if v_env_nom > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'peso_nominal',
      'texto', format('%s kg envasados con peso nominal (big bags sin peso de balanza o sacos sin muestra de 5). El balance es menos confiable.', round(v_env_nom)));
  end if;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Tipos consumidos que no están marcados para esta línea (solo aviso, nunca bloquea).
  select v_avisos || coalesce(jsonb_agg(jsonb_build_object('tipo', 'tipo_no_marcado', 'producto_id', q.id, 'producto', q.nombre,
           'texto', format('%s no está marcado para la línea %s: se consumieron %s kg. Revise si fue a propósito.', q.nombre, l.nombre, round(q.kg)))
           order by q.nombre), '[]')
    into v_avisos
    from (select p.id, p.nombre, sum((d ->> 'kg')::numeric) kg
            from public.eventos_turno e
            cross join lateral jsonb_array_elements(e.detalle) d
            join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
            join public.productos p on p.id = lp.producto_id
           where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
             and public.tipo_no_marcado(p.id, p_linea)
           group by p.id, p.nombre) q;

  -- Humedad de salida (solo base seca), T1a: solo medidas del mismo turno, nunca de otro. Cada envasado
  -- o transferencia toma la última medida anterior de su turno (o la primera posterior si no hay antes),
  -- y el promedio se pondera por esos kg.
  if l.base_seca then
    select round(sum(s.kg * h.valor) / nullif(sum(s.kg) filter (where h.valor is not null), 0), 2),
           coalesce(sum(s.kg) filter (where h.valor is null), 0)
      into v_h_s, v_sin_h
      from public.eventos_turno s
      left join lateral (
        select e.valor from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
         where e.turno_id = s.turno_id and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         order by (e.registrado_en <= s.registrado_en) desc,
                  abs(extract(epoch from e.registrado_en - s.registrado_en))
         limit 1) h on true
     where s.turno_id = any (p_turnos) and s.tipo in ('envasado', 'transferencia') and s.anulado_en is null;
    select count(*), max(e.registrado_en) into v_h_s_medidas, v_h_s_cuando
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida;
    select et.nombre into v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_sin_h > 0 then
      -- Un turno envasó sin medir la humedad de salida: no se calcula (gris), no se toma la de otro turno.
      v_h_s := null;
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad_salida',
        'texto', format('%s kg salieron en un turno sin humedad de salida medida: no se puede calcular. Registre la humedad en ese turno.', round(v_sin_h)));
    elsif v_salidas = 0 then
      v_h_s := coalesce((select round(avg(e.valor), 2) from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
                          where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida), v_h_e);
    end if;
    if v_entradas > 0 and v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', 'Falta la humedad de entrada: no se puede calcular. Mídala en la alimentación de la extrusora.');
    end if;
  end if;

  -- Diferencia no explicada. T1b: sobre lo disponible = consumo + en proceso al inicio − en proceso al final.
  if v_entradas > 0 or v_proc_ini > 0 then
    if v_disp <= 0 then
      v_semaforo := 'error_datos';
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Quedó más producto en proceso (%s kg) que lo que entró y había al inicio (%s kg): revise el producto en proceso.',
                        round(v_proc_fin), round(v_entradas + v_proc_ini)));
    else
      if l.base_seca and v_h_e is not null and v_h_s is not null then
        v_ms_e := v_disp * (1 - v_h_e / 100);
        v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
        v_dif_ms := v_ms_e - v_ms_s;
        v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
        v_dif := v_dif_ms / (1 - v_h_e / 100);
        v_agua := v_disp - v_merma - v_merma_est - v_salidas - v_dif;
        v_ref := v_dif_ms_pct;
        v_ms_env := v_prod * (1 - v_h_s / 100);
        v_rend_ms := round(v_ms_env / v_ms_e * 100, 1);
      else
        v_dif := v_disp - v_merma - v_merma_est - v_salidas;
        v_ref := round(v_dif / v_disp * 100, 2);
      end if;
      v_dif_pct := round(v_dif / v_disp * 100, 2);
      v_semaforo := case
        -- T1a: salió más de lo que había (en kg): falta un consumo o hay un registro duplicado.
        when v_salidas + v_merma + v_merma_est > v_disp + 0.5 then 'error_datos'
        -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
        when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
        when abs(v_ref) <= v_tol then 'verde'
        when abs(v_ref) <= 2 * v_tol then 'amarillo'
        else 'rojo' end;
      -- E2 (A4): la harina estimada no se juzga por turno ni por día (consumo y llenado salen de la receta):
      -- la diferencia real se revisa en el corte quincenal.
      if v_est then v_semaforo := 'estimado'; end if;
      if v_semaforo = 'error_datos' then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
          'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos y en proceso (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                          round(v_salidas + v_merma + v_merma_est), round(v_disp), round(v_salidas + v_merma + v_merma_est - v_disp)));
      end if;
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

  -- T1b: kg de producto por tonelada de soya y % del teórico del producto de la línea.
  if v_est and v_semaforo is distinct from 'sin_datos' then
    v_semaforo := 'estimado';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'estimado',
      'texto', 'Harina estimada por horas de extrusora: consumo y llenado salen de la receta. La diferencia real se revisa en el corte quincenal.');
  end if;
  if v_soya > 0 then v_kg_t := round(v_prod / (v_soya / 1000), 0); end if;
  select p.rendimiento_teorico_kg_t into v_teorico from public.productos p where p.id = l.producto_id;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  -- Plan harina: energía calculada (potencia × horas de marcha × factor de carga); el medidor es opcional.
  select sum((public.energia_turno_interna(x) ->> 'kwh')::numeric) into v_kwh from unnest(p_turnos) x;

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'periodo', coalesce(p_periodo, 'turno'),
    'tolerancia_pct', v_tol,
    'tolerancias', jsonb_build_object('turno', l.tolerancia_turno_pct, 'dia', l.tolerancia_dia_pct, 'semana', l.tolerancia_balance_pct),
    'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e,
                                   'humedad_origen', v_h_e_origen, 'humedad_medidas', v_h_e_medidas),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo),
                                  'producto_id', p.id, 'producto', p.nombre,
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo', p.id, p.nombre) q),
    'por_tipo', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'producto_id', p.id, 'producto', coalesce(p.nombre, 'Sin tipo'),
                                  'kg', sum((d ->> 'kg')::numeric),
                                  'pct', case when v_entradas > 0 then round(sum((d ->> 'kg')::numeric) / v_entradas * 100, 1) end,
                                  'humedad_pct', round(sum((d ->> 'kg')::numeric * r.humedad_pct)
                                                       / nullif(sum((d ->> 'kg')::numeric) filter (where r.humedad_pct is not null), 0), 2),
                                  'lotes', count(distinct d ->> 'codigo'),
                                  'silos', coalesce(jsonb_agg(distinct s.codigo) filter (where s.codigo is not null), '[]'),
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, p.id, p.nombre) q),
    -- E4 (B2): cada motivo una sola vez por grupo (el cierre del día reparte la merma en los 3 turnos).
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', g.etapa, 'orden', min(g.orden), 'estimada', g.estimada,
                                  'destino', g.destino,
                                  'orden_destino', case g.destino when 'descarte' then 1 when 'his_ext' then 2 when 'partido' then 3
                                                        when 'harina' then 4 else 5 end,
                                  'kg', sum(g.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', g.motivo, 'kg', g.kg) order by g.kg desc, g.motivo)) x
          from (select coalesce(et.nombre, 'Sin etapa') as etapa, min(et.orden) as orden, e.estimada,
                       coalesce(e.destino, 'descarte') as destino, m.nombre as motivo, sum(e.kg) as kg
                  from public.eventos_turno e
                  left join public.etapas_planta et on et.id = e.etapa_id
                  left join public.motivos_planta m on m.id = e.motivo_id
                 where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
                 group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte'), m.nombre) g
         group by g.etapa, g.estimada, g.destino) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto', x ->> 'presentacion'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', b.presentacion,
                                  'kg', sum(b.kg_balance), 'kg_registrado', sum(b.kg), 'unidades', sum(b.unidades),
                                  -- Origen del peso: el menos confiable del grupo.
                                  'origen', case when bool_or(b.origen = 'nominal') then 'nominal'
                                                 when bool_or(b.origen = 'estimado') then 'estimado' else 'pesado' end,
                                  'muestra_kg', max(b.muestra_kg),
                                  'lotes', jsonb_agg(distinct b.lote)) x
          from public.envasado_balance(p_turnos) b join public.productos p on p.id = b.producto_id
         group by p.nombre, b.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_nominal_kg', v_env_nom, 'envasado_estimado_kg', v_env_est,
    'proceso', jsonb_build_object('inicio_kg', v_proc_ini, 'fin_kg', v_proc_fin, 'inicio_registrado', v_ini_reg,
                                  'fin_registrado', v_fin_reg, 'disponible_kg', v_disp),
    'rendimiento', jsonb_build_object('ms_pct', v_rend_ms, 'ms_salida_kg', round(v_ms_env), 'ms_entrada_kg', round(v_ms_e),
                                      'kg_t', v_kg_t, 'envasado_t', round(v_env / 1000, 1), 'soya_t', round(v_soya / 1000, 1),
                                      'teorico_kg_t', v_teorico,
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end,
                                      -- E4 (B1): lo recuperado (HIS-EXT, partido, harina) no es pérdida: rendimiento sumándolo.
                                      'recuperado_kg', v_recuperado,
                                      'con_recuperado_kg_t', case when v_soya > 0 and v_recuperado > 0 then round((v_prod + v_recuperado) / (v_soya / 1000), 0) end,
                                      'con_recuperado_pct', case when v_teorico > 0 and v_soya > 0 and v_recuperado > 0
                                                                 then round((v_prod + v_recuperado) / (v_soya / 1000) / v_teorico * 100, 1) end),
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso,
                                        'his_ext_kg', v_his_ext, 'partido_kg', v_partido),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo, 'estimado', v_est, 'llenado_kg', v_llenado,
    'rendimiento_pct', case when v_entradas > 0 then round(v_prod / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_prod / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $function$;

-- 2 · Datos de costo: energía calculada por equipo.
create or replace function public.datos_costo_turnos(p_turnos uuid[])
returns jsonb
language sql stable security definer set search_path = public
as $$
  with tur as (
    select t.*, l.nombre as linea, tp.nombre as turno_nombre,
           coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id
     where t.id = any (p_turnos)
  ),
  horas as (
    select coalesce(sum(extract(epoch from (fin - ini + case when fin <= ini then interval '24 hours' else interval '0' end)) / 3600), 0) as programadas
      from tur where ini is not null and fin is not null
  ),
  ev as (
    select e.* from public.eventos_turno e where e.turno_id = any (p_turnos) and e.anulado_en is null
  ),
  paradas as (
    select coalesce(sum(coalesce(e.minutos,
             ceil(extract(epoch from (coalesce(e.parada_fin, t.cerrado_en) - e.parada_inicio)) / 60)::integer)), 0) as minutos,
           count(*) as cantidad
      from ev e join tur t on t.id = e.turno_id
     where e.tipo = 'parada'
  ),
  consumo as (
    select s.codigo as silo, x.material, e.clase, sum(e.kg) as kg
      from ev e
      left join public.silos s on s.id = e.silo_id
      cross join lateral (
        select coalesce(
          (select string_agg(distinct p.nombre, ' + ')
             from public.movimientos_lote m
             join public.lotes_producidos lp on lp.id = m.lote_id
             join public.productos p on p.id = lp.producto_id
            where m.evento_turno_id = e.id),
          (select p.nombre from public.productos p where p.id = s.producto_id),
          case e.clase when 'materia_prima' then 'Materia prima' when 'aditivo' then 'Aditivo'
                       when 'subproducto' then 'Subproducto' else 'Sin dato' end) as material
      ) x
     where e.tipo = 'consumo'
     group by s.codigo, x.material, e.clase
  ),
  mermas as (
    select m.nombre as motivo, e.destino as grupo, sum(e.kg) as kg
      from ev e left join public.motivos_planta m on m.id = e.motivo_id
     where e.tipo = 'merma'
     group by m.nombre, e.destino
  ),
  envasado as (
    select p.nombre as producto, e.presentacion, sum(e.kg) as kg, sum(e.unidades) as bolsas,
           sum(e.kg) filter (where lp.estado = 'liberado') as liberado_kg
      from ev e
      left join public.productos p on p.id = e.producto_id
      left join public.lotes_producidos lp on lp.id = e.lote_id
     where e.tipo = 'envasado'
     group by p.nombre, e.presentacion
  ),
  energia as (
    -- Plan harina: energía calculada por equipo (potencia × horas de marcha × factor de carga).
    select q ->> 'nombre' as equipo, null::numeric as apertura, null::numeric as cierre,
           sum((q ->> 'kwh')::numeric) as kwh, count(*) as turnos, 0::bigint as incompletas
      from unnest(p_turnos) tt(id)
      cross join lateral jsonb_array_elements(public.energia_turno_interna(tt.id) -> 'equipos') q
     where q ->> 'kwh' is not null
     group by q ->> 'nombre'
  ),
  tot as (
    select (select programadas from horas) as h_prog,
           (select minutos from paradas) as min_par,
           (select coalesce(sum(kg), 0) from consumo) as consumo_kg,
           (select coalesce(sum(kg), 0) from mermas where coalesce(grupo, '') <> 'reproceso') as merma_kg,
           (select coalesce(sum(kg), 0) from envasado) as envasado_kg,
           (select coalesce(sum(liberado_kg), 0) from envasado) as liberado_kg,
           (select coalesce(sum(bolsas), 0) from envasado) as bolsas,
           (select case when count(*) > 0 and sum(incompletas) = 0 then sum(kwh) end from energia) as kwh
  )
  select jsonb_build_object(
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'linea', linea, 'turno', turno_nombre,
                          'estado', estado, 'abierto_en', abierto_en, 'cerrado_en', cerrado_en) order by fecha, ini) from tur), '[]'),
    'horas_programadas', round(tot.h_prog, 2),
    'minutos_parada', tot.min_par,
    'paradas', (select cantidad from paradas),
    'horas_efectivas', round(greatest(tot.h_prog - tot.min_par / 60.0, 0), 2),
    'consumo', coalesce((select jsonb_agg(jsonb_build_object('silo', silo, 'material', material, 'clase', clase, 'kg', kg)
                          order by silo, material) from consumo), '[]'),
    'consumo_kg', tot.consumo_kg,
    'mermas', coalesce((select jsonb_agg(jsonb_build_object('motivo', motivo, 'grupo', grupo, 'kg', kg) order by kg desc) from mermas), '[]'),
    'merma_kg', tot.merma_kg,
    'envasado', coalesce((select jsonb_agg(jsonb_build_object('producto', producto, 'presentacion', presentacion, 'kg', kg,
                          'bolsas', bolsas, 'liberado_kg', coalesce(liberado_kg, 0)) order by producto, presentacion) from envasado), '[]'),
    'envasado_kg', tot.envasado_kg,
    'liberado_kg', tot.liberado_kg,
    'bolsas', tot.bolsas,
    'energia', coalesce((select jsonb_agg(jsonb_build_object('equipo', equipo, 'apertura', apertura, 'cierre', cierre,
                          'kwh', kwh, 'incompletas', incompletas) order by equipo) from energia), '[]'),
    'kwh', tot.kwh,
    'kg_h_efectivo', case when tot.h_prog - tot.min_par / 60.0 > 0
                          then round(tot.envasado_kg / (tot.h_prog - tot.min_par / 60.0), 1) end,
    'rendimiento_pct', case when tot.consumo_kg > 0 then round(tot.envasado_kg / tot.consumo_kg * 100, 1) end)
  from tot
$$;
revoke execute on function public.datos_costo_turnos(uuid[]) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Envasado desde silo, sin turno de producción.
-- ---------------------------------------------------------------------------
create table if not exists public.envasados_silo (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  silo_id uuid not null references public.silos(id),
  linea_id uuid not null references public.lineas_planta(id),
  producto_id uuid not null references public.productos(id),
  presentacion text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200')),
  unidades integer not null check (unidades between 1 and 5000),
  kg numeric not null check (kg > 0),
  peso_origen text not null default 'nominal' check (peso_origen in ('nominal', 'pesado')),
  envasado_en timestamptz not null,
  destino text check (destino is null or length(destino) <= 120),
  nota text check (nota is null or length(nota) <= 500),
  jefe_id uuid references public.jefes_turno(id),
  detalle jsonb not null default '{}',
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid(),
  anulado_en timestamptz,
  anulado_por uuid,
  motivo_anulacion text
);
create index if not exists envasados_silo_silo on public.envasados_silo (silo_id, envasado_en desc);
alter table public.envasados_silo enable row level security;
drop policy if exists envasados_silo_leer on public.envasados_silo;
create policy envasados_silo_leer on public.envasados_silo for select to authenticated using (public.lee_planta());
revoke all on public.envasados_silo from anon;
revoke insert, update, delete on public.envasados_silo from authenticated;

alter table public.movimientos_lote add column if not exists envasado_silo_id uuid references public.envasados_silo(id);
create index if not exists movimientos_lote_envasado_silo on public.movimientos_lote (envasado_silo_id) where envasado_silo_id is not null;

-- p_datos: {uid, silo_id, producto_id, presentacion, unidades, kg_balanza?, envasado_en?, destino?, nota?, jefe_id, pin|firma}
CREATE OR REPLACE FUNCTION public.envasar_desde_silo(p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid;
  v_silo uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_balanza numeric;
  v_kg numeric;
  v_kgu numeric;
  v_origen text := 'nominal';
  v_en timestamptz;
  v_destino text := nullif(btrim(coalesce(p_datos ->> 'destino', '')), '');
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_jefe uuid;
  v_pin jsonb;
  s public.silos;
  li public.lineas_planta;
  t public.turnos_planta;
  v_previo public.envasados_silo;
  v_id uuid;
  v_disp numeric;
  lu public.lotes_producidos;
  lg record;
  l public.lotes_producidos;
  v_falta numeric;
  v_sale numeric;
  v_acum numeric := 0;
  v_u_antes integer := 0;
  v_u integer;
  v_vida integer;
  v_partes jsonb := '[]';
  v_ajuste numeric := 0;
  v_saldo numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
    v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    v_en := coalesce(nullif(p_datos ->> 'envasado_en', '')::timestamptz, now());
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número, fecha o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del envasado. Recargue la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('envasado_silo:' || v_uid::text, 0));
  select * into v_previo from public.envasados_silo where uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'id', v_previo.id, 'detalle', v_previo.detalle);
  end if;

  select * into s from public.silos where id = v_silo and activo for update;
  if s.id is null then raise exception 'Elija el silo del que sale lo envasado.'; end if;
  select * into li from public.lineas_planta where id = s.linea_id;
  if li.id is null or li.registro_produccion <> 'estimado' then
    raise exception 'El envasado desde silo es para los silos de producto de una línea con producción estimada.';
  end if;
  if not exists (select 1 from public.productos_envasado_linea(li.id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') then raise exception 'Elija la presentación.'; end if;
  if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
  if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
  v_kgu := public.kg_por_unidad(v_pres);
  v_kg := v_unid * v_kgu;
  if v_pres = 'big_bag_1200' and v_balanza is not null then
    if v_balanza < v_kg * 0.7 or v_balanza > v_kg * 1.3 then
      raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
        case when v_unid = 1 then '' else 's' end, replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
    end if;
    v_kg := v_balanza;
    v_origen := 'pesado';
  end if;
  if v_en > now() + interval '10 minutes' then raise exception 'La fecha y hora del envasado no puede ser futura.'; end if;
  if v_en < now() - interval '7 days' then raise exception 'La fecha del envasado es de hace más de 7 días: pídale al administrador que lo registre.'; end if;
  if length(coalesce(v_destino, '')) > 120 then raise exception 'El destino va hasta 120 letras.'; end if;
  if length(coalesce(v_nota, '')) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el encargado que firma.'; end if;

  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Con un turno abierto que está llenando este silo, lo producido hasta ahora entra al silo antes de envasar (E1).
  select * into t from public.turnos_planta where linea_id = li.id and estado = 'abierto' order by abierto_en desc limit 1;
  if t.id is not null and (s.id = li.silo_llenado_id
      or exists (select 1 from public.eventos_turno where turno_id = t.id and tipo = 'llenado' and asiento_estimado
                  and anulado_en is null and silo_id = s.id)) then
    perform public.asentar_estimado_turno(t.id, true);
  end if;

  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en,
                                     destino, nota, jefe_id)
  values (v_uid, s.id, li.id, v_producto, v_pres, v_unid, v_kg, v_origen, v_en, v_destino, v_nota, v_jefe)
  returning id into v_id;

  -- Si el silo tiene menos de lo envasado, lo estimado se quedó corto: la diferencia entra como ajuste al lote más
  -- nuevo del silo y se ve en el cierre de lote y en el corte quincenal.
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_kg then
    select * into lu from public.lotes_producidos
     where silo_id = s.id and clase = 'terminado' and presentacion = 'granel'
     order by creado_en desc limit 1 for update;
    if lu.id is null or (lu.saldo_kg = 0 and exists (select 1 from public.cierres_lote_silo
                                                       where silo_id = s.id and anulado_en is null and hasta > lu.creado_en)) then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
      values (li.producto_id, public.codigo_lote_planta(li.producto_id, (v_en at time zone 'America/La_Paz')::date),
              (v_en at time zone 'America/La_Paz')::date, 'granel', 'en_produccion', 'produccion', 'terminado', 0, s.id)
      returning * into lu;
    end if;
    v_ajuste := round(v_kg - v_disp, 1);
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, envasado_silo_id, motivo)
    values (lu.id, 'ajuste', 'otro', v_ajuste, v_id,
            left(format('Envasado desde %s mayor que lo estimado en el silo', s.codigo), 300));
  end if;

  -- Sale el lote más antiguo primero; cada parte va a un lote envasado con la fecha de producción de su día.
  v_falta := v_kg;
  select vida_util_dias into v_vida from public.productos where id = v_producto;
  for lg in select id, codigo, saldo_kg, fecha_produccion from public.lotes_producidos
             where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             order by creado_en, codigo
             for update loop
    exit when v_falta <= 0;
    v_sale := round(least(lg.saldo_kg, v_falta), 1);
    continue when v_sale <= 0;
    v_acum := v_acum + v_sale;
    -- Sacos repartidos por kg: la suma de las partes da los sacos registrados.
    v_u := case when v_falta - v_sale <= 0 then v_unid - v_u_antes
                else least(v_unid - v_u_antes, round(v_acum / v_kg * v_unid)::integer - v_u_antes) end;
    v_u_antes := v_u_antes + v_u;

    select * into l from public.lotes_producidos
     where producto_id = v_producto and presentacion = v_pres and clase = 'terminado' and turno_id is null and silo_id is null
       and fecha_produccion = lg.fecha_produccion and estado in ('en_produccion', 'en_analisis')
       and exists (select 1 from public.movimientos_lote m where m.lote_id = lotes_producidos.id and m.envasado_silo_id is not null)
     order by creado_en desc limit 1
     for update;
    if l.id is null then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                           unidades_producidas, kg_producidos)
      values (v_producto, public.codigo_lote_planta(v_producto, lg.fecha_produccion), lg.fecha_produccion,
              lg.fecha_produccion + v_vida, v_pres, 'en_analisis', 'produccion', 'terminado', v_u, v_sale)
      returning * into l;
    else
      update public.lotes_producidos
         set unidades_producidas = unidades_producidas + v_u, kg_producidos = kg_producidos + v_sale
       where id = l.id;
    end if;
    if v_u > 0 then
      insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_u, v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    else
      insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    end if;
    insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
    values (lg.id, 'consumo', -v_sale, v_id, left(format('Envasado a %s (%s)', l.codigo, s.codigo), 300));
    v_partes := v_partes || jsonb_build_object('origen_id', lg.id, 'origen', lg.codigo, 'fecha_produccion', lg.fecha_produccion,
                                               'lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'unidades', v_u);
    v_falta := round(v_falta - v_sale, 1);
  end loop;

  select coalesce(sum(saldo_kg), 0) into v_saldo
    from public.lotes_producidos where silo_id = s.id and clase = 'terminado' and presentacion = 'granel';
  update public.envasados_silo
     set detalle = jsonb_build_object('silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'saldo_silo_kg', v_saldo)
   where id = v_id;

  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste,
                            'saldo_silo_kg', v_saldo, 'propone_cierre_lote', v_saldo <= 0,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;
revoke execute on function public.envasar_desde_silo(jsonb) from public, anon;
grant execute on function public.envasar_desde_silo(jsonb) to authenticated;

-- Anula un envasado desde silo: la harina vuelve al silo, si los sacos siguen en sus lotes (sin cargar).
CREATE OR REPLACE FUNCTION public.anular_envasado_silo(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v public.envasados_silo;
  m record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador anulan un envasado.' using errcode = '42501';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba por qué se anula (al menos 5 letras).'; end if;
  select * into v from public.envasados_silo where id = p_id for update;
  if v.id is null then raise exception 'El envasado no existe.'; end if;
  if v.anulado_en is not null then raise exception 'El envasado ya está anulado.'; end if;
  -- Los sacos tienen que seguir en su lote.
  for m in select mv.lote_id, l.codigo, sum(mv.kg) as kg, l.saldo_kg
             from public.movimientos_lote mv join public.lotes_producidos l on l.id = mv.lote_id
            where mv.envasado_silo_id = v.id and mv.tipo = 'produccion'
            group by mv.lote_id, l.codigo, l.saldo_kg loop
    if m.saldo_kg < m.kg then
      raise exception 'El lote % ya salió en parte (quedan % kg de % kg): no se puede anular este envasado.',
        m.codigo, translate(to_char(m.saldo_kg, 'FM999,999,990'), ',', '.'), translate(to_char(m.kg, 'FM999,999,990'), ',', '.');
    end if;
  end loop;
  for m in select mv.id, mv.lote_id, mv.tipo, mv.kg, mv.unidades from public.movimientos_lote mv
            where mv.envasado_silo_id = v.id
            -- El ajuste se quita al final, cuando la harina ya volvió al silo.
            order by case when mv.tipo = 'ajuste' then 1 else 0 end, mv.creado_en loop
    if m.tipo = 'produccion' then
      insert into public.movimientos_lote (lote_id, tipo, kg, unidades, envasado_silo_id, motivo)
      values (m.lote_id, 'anulacion_envasado', -m.kg, case when m.unidades is not null then -m.unidades end, v.id,
              left('Anulado: ' || v_motivo, 300));
      update public.lotes_producidos
         set kg_producidos = greatest(0, kg_producidos - m.kg),
             unidades_producidas = case when unidades_producidas is null then null else greatest(0, unidades_producidas - coalesce(m.unidades, 0)) end
       where id = m.lote_id;
    elsif m.tipo = 'consumo' then
      insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, v.id, left('Anulado: ' || v_motivo, 300));
    elsif m.tipo = 'ajuste' then
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, envasado_silo_id, motivo)
      values (m.lote_id, 'ajuste', 'otro', -m.kg, v.id, left('Anulado: ' || v_motivo, 300));
    end if;
  end loop;
  update public.envasados_silo set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = left(v_motivo, 300) where id = v.id;
end $function$;
revoke execute on function public.anular_envasado_silo(uuid, text) from public, anon;
grant execute on function public.anular_envasado_silo(uuid, text) to authenticated;
