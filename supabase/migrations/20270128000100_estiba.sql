-- =============================================================================
-- Almacén · Fase D2: estiba por saco (diseño Fase D aprobado por Ronald el 2026-12-02)
--
--  * cuadrillas: se registra la cuadrilla con su jefe (no cada estibador). Una por camión.
--  * tarifas_estiba: un monto por presentación (saco 50 kg, saco 40 kg, big bag: por unidad;
--    granel: por tonelada). Los carga el administrador.
--  * asignaciones.cuadrilla_id: la cuadrilla que cargó el camión (se elige al cerrar la carga).
--    Opcional al inicio: si falta, queda la alerta «sin_cuadrilla». El administrador puede
--    volverla obligatoria (estiba_cuadrilla_obligatoria, empieza apagado).
--  * Se pagan los sacos contados al cierre (asignaciones.sacos_contados). Los rotos repuestos
--    no se pagan aparte ni se descuentan.
--  * Liquidación semanal de lunes a domingo (según el cierre de carga, hora de Bolivia), con
--    ajustes con motivo. Al marcarla pagada queda cerrada: se guarda una copia del cálculo y
--    ya no cambian sus ajustes ni las cuadrillas de sus camiones.
--  * Montos solo para administrador, gerencia y logística (puede_ver_costos); almacén ve los
--    sacos de cada cuadrilla, no el dinero.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270128000100_estiba.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values ('estiba_cuadrilla_obligatoria', 'false'::jsonb)
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.cuadrillas (
  id             uuid primary key default gen_random_uuid(),
  nombre         text not null check (length(btrim(nombre)) between 2 and 80),
  jefe           text not null check (length(btrim(jefe)) between 2 and 80),
  telefono       text check (telefono is null or length(btrim(telefono)) between 6 and 20),
  activa         boolean not null default true,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now()
);
create unique index cuadrillas_nombre_idx on public.cuadrillas (lower(btrim(nombre)));
comment on table public.cuadrillas is 'Cuadrillas de estiba con su jefe (D2). Se escriben con guardar_cuadrilla.';

create table public.tarifas_estiba (
  presentacion   text primary key check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel')),
  monto_bs       numeric(10, 2) not null check (monto_bs >= 0 and monto_bs <= 10000),
  actualizado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  actualizado_en timestamptz not null default now()
);
comment on table public.tarifas_estiba is 'Bs por unidad (sacos y big bags) o por tonelada (granel) que se paga a la cuadrilla (D2).';

alter table public.asignaciones add column cuadrilla_id uuid references public.cuadrillas (id) on delete restrict;
create index asignaciones_cuadrilla_idx on public.asignaciones (cuadrilla_id) where cuadrilla_id is not null;
comment on column public.asignaciones.cuadrilla_id is 'Cuadrilla de estiba que cargó el camión (D2). Se escribe con asignar_cuadrilla.';

create table public.ajustes_estiba (
  id             uuid primary key default gen_random_uuid(),
  semana         date not null check (extract(isodow from semana) = 1),
  cuadrilla_id   uuid not null references public.cuadrillas (id) on delete restrict,
  monto_bs       numeric(10, 2) not null check (monto_bs <> 0 and abs(monto_bs) <= 100000),
  motivo         text not null check (length(btrim(motivo)) between 3 and 200),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now()
);
create index ajustes_estiba_semana_idx on public.ajustes_estiba (semana, cuadrilla_id);
comment on table public.ajustes_estiba is 'Extras (+) o descuentos (−) de la liquidación semanal de estiba, con motivo (D2).';

create table public.pagos_estiba (
  id           uuid primary key default gen_random_uuid(),
  semana       date not null check (extract(isodow from semana) = 1),
  cuadrilla_id uuid not null references public.cuadrillas (id) on delete restrict,
  total_bs     numeric(12, 2) not null,
  detalle      jsonb not null,
  pagada_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  pagada_en    timestamptz not null default now(),
  unique (semana, cuadrilla_id)
);
comment on table public.pagos_estiba is 'Semana pagada a una cuadrilla (D2): copia del cálculo al pagar. Una semana pagada queda cerrada.';

alter table public.cuadrillas enable row level security;
alter table public.tarifas_estiba enable row level security;
alter table public.ajustes_estiba enable row level security;
alter table public.pagos_estiba enable row level security;
create policy cuadrillas_leer on public.cuadrillas for select to authenticated using (public.es_personal());
create policy tarifas_estiba_leer on public.tarifas_estiba for select to authenticated using (public.puede_ver_costos());
create policy ajustes_estiba_leer on public.ajustes_estiba for select to authenticated using (public.puede_ver_costos());
create policy pagos_estiba_leer on public.pagos_estiba for select to authenticated using (public.puede_ver_costos());
revoke all on public.cuadrillas, public.tarifas_estiba, public.ajustes_estiba, public.pagos_estiba from anon;
revoke insert, update, delete on public.cuadrillas, public.tarifas_estiba, public.ajustes_estiba, public.pagos_estiba from authenticated;

-- ---------------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------------
create or replace function public.estiba_cuadrilla_obligatoria()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'estiba_cuadrilla_obligatoria'), false)
$$;

-- Lunes de la semana (hora de Bolivia) de un instante.
create or replace function public.semana_estiba(p_ts timestamptz)
returns date language sql immutable as $$
  select date_trunc('week', p_ts at time zone 'America/La_Paz')::date
$$;

-- Lo que se paga por un camión: unidades por presentación (sacos y big bags, del conteo al cierre)
-- y toneladas a granel. Con sacos de varias presentaciones, el conteo se reparte según los lotes y la
-- diferencia del conteo va a la presentación con más unidades.
create or replace function public.unidades_estiba(p_asignacion uuid)
returns table (presentacion text, cantidad numeric) language sql stable security definer
set search_path = public as $$
  with a as (select sacos_contados from public.asignaciones where id = p_asignacion),
  l as (
    select c.presentacion, sum(c.unidades)::numeric as u, sum(c.kg)::numeric as kg
      from public.cargas_lote c where c.asignacion_id = p_asignacion group by c.presentacion
  ),
  s as (
    select l.presentacion, l.u,
           row_number() over (order by l.u desc, array_position(array['saco_50', 'saco_40', 'big_bag_1200'], l.presentacion)) as orden,
           sum(l.u) over () as total
      from l where l.presentacion <> 'granel'
  )
  select s.presentacion,
         s.u + case when s.orden = 1 then coalesce((select sacos_contados from a), s.total) - s.total else 0 end
    from s
  union all
  select 'granel', round(l.kg / 1000, 3) from l where l.presentacion = 'granel'
$$;

-- ¿La semana del camión ya se pagó a esa cuadrilla?
create or replace function public.estiba_pagada(p_semana date, p_cuadrilla uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.pagos_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla)
$$;

-- ---------------------------------------------------------------------------
-- Escritura
-- ---------------------------------------------------------------------------
create or replace function public.guardar_cuadrilla(p_id uuid, p_nombre text, p_jefe text, p_telefono text, p_activa boolean)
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
  if exists (select 1 from public.cuadrillas where lower(btrim(nombre)) = lower(btrim(p_nombre)) and id is distinct from p_id) then
    raise exception 'Ya hay una cuadrilla «%».', btrim(p_nombre);
  end if;
  if p_id is null then
    insert into public.cuadrillas (nombre, jefe, telefono, activa)
    values (btrim(p_nombre), btrim(p_jefe), v_tel, coalesce(p_activa, true)) returning id into v_id;
  else
    update public.cuadrillas set nombre = btrim(p_nombre), jefe = btrim(p_jefe), telefono = v_tel, activa = coalesce(p_activa, true)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe esa cuadrilla.'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.fijar_tarifa_estiba(p_presentacion text, p_monto numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador carga las tarifas de estiba.' using errcode = '42501';
  end if;
  if p_presentacion is null or p_presentacion not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Presentación no válida.';
  end if;
  if p_monto is null then
    delete from public.tarifas_estiba where presentacion = p_presentacion;
    return;
  end if;
  if p_monto < 0 or p_monto > 10000 then raise exception 'La tarifa va de 0 a 10.000 Bs.'; end if;
  insert into public.tarifas_estiba (presentacion, monto_bs, actualizado_por, actualizado_en)
  values (p_presentacion, round(p_monto, 2), auth.uid(), now())
  on conflict (presentacion) do update set monto_bs = excluded.monto_bs, actualizado_por = auth.uid(), actualizado_en = now();
end $$;

create or replace function public.fijar_estiba_obligatoria(p_obligatoria boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia este ajuste.' using errcode = '42501';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('estiba_cuadrilla_obligatoria', to_jsonb(coalesce(p_obligatoria, false)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- Cuadrilla del camión: se elige al cerrar la carga (o después, si faltó).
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

-- Al cerrar la carga por primera vez: sin cuadrilla se frena (si es obligatoria) o queda la alerta.
create or replace function public.trg_estiba_cierre()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.cuadrilla_id is null and coalesce(new.tramo, 1) = 1 then
    if public.estiba_cuadrilla_obligatoria() then
      raise exception 'Elija la cuadrilla de estiba antes de cerrar la carga.';
    end if;
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (new.id, 'incidencia', 'sistema', jsonb_build_object('motivo', 'sin_cuadrilla'), auth.uid());
  end if;
  return new;
end $$;

create trigger asignaciones_estiba_cierre
  after update of fin_carga on public.asignaciones
  for each row when (old.fin_carga is null and new.fin_carga is not null)
  execute function public.trg_estiba_cierre();

create or replace function public.agregar_ajuste_estiba(p_semana date, p_cuadrilla uuid, p_monto numeric, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística ajustan la liquidación.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if not exists (select 1 from public.cuadrillas where id = p_cuadrilla) then raise exception 'Elija la cuadrilla.'; end if;
  if p_monto is null or p_monto = 0 or abs(p_monto) > 100000 then raise exception 'Escriba el monto del ajuste (positivo extra, negativo descuento).'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya se pagó: no se agregan ajustes.'; end if;
  insert into public.ajustes_estiba (semana, cuadrilla_id, monto_bs, motivo)
  values (p_semana, p_cuadrilla, round(p_monto, 2), btrim(p_motivo)) returning id into v_id;
  return v_id;
end $$;

create or replace function public.quitar_ajuste_estiba(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare aj public.ajustes_estiba;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística ajustan la liquidación.' using errcode = '42501';
  end if;
  select * into aj from public.ajustes_estiba where id = p_id;
  if aj.id is null then raise exception 'No existe ese ajuste.'; end if;
  if public.estiba_pagada(aj.semana, aj.cuadrilla_id) then raise exception 'Esa semana ya se pagó: el ajuste no se quita.'; end if;
  delete from public.ajustes_estiba where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- Liquidación semanal
-- ---------------------------------------------------------------------------
-- Cálculo en vivo de una semana: por cuadrilla, sus camiones, unidades por presentación, monto,
-- ajustes y total. Sin montos para quien no ve costos.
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
    select a.id, a.cuadrilla_id, a.fin_carga, v.placa, m.id as mision_id, m.codigo as mision
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga >= v_ini and a.fin_carga < v_fin
  ),
  u as (
    select cam.id, x.presentacion, x.cantidad from cam cross join lateral public.unidades_estiba(cam.id) x
  ),
  porcam as (
    select cam.*, coalesce(jsonb_object_agg(u.presentacion, u.cantidad) filter (where u.presentacion is not null), '{}'::jsonb) as unidades,
           sum(u.cantidad * t.monto_bs) as monto,
           bool_or(u.cantidad > 0 and t.monto_bs is null) as sin_tarifa
      from cam left join u on u.id = cam.id left join public.tarifas_estiba t on t.presentacion = u.presentacion
     group by cam.id, cam.cuadrilla_id, cam.fin_carga, cam.placa, cam.mision_id, cam.mision
  ),
  porcua as (
    select c.id, c.nombre, c.jefe,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cuadrilla_id = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.monto) as monto,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'monto', case when v_ve then p.monto end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cuadrilla_id = c.id
     group by c.id, c.nombre, c.jefe
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then coalesce((select jsonb_object_agg(presentacion, monto_bs) from public.tarifas_estiba), '{}'::jsonb) end,
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'camiones', q.camiones, 'unidades', q.unidades,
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
        from porcam p where p.cuadrilla_id is null), '[]'::jsonb)
  ) into v;
  return v;
end $$;

-- Liquidación de la semana: lo calculado en vivo, salvo las cuadrillas ya pagadas, que muestran la
-- copia guardada al pagar (con quién y cuándo).
create or replace function public.liquidacion_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v jsonb;
  v_ve boolean := public.puede_ver_costos();
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  v := public.calcular_estiba(p_semana);
  return jsonb_set(v, '{cuadrillas}', coalesce((
    select jsonb_agg(x order by x ->> 'nombre') from (
      select case when pg.id is null then c
                  else (case when v_ve then pg.detalle
                             else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas'
                                  || jsonb_build_object('detalle', (select coalesce(jsonb_agg(d - 'monto'), '[]'::jsonb)
                                                                      from jsonb_array_elements(pg.detalle -> 'detalle') d)) end)
                       || jsonb_build_object('pagada_en', pg.pagada_en,
                                             'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por)) end as x
        from jsonb_array_elements(v -> 'cuadrillas') c
        left join public.pagos_estiba pg on pg.semana = p_semana and pg.cuadrilla_id = (c ->> 'cuadrilla_id')::uuid
      union all
      -- Pagadas cuyo cálculo en vivo ya no aparece (p. ej. camión cancelado después del pago).
      select (case when v_ve then pg.detalle else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas' end)
             || jsonb_build_object('pagada_en', pg.pagada_en, 'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por))
        from public.pagos_estiba pg
       where pg.semana = p_semana
         and not exists (select 1 from jsonb_array_elements(v -> 'cuadrillas') c where (c ->> 'cuadrilla_id')::uuid = pg.cuadrilla_id)
    ) z), '[]'::jsonb));
end $$;

create or replace function public.pagar_estiba(p_semana date, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v jsonb;
  c jsonb;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística marcan la estiba como pagada.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > (now() at time zone 'America/La_Paz')::date then
    raise exception 'La semana todavía no terminó: se paga desde el lunes siguiente.';
  end if;
  perform 1 from public.cuadrillas where id = p_cuadrilla for update;
  if not found then raise exception 'No existe esa cuadrilla.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  v := public.calcular_estiba(p_semana);
  select x into c from jsonb_array_elements(v -> 'cuadrillas') x where (x ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if c is null then raise exception 'La cuadrilla no tiene camiones ni ajustes esa semana.'; end if;
  if (c ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación cargada: el administrador debe cargarla antes de pagar.';
  end if;
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle)
  values (p_semana, p_cuadrilla, (c ->> 'total')::numeric, c || jsonb_build_object('tarifas', v -> 'tarifas'));
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.estiba_cuadrilla_obligatoria(), public.semana_estiba(timestamptz), public.unidades_estiba(uuid),
  public.estiba_pagada(date, uuid), public.guardar_cuadrilla(uuid, text, text, text, boolean), public.fijar_tarifa_estiba(text, numeric),
  public.fijar_estiba_obligatoria(boolean), public.asignar_cuadrilla(uuid, uuid), public.trg_estiba_cierre(),
  public.agregar_ajuste_estiba(date, uuid, numeric, text), public.quitar_ajuste_estiba(uuid), public.calcular_estiba(date),
  public.liquidacion_estiba(date), public.pagar_estiba(date, uuid)
  from public, anon;
revoke execute on function public.trg_estiba_cierre(), public.calcular_estiba(date), public.unidades_estiba(uuid) from authenticated;
grant execute on function public.estiba_cuadrilla_obligatoria(), public.semana_estiba(timestamptz), public.estiba_pagada(date, uuid),
  public.guardar_cuadrilla(uuid, text, text, text, boolean), public.fijar_tarifa_estiba(text, numeric),
  public.fijar_estiba_obligatoria(boolean), public.asignar_cuadrilla(uuid, uuid),
  public.agregar_ajuste_estiba(date, uuid, numeric, text), public.quitar_ajuste_estiba(uuid),
  public.liquidacion_estiba(date), public.pagar_estiba(date, uuid)
  to authenticated;
