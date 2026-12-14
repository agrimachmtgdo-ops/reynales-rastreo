-- Plan de producción · Fase 3: materia prima, clases, rendimientos y producción nivelada.
--
-- 1. arribos_mp_programados: camiones de materia prima que se esperan (fecha y kg), para ver la cobertura en días.
-- 2. Líneas: qué materia prima consume cada una, con qué rendimiento se planifica y a qué línea va su rechazo
--    (p. ej. el rechazo de la soya para leche alimenta la línea de harina). Se cambian con guardar_materia_prima_linea().
-- 3. Productos: plan nivelado (repartir parejo en vez de «lo más tarde posible») y lote mínimo por día de producción,
--    con guardar_modo_plan() y el mismo historial de parámetros de la fase 2.
-- 4. datos_plan_produccion() suma materia prima en stock, arribos y lo producido en 60 días por producto (clases).

-- 1 · Arribos programados de materia prima ---------------------------------------------------------------------------
create table public.arribos_mp_programados (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos(id) on delete restrict,
  fecha date not null,
  kg numeric(12,1) not null check (kg > 0 and kg <= 5000000),
  proveedor text check (proveedor is null or length(btrim(proveedor)) between 2 and 80),
  nota text check (nota is null or length(nota) <= 300),
  estado text not null default 'programado' check (estado in ('programado', 'recibido', 'cancelado')),
  creado_por uuid references public.usuarios(id) on delete set null default auth.uid(),
  creado_en timestamptz not null default now()
);
create index arribos_mp_programados_fecha_idx on public.arribos_mp_programados (fecha) where estado = 'programado';
comment on table public.arribos_mp_programados is
  'Arribos de materia prima que se esperan (fecha y kg). El plan los suma a la materia prima en stock para ver cuántos días alcanza.';
alter table public.arribos_mp_programados enable row level security;
create policy arribos_mp_leer on public.arribos_mp_programados for select to authenticated using (public.lee_planta());
create policy arribos_mp_crear on public.arribos_mp_programados for insert to authenticated
  with check (public.puede_editar_planta() and creado_por is not distinct from auth.uid());
create policy arribos_mp_cambiar on public.arribos_mp_programados for update to authenticated
  using (public.puede_editar_planta()) with check (public.puede_editar_planta());
create policy arribos_mp_borrar on public.arribos_mp_programados for delete to authenticated using (public.puede_editar_planta());
revoke all on public.arribos_mp_programados from anon, authenticated;
grant select, insert, delete on public.arribos_mp_programados to authenticated;
grant update (fecha, kg, proveedor, nota, estado) on public.arribos_mp_programados to authenticated;

-- 2 · Materia prima, rendimiento y rechazo por línea -------------------------------------------------------------------
alter table public.lineas_planta
  add column materia_prima_id uuid references public.productos(id) on delete set null,
  add column rendimiento_plan_pct numeric(5,2) check (rendimiento_plan_pct is null or (rendimiento_plan_pct >= 1 and rendimiento_plan_pct <= 100)),
  add column rechazo_pct numeric(5,2) check (rechazo_pct is null or (rechazo_pct >= 0 and rechazo_pct <= 99)),
  add column rechazo_a_linea_id uuid references public.lineas_planta(id) on delete set null,
  add constraint lineas_planta_rechazo_otra_linea check (rechazo_a_linea_id is null or rechazo_a_linea_id <> id),
  add constraint lineas_planta_rechazo_y_rendimiento check (rechazo_pct is null or rendimiento_plan_pct is null or rechazo_pct + rendimiento_plan_pct <= 100);
comment on column public.lineas_planta.materia_prima_id is 'Materia prima que consume la línea (producto o su producto base). El plan la descuenta según el rendimiento.';
comment on column public.lineas_planta.rendimiento_plan_pct is 'Rendimiento para planificar (kg de producto por 100 kg de materia prima). Vacío: el medio del rango mínimo y máximo.';
comment on column public.lineas_planta.rechazo_pct is 'Parte de la materia prima que entra a la línea y sale como rechazo aprovechable por otra línea (% de lo que entra).';
comment on column public.lineas_planta.rechazo_a_linea_id is 'Línea que aprovecha el rechazo (suma a su materia prima el mismo día).';

create or replace function public.guardar_materia_prima_linea(p_linea uuid, p_materia_prima uuid, p_rendimiento_pct numeric,
                                                              p_rechazo_pct numeric, p_rechazo_a_linea uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador cambian la materia prima de una línea.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea) then raise exception 'La línea no existe.'; end if;
  if p_materia_prima is not null and not exists (select 1 from public.productos where id = p_materia_prima) then
    raise exception 'La materia prima no existe.';
  end if;
  if p_rechazo_a_linea is not null and (p_rechazo_a_linea = p_linea or not exists (select 1 from public.lineas_planta where id = p_rechazo_a_linea)) then
    raise exception 'El rechazo tiene que ir a otra línea.';
  end if;
  if coalesce(p_rechazo_pct, 0) > 0 and p_rechazo_a_linea is null then
    raise exception 'Diga a qué línea va el rechazo.';
  end if;
  -- Sin rendimiento, el rechazo sumaría kilos que no existen (100 % de producto más el rechazo).
  if coalesce(p_rechazo_pct, 0) > 0 and coalesce(p_rendimiento_pct, 0) <= 0 then
    raise exception 'Cargue el rendimiento de la línea antes del rechazo.';
  end if;
  if coalesce(p_rechazo_pct, 0) + coalesce(p_rendimiento_pct, 0) > 100 then
    raise exception 'Rendimiento más rechazo no pueden pasar 100 %%.';
  end if;
  update public.lineas_planta
     set materia_prima_id = p_materia_prima, rendimiento_plan_pct = p_rendimiento_pct,
         rechazo_pct = nullif(p_rechazo_pct, 0), rechazo_a_linea_id = case when coalesce(p_rechazo_pct, 0) > 0 then p_rechazo_a_linea end
   where id = p_linea;
end $$;
comment on function public.guardar_materia_prima_linea(uuid, uuid, numeric, numeric, uuid) is
  'Producción fija la materia prima de una línea, el rendimiento para planificar y a qué línea va su rechazo.';
revoke execute on function public.guardar_materia_prima_linea(uuid, uuid, numeric, numeric, uuid) from public, anon;
grant execute on function public.guardar_materia_prima_linea(uuid, uuid, numeric, numeric, uuid) to authenticated;

-- 3 · Plan nivelado y lote mínimo por producto, con historial ---------------------------------------------------------
alter table public.productos
  add column plan_nivelado boolean not null default false,
  add column lote_minimo_kg numeric(12,1) check (lote_minimo_kg is null or (lote_minimo_kg > 0 and lote_minimo_kg <= 5000000));
comment on column public.productos.plan_nivelado is 'El plan reparte la producción pareja desde hoy (ritmo mínimo que llega a todo) en vez de producir lo más tarde posible.';
comment on column public.productos.lote_minimo_kg is 'Lo mínimo que conviene producir en un día en que se arranca la línea; el plan junta los días más chicos.';

alter table public.productos_plan_historial
  add column plan_nivelado boolean,
  add column lote_minimo_kg numeric;

create or replace function public.trg_productos_plan_historial()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if (new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg, new.plan_nivelado, new.lote_minimo_kg)
     is distinct from (old.se_planifica, old.capacidad_kg_dia, old.dias_liberacion, old.stock_seguridad_kg, old.plan_nivelado, old.lote_minimo_kg) then
    insert into public.productos_plan_historial (producto_id, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg,
                                                 plan_nivelado, lote_minimo_kg, antes, motivo, cambiado_por)
    values (new.id, new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg, new.plan_nivelado, new.lote_minimo_kg,
            jsonb_build_object('se_planifica', old.se_planifica, 'capacidad_kg_dia', old.capacidad_kg_dia,
                               'dias_liberacion', old.dias_liberacion, 'stock_seguridad_kg', old.stock_seguridad_kg,
                               'plan_nivelado', old.plan_nivelado, 'lote_minimo_kg', old.lote_minimo_kg),
            nullif(current_setting('reynales.motivo_plan', true), ''), auth.uid());
  end if;
  return new;
end $$;
revoke execute on function public.trg_productos_plan_historial() from public, anon, authenticated;

create or replace function public.guardar_modo_plan(p_producto uuid, p_nivelado boolean, p_lote_minimo_kg numeric, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo producción, gerencia o el administrador cambian el modo del plan.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba por qué cambia el modo del plan.'; end if;
  if not exists (select 1 from public.productos where id = p_producto and producto_base_id is null) then
    raise exception 'El producto no existe o es una presentación (se cambia su producto base).';
  end if;
  perform set_config('reynales.motivo_plan', left(btrim(p_motivo), 300), true);
  update public.productos
     set plan_nivelado = coalesce(p_nivelado, false), lote_minimo_kg = nullif(p_lote_minimo_kg, 0)
   where id = p_producto;
  perform set_config('reynales.motivo_plan', '', true);
end $$;
comment on function public.guardar_modo_plan(uuid, boolean, numeric, text) is
  'Producción elige plan nivelado o lo más tarde posible y el lote mínimo por día de un producto, con motivo (queda en el historial).';
revoke execute on function public.guardar_modo_plan(uuid, boolean, numeric, text) from public, anon;
grant execute on function public.guardar_modo_plan(uuid, boolean, numeric, text) to authenticated;

-- 4 · Datos del plan con materia prima, arribos y producción por clase -------------------------------------------------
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
        'capacidad_kg_dia', p.capacidad_kg_dia, 'dias_liberacion', p.dias_liberacion, 'stock_seguridad_kg', p.stock_seguridad_kg,
        'plan_nivelado', p.plan_nivelado, 'lote_minimo_kg', p.lote_minimo_kg) order by p.nombre), '[]')
      from public.productos p),
    'lineas', (with med as (select * from public.capacidad_medida_lineas())
      select coalesce(jsonb_agg(jsonb_build_object(
        'linea_id', l.id, 'linea', l.nombre, 'producto_id', l.producto_id,
        'materia_prima_id', l.materia_prima_id, 'rendimiento_plan_pct', l.rendimiento_plan_pct,
        'rendimiento_min_pct', l.rendimiento_min_pct, 'rendimiento_max_pct', l.rendimiento_max_pct,
        'rechazo_pct', l.rechazo_pct, 'rechazo_a_linea_id', l.rechazo_a_linea_id,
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
      where pl.estado = 'vigente'),
    -- Fase 3: materia prima en stock (por producto y estado), arribos programados y lo producido en 60 días (por clase).
    'materias', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'estado', x.estado, 'kg', x.kg)), '[]')
      from (select producto_id, estado, sum(saldo_kg) as kg
              from public.lotes_producidos
             where clase = 'materia_prima' and saldo_kg > 0 and estado in ('liberado', 'en_produccion', 'en_analisis')
               and (vence is null or vence >= hoy)
             group by 1, 2) x),
    'arribos', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'producto_id', a.producto_id, 'fecha', a.fecha, 'kg', a.kg,
        'proveedor', a.proveedor, 'nota', a.nota, 'creado_por', u.nombre) order by a.fecha, a.creado_en), '[]')
      from public.arribos_mp_programados a left join public.usuarios u on u.id = a.creado_por
      where a.estado = 'programado' and a.fecha >= hoy - 30),
    'producido', (select coalesce(jsonb_agg(jsonb_build_object('producto_id', x.producto_id, 'kg', x.kg)), '[]')
      from (select producto_id, sum(kg_producidos) as kg
              from public.lotes_producidos
             where clase = 'terminado' and origen = 'produccion' and fecha_produccion >= hoy - 60 and fecha_produccion < hoy
             group by 1) x));
end $$;

comment on function public.datos_plan_produccion() is
  'Plan de producción, fases 1 a 3: productos (con modo nivelado y lote mínimo), capacidad y materia prima de líneas, existencias por fecha de producción, demanda sumada por producto y fecha, paradas, plan aprobado vigente, materia prima en stock, arribos programados y lo producido en 60 días. Hoy = día de planta (desde las 03:00).';
revoke execute on function public.datos_plan_produccion() from public, anon;
grant execute on function public.datos_plan_produccion() to authenticated;
