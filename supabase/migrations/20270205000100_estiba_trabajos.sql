-- =============================================================================
-- Almacén · Pago a cuadrillas P1b: tarifas con fecha y trabajos adicionales
-- (plan de pago a cuadrillas aprobado por Ronald el 2026-12-02, decisiones 8 y 9)
--
--  * tarifas_estiba_vigencia: historial de tarifas con «vigente desde». Cada camión se paga con la
--    tarifa vigente el día de su cierre de carga (hora de Bolivia). Una tarifa nueva no puede regir
--    desde una semana que ya se pagó. Las tarifas actuales se copian con vigencia desde el lunes de
--    la primera carga registrada, para que nada cambie.
--  * tarifas_estiba (tabla de D2) se mantiene al día con la tarifa vigente hoy, para que la versión
--    publicada del panel siga funcionando hasta que se publique la nueva.
--  * trabajos_estiba: catálogo de trabajos adicionales que crea el administrador (Etiquetado,
--    Cosido, Paletizado…), cobrados por saco o por camión, cada uno con su precio en el historial.
--  * trabajos_camion: trabajos hechos en un camión. Almacén los marca al cerrar la carga, con la
--    cantidad de sacos. Con relevo, cada trabajo va a una cuadrilla (por defecto, la que cerró).
--  * calcular_estiba suma la base por presentación más los trabajos, con la tarifa de cada fecha.
--    La cuadrilla de planta sigue en Bs 0. Los camiones sin cuadrilla llevan su monto estimado.
--  * Montos solo para administración, gerencia y logística (puede_ver_costos).
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270205000100_estiba_trabajos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.trabajos_estiba (
  id             uuid primary key default gen_random_uuid(),
  nombre         text not null check (length(btrim(nombre)) between 2 and 60),
  unidad         text not null check (unidad in ('saco', 'camion')),
  activo         boolean not null default true,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now()
);
create unique index trabajos_estiba_nombre_idx on public.trabajos_estiba (lower(btrim(nombre)));
comment on table public.trabajos_estiba is 'Trabajos adicionales de estiba (P1b): etiquetado, cosido, paletizado… cobrados por saco o por camión.';

create table public.tarifas_estiba_vigencia (
  id             uuid primary key default gen_random_uuid(),
  presentacion   text check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel')),
  trabajo_id     uuid references public.trabajos_estiba (id) on delete cascade,
  monto_bs       numeric(10, 2) not null check (monto_bs >= 0 and monto_bs <= 10000),
  vigente_desde  date not null,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  constraint tarifas_estiba_vigencia_uno_ck check ((presentacion is null) <> (trabajo_id is null))
);
create unique index tarifas_estiba_vigencia_idx on public.tarifas_estiba_vigencia (coalesce(presentacion, trabajo_id::text), vigente_desde);
comment on table public.tarifas_estiba_vigencia is 'Historial de tarifas de estiba (P1b): por presentación o por trabajo adicional, con fecha desde la que rige.';

create table public.trabajos_camion (
  id             uuid primary key default gen_random_uuid(),
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  trabajo_id     uuid not null references public.trabajos_estiba (id) on delete restrict,
  cuadrilla_id   uuid references public.cuadrillas (id) on delete restrict,
  cantidad       integer not null check (cantidad between 1 and 100000),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  unique (asignacion_id, trabajo_id)
);
create index trabajos_camion_trabajo_idx on public.trabajos_camion (trabajo_id);
comment on table public.trabajos_camion is 'Trabajos adicionales hechos en un camión (P1b). cuadrilla_id null = la cuadrilla que cerró la carga.';
comment on column public.trabajos_camion.cantidad is 'Sacos trabajados (trabajo por saco) o 1 (trabajo por camión).';

alter table public.trabajos_estiba enable row level security;
alter table public.tarifas_estiba_vigencia enable row level security;
alter table public.trabajos_camion enable row level security;
create policy trabajos_estiba_leer on public.trabajos_estiba for select to authenticated using (public.es_personal());
create policy tarifas_estiba_vigencia_leer on public.tarifas_estiba_vigencia for select to authenticated using (public.puede_ver_costos());
create policy trabajos_camion_leer on public.trabajos_camion for select to authenticated using (public.es_personal());
revoke all on public.trabajos_estiba, public.tarifas_estiba_vigencia, public.trabajos_camion from anon;
revoke insert, update, delete on public.trabajos_estiba, public.tarifas_estiba_vigencia, public.trabajos_camion from authenticated;

-- Tarifas actuales al historial, vigentes desde el lunes de la primera carga (o desde que se cargaron, si es antes).
insert into public.tarifas_estiba_vigencia (presentacion, monto_bs, vigente_desde, registrado_por, creado_en)
select t.presentacion, t.monto_bs,
       least(public.semana_estiba(t.actualizado_en),
             coalesce((select public.semana_estiba(min(a.fin_carga)) from public.asignaciones a where a.fin_carga is not null),
                      public.semana_estiba(t.actualizado_en))),
       t.actualizado_por, t.actualizado_en
  from public.tarifas_estiba t;

-- ---------------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------------
-- Día (hora de Bolivia) de un instante.
create or replace function public.fecha_estiba(p_ts timestamptz)
returns date language sql immutable as $$
  select (p_ts at time zone 'America/La_Paz')::date
$$;

-- Tarifa vigente en una fecha, de una presentación o de un trabajo adicional (null = sin tarifa).
create or replace function public.tarifa_estiba_en(p_presentacion text, p_trabajo uuid, p_fecha date)
returns numeric language sql stable security definer
set search_path = public as $$
  select v.monto_bs from public.tarifas_estiba_vigencia v
   where ((p_presentacion is not null and v.presentacion = p_presentacion) or (p_trabajo is not null and v.trabajo_id = p_trabajo))
     and v.vigente_desde <= p_fecha
   order by v.vigente_desde desc
   limit 1
$$;

-- Mantiene tarifas_estiba (D2) con la tarifa vigente hoy de una presentación.
create or replace function public.refrescar_tarifa_actual(p_presentacion text)
returns void language plpgsql security definer
set search_path = public as $$
declare v numeric := public.tarifa_estiba_en(p_presentacion, null, public.fecha_estiba(now()));
begin
  if v is null then
    delete from public.tarifas_estiba where presentacion = p_presentacion;
  else
    insert into public.tarifas_estiba (presentacion, monto_bs, actualizado_por, actualizado_en)
    values (p_presentacion, v, auth.uid(), now())
    on conflict (presentacion) do update set monto_bs = excluded.monto_bs, actualizado_por = auth.uid(), actualizado_en = now()
    where public.tarifas_estiba.monto_bs is distinct from excluded.monto_bs;
  end if;
end $$;

-- Último domingo pagado (null si no hay pagos): una tarifa no puede regir desde ese día o antes.
create or replace function public.ultimo_dia_pagado_estiba()
returns date language sql stable security definer
set search_path = public as $$
  select max(semana) + 6 from public.pagos_estiba
$$;

-- Tarifas vigentes en una fecha: { presentaciones: {saco_50: 0.7, …}, trabajos: {<id>: 0.2, …} }.
-- null para quien no ve costos.
create or replace function public.tarifas_estiba_en(p_fecha date)
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when public.puede_ver_costos() then jsonb_build_object(
    'presentaciones', coalesce((select jsonb_object_agg(p, m) from (
        select p, public.tarifa_estiba_en(p, null, coalesce(p_fecha, public.fecha_estiba(now()))) as m
          from unnest(array['saco_50', 'saco_40', 'big_bag_1200', 'granel']) p) x where m is not null), '{}'::jsonb),
    'trabajos', coalesce((select jsonb_object_agg(id, m) from (
        select t.id, public.tarifa_estiba_en(null, t.id, coalesce(p_fecha, public.fecha_estiba(now()))) as m
          from public.trabajos_estiba t) x where m is not null), '{}'::jsonb)
  ) end
$$;

-- ---------------------------------------------------------------------------
-- Escritura: tarifas con fecha
-- ---------------------------------------------------------------------------
-- Tarifa de una presentación (p_presentacion) o de un trabajo (p_trabajo) desde una fecha.
-- Si ya hay una tarifa con esa misma fecha, se corrige.
create or replace function public.fijar_tarifa_estiba_desde(p_presentacion text, p_trabajo uuid, p_monto numeric, p_desde date)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_pagado date := public.ultimo_dia_pagado_estiba();
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador carga las tarifas de estiba.' using errcode = '42501';
  end if;
  if (p_presentacion is null) = (p_trabajo is null) then raise exception 'Elija la presentación o el trabajo.'; end if;
  if p_presentacion is not null and p_presentacion not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Presentación no válida.';
  end if;
  if p_trabajo is not null and not exists (select 1 from public.trabajos_estiba where id = p_trabajo) then
    raise exception 'No existe ese trabajo.';
  end if;
  if p_monto is null or p_monto < 0 or p_monto > 10000 then raise exception 'La tarifa va de 0 a 10.000 Bs.'; end if;
  if p_desde is null then raise exception 'Elija desde qué fecha rige la tarifa.'; end if;
  if p_desde > public.fecha_estiba(now()) + 366 then raise exception 'La fecha es de más de un año adelante.'; end if;
  if v_pagado is not null and p_desde <= v_pagado then
    raise exception 'La semana hasta el % ya se pagó: la tarifa nueva debe regir desde el % o después.',
      to_char(v_pagado, 'DD/MM/YYYY'), to_char(v_pagado + 1, 'DD/MM/YYYY');
  end if;
  select id into v_id from public.tarifas_estiba_vigencia
   where coalesce(presentacion, trabajo_id::text) = coalesce(p_presentacion, p_trabajo::text) and vigente_desde = p_desde;
  if v_id is null then
    insert into public.tarifas_estiba_vigencia (presentacion, trabajo_id, monto_bs, vigente_desde)
    values (p_presentacion, p_trabajo, round(p_monto, 2), p_desde) returning id into v_id;
  else
    update public.tarifas_estiba_vigencia set monto_bs = round(p_monto, 2), registrado_por = auth.uid(), creado_en = now() where id = v_id;
  end if;
  if p_presentacion is not null then perform public.refrescar_tarifa_actual(p_presentacion); end if;
  return v_id;
end $$;

-- Quita una tarifa del historial (p. ej. cargada por error). No si rige en una semana ya pagada.
create or replace function public.quitar_tarifa_estiba(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.tarifas_estiba_vigencia;
  v_pagado date := public.ultimo_dia_pagado_estiba();
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia las tarifas de estiba.' using errcode = '42501';
  end if;
  select * into v from public.tarifas_estiba_vigencia where id = p_id;
  if v.id is null then raise exception 'No existe esa tarifa.'; end if;
  if v_pagado is not null and v.vigente_desde <= v_pagado then
    raise exception 'Esa tarifa se usó en semanas ya pagadas: no se quita. Cargue una nueva con fecha posterior.';
  end if;
  delete from public.tarifas_estiba_vigencia where id = p_id;
  if v.presentacion is not null then perform public.refrescar_tarifa_actual(v.presentacion); end if;
end $$;

-- Compatibilidad con la versión anterior del panel: fija la tarifa desde hoy (null = la quita desde hoy
-- si se cargó hoy; si no, no hace nada).
create or replace function public.fijar_tarifa_estiba(p_presentacion text, p_monto numeric)
returns void language plpgsql security definer
set search_path = public as $$
declare v_hoy date := public.fecha_estiba(now());
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador carga las tarifas de estiba.' using errcode = '42501';
  end if;
  if p_presentacion is null or p_presentacion not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Presentación no válida.';
  end if;
  if p_monto is null then
    delete from public.tarifas_estiba_vigencia where presentacion = p_presentacion and vigente_desde = v_hoy;
    perform public.refrescar_tarifa_actual(p_presentacion);
    return;
  end if;
  if public.tarifa_estiba_en(p_presentacion, null, v_hoy) = round(p_monto, 2) then return; end if;
  perform public.fijar_tarifa_estiba_desde(p_presentacion, null, p_monto, v_hoy);
end $$;

-- ---------------------------------------------------------------------------
-- Escritura: catálogo de trabajos y trabajos por camión
-- ---------------------------------------------------------------------------
create or replace function public.guardar_trabajo_estiba(p_id uuid, p_nombre text, p_unidad text, p_activo boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  t public.trabajos_estiba;
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador crea los trabajos adicionales.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_nombre, ''))) < 2 then raise exception 'Escriba el nombre del trabajo.'; end if;
  if length(btrim(p_nombre)) > 60 then raise exception 'El nombre lleva hasta 60 letras.'; end if;
  if p_unidad is null or p_unidad not in ('saco', 'camion') then raise exception 'Elija si se cobra por saco o por camión.'; end if;
  if exists (select 1 from public.trabajos_estiba where lower(btrim(nombre)) = lower(btrim(p_nombre)) and id is distinct from p_id) then
    raise exception 'Ya hay un trabajo «%».', btrim(p_nombre);
  end if;
  if p_id is null then
    insert into public.trabajos_estiba (nombre, unidad, activo) values (btrim(p_nombre), p_unidad, coalesce(p_activo, true)) returning id into v_id;
  else
    select * into t from public.trabajos_estiba where id = p_id for update;
    if t.id is null then raise exception 'No existe ese trabajo.'; end if;
    if t.unidad <> p_unidad and exists (select 1 from public.trabajos_camion where trabajo_id = p_id) then
      raise exception 'El trabajo ya se usó en camiones: no se cambia de «por %» a «por %». Cree otro trabajo.',
        case t.unidad when 'saco' then 'saco' else 'camión' end, case p_unidad when 'saco' then 'saco' else 'camión' end;
    end if;
    update public.trabajos_estiba set nombre = btrim(p_nombre), unidad = p_unidad, activo = coalesce(p_activo, true)
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

-- Trabajos hechos en un camión (reemplaza la lista): [{ trabajo_id, cantidad, cuadrilla_id }].
-- cantidad: sacos trabajados (trabajo por saco; de 1 al total de sacos) o se ignora (por camión = 1).
-- cuadrilla_id: con relevo, una de las dos cuadrillas del camión; null = la que cerró la carga.
create or replace function public.guardar_trabajos_camion(p_asignacion uuid, p_trabajos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_semana date;
  v_total numeric;
  x jsonb;
  t public.trabajos_estiba;
  v_cant integer;
  v_cua uuid;
  v_ids uuid[] := '{}';
  v_antes jsonb;
  v_despues jsonb;
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador registran los trabajos de estiba.' using errcode = '42501';
  end if;
  if p_trabajos is null or jsonb_typeof(p_trabajos) <> 'array' then raise exception 'Lista de trabajos no válida.'; end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'Los trabajos de estiba son del camión que se carga en fábrica (tramo 1).'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está cancelado.'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('t', trabajo_id, 'n', cantidad, 'c', cuadrilla_id) order by trabajo_id), '[]'::jsonb)
    into v_antes from public.trabajos_camion where asignacion_id = p_asignacion;
  select coalesce(sum(u.cantidad), 0) into v_total from public.unidades_estiba(p_asignacion) u where u.presentacion <> 'granel';

  for x in select * from jsonb_array_elements(p_trabajos) loop
    select * into t from public.trabajos_estiba where id = nullif(x ->> 'trabajo_id', '')::uuid;
    if t.id is null then raise exception 'No existe ese trabajo adicional.'; end if;
    if t.id = any (v_ids) then raise exception 'El trabajo % está dos veces.', t.nombre; end if;
    if not t.activo and not exists (select 1 from public.trabajos_camion where asignacion_id = p_asignacion and trabajo_id = t.id) then
      raise exception 'El trabajo % está inactivo.', t.nombre;
    end if;
    if t.unidad = 'saco' then
      if v_total <= 0 then raise exception 'El trabajo % es por saco y el camión no lleva sacos.', t.nombre; end if;
      v_cant := nullif(x ->> 'cantidad', '')::numeric::integer;
      if v_cant is null or v_cant < 1 or v_cant > v_total then
        raise exception 'Los sacos con % van de 1 a %.', lower(t.nombre), v_total::integer;
      end if;
    else
      v_cant := 1;
    end if;
    v_cua := nullif(x ->> 'cuadrilla_id', '')::uuid;
    if v_cua is not null and v_cua is distinct from a.cuadrilla_id and v_cua is distinct from a.cuadrilla_relevo_id then
      raise exception 'El trabajo % debe ir a una de las cuadrillas que cargaron el camión.', t.nombre;
    end if;
    if v_cua is not null and a.cuadrilla_relevo_id is null then v_cua := null; end if;
    v_ids := v_ids || t.id;
    insert into public.trabajos_camion (asignacion_id, trabajo_id, cuadrilla_id, cantidad)
    values (p_asignacion, t.id, v_cua, v_cant)
    on conflict (asignacion_id, trabajo_id) do update
      set cuadrilla_id = excluded.cuadrilla_id, cantidad = excluded.cantidad, registrado_por = auth.uid(), creado_en = now()
      where public.trabajos_camion.cuadrilla_id is distinct from excluded.cuadrilla_id
         or public.trabajos_camion.cantidad is distinct from excluded.cantidad;
  end loop;
  delete from public.trabajos_camion where asignacion_id = p_asignacion and not (trabajo_id = any (v_ids));

  select coalesce(jsonb_agg(jsonb_build_object('t', trabajo_id, 'n', cantidad, 'c', cuadrilla_id) order by trabajo_id), '[]'::jsonb)
    into v_despues from public.trabajos_camion where asignacion_id = p_asignacion;
  if v_antes = v_despues then return; end if;

  -- Semana ya pagada a alguna de sus cuadrillas: no se cambia (se deshace todo con la excepción).
  if a.fin_carga is not null then
    v_semana := public.semana_estiba(a.fin_carga);
    if (a.cuadrilla_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_id))
       or (a.cuadrilla_relevo_id is not null and public.estiba_pagada(v_semana, a.cuadrilla_relevo_id)) then
      raise exception 'La estiba de esa semana ya se pagó: no se cambian los trabajos del camión.';
    end if;
  end if;

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'nota', 'despacho',
          jsonb_build_object('accion', 'trabajos_estiba',
                             'trabajos', (select coalesce(jsonb_agg(jsonb_build_object('nombre', te.nombre, 'cantidad', tc.cantidad, 'unidad', te.unidad,
                                                                                        'cuadrilla', (select nombre from public.cuadrillas where id = tc.cuadrilla_id))
                                                                     order by te.nombre), '[]'::jsonb)
                                            from public.trabajos_camion tc join public.trabajos_estiba te on te.id = tc.trabajo_id
                                           where tc.asignacion_id = p_asignacion)),
          auth.uid());
end $$;

-- ---------------------------------------------------------------------------
-- Liquidación semanal con tarifa por fecha y trabajos adicionales
-- ---------------------------------------------------------------------------
-- Igual que con el relevo, más:
--  * cada camión usa las tarifas vigentes el día de su cierre de carga;
--  * los trabajos adicionales del camión se suman a la cuadrilla que los hizo (por defecto, la que cerró);
--  * por camión: 'base', 'monto_trabajos' y 'trabajos' (nombre, unidad, cantidad, monto);
--  * los camiones sin cuadrilla traen su monto estimado (como cuadrilla externa);
--  * 'tarifas' son las vigentes el último día de la semana y 'tarifa_cambia' avisa si alguna cambió a mitad de semana.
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
    select a.id, a.cuadrilla_id, a.cuadrilla_relevo_id, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia,
           v.placa, m.id as mision_id, m.codigo as mision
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
    select cam.id, x.cuadrilla_id as cua, x.presentacion, x.cantidad, public.tarifa_estiba_en(x.presentacion, null, cam.dia) as tarifa
      from cam cross join lateral public.reparto_estiba(cam.id) x
  ),
  tr as (
    select cam.id,
           case when tc.cuadrilla_id is not null and tc.cuadrilla_id in (cam.cuadrilla_id, cam.cuadrilla_relevo_id) then tc.cuadrilla_id
                else coalesce(cam.cuadrilla_relevo_id, cam.cuadrilla_id) end as cua,
           te.nombre, te.unidad, tc.cantidad, public.tarifa_estiba_en(null, te.id, cam.dia) as tarifa
      from cam join public.trabajos_camion tc on tc.asignacion_id = cam.id join public.trabajos_estiba te on te.id = tc.trabajo_id
  ),
  porcam as (
    select p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision,
           coalesce((select jsonb_object_agg(u.presentacion, u.cantidad) from u where u.id = p.id and u.cua is not distinct from p.cua), '{}'::jsonb) as unidades,
           coalesce((select sum(u.cantidad * case when cq.tipo = 'planta' then 0 else u.tarifa end)
                       from u where u.id = p.id and u.cua is not distinct from p.cua), 0) as base,
           coalesce((select sum(tr.cantidad * case when cq.tipo = 'planta' then 0 else tr.tarifa end)
                       from tr where tr.id = p.id and tr.cua is not distinct from p.cua), 0) as extra,
           coalesce(cq.tipo, 'externa') <> 'planta' and (
             exists (select 1 from u where u.id = p.id and u.cua is not distinct from p.cua and u.cantidad > 0 and u.tarifa is null)
             or exists (select 1 from tr where tr.id = p.id and tr.cua is not distinct from p.cua and tr.tarifa is null)) as sin_tarifa,
           (select jsonb_agg(jsonb_build_object('nombre', tr.nombre, 'unidad', tr.unidad, 'cantidad', tr.cantidad,
                                                'monto', case when v_ve then tr.cantidad * case when cq.tipo = 'planta' then 0 else tr.tarifa end end)
                             order by tr.nombre)
              from tr where tr.id = p.id and tr.cua is not distinct from p.cua) as trabajos
      from partes p left join public.cuadrillas cq on cq.id = p.cua
  ),
  porcua as (
    select c.id, c.nombre, c.jefe, c.tipo,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cua = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.base + p.extra) as monto,
           sum(p.extra) as monto_trabajos,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'compartido_con', (select nombre from public.cuadrillas o where o.id = p.otra),
                                                 'trabajos', coalesce(p.trabajos, '[]'::jsonb),
                                                 'base', case when v_ve then p.base end,
                                                 'monto_trabajos', case when v_ve then p.extra end,
                                                 'monto', case when v_ve then p.base + p.extra end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cua = c.id
     group by c.id, c.nombre, c.jefe, c.tipo
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones' end,
    'tarifa_cambia', exists (select 1 from public.tarifas_estiba_vigencia tv where tv.vigente_desde > p_semana and tv.vigente_desde <= p_semana + 6),
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'tipo', q.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
               'sin_tarifa', q.sin_tarifa, 'detalle', q.detalle,
               'monto', case when v_ve then coalesce(q.monto, 0) end,
               'monto_trabajos', case when v_ve then coalesce(q.monto_trabajos, 0) end,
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
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades, 'trabajos', coalesce(p.trabajos, '[]'::jsonb),
                                          'monto', case when v_ve and not p.sin_tarifa then p.base + p.extra end) order by p.fin_carga)
        from porcam p where p.cua is null), '[]'::jsonb)
  ) into v;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.fecha_estiba(timestamptz), public.tarifa_estiba_en(text, uuid, date), public.refrescar_tarifa_actual(text),
  public.ultimo_dia_pagado_estiba(), public.tarifas_estiba_en(date), public.fijar_tarifa_estiba_desde(text, uuid, numeric, date),
  public.quitar_tarifa_estiba(uuid), public.guardar_trabajo_estiba(uuid, text, text, boolean), public.guardar_trabajos_camion(uuid, jsonb)
  from public, anon;
revoke execute on function public.tarifa_estiba_en(text, uuid, date), public.refrescar_tarifa_actual(text), public.ultimo_dia_pagado_estiba()
  from authenticated;
grant execute on function public.fecha_estiba(timestamptz), public.tarifas_estiba_en(date), public.fijar_tarifa_estiba_desde(text, uuid, numeric, date),
  public.quitar_tarifa_estiba(uuid), public.guardar_trabajo_estiba(uuid, text, text, boolean), public.guardar_trabajos_camion(uuid, jsonb)
  to authenticated;
