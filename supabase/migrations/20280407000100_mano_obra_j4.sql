-- J4 (jefe de turno, 19-dic-2026): indicadores de mano de obra.
--  · mano_obra_turnos(desde, hasta, línea): por turno cerrado o aprobado, equipo, jefe, personas, horas-hombre,
--    kg (envasado; en líneas «estimado» lo asentado en silos), bolsas de 50 kg, paradas por motivo y, solo para
--    administración y gerencia, el costo de mano de obra (horas × costo por hora vigente de cada categoría).
--  · Revisión del lunes: hasta dos acuerdos por línea y semana (acuerdos_semana_planta) y si se cumplieron.
--  · Metas: nueva meta opcional «hh_t_meta» (horas-hombre por tonelada; menos es mejor).
-- Reversión: supabase/revertir/20280407000100_mano_obra_j4.sql

-- ---------------------------------------------------------------------------------------------------------------
-- 1. Metas: acepta hh_t_meta (igual que P4 20271229000100 + la clave nueva).
-- ---------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guardar_metas_produccion(p_linea uuid, p_valores jsonb, p_capacidad numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_antes jsonb;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_clave text;
  v_valor jsonb;
  v_cap numeric;
  n numeric;
  v_limpio jsonb := '{}';
begin
  if not public.edita_metas_produccion() then
    raise exception 'Solo gerencia o el administrador cambian las metas.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if p_valores is null or jsonb_typeof(p_valores) <> 'object' then raise exception 'Faltan las metas.'; end if;

  for v_clave, v_valor in select * from jsonb_each(p_valores) loop
    if v_clave not in ('disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo',
                       'capacidad_bien', 'capacidad_bajo', 'capacidad_revisar', 'velocidad_meta',
                       'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo', 'hh_t_meta') then
      raise exception 'Meta desconocida: %.', v_clave;
    end if;
    if jsonb_typeof(v_valor) = 'null' then continue; end if;
    if jsonb_typeof(v_valor) <> 'number' then raise exception 'La meta % debe ser un número.', v_clave; end if;
    n := (v_valor #>> '{}')::numeric;
    if v_clave = 'velocidad_meta' then
      if n < 0.3 or n > 2 then raise exception 'La velocidad meta va de 0,30 a 2,00.'; end if;
    elsif v_clave = 'hh_t_meta' then
      -- J4: horas-hombre por tonelada (menos es mejor). Opcional.
      if n < 0.1 or n > 50 then raise exception 'La meta de horas-hombre por tonelada va de 0,10 a 50.'; end if;
    elsif v_clave like 'silo_%' then
      if n < 1 or n > 90 then raise exception 'Los días en silo van de 1 a 90.'; end if;
    elsif n <= 0 or n > 150 then
      raise exception 'Las metas en %% van de 1 a 150.';
    end if;
    v_limpio := v_limpio || jsonb_build_object(v_clave, round(n, 2));
  end loop;
  foreach v_clave in array array['disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo', 'capacidad_bien',
                                  'capacidad_bajo', 'capacidad_revisar', 'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo'] loop
    if v_limpio -> v_clave is null then raise exception 'Falta la meta %.', v_clave; end if;
  end loop;
  if (v_limpio ->> 'disponibilidad_bien')::numeric <= (v_limpio ->> 'disponibilidad_bajo')::numeric
     or (v_limpio ->> 'calidad_bien')::numeric <= (v_limpio ->> 'calidad_bajo')::numeric
     or (v_limpio ->> 'capacidad_bien')::numeric <= (v_limpio ->> 'capacidad_bajo')::numeric then
    raise exception '«Bien» debe ser mayor que «Bajo».';
  end if;
  if (v_limpio ->> 'capacidad_revisar')::numeric <= (v_limpio ->> 'capacidad_bien')::numeric then
    raise exception '«Revisar kg/h» debe ser mayor que «Bien».';
  end if;
  if (v_limpio ->> 'factor_atencion')::numeric >= (v_limpio ->> 'factor_bajo')::numeric
     or (v_limpio ->> 'silo_atencion')::numeric >= (v_limpio ->> 'silo_bajo')::numeric then
    raise exception '«Atención» debe ser menor que «Bajo».';
  end if;

  v_cap := l.capacidad_kg_h;
  if p_capacidad is not null and p_capacidad is distinct from l.capacidad_kg_h then
    if l.registro_produccion = 'estimado' and public.capacidad_extrusoras(l.id) is not null then
      raise exception 'La capacidad de % es la suma de sus extrusoras: cámbiela en Catálogos → Planta → Equipos.', l.nombre;
    end if;
    if p_capacidad < 1 or p_capacidad > 1000000 then raise exception 'La capacidad va de 1 a 1.000.000 kg/h.'; end if;
    update public.lineas_planta set capacidad_kg_h = round(p_capacidad, 1) where id = l.id returning capacidad_kg_h into v_cap;
  end if;

  select valores into v_antes from public.metas_produccion where linea_id = l.id;
  if v_antes is not distinct from v_limpio and v_cap is not distinct from l.capacidad_kg_h then
    return jsonb_build_object('cambio', false);
  end if;
  insert into public.metas_produccion (linea_id, valores, actualizado_por, actualizado_en)
  values (l.id, v_limpio, auth.uid(), now())
  on conflict (linea_id) do update set valores = excluded.valores, actualizado_por = excluded.actualizado_por, actualizado_en = excluded.actualizado_en;
  insert into public.metas_produccion_historial (linea_id, antes, despues, capacidad_antes, capacidad_despues, motivo)
  values (l.id, v_antes, v_limpio, l.capacidad_kg_h, v_cap, v_motivo);
  return jsonb_build_object('cambio', true);
end $function$;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Acuerdos de la revisión del lunes (máximo dos por línea y semana).
-- ---------------------------------------------------------------------------------------------------------------
create table public.acuerdos_semana_planta (
  id             uuid primary key default gen_random_uuid(),
  linea_id       uuid not null references public.lineas_planta (id) on delete cascade,
  semana         date not null check (extract(isodow from semana) = 1),
  orden          smallint not null check (orden in (1, 2)),
  texto          text not null check (length(btrim(texto)) between 5 and 200),
  cumplido       boolean,
  revisado_por   uuid references public.usuarios (id) on delete set null,
  revisado_en    timestamptz,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  unique (linea_id, semana, orden)
);
comment on table public.acuerdos_semana_planta is
  'J4: acuerdos de la revisión semanal (lunes) por línea; semana = lunes. Se escribe solo con guardar_acuerdos_semana y marcar_acuerdo_semana.';
alter table public.acuerdos_semana_planta enable row level security;
create policy acuerdos_semana_planta_leer on public.acuerdos_semana_planta for select to authenticated using (public.ve_balance_planta());
revoke all on public.acuerdos_semana_planta from anon;
revoke insert, update, delete, truncate on public.acuerdos_semana_planta from authenticated;

-- Acuerdos de una semana y de la anterior (para ver si se cumplieron).
create or replace function public.acuerdos_semana(p_linea uuid, p_semana date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_lunes date := p_semana - (extract(isodow from p_semana)::int - 1);
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso para ver los reportes de producción.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'semana', v_lunes,
    'puede_editar', public.puede_editar_planta(),
    'actuales', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'orden', a.orden, 'texto', a.texto, 'cumplido', a.cumplido) order by a.orden)
                            from public.acuerdos_semana_planta a where a.linea_id = p_linea and a.semana = v_lunes), '[]'),
    'anteriores', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'orden', a.orden, 'texto', a.texto, 'cumplido', a.cumplido,
                                                                'revisado_por', u.nombre, 'revisado_en', a.revisado_en) order by a.orden)
                              from public.acuerdos_semana_planta a left join public.usuarios u on u.id = a.revisado_por
                             where a.linea_id = p_linea and a.semana = v_lunes - 7), '[]'));
end $$;

-- Guarda los acuerdos de la semana (1 o 2; un texto vacío borra ese acuerdo). Producción, gerencia o el administrador.
create or replace function public.guardar_acuerdos_semana(p_linea uuid, p_semana date, p_acuerdos text[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_lunes date;
  v_texto text;
  i int;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador guardan los acuerdos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea) then raise exception 'La línea no existe.'; end if;
  if p_semana is null then raise exception 'Elija la semana.'; end if;
  v_lunes := p_semana - (extract(isodow from p_semana)::int - 1);
  if v_lunes > (now() at time zone 'America/La_Paz')::date + 7 then raise exception 'Solo se anotan acuerdos hasta la próxima semana.'; end if;
  if coalesce(array_length(p_acuerdos, 1), 0) > 2 then raise exception 'Como máximo dos acuerdos por semana.'; end if;
  for i in 1..2 loop
    v_texto := btrim(coalesce(p_acuerdos[i], ''));
    if v_texto = '' then
      delete from public.acuerdos_semana_planta where linea_id = p_linea and semana = v_lunes and orden = i;
      continue;
    end if;
    if length(v_texto) < 5 then raise exception 'El acuerdo % es muy corto (al menos 5 letras).', i; end if;
    if length(v_texto) > 200 then raise exception 'El acuerdo % va hasta 200 letras.', i; end if;
    insert into public.acuerdos_semana_planta (linea_id, semana, orden, texto)
    values (p_linea, v_lunes, i, v_texto)
    on conflict (linea_id, semana, orden) do update
      set texto = excluded.texto, registrado_por = auth.uid(), registrado_en = now(),
          cumplido = case when acuerdos_semana_planta.texto = excluded.texto then acuerdos_semana_planta.cumplido end,
          revisado_por = case when acuerdos_semana_planta.texto = excluded.texto then acuerdos_semana_planta.revisado_por end,
          revisado_en = case when acuerdos_semana_planta.texto = excluded.texto then acuerdos_semana_planta.revisado_en end;
  end loop;
  return public.acuerdos_semana(p_linea, v_lunes);
end $$;

-- Marca si un acuerdo se cumplió (null = sin revisar).
create or replace function public.marcar_acuerdo_semana(p_id uuid, p_cumplido boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador revisan los acuerdos.' using errcode = '42501';
  end if;
  update public.acuerdos_semana_planta
     set cumplido = p_cumplido,
         revisado_por = case when p_cumplido is null then null else auth.uid() end,
         revisado_en = case when p_cumplido is null then null else now() end
   where id = p_id;
  if not found then raise exception 'El acuerdo no existe.'; end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Mano de obra por turno (la pestaña «Mano de obra» y el tablero agrupan en el panel).
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.mano_obra_turnos(p_desde date, p_hasta date, p_linea uuid default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_costo boolean := public.puede_ver_costo_planta();
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso para ver los reportes de producción.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  if p_hasta - p_desde > 92 then raise exception 'El reporte de mano de obra va hasta 93 días: elija un período más corto.'; end if;
  return jsonb_build_object(
    've_costo', v_costo,
    'turnos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'turno_id', tp.id, 'fecha', tp.fecha, 'estado', tp.estado,
               'linea_id', tp.linea_id, 'linea', l.nombre, 'estimado', l.registro_produccion = 'estimado',
               'horario_id', pl.id, 'horario', pl.nombre, 'horario_orden', pl.orden,
               'hora_inicio', to_char(pl.hora_inicio, 'HH24:MI'), 'hora_fin', to_char(pl.hora_fin, 'HH24:MI'),
               'turno_h', public.duracion_turno_h(pl.hora_inicio, pl.hora_fin),
               'equipo_id', tp.equipo_id, 'equipo', eq.nombre,
               'jefe', per.jefe, 'personas', coalesce(per.personas, 0), 'hh', coalesce(per.hh, 0),
               'reemplazos', coalesce(per.reemplazos, 0),
               'kg', round(coalesce(case when l.registro_produccion = 'estimado' then ev.llenado else ev.envasado end, 0), 1),
               'bolsas', round(coalesce(case when l.registro_produccion = 'estimado' then ev.llenado else ev.envasado end, 0) / 50),
               'paradas_min', coalesce(par.minutos, 0), 'paradas', coalesce(par.lista, '[]'::jsonb),
               'costo', case when v_costo then round(per.costo, 2) end,
               'costo_completo', case when v_costo then coalesce(per.personas, 0) > 0 and coalesce(per.sin_costo, 0) = 0 end)
             order by tp.fecha, pl.orden, tp.abierto_en)
        from public.turnos_planta tp
        join public.lineas_planta l on l.id = tp.linea_id
        join public.turnos_plantilla pl on pl.id = tp.turno_id
        left join public.equipos_turno eq on eq.id = tp.equipo_id
        left join lateral (
          select count(*) filter (where p.horas > 0) as personas, sum(p.horas) as hh,
                 count(*) filter (where p.rol = 'reemplazo') as reemplazos,
                 max(w.nombre) filter (where p.rol = 'jefe') as jefe,
                 sum(p.horas * public.costo_hora_vigente(w.categoria, tp.fecha)) as costo,
                 count(*) filter (where p.horas > 0 and public.costo_hora_vigente(w.categoria, tp.fecha) is null) as sin_costo
            from public.turno_personal p join public.trabajadores w on w.id = p.trabajador_id
           where p.turno_id = tp.id) per on true
        left join lateral (
          select sum(e.kg) filter (where e.tipo = 'envasado') as envasado,
                 sum(e.kg) filter (where e.tipo = 'llenado' and e.asiento_estimado) as llenado
            from public.eventos_turno e
           where e.turno_id = tp.id and e.anulado_en is null and e.tipo in ('envasado', 'llenado')) ev on true
        left join lateral (
          select sum(x.minutos) as minutos,
                 jsonb_agg(jsonb_build_object('motivo_id', x.motivo_id, 'motivo', x.motivo, 'minutos', x.minutos) order by x.minutos desc) as lista
            from (select e.motivo_id, coalesce(m.nombre, 'Sin motivo') as motivo,
                         sum(coalesce(e.minutos, case when e.parada_inicio is not null
                               then round(extract(epoch from (coalesce(e.parada_fin, now()) - e.parada_inicio)) / 60) end, 0)) as minutos
                    from public.eventos_turno e left join public.motivos_planta m on m.id = e.motivo_id
                   where e.turno_id = tp.id and e.tipo = 'parada' and e.anulado_en is null
                   group by e.motivo_id, m.nombre) x) par on true
       where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)
         and tp.estado <> 'abierto'), '[]'::jsonb));
end $$;

revoke all on function public.acuerdos_semana(uuid, date), public.guardar_acuerdos_semana(uuid, date, text[]),
  public.marcar_acuerdo_semana(uuid, boolean), public.mano_obra_turnos(date, date, uuid) from public, anon;
grant execute on function public.acuerdos_semana(uuid, date), public.guardar_acuerdos_semana(uuid, date, text[]),
  public.marcar_acuerdo_semana(uuid, boolean), public.mano_obra_turnos(date, date, uuid) to authenticated;
