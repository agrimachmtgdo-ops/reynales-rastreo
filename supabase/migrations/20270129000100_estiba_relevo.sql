-- =============================================================================
-- Almacén · estiba con relevo de cuadrilla (plan aprobado por Ronald el 2026-12-02)
--
--  * Un camión se puede cargar con hasta DOS cuadrillas: la que empieza (por ejemplo, el personal
--    de planta en su horario) y la que la releva (una cuadrilla externa).
--  * Al cerrar la carga se anotan la cuadrilla del relevo y los sacos que cargó la primera; la
--    segunda recibe el resto del conteo. Con varias presentaciones, los sacos de la primera se
--    reparten en la proporción de los lotes (el redondeo va a la segunda). El granel va entero a la
--    segunda (la que cerró la carga). La hora del relevo es opcional.
--  * cuadrillas.tipo: 'planta' (personal propio, NO cobra estiba: sus sacos se registran con Bs 0)
--    o 'externa' (cobra por saco). Las cuadrillas existentes quedan como 'externa'.
--  * Una semana pagada a cualquiera de las dos cuadrillas deja fijo el reparto de ese camión.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270129000100_estiba_relevo.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Columnas
-- ---------------------------------------------------------------------------
alter table public.cuadrillas
  add column tipo text not null default 'externa' check (tipo in ('planta', 'externa'));
comment on column public.cuadrillas.tipo is 'planta: personal propio en su horario, no cobra estiba (Bs 0). externa: cobra por saco.';

alter table public.asignaciones
  add column cuadrilla_relevo_id uuid references public.cuadrillas (id) on delete restrict,
  add column sacos_antes_relevo integer,
  add column relevo_en timestamptz,
  add constraint asignaciones_relevo_ck check (
    (cuadrilla_relevo_id is null and sacos_antes_relevo is null and relevo_en is null)
    or (cuadrilla_relevo_id is not null and cuadrilla_id is not null and cuadrilla_relevo_id <> cuadrilla_id
        and sacos_antes_relevo is not null and sacos_antes_relevo >= 0)
  );
create index asignaciones_cuadrilla_relevo_idx on public.asignaciones (cuadrilla_relevo_id) where cuadrilla_relevo_id is not null;
comment on column public.asignaciones.cuadrilla_relevo_id is 'Cuadrilla que continuó la carga (relevo). Se escribe con registrar_relevo_estiba.';
comment on column public.asignaciones.sacos_antes_relevo is 'Sacos o big bags que cargó la primera cuadrilla antes del relevo.';
comment on column public.asignaciones.relevo_en is 'Hora del relevo de cuadrilla (opcional).';

-- ---------------------------------------------------------------------------
-- Reparto de un camión entre sus cuadrillas
-- ---------------------------------------------------------------------------
-- Una fila por cuadrilla y presentación. Sin relevo: todo a la cuadrilla del camión (o a null).
create or replace function public.reparto_estiba(p_asignacion uuid)
returns table (cuadrilla_id uuid, presentacion text, cantidad numeric)
language plpgsql stable security definer
set search_path = public as $$
#variable_conflict use_column
declare
  a record;
  r record;
  v_total numeric;
  v_cant integer;
  v_k numeric;
  v_asig numeric := 0;
  v_n integer := 0;
  q numeric;
begin
  select x.cuadrilla_id as primera, x.cuadrilla_relevo_id as segunda, x.sacos_antes_relevo as sacos
    into a from public.asignaciones x where x.id = p_asignacion;
  if not found then return; end if;
  if a.segunda is null then
    return query select a.primera, u.presentacion, u.cantidad from public.unidades_estiba(p_asignacion) u;
    return;
  end if;
  select count(*), coalesce(sum(u.cantidad), 0) into v_cant, v_total
    from public.unidades_estiba(p_asignacion) u where u.presentacion <> 'granel' and u.cantidad > 0;
  v_k := greatest(0, least(coalesce(a.sacos, 0), v_total));
  for r in select u.presentacion as p, u.cantidad as c from public.unidades_estiba(p_asignacion) u
            where u.presentacion <> 'granel' and u.cantidad > 0
            order by array_position(array['saco_50', 'saco_40', 'big_bag_1200'], u.presentacion) loop
    v_n := v_n + 1;
    q := case when v_n = v_cant then v_k - v_asig else round(r.c * v_k / v_total) end;
    q := greatest(0, least(r.c, q));
    v_asig := v_asig + q;
    if q > 0 then
      cuadrilla_id := a.primera; presentacion := r.p; cantidad := q; return next;
    end if;
    if r.c - q > 0 then
      cuadrilla_id := a.segunda; presentacion := r.p; cantidad := r.c - q; return next;
    end if;
  end loop;
  return query select a.segunda, u.presentacion, u.cantidad from public.unidades_estiba(p_asignacion) u where u.presentacion = 'granel';
end $$;

-- ---------------------------------------------------------------------------
-- Escritura
-- ---------------------------------------------------------------------------
-- guardar_cuadrilla con tipo (planta / externa). p_tipo null al corregir = conserva el tipo.
drop function if exists public.guardar_cuadrilla(uuid, text, text, text, boolean);
create or replace function public.guardar_cuadrilla(p_id uuid, p_nombre text, p_jefe text, p_telefono text, p_activa boolean, p_tipo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tel text := nullif(btrim(coalesce(p_telefono, '')), '');
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran cuadrillas.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_nombre, ''))) < 2 then raise exception 'Escriba el nombre de la cuadrilla.'; end if;
  if length(btrim(coalesce(p_jefe, ''))) < 2 then raise exception 'Escriba el nombre del jefe de cuadrilla.'; end if;
  if v_tel is not null and v_tel !~ '^\+?[0-9 ]{6,20}$' then raise exception 'El teléfono lleva solo números (y + al inicio).'; end if;
  if p_tipo is not null and p_tipo not in ('planta', 'externa') then raise exception 'El tipo es Planta o Externa.'; end if;
  if exists (select 1 from public.cuadrillas where lower(btrim(nombre)) = lower(btrim(p_nombre)) and id is distinct from p_id) then
    raise exception 'Ya hay una cuadrilla «%».', btrim(p_nombre);
  end if;
  if p_id is null then
    insert into public.cuadrillas (nombre, jefe, telefono, activa, tipo)
    values (btrim(p_nombre), btrim(p_jefe), v_tel, coalesce(p_activa, true), coalesce(p_tipo, 'externa')) returning id into v_id;
  else
    update public.cuadrillas set nombre = btrim(p_nombre), jefe = btrim(p_jefe), telefono = v_tel, activa = coalesce(p_activa, true),
                                 tipo = coalesce(p_tipo, tipo)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe esa cuadrilla.'; end if;
  end if;
  return v_id;
end $$;

-- Cuadrilla que empezó a cargar: igual que antes, pero no puede ser la misma del relevo.
create or replace function public.asignar_cuadrilla(p_asignacion uuid, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  c public.cuadrillas;
  v_semana date;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador eligen la cuadrilla.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La cuadrilla es del camión que se carga en fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  select * into c from public.cuadrillas where id = p_cuadrilla;
  if c.id is null then raise exception 'Elija la cuadrilla de estiba.'; end if;
  if a.cuadrilla_id is not distinct from p_cuadrilla then return; end if;
  if not c.activa then raise exception 'La cuadrilla % está inactiva.', c.nombre; end if;
  if a.cuadrilla_relevo_id = p_cuadrilla then
    raise exception 'La cuadrilla % ya figura como relevo de este camión.', c.nombre;
  end if;
  if a.fin_carga is not null then
    v_semana := public.semana_estiba(a.fin_carga);
    if (a.cuadrilla_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_id)) or public.estiba_pagada(v_semana, p_cuadrilla) then
      raise exception 'La estiba de esa semana ya se pagó: no se cambia la cuadrilla.';
    end if;
  end if;
  update public.asignaciones set cuadrilla_id = p_cuadrilla where id = p_asignacion;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'cuadrilla_asignada', 'cuadrilla', c.nombre, 'jefe', c.jefe,
                             'anterior', (select nombre from public.cuadrillas where id = a.cuadrilla_id)),
          auth.uid());
end $$;

-- Relevo: cuadrilla que continuó la carga y sacos que cargó la primera. p_cuadrilla null = sin relevo.
create or replace function public.registrar_relevo_estiba(p_asignacion uuid, p_cuadrilla uuid, p_sacos integer, p_hora timestamptz)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  c public.cuadrillas;
  v_semana date;
  v_total numeric;
  v_sacos integer := p_sacos;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran el relevo.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La cuadrilla es del camión que se carga en fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;
  -- Sin cambios (p. ej. al corregir solo los precintos): no se toca nada.
  if (p_cuadrilla is null and a.cuadrilla_relevo_id is null)
     or (p_cuadrilla = a.cuadrilla_relevo_id
         and (p_sacos is not distinct from a.sacos_antes_relevo or (p_sacos is null and a.sacos_antes_relevo = 0))
         and p_hora is not distinct from a.relevo_en) then
    return;
  end if;
  if a.fin_carga is not null then
    v_semana := public.semana_estiba(a.fin_carga);
    if (a.cuadrilla_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_id))
       or (a.cuadrilla_relevo_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_relevo_id))
       or (p_cuadrilla is not null and public.estiba_pagada(v_semana, p_cuadrilla)) then
      raise exception 'La estiba de esa semana ya se pagó: no se cambia el relevo.';
    end if;
  end if;

  if p_cuadrilla is null then
    update public.asignaciones set cuadrilla_relevo_id = null, sacos_antes_relevo = null, relevo_en = null where id = p_asignacion;
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'nota', 'despacho',
            jsonb_build_object('accion', 'relevo_quitado', 'cuadrilla', (select nombre from public.cuadrillas where id = a.cuadrilla_relevo_id)),
            auth.uid());
    return;
  end if;

  if a.cuadrilla_id is null then raise exception 'Elija primero la cuadrilla que empezó a cargar.'; end if;
  select * into c from public.cuadrillas where id = p_cuadrilla;
  if c.id is null then raise exception 'Elija la cuadrilla del relevo.'; end if;
  if p_cuadrilla = a.cuadrilla_id then raise exception 'La cuadrilla del relevo debe ser otra que la que empezó.'; end if;
  if not c.activa and p_cuadrilla is distinct from a.cuadrilla_relevo_id then
    raise exception 'La cuadrilla % está inactiva.', c.nombre;
  end if;
  select coalesce(sum(u.cantidad), 0) into v_total from public.unidades_estiba(p_asignacion) u where u.presentacion <> 'granel';
  if v_total > 0 then
    if v_sacos is null or v_sacos < 1 or v_sacos >= v_total then
      raise exception 'Los sacos de la primera cuadrilla van de 1 a % (si cargó todo, no hubo relevo).', (v_total - 1)::integer;
    end if;
  else
    v_sacos := 0;
  end if;
  if p_hora is not null and p_hora > now() + interval '10 minutes' then
    raise exception 'La hora del relevo no puede ser posterior a ahora.';
  end if;
  update public.asignaciones set cuadrilla_relevo_id = p_cuadrilla, sacos_antes_relevo = v_sacos, relevo_en = p_hora
   where id = p_asignacion;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'relevo_cuadrilla', 'cuadrilla', c.nombre, 'jefe', c.jefe, 'sacos_primera', v_sacos,
                             'primera', (select nombre from public.cuadrillas where id = a.cuadrilla_id),
                             'hora', p_hora),
          auth.uid());
end $$;

-- ---------------------------------------------------------------------------
-- Liquidación semanal con reparto
-- ---------------------------------------------------------------------------
-- Igual que en D2, pero un camión con relevo cuenta para sus dos cuadrillas (cada una con su
-- parte y «compartido_con»), y las cuadrillas de planta cobran Bs 0.
create or replace function public.calcular_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_ve boolean := public.puede_ver_costos();
  v_ini timestamptz := (p_semana::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_semana + 7)::timestamp at time zone 'America/La_Paz');
  v jsonb;
begin
  with cam as (
    select a.id, a.cuadrilla_id, a.cuadrilla_relevo_id, a.fin_carga, v.placa, m.id as mision_id, m.codigo as mision
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga >= v_ini and a.fin_carga < v_fin
  ),
  partes as (
    select cam.id, cam.cuadrilla_id as cua, cam.cuadrilla_relevo_id as otra, cam.fin_carga, cam.placa, cam.mision_id, cam.mision from cam
    union all
    select cam.id, cam.cuadrilla_relevo_id, cam.cuadrilla_id, cam.fin_carga, cam.placa, cam.mision_id, cam.mision
      from cam where cam.cuadrilla_relevo_id is not null
  ),
  u as (
    select cam.id, x.cuadrilla_id as cua, x.presentacion, x.cantidad from cam cross join lateral public.reparto_estiba(cam.id) x
  ),
  porcam as (
    select p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision,
           coalesce(jsonb_object_agg(u.presentacion, u.cantidad) filter (where u.presentacion is not null), '{}'::jsonb) as unidades,
           sum(u.cantidad * case when cq.tipo = 'planta' then 0 else t.monto_bs end) as monto,
           bool_or(u.cantidad > 0 and t.monto_bs is null and coalesce(cq.tipo, 'externa') <> 'planta') as sin_tarifa
      from partes p
      left join u on u.id = p.id and u.cua is not distinct from p.cua
      left join public.tarifas_estiba t on t.presentacion = u.presentacion
      left join public.cuadrillas cq on cq.id = p.cua
     group by p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision
  ),
  porcua as (
    select c.id, c.nombre, c.jefe, c.tipo,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cua = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.monto) as monto,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'compartido_con', (select nombre from public.cuadrillas o where o.id = p.otra),
                                                 'monto', case when v_ve then p.monto end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cua = c.id
     group by c.id, c.nombre, c.jefe, c.tipo
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then coalesce((select jsonb_object_agg(presentacion, monto_bs) from public.tarifas_estiba), '{}'::jsonb) end,
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'tipo', q.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
               'sin_tarifa', q.sin_tarifa, 'detalle', q.detalle,
               'monto', case when v_ve then coalesce(q.monto, 0) end,
               'ajustes', case when v_ve then coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo,
                                                                                            'creado_en', aj.creado_en) order by aj.creado_en)
                                                          from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id), '[]'::jsonb) end,
               'total', case when v_ve then coalesce(q.monto, 0) + coalesce((select sum(monto_bs) from public.ajustes_estiba aj
                                                                             where aj.semana = p_semana and aj.cuadrilla_id = q.id), 0) end
             ) order by q.nombre)
        from porcua q
       where q.camiones > 0 or exists (select 1 from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id)), '[]'::jsonb),
    'sin_cuadrilla', coalesce((
      select jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades) order by p.fin_carga)
        from porcam p where p.cua is null), '[]'::jsonb)
  ) into v;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.reparto_estiba(uuid), public.guardar_cuadrilla(uuid, text, text, text, boolean, text),
  public.registrar_relevo_estiba(uuid, uuid, integer, timestamptz)
  from public, anon;
revoke execute on function public.reparto_estiba(uuid) from authenticated;
grant execute on function public.guardar_cuadrilla(uuid, text, text, text, boolean, text),
  public.registrar_relevo_estiba(uuid, uuid, integer, timestamptz)
  to authenticated;
