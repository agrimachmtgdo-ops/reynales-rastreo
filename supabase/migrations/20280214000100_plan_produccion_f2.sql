-- Plan de producción · Fase 2 (plan guardado y cumplimiento).
--
-- 1. Día de planta: empieza a las 03:00 de La Paz (dia_planta()). El turno que pasa la medianoche sigue siendo del día
--    en que empezó, y el plan no «pierde» ese día a las 00:00.
-- 2. Plan aprobado: planes_produccion (versión, estado, quién y cuándo), plan_produccion_dias (kg por día y línea) y
--    plan_cambios (cada cambio a un día ya aprobado, con motivo). aprobar_plan_produccion() guarda una versión nueva:
--    los días de hoy a hoy + 3 quedan congelados (se copian del plan anterior); se cambian solo con cambiar_dia_plan()
--    y un motivo. La meta del turno y del parte diario sale de aquí, no de recalcular el plan a cada rato.
-- 3. cumplimiento_plan(): plan contra lo producido (lotes terminados por turno), por día, línea y turno.
-- 4. Paradas por línea y por horas (paradas_planta.linea_id, horas); vacío = toda la planta, todo el día.
-- 5. Parámetros del plan (capacidad, días hasta liberar, stock de seguridad) editables por Producción con
--    guardar_parametros_plan() y un historial de cambios (productos_plan_historial).
-- 6. datos_plan_produccion() suma el plan vigente y las paradas por línea y horas.
--
-- Reversible: revertir/20280214000100_plan_produccion_f2.sql.

-- 1 · Día de planta -------------------------------------------------------------------------------------------------
create or replace function public.dia_planta(p_momento timestamptz)
returns date language sql stable
set search_path = public as $$
  select ((p_momento at time zone 'America/La_Paz') - interval '3 hours')::date
$$;
comment on function public.dia_planta(timestamptz) is 'Día de planta de un momento: empieza a las 03:00 de La Paz.';
revoke execute on function public.dia_planta(timestamptz) from public, anon;
grant execute on function public.dia_planta(timestamptz) to authenticated;

-- 2 · Plan aprobado -------------------------------------------------------------------------------------------------
create table public.planes_produccion (
  id uuid primary key default gen_random_uuid(),
  version integer not null unique check (version > 0),
  desde date not null,
  hasta date not null,
  estado text not null default 'vigente' check (estado in ('vigente', 'reemplazado')),
  nota text check (nota is null or length(nota) <= 300),
  aprobado_por uuid references public.usuarios(id) on delete set null,
  aprobado_en timestamptz not null default now(),
  check (hasta >= desde)
);
create unique index planes_produccion_un_vigente on public.planes_produccion ((true)) where estado = 'vigente';
comment on table public.planes_produccion is 'Versiones aprobadas del plan de producción. Solo una vigente.';

create table public.plan_produccion_dias (
  plan_id uuid not null references public.planes_produccion(id) on delete cascade,
  fecha date not null,
  linea_id uuid not null references public.lineas_planta(id) on delete cascade,
  producto_id uuid references public.productos(id) on delete set null,
  kg numeric(12, 1) not null check (kg >= 0),
  primary key (plan_id, fecha, linea_id)
);
create index plan_produccion_dias_fecha on public.plan_produccion_dias (fecha, linea_id);
comment on table public.plan_produccion_dias is 'Kg a producir por día de planta y línea en cada versión del plan.';

create table public.plan_cambios (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.planes_produccion(id) on delete cascade,
  fecha date not null,
  linea_id uuid not null references public.lineas_planta(id) on delete cascade,
  kg_antes numeric(12, 1),
  kg_despues numeric(12, 1) not null,
  motivo text not null check (length(btrim(motivo)) between 3 and 300),
  cambiado_por uuid references public.usuarios(id) on delete set null default auth.uid(),
  cambiado_en timestamptz not null default now()
);
comment on table public.plan_cambios is 'Cambios a días ya aprobados del plan (también los congelados), con motivo.';

alter table public.planes_produccion enable row level security;
alter table public.plan_produccion_dias enable row level security;
alter table public.plan_cambios enable row level security;
create policy planes_produccion_leer on public.planes_produccion for select to authenticated using (public.lee_planta());
create policy plan_produccion_dias_leer on public.plan_produccion_dias for select to authenticated using (public.lee_planta());
create policy plan_cambios_leer on public.plan_cambios for select to authenticated using (public.lee_planta());
-- Se escribe solo con las funciones de abajo.
revoke insert, update, delete, truncate on public.planes_produccion, public.plan_produccion_dias, public.plan_cambios from anon, authenticated;

-- Kg aprobados por día y línea: de la versión más nueva que tenga ese día (un plan aprobado después empieza en su
-- propio «hoy», así que los días pasados quedan con el plan que regía entonces).
create or replace function public.plan_dias_vigentes(p_desde date, p_hasta date)
returns table (fecha date, linea_id uuid, producto_id uuid, kg numeric, version integer)
language sql stable security definer
set search_path = public as $$
  select distinct on (d.fecha, d.linea_id) d.fecha, d.linea_id, d.producto_id, d.kg, p.version
    from public.plan_produccion_dias d join public.planes_produccion p on p.id = d.plan_id
   where d.fecha between p_desde and p_hasta and public.lee_planta()
   order by d.fecha, d.linea_id, p.version desc
$$;
revoke execute on function public.plan_dias_vigentes(date, date) from public, anon;
grant execute on function public.plan_dias_vigentes(date, date) to authenticated;

create or replace function public.aprobar_plan_produccion(p_dias jsonb, p_nota text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  hoy date := public.dia_planta(now());
  v_prev uuid;
  v_id uuid;
  v_version integer;
  v_hasta date;
  v_cong integer;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador aprueban el plan.' using errcode = '42501';
  end if;
  if jsonb_typeof(p_dias) is distinct from 'array'
     or not exists (select 1 from jsonb_to_recordset(p_dias) x(fecha date) where x.fecha >= hoy) then
    raise exception 'El plan no tiene días de hoy en adelante.';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_dias) x(fecha date, linea_id uuid, kg numeric)
              where x.fecha is null or x.linea_id is null or x.kg is null or x.kg < 0 or x.fecha > hoy + 90) then
    raise exception 'Cada día del plan lleva fecha (hasta 90 días adelante), línea y kg (0 o más).';
  end if;
  if exists (select 1 from jsonb_to_recordset(p_dias) x(fecha date, linea_id uuid, kg numeric)
              left join public.lineas_planta l on l.id = x.linea_id and l.activo where l.id is null and x.fecha >= hoy) then
    raise exception 'El plan nombra una línea que no existe o está inactiva.';
  end if;

  perform pg_advisory_xact_lock(hashtext('aprobar_plan_produccion'));
  select id into v_prev from public.planes_produccion where estado = 'vigente' for update;
  select coalesce(max(version), 0) + 1 into v_version from public.planes_produccion;
  select max(x.fecha) into v_hasta from jsonb_to_recordset(p_dias) x(fecha date) where x.fecha >= hoy;
  update public.planes_produccion set estado = 'reemplazado' where id = v_prev;
  insert into public.planes_produccion (version, desde, hasta, nota, aprobado_por)
  values (v_version, hoy, greatest(v_hasta, hoy), nullif(btrim(coalesce(p_nota, '')), ''), auth.uid())
  returning id into v_id;

  -- Congelado: de hoy a hoy + 3 se copia lo del plan anterior.
  insert into public.plan_produccion_dias (plan_id, fecha, linea_id, producto_id, kg)
  select v_id, d.fecha, d.linea_id, d.producto_id, d.kg
    from public.plan_produccion_dias d
   where d.plan_id = v_prev and d.fecha between hoy and hoy + 3;
  get diagnostics v_cong = row_count;

  -- Lo nuevo: días desde hoy (un día que ya pasó por el cambio de las 03:00 se ignora). Si hay plan anterior, los días
  -- congelados no se toman de aquí aunque falten en el plan anterior: se cambian solo con cambiar_dia_plan().
  insert into public.plan_produccion_dias (plan_id, fecha, linea_id, producto_id, kg)
  select v_id, x.fecha, x.linea_id, l.producto_id, round(sum(x.kg), 1)
    from jsonb_to_recordset(p_dias) x(fecha date, linea_id uuid, kg numeric)
    join public.lineas_planta l on l.id = x.linea_id
   where x.fecha >= hoy
     and (v_prev is null or x.fecha > hoy + 3)
     and not exists (select 1 from public.plan_produccion_dias d where d.plan_id = v_id and d.fecha = x.fecha and d.linea_id = x.linea_id)
   group by x.fecha, x.linea_id, l.producto_id;

  -- Un día y línea que el plan anterior tenía y el nuevo no nombra queda en 0, para que no siga valiendo el plan viejo
  -- (por ejemplo, si una línea se desactivó o un producto dejó de planificarse).
  insert into public.plan_produccion_dias (plan_id, fecha, linea_id, producto_id, kg)
  select v_id, d.fecha, d.linea_id, d.producto_id, 0
    from public.plan_dias_vigentes(hoy + 4, hoy + 90) d
   where not exists (select 1 from public.plan_produccion_dias n where n.plan_id = v_id and n.fecha = d.fecha and n.linea_id = d.linea_id);

  return jsonb_build_object('plan_id', v_id, 'version', v_version, 'congelados', v_cong, 'congelado_hasta', hoy + 3);
end $$;
comment on function public.aprobar_plan_produccion(jsonb, text) is
  'Guarda una versión nueva del plan (días de hoy en adelante, por línea). Hoy a hoy + 3 queda como en el plan anterior (congelado).';

create or replace function public.cambiar_dia_plan(p_fecha date, p_linea uuid, p_kg numeric, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  hoy date := public.dia_planta(now());
  v_plan uuid;
  v_antes numeric;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador cambian el plan.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba por qué cambia el plan.'; end if;
  if p_fecha is null or p_fecha < hoy or p_fecha > hoy + 90 then raise exception 'Solo se cambian días de hoy a 90 días adelante.'; end if;
  if p_kg is null or p_kg < 0 then raise exception 'Los kg van de 0 en adelante.'; end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea and activo) then raise exception 'La línea no existe o está inactiva.'; end if;
  perform pg_advisory_xact_lock(hashtext('aprobar_plan_produccion'));
  select id into v_plan from public.planes_produccion where estado = 'vigente' for update;
  if v_plan is null then raise exception 'Todavía no hay un plan aprobado.'; end if;
  select kg into v_antes from public.plan_produccion_dias where plan_id = v_plan and fecha = p_fecha and linea_id = p_linea;
  insert into public.plan_produccion_dias (plan_id, fecha, linea_id, producto_id, kg)
  values (v_plan, p_fecha, p_linea, (select producto_id from public.lineas_planta where id = p_linea), round(p_kg, 1))
  on conflict (plan_id, fecha, linea_id) do update set kg = excluded.kg;
  insert into public.plan_cambios (plan_id, fecha, linea_id, kg_antes, kg_despues, motivo, cambiado_por)
  values (v_plan, p_fecha, p_linea, v_antes, round(p_kg, 1), left(btrim(p_motivo), 300), auth.uid());
end $$;
comment on function public.cambiar_dia_plan(date, uuid, numeric, text) is 'Cambia los kg de un día y línea del plan vigente (también un día congelado), con motivo.';

revoke execute on function public.aprobar_plan_produccion(jsonb, text), public.cambiar_dia_plan(date, uuid, numeric, text) from public, anon;
grant execute on function public.aprobar_plan_produccion(jsonb, text), public.cambiar_dia_plan(date, uuid, numeric, text) to authenticated;

-- 3 · Cumplimiento --------------------------------------------------------------------------------------------------
create or replace function public.cumplimiento_plan(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 120 then
    raise exception 'Elija un período de hasta 120 días.';
  end if;
  return (
    with real_lote as (
      -- Lo producido: lotes terminados, por el turno que los registró; sin turno, por su día de producción y la única
      -- línea activa de su producto (si tiene una sola).
      select coalesce(tp.linea_id, (select case when count(*) = 1 then min(l.id::text)::uuid end
                                       from public.lineas_planta l join public.productos p on p.id = lp.producto_id
                                      where l.activo and l.producto_id = coalesce(p.producto_base_id, p.id))) as linea_id,
             coalesce(tp.fecha, lp.fecha_produccion) as fecha, lp.turno_id, lp.kg_producidos as kg
        from public.lotes_producidos lp left join public.turnos_planta tp on tp.id = lp.turno_id
       where lp.clase = 'terminado' and coalesce(tp.fecha, lp.fecha_produccion) between p_desde and p_hasta
    ), real_dia as (
      select linea_id, fecha, sum(kg) as kg from real_lote where linea_id is not null group by 1, 2
    ), plan_dia as (
      select linea_id, fecha, kg from public.plan_dias_vigentes(p_desde, p_hasta)
    ), dias as (
      select coalesce(p.fecha, r.fecha) as fecha, coalesce(p.linea_id, r.linea_id) as linea_id, p.kg as plan_kg, coalesce(r.kg, 0) as real_kg
        from plan_dia p full join real_dia r on r.fecha = p.fecha and r.linea_id = p.linea_id
    ), minutos as (
      select l.id as linea_id, coalesce(sum(public.turno_minutos(t.hora_inicio, t.hora_fin)), 0) as total
        from public.lineas_planta l left join lateral public.turnos_de_linea(l.id) t on true group by l.id
    ), turnos as (
      select tp.id, tp.fecha, tp.linea_id, tp.estado, tp.hora_inicio, tp.hora_fin, tpl.nombre as turno,
             (select coalesce(sum(kg), 0) from real_lote r where r.turno_id = tp.id) as real_kg,
             case when pd.kg is not null and m.total > 0
                  then round(pd.kg * least(public.turno_minutos(tp.hora_inicio, tp.hora_fin), m.total) / m.total, 1) end as meta_kg
        from public.turnos_planta tp
        left join public.turnos_plantilla tpl on tpl.id = tp.turno_id
        left join plan_dia pd on pd.fecha = tp.fecha and pd.linea_id = tp.linea_id
        left join minutos m on m.linea_id = tp.linea_id
       where tp.fecha between p_desde and p_hasta
    )
    select jsonb_build_object(
      'desde', p_desde, 'hasta', p_hasta,
      'dias', (select coalesce(jsonb_agg(jsonb_build_object('fecha', d.fecha, 'linea_id', d.linea_id, 'linea', l.nombre,
                 'plan_kg', d.plan_kg, 'real_kg', d.real_kg) order by d.fecha, l.orden, l.nombre), '[]')
                 from dias d join public.lineas_planta l on l.id = d.linea_id),
      'turnos', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'fecha', t.fecha, 'linea_id', t.linea_id, 'linea', l.nombre,
                 'turno', t.turno, 'hora_inicio', t.hora_inicio, 'hora_fin', t.hora_fin, 'estado', t.estado,
                 'meta_kg', t.meta_kg, 'real_kg', t.real_kg) order by t.fecha, l.orden, t.hora_inicio), '[]')
                 from turnos t join public.lineas_planta l on l.id = t.linea_id),
      'cambios', (select coalesce(jsonb_agg(jsonb_build_object('fecha', c.fecha, 'linea', l.nombre, 'kg_antes', c.kg_antes,
                 'kg_despues', c.kg_despues, 'motivo', c.motivo, 'por', u.nombre, 'en', c.cambiado_en) order by c.cambiado_en desc), '[]')
                 from public.plan_cambios c join public.lineas_planta l on l.id = c.linea_id
                 left join public.usuarios u on u.id = c.cambiado_por
                 where c.fecha between p_desde and p_hasta)));
end $$;
comment on function public.cumplimiento_plan(date, date) is 'Plan aprobado contra lo producido (lotes terminados), por día y línea, y por turno con su meta.';
revoke execute on function public.cumplimiento_plan(date, date) from public, anon;
grant execute on function public.cumplimiento_plan(date, date) to authenticated;

-- 4 · Paradas por línea y por horas -------------------------------------------------------------------------------
alter table public.paradas_planta
  add column linea_id uuid references public.lineas_planta(id) on delete cascade,
  add column horas numeric(4, 1) check (horas is null or (horas > 0 and horas <= 24));
alter table public.paradas_planta drop constraint paradas_planta_fecha_key;
create unique index paradas_planta_dia_linea on public.paradas_planta (fecha, coalesce(linea_id, '00000000-0000-0000-0000-000000000000'::uuid));
comment on column public.paradas_planta.linea_id is 'Línea que para; vacío = toda la planta.';
comment on column public.paradas_planta.horas is 'Horas de parada ese día; vacío = todo el día.';
-- Quien carga una parada queda como su autor (el plan muestra el nombre): no se puede poner a otro.
drop policy if exists paradas_planta_crear on public.paradas_planta;
create policy paradas_planta_crear on public.paradas_planta for insert to authenticated
  with check ((public.puede_registrar_lotes() or public.es_administrador()) and creado_por is not distinct from auth.uid());

-- 5 · Parámetros del plan por Producción, con historial -------------------------------------------------------------
create table public.productos_plan_historial (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos(id) on delete cascade,
  se_planifica boolean, capacidad_kg_dia numeric, dias_liberacion smallint, stock_seguridad_kg numeric,
  antes jsonb not null,
  motivo text,
  cambiado_por uuid references public.usuarios(id) on delete set null default auth.uid(),
  cambiado_en timestamptz not null default now()
);
alter table public.productos_plan_historial enable row level security;
create policy productos_plan_historial_leer on public.productos_plan_historial for select to authenticated using (public.es_personal());
revoke insert, update, delete, truncate on public.productos_plan_historial from anon, authenticated;
comment on table public.productos_plan_historial is 'Cada cambio de los parámetros del plan de un producto: valores nuevos, los de antes, quién y por qué.';

create or replace function public.trg_productos_plan_historial()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if (new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg)
     is distinct from (old.se_planifica, old.capacidad_kg_dia, old.dias_liberacion, old.stock_seguridad_kg) then
    insert into public.productos_plan_historial (producto_id, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg, antes, motivo, cambiado_por)
    values (new.id, new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg,
            jsonb_build_object('se_planifica', old.se_planifica, 'capacidad_kg_dia', old.capacidad_kg_dia,
                               'dias_liberacion', old.dias_liberacion, 'stock_seguridad_kg', old.stock_seguridad_kg),
            nullif(current_setting('reynales.motivo_plan', true), ''), auth.uid());
  end if;
  return new;
end $$;
create trigger productos_plan_historial after update on public.productos
  for each row execute function public.trg_productos_plan_historial();
revoke execute on function public.trg_productos_plan_historial() from public, anon, authenticated;

create or replace function public.guardar_parametros_plan(p_producto uuid, p_capacidad_kg numeric, p_dias_liberacion integer,
                                                          p_seguridad_kg numeric, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador cambian los parámetros del plan.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba por qué cambia los parámetros.'; end if;
  if not exists (select 1 from public.productos where id = p_producto and producto_base_id is null) then
    raise exception 'El producto no existe o es una presentación (se cambia su producto base).';
  end if;
  perform set_config('reynales.motivo_plan', left(btrim(p_motivo), 300), true);
  update public.productos
     set capacidad_kg_dia = p_capacidad_kg, dias_liberacion = p_dias_liberacion, stock_seguridad_kg = coalesce(p_seguridad_kg, 0)
   where id = p_producto;
  perform set_config('reynales.motivo_plan', '', true);
end $$;
comment on function public.guardar_parametros_plan(uuid, numeric, integer, numeric, text) is
  'Producción cambia capacidad, días hasta liberar y stock de seguridad de un producto, con motivo (queda en el historial).';
revoke execute on function public.guardar_parametros_plan(uuid, numeric, integer, numeric, text) from public, anon;
grant execute on function public.guardar_parametros_plan(uuid, numeric, integer, numeric, text) to authenticated;

-- 6 · Datos del plan con día de planta, paradas por línea y horas, y plan vigente ------------------------------------
create or replace function public.datos_plan_produccion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  -- Día de planta: empieza a las 03:00 de La Paz (el turno de la noche sigue siendo del día en que empezó).
  hoy date := public.dia_planta(now());
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'hoy', hoy,
    'productos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'nombre', p.nombre, 'producto_base_id', p.producto_base_id, 'activo', p.activo, 'se_planifica', p.se_planifica,
        'capacidad_kg_dia', p.capacidad_kg_dia, 'dias_liberacion', p.dias_liberacion, 'stock_seguridad_kg', p.stock_seguridad_kg) order by p.nombre), '[]')
      from public.productos p),
    'lineas', (with med as (select * from public.capacidad_medida_lineas())
      select coalesce(jsonb_agg(jsonb_build_object(
        'linea_id', l.id, 'linea', l.nombre, 'producto_id', l.producto_id,
        'horas_dia', h.horas,
        'nominal_kg_dia', case when l.capacidad_kg_h is not null and h.horas > 0
                               then round(l.capacidad_kg_h * coalesce(l.factor_capacidad, 1) * h.horas) end,
        'medida_kg_dia', case when m.medida and m.kg_h_medido > 0 and h.horas > 0 then round(m.kg_h_medido * h.horas) end) order by l.orden, l.nombre), '[]')
      from public.lineas_planta l
      cross join lateral (select coalesce(sum(public.turno_minutos(t.hora_inicio, t.hora_fin)), 0)::numeric / 60 as horas
                            from public.turnos_de_linea(l.id) t) h0
      cross join lateral (select least(h0.horas, 24) as horas) h
      left join med m on m.linea_id = l.id
      where l.activo and l.producto_id is not null),
    'existencias', (select coalesce(jsonb_agg(jsonb_build_object(
        'producto_id', x.producto_id, 'estado', x.estado, 'fecha_produccion', x.fecha_produccion, 'kg', x.kg)), '[]')
      from (select producto_id, estado, fecha_produccion, sum(saldo_kg) as kg
              from public.lotes_producidos
             where clase = 'terminado' and saldo_kg > 0 and estado in ('liberado', 'en_produccion', 'en_analisis')
               and (vence is null or vence >= hoy)
             group by 1, 2, 3) x),
    'demanda', (with env as (
        select pe.producto_id, e.fecha_carga_planificada as fecha,
               case when e.fecha_carga_planificada is null then coalesce(e.entrega_vigente, pe.entrega_hasta) end as hasta,
               e.toneladas * 1000 as kg_envio,
               public.tolerancia_pedido(pe.id) as tol,
               (select coalesce(sum(a.kg_lotes), 0) from public.misiones m join public.asignaciones a on a.mision_id = m.id
                 where m.envio_id = e.id and m.etapa <> 'cancelado' and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1) as cargado
          from public.programa_envios e join public.pedidos pe on pe.id = e.pedido_id
         where e.estado in ('planificado', 'pendiente', 'en_curso') and pe.estado not in ('borrador', 'cancelado')
           and pe.producto_id is not null
      ), sin_programar as (
        select pe.producto_id, null::date as fecha, pe.entrega_hasta as hasta,
               pe.toneladas * 1000 - coalesce((select sum(e.toneladas) from public.programa_envios e
                                                where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) * 1000 as kg,
               public.tolerancia_pedido(pe.id) as tol, pe.toneladas * 1000 as total
          from public.pedidos pe
         where pe.estado in ('confirmado', 'en_ejecucion') and pe.producto_id is not null
      ), filas as (
        select producto_id, fecha, hasta, 'envio' as origen,
               case when cargado >= kg_envio * (1 - tol) then 0 else greatest(kg_envio - cargado, 0) end as kg
          from env
        union all
        select producto_id, fecha, hasta, 'pedido', kg from sin_programar where kg > total * tol
      )
      select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'fecha', fecha, 'hasta', hasta, 'origen', origen, 'kg', kg)
                                order by fecha nulls last, hasta), '[]')
        from (select producto_id, fecha, hasta, origen, sum(kg) as kg from filas where kg > 0 group by 1, 2, 3, 4) f),
    'paradas', (select coalesce(jsonb_agg(jsonb_build_object('id', pp.id, 'fecha', pp.fecha, 'motivo', pp.motivo, 'linea_id', pp.linea_id,
        'linea', l.nombre, 'horas', pp.horas, 'creado_por', u.nombre) order by pp.fecha, l.nombre nulls first), '[]')
      from public.paradas_planta pp left join public.lineas_planta l on l.id = pp.linea_id left join public.usuarios u on u.id = pp.creado_por
      where pp.fecha >= hoy),
    'plan', (select jsonb_build_object('id', pl.id, 'version', pl.version, 'aprobado_en', pl.aprobado_en, 'aprobado_por', u.nombre, 'nota', pl.nota,
        'congelado_hasta', hoy + 3,
        'dias', (select coalesce(jsonb_agg(jsonb_build_object('fecha', d.fecha, 'linea_id', d.linea_id, 'producto_id', d.producto_id, 'kg', d.kg,
                   'congelado', d.fecha <= hoy + 3) order by d.fecha, d.linea_id), '[]')
                   from public.plan_dias_vigentes(hoy - 1, hoy + 70) d))
      from public.planes_produccion pl left join public.usuarios u on u.id = pl.aprobado_por
      where pl.estado = 'vigente'));
end $$;

comment on function public.datos_plan_produccion() is
  'Plan de producción, fases 1 y 2: productos, capacidad de líneas, existencias por fecha de producción, demanda sumada por producto y fecha (envíos y pedidos sin programar, con tolerancia), paradas por línea y horas, y plan aprobado vigente. Hoy = día de planta (desde las 03:00).';
revoke execute on function public.datos_plan_produccion() from public, anon;
grant execute on function public.datos_plan_produccion() to authenticated;
