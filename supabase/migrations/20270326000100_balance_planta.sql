-- =============================================================================
-- Control de producción · Fase 3a: balance del turno y del día (plan y diseño
-- aprobados por Ronald el 2026-12-04)
--
--  * Solo lectura: calcula con lo que la tableta ya registra (consumos, mermas,
--    humedades, envasado y transferencias). No cambia ningún registro.
--  * Diferencia no explicada = entradas − envasado − transferencias − mermas −
--    agua evaporada. En la línea de harina (base seca) el agua sale de la humedad
--    de entrada (recepción de cada lote consumido, promedio por kg) y la de
--    salida (última medida del turno en una etapa marcada «humedad de salida»).
--    Sin humedad de salida en el turno se usa la última de la línea en los 7 días
--    anteriores («supuesta»); sin ninguna, no se corrige el agua y se avisa.
--  * La línea de leche (sin extrusión) va en base húmeda.
--  * Semáforo: verde dentro de la tolerancia, amarillo hasta el doble, rojo más.
--    «En observación» hasta la fecha de la línea o 4 semanas desde su primer turno.
--  * Lo ve el personal del panel (no la tableta).
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270326000100_balance_planta.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.lineas_planta
  add column tolerancia_balance_pct numeric(4, 2) not null default 1
    check (tolerancia_balance_pct between 0.1 and 10),
  add column observacion_hasta date,
  add column base_seca boolean not null default false;
comment on column public.lineas_planta.tolerancia_balance_pct is 'Diferencia no explicada aceptada (±%) del balance. Amarillo hasta el doble.';
comment on column public.lineas_planta.observacion_hasta is 'Hasta cuándo el balance se muestra en observación. Vacío: 4 semanas desde el primer turno.';
comment on column public.lineas_planta.base_seca is 'Balance en materia seca (líneas con extrusión, donde se evapora agua).';
update public.lineas_planta set base_seca = true where codigo = 'harina';

alter table public.etapas_planta add column humedad_salida boolean not null default false;
comment on column public.etapas_planta.humedad_salida is 'La humedad medida en esta etapa es la del producto que sale (balance en base seca).';
update public.etapas_planta e set humedad_salida = true
  from public.lineas_planta l
 where l.id = e.linea_id and l.codigo = 'harina' and e.nombre in ('Enfriado y mezcla', 'Envasado y costurado');

-- ---------------------------------------------------------------------------
-- Cálculo (interno): balance de un conjunto de turnos de una misma línea.
-- ---------------------------------------------------------------------------
create or replace function public.calcular_balance_planta(p_linea uuid, p_turnos uuid[])
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_inicio timestamptz;
  v_fin timestamptz;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad conocida y su materia seca
  v_h_e numeric;                                  -- humedad de entrada (promedio por kg)
  v_merma numeric := 0; v_merma_est numeric := 0;
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_origen text; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  select min(abierto_en), max(coalesce(cerrado_en, now())) into v_inicio, v_fin
    from public.turnos_planta where id = any (p_turnos);

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- Humedad de entrada: la de la recepción de cada lote consumido.
  select coalesce(sum((d ->> 'kg')::numeric), 0),
         coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
    into v_kg_h, v_ms_h
    from public.eventos_turno e
    cross join lateral jsonb_array_elements(e.detalle) d
    join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
   where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
  if v_kg_h > 0 then
    v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
    if v_kg_h < v_entradas - 0.5 then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
        'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
    end if;
  end if;

  -- Mermas y salidas.
  select coalesce(sum(kg) filter (where tipo = 'merma' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  v_salidas := v_env + v_trans;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Humedad de salida (solo base seca).
  if l.base_seca then
    select e.valor, e.registrado_en, et.nombre into v_h_s, v_h_s_cuando, v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_h_s is not null then
      v_h_s_origen := 'medida';
    else
      select e.valor, e.registrado_en, et.nombre into v_h_s, v_h_s_cuando, v_h_s_etapa
        from public.eventos_turno e
        join public.etapas_planta et on et.id = e.etapa_id
        join public.turnos_planta t on t.id = e.turno_id
       where t.linea_id = p_linea and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         and e.registrado_en < v_inicio and e.registrado_en >= v_inicio - interval '7 days'
       order by e.registrado_en desc limit 1;
      if v_h_s is not null then
        v_h_s_origen := 'supuesta';
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_supuesta',
          'texto', 'No se midió la humedad de salida en el turno: se usa la última medida de la línea.');
      end if;
    end if;
    if v_h_s is null or v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', case when v_h_e is null then 'Falta la humedad de entrada: el balance no corrige el agua evaporada.'
                      else 'Falta la humedad de salida: el balance no corrige el agua evaporada.' end);
    end if;
  end if;

  -- Diferencia no explicada.
  if v_entradas > 0 then
    if l.base_seca and v_h_e is not null and v_h_s is not null then
      v_ms_e := v_entradas * (1 - v_h_e / 100);
      v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
      v_dif_ms := v_ms_e - v_ms_s;
      v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
      v_dif := v_dif_ms / (1 - v_h_e / 100);
      v_agua := v_entradas - v_merma - v_merma_est - v_salidas - v_dif;
      v_ref := v_dif_ms_pct;
    else
      v_dif := v_entradas - v_merma - v_merma_est - v_salidas;
      v_ref := round(v_dif / v_entradas * 100, 2);
    end if;
    v_dif_pct := round(v_dif / v_entradas * 100, 2);
    v_semaforo := case when abs(v_ref) <= l.tolerancia_balance_pct then 'verde'
                       when abs(v_ref) <= 2 * l.tolerancia_balance_pct then 'amarillo'
                       else 'rojo' end;
  else
    v_semaforo := 'sin_datos';
  end if;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  select sum(c.lectura - a.lectura) into v_kwh
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = any (p_turnos) and a.momento = 'apertura';

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'tolerancia_pct', l.tolerancia_balance_pct, 'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo') q),
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', coalesce(et.nombre, 'Sin etapa'), 'orden', min(et.orden), 'estimada', e.estimada,
                                  'kg', sum(e.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', m.nombre, 'kg', e.kg))) x
          from public.eventos_turno e
          left join public.etapas_planta et on et.id = e.etapa_id
          left join public.motivos_planta m on m.id = e.motivo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
         group by coalesce(et.nombre, 'Sin etapa'), e.estimada) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', e.presentacion,
                                  'kg', sum(e.kg), 'unidades', sum(e.unidades),
                                  'lotes', jsonb_agg(distinct e.detalle -> 0 ->> 'codigo')) x
          from public.eventos_turno e join public.productos p on p.id = e.producto_id
         where e.turno_id = any (p_turnos) and e.tipo = 'envasado' and e.anulado_en is null
         group by p.nombre, e.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', v_h_s_origen, 'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo,
    'rendimiento_pct', case when v_entradas > 0 then round(v_env / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_env / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $$;

-- Balance de un turno (referencia).
create or replace function public.balance_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return public.calcular_balance_planta(t.linea_id, array[t.id]);
end $$;

-- Balance de un día, por línea (el oficial). Solo líneas con turnos ese día.
create or replace function public.balance_dia(p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(public.calcular_balance_planta(q.linea_id, q.turnos) order by q.orden), '[]')
            from (select t.linea_id, min(l.orden) as orden, array_agg(t.id) as turnos
                    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
                   where t.fecha = p_fecha
                   group by t.linea_id) q);
end $$;

-- Semáforo de varios turnos a la vez (lista de turnos).
create or replace function public.semaforo_turnos(p_turnos uuid[])
returns table (turno_id uuid, semaforo text, diferencia_pct numeric, en_observacion boolean)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
    select t.id, b ->> 'semaforo',
           coalesce((b ->> 'diferencia_ms_pct')::numeric, (b ->> 'diferencia_pct')::numeric),
           (b ->> 'en_observacion')::boolean
      from public.turnos_planta t
      cross join lateral public.calcular_balance_planta(t.linea_id, array[t.id]) b
     where t.id = any (p_turnos) and t.estado <> 'abierto';
end $$;

-- Parámetros del balance de una línea (Catálogos → Planta → Líneas).
create or replace function public.guardar_balance_linea(p_linea uuid, p_tolerancia numeric, p_observacion_hasta date)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian el balance.' using errcode = '42501';
  end if;
  if p_tolerancia is null or p_tolerancia < 0.1 or p_tolerancia > 10 then
    raise exception 'La tolerancia va de 0,1 a 10 %%.';
  end if;
  update public.lineas_planta set tolerancia_balance_pct = p_tolerancia, observacion_hasta = p_observacion_hasta
   where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;

revoke execute on function public.calcular_balance_planta(uuid, uuid[]) from public, anon, authenticated;
revoke execute on function public.balance_turno(uuid), public.balance_dia(date), public.semaforo_turnos(uuid[]),
  public.guardar_balance_linea(uuid, numeric, date) from public, anon;
grant execute on function public.balance_turno(uuid), public.balance_dia(date), public.semaforo_turnos(uuid[]),
  public.guardar_balance_linea(uuid, numeric, date) to authenticated;
