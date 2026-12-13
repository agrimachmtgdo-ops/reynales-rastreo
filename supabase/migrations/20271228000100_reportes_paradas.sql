-- Módulo de Producción v2 · P3: reportes de producción y paradas con categoría.
--
-- 1. Cada motivo de parada tiene su CATEGORÍA (mecánica, eléctrica, operación, materiales, limpieza, externa) y su
--    TIPO habitual (planificada, no planificada, externa). El jefe de turno los ve ya puestos al elegir el motivo.
-- 2. En una falla mecánica o eléctrica no planificada el EQUIPO es obligatorio (si la línea tiene equipos cargados),
--    para medir cada cuánto falla cada equipo (MTBF) y cuánto tarda la reparación (MTTR).
-- 3. turnos_produccion() y paradas_produccion(): datos de las pestañas «Producción» y «Disponibilidad y paradas»,
--    con las mismas piezas que el Parte diario (calcular_balance_planta, oee_turnos, horas_equipos_turno).
-- No cambia ni borra eventos ya registrados: solo agrega columnas, completa los 12 motivos de parada existentes por
-- su nombre y agrega un control a los registros NUEVOS.

-- 1. Categoría y tipo habitual del motivo de parada --------------------------------------------------------------
alter table public.motivos_planta
  add column if not exists categoria text,
  add column if not exists parada_tipo text;

alter table public.motivos_planta drop constraint if exists motivos_planta_categoria_check;
alter table public.motivos_planta add constraint motivos_planta_categoria_check
  check (categoria is null or categoria in ('mecanica', 'electrica', 'operacion', 'materiales', 'limpieza', 'externa'));
alter table public.motivos_planta drop constraint if exists motivos_planta_parada_tipo_check;
alter table public.motivos_planta add constraint motivos_planta_parada_tipo_check
  check (parada_tipo is null or parada_tipo in ('planificada', 'no_planificada', 'externa'));
alter table public.motivos_planta drop constraint if exists motivos_planta_categoria_solo_parada;
alter table public.motivos_planta add constraint motivos_planta_categoria_solo_parada
  check (tipo = 'parada' or (categoria is null and parada_tipo is null));

comment on column public.motivos_planta.categoria is
  'Solo paradas: mecanica, electrica, operacion, materiales, limpieza o externa. Las fallas mecánicas y eléctricas piden equipo.';
comment on column public.motivos_planta.parada_tipo is
  'Solo paradas: tipo que se propone al elegir el motivo (planificada, no_planificada, externa). El jefe puede cambiarlo.';

-- Los motivos de parada que ya existen, por su nombre (sin tocar los que no se reconocen).
update public.motivos_planta m set categoria = x.categoria, parada_tipo = x.parada_tipo
  from (values
    ('cambio de clase o mallas', 'operacion', 'no_planificada'),
    ('cambio de fórmula', 'operacion', 'planificada'),
    ('corte de energía', 'externa', 'externa'),
    ('falla eléctrica', 'electrica', 'no_planificada'),
    ('falla mecánica', 'mecanica', 'no_planificada'),
    ('falta de materia prima', 'materiales', 'externa'),
    ('falta de personal', 'operacion', 'no_planificada'),
    ('falta de sacos o hilo', 'materiales', 'no_planificada'),
    ('limpieza', 'limpieza', 'planificada'),
    ('mantenimiento programado', 'mecanica', 'planificada'),
    ('otro', 'operacion', 'no_planificada'),
    ('silo lleno', 'operacion', 'no_planificada')
  ) as x(nombre, categoria, parada_tipo)
 where m.tipo = 'parada' and lower(btrim(m.nombre)) = x.nombre and m.categoria is null;

-- 2. Equipo obligatorio en fallas mecánicas o eléctricas no planificadas (solo registros nuevos) ------------------
CREATE OR REPLACE FUNCTION public.exigir_equipo_falla()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cat text;
  v_linea uuid;
begin
  if new.tipo <> 'parada' or new.equipo_id is not null or new.motivo_id is null
     or coalesce(new.parada_tipo, 'no_planificada') = 'planificada' then
    return new;
  end if;
  select categoria into v_cat from public.motivos_planta where id = new.motivo_id;
  if v_cat not in ('mecanica', 'electrica') then return new; end if;
  select linea_id into v_linea from public.turnos_planta where id = new.turno_id;
  -- Una línea sin equipos cargados no puede cumplir: se deja pasar y el reporte la muestra «sin equipo».
  if exists (select 1 from public.equipos_planta q where q.linea_id = v_linea and q.activo) then
    raise exception 'Indique el equipo que falló: en las fallas % el equipo es obligatorio.',
      case v_cat when 'mecanica' then 'mecánicas' else 'eléctricas' end
      using errcode = 'P0001';
  end if;
  return new;
end;
$function$;
revoke all on function public.exigir_equipo_falla() from public, anon, authenticated;

drop trigger if exists eventos_turno_equipo_falla on public.eventos_turno;
create trigger eventos_turno_equipo_falla before insert on public.eventos_turno
  for each row execute function public.exigir_equipo_falla();

-- 3a. Producción por turno ---------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.turnos_produccion(p_desde date, p_hasta date, p_linea uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t record;
  b jsonb;
  o jsonb;
  h jsonb;
  v_marcha numeric;
  v_horario numeric;
  v_fuente text;
  v_disp numeric;
  v_productos jsonb;
  v_filas jsonb := '[]';
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso para ver los reportes de producción.'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  if p_hasta - p_desde > 92 then raise exception 'El reporte por turno va hasta 93 días: elija un período más corto.'; end if;

  for t in select tp.id, tp.fecha, tp.estado, tp.abierto_en, tp.linea_id, l.nombre as linea, l.codigo,
                  l.registro_produccion = 'estimado' as estimado, pl.nombre as turno
             from public.turnos_planta tp
             join public.lineas_planta l on l.id = tp.linea_id
             join public.turnos_plantilla pl on pl.id = tp.turno_id
            where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)
            order by tp.fecha desc, tp.abierto_en desc loop
    b := public.calcular_balance_planta(t.linea_id, array[t.id], 'dia');
    o := public.oee_turnos(array[t.id]);
    if t.estimado then
      h := public.horas_equipos_turno(t.id);
      select avg((e ->> 'marcha_h')::numeric),
             case when bool_and(e ->> 'fuente' = 'horometro') then 'horometro'
                  when bool_or(e ->> 'fuente' = 'horometro') then 'mixta' else 'horario' end
        into v_marcha, v_fuente
        from jsonb_array_elements(coalesce(h -> 'equipos', '[]')) e;
      v_horario := coalesce((h ->> 'turno_h')::numeric, (o ->> 'real_min')::numeric / 60);
      v_marcha := coalesce(v_marcha, (o ->> 'marcha_min')::numeric / 60);
      v_fuente := coalesce(v_fuente, 'horario');
      v_disp := case when v_horario > 0 then round(least(v_marcha / v_horario, 1) * 100, 1) end;
    else
      v_horario := coalesce((o ->> 'real_min')::numeric, 0) / 60;
      v_marcha := coalesce((o ->> 'marcha_min')::numeric, 0) / 60;
      v_fuente := 'horario';
      v_disp := (o ->> 'disponibilidad_pct')::numeric;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('producto', p.nombre, 'presentacion', s.presentacion, 'kg', s.kg, 'unidades', s.uni)
                              order by s.kg desc), '[]')
      into v_productos
      from (select e.producto_id, e.presentacion, sum(e.kg) as kg, sum(coalesce(e.unidades, 0)) as uni
              from public.eventos_turno e
             where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
             group by 1, 2) s
      left join public.productos p on p.id = s.producto_id;
    v_filas := v_filas || jsonb_build_object(
      'id', t.id, 'fecha', t.fecha, 'estado', t.estado, 'linea_id', t.linea_id, 'linea', t.linea, 'codigo', t.codigo,
      'estimado', t.estimado, 'turno', t.turno,
      'envasado_kg', coalesce((b ->> 'envasado_kg')::numeric, 0), 'envasado_unidades', coalesce((b ->> 'envasado_unidades')::numeric, 0),
      'llenado_kg', coalesce((b ->> 'llenado_kg')::numeric, 0), 'aditivos_kg', coalesce((b -> 'entradas' ->> 'aditivos_kg')::numeric, 0),
      'productos', v_productos,
      'horario_h', round(coalesce(v_horario, 0), 2), 'marcha_h', round(coalesce(v_marcha, 0), 2), 'fuente', v_fuente,
      'disponibilidad_pct', v_disp, 'parada_min', coalesce((b ->> 'parada_min')::numeric, 0));
  end loop;
  return v_filas;
end;
$function$;
revoke all on function public.turnos_produccion(date, date, uuid) from public, anon;
grant execute on function public.turnos_produccion(date, date, uuid) to authenticated;

-- 3b. Paradas del período con motivo, categoría, tipo y equipo ----------------------------------------------------
CREATE OR REPLACE FUNCTION public.paradas_produccion(p_desde date, p_hasta date, p_linea uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso para ver los reportes de producción.'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  if p_hasta - p_desde > 399 then raise exception 'El período va hasta 400 días.'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', e.id, 'turno_id', tp.id, 'fecha', tp.fecha, 'turno', pl.nombre, 'estado_turno', tp.estado,
             'linea_id', tp.linea_id, 'linea', l.nombre,
             'motivo_id', e.motivo_id, 'motivo', coalesce(m.nombre, 'Sin motivo'), 'categoria', m.categoria,
             'tipo', coalesce(e.parada_tipo, 'no_planificada'),
             'equipo_id', e.equipo_id, 'equipo', q.nombre,
             'inicio', e.parada_inicio, 'fin', e.parada_fin, 'abierta', e.parada_inicio is not null and e.parada_fin is null,
             'minutos', coalesce(e.minutos,
                                 case when e.parada_inicio is not null
                                      then round(extract(epoch from (coalesce(e.parada_fin, now()) - e.parada_inicio)) / 60) end, 0),
             'nota', e.nota)
           order by tp.fecha, e.parada_inicio nulls last, e.registrado_en)
      from public.eventos_turno e
      join public.turnos_planta tp on tp.id = e.turno_id
      join public.lineas_planta l on l.id = tp.linea_id
      join public.turnos_plantilla pl on pl.id = tp.turno_id
      left join public.motivos_planta m on m.id = e.motivo_id
      left join public.equipos_planta q on q.id = e.equipo_id
     where e.tipo = 'parada' and e.anulado_en is null
       and tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)), '[]');
end;
$function$;
revoke all on function public.paradas_produccion(date, date, uuid) from public, anon;
grant execute on function public.paradas_produccion(date, date, uuid) to authenticated;
