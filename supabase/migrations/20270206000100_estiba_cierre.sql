-- =============================================================================
-- Almacén · Pago a cuadrillas P2: cierre y aprobación de la semana
-- (plan de pago a cuadrillas aprobado por Ronald el 2026-12-02; decisión 11: las diferencias
--  posteriores al cierre pasan solas a la semana siguiente)
--
--  * Estados por cuadrilla y semana: Abierta (sin fila) → Cerrada → Aprobada → Pagada.
--  * Logística (o quien ve costos) cierra una semana terminada: se congela una línea por camión
--    (unidades, trabajos, base, monto) y los totales. No se cierra con camiones sin cuadrilla ni
--    con tarifas faltantes. La cuadrilla de planta no se cierra (no cobra).
--  * Gerencia o el administrador aprueban; quien cerró no puede aprobar.
--  * Se puede reabrir con motivo (cerrada: quien ve costos; aprobada: gerencia o administrador).
--    Una semana pagada no se reabre aquí (se anula el pago en P3).
--  * Con la semana cerrada no cambian sus cuadrillas, relevos, trabajos ni ajustes.
--  * Si después del cierre cambia algo que mueve el monto de un camión (conteo, lotes, cancelación,
--    tarifa), la diferencia queda pendiente y entra sola al cerrar la semana siguiente de esa cuadrilla.
--  * pagar_estiba ahora exige la semana aprobada y guarda la copia congelada.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270206000100_estiba_cierre.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.liquidaciones_estiba (
  id             uuid primary key default gen_random_uuid(),
  semana         date not null check (extract(isodow from semana) = 1),
  cuadrilla_id   uuid not null references public.cuadrillas (id) on delete restrict,
  estado         text not null default 'cerrada' check (estado in ('cerrada', 'aprobada', 'pagada')),
  camiones       integer not null default 0,
  unidades       jsonb not null default '{}'::jsonb,
  base_bs        numeric(12, 2) not null default 0,
  trabajos_bs    numeric(12, 2) not null default 0,
  ajustes_bs     numeric(12, 2) not null default 0,
  diferencias_bs numeric(12, 2) not null default 0,
  total_bs       numeric(12, 2) not null default 0,
  cerrada_por    uuid references public.usuarios (id) on delete set null default auth.uid(),
  cerrada_en     timestamptz not null default now(),
  aprobada_por   uuid references public.usuarios (id) on delete set null,
  aprobada_en    timestamptz,
  pagada_en      timestamptz,
  unique (semana, cuadrilla_id)
);
comment on table public.liquidaciones_estiba is 'Semana de estiba cerrada por cuadrilla (P2): totales congelados y estado cerrada/aprobada/pagada. Sin fila = abierta.';

create table public.lineas_estiba (
  id             uuid primary key default gen_random_uuid(),
  liquidacion_id uuid not null references public.liquidaciones_estiba (id) on delete cascade,
  semana         date not null,
  cuadrilla_id   uuid not null references public.cuadrillas (id) on delete restrict,
  asignacion_id  uuid references public.asignaciones (id) on delete set null,
  mision_id      uuid,
  mision         text,
  placa          text,
  fin_carga      timestamptz,
  compartido_con text,
  unidades       jsonb not null default '{}'::jsonb,
  trabajos       jsonb not null default '[]'::jsonb,
  base_bs        numeric(12, 2) not null default 0,
  trabajos_bs    numeric(12, 2) not null default 0,
  monto_bs       numeric(12, 2) not null default 0,
  revisar        boolean not null default false
);
create index lineas_estiba_liq_idx on public.lineas_estiba (liquidacion_id);
create index lineas_estiba_asig_idx on public.lineas_estiba (asignacion_id);
create index lineas_estiba_revisar_idx on public.lineas_estiba (cuadrilla_id, semana) where revisar;
comment on table public.lineas_estiba is 'Camión congelado al cerrar la semana (P2). revisar = algo cambió después y puede haber diferencia.';

create table public.diferencias_estiba (
  id             uuid primary key default gen_random_uuid(),
  liquidacion_id uuid not null references public.liquidaciones_estiba (id) on delete cascade,
  linea_id       uuid not null references public.lineas_estiba (id) on delete restrict,
  semana_origen  date not null,
  monto_bs       numeric(12, 2) not null check (monto_bs <> 0),
  motivo         text not null,
  creado_en      timestamptz not null default now()
);
create index diferencias_estiba_linea_idx on public.diferencias_estiba (linea_id);
create index diferencias_estiba_liq_idx on public.diferencias_estiba (liquidacion_id);
comment on table public.diferencias_estiba is 'Diferencia de un camión de una semana ya cerrada que entró en la liquidación de otra semana (P2, decisión 11).';

create table public.historial_liquidacion_estiba (
  id           uuid primary key default gen_random_uuid(),
  semana       date not null,
  cuadrilla_id uuid not null references public.cuadrillas (id) on delete restrict,
  accion       text not null check (accion in ('cerrada', 'aprobada', 'reabierta', 'pagada')),
  motivo       text,
  total_bs     numeric(12, 2),
  por          uuid references public.usuarios (id) on delete set null default auth.uid(),
  en           timestamptz not null default now()
);
create index historial_liquidacion_estiba_idx on public.historial_liquidacion_estiba (semana, cuadrilla_id);
comment on table public.historial_liquidacion_estiba is 'Quién cerró, aprobó, reabrió (con motivo) o pagó cada semana de estiba (P2).';

alter table public.liquidaciones_estiba enable row level security;
alter table public.lineas_estiba enable row level security;
alter table public.diferencias_estiba enable row level security;
alter table public.historial_liquidacion_estiba enable row level security;
create policy liquidaciones_estiba_leer on public.liquidaciones_estiba for select to authenticated using (public.puede_ver_costos());
create policy lineas_estiba_leer on public.lineas_estiba for select to authenticated using (public.puede_ver_costos());
create policy diferencias_estiba_leer on public.diferencias_estiba for select to authenticated using (public.puede_ver_costos());
create policy historial_liquidacion_estiba_leer on public.historial_liquidacion_estiba for select to authenticated using (public.puede_ver_costos());
revoke all on public.liquidaciones_estiba, public.lineas_estiba, public.diferencias_estiba, public.historial_liquidacion_estiba from anon;
revoke insert, update, delete on public.liquidaciones_estiba, public.lineas_estiba, public.diferencias_estiba, public.historial_liquidacion_estiba
  from authenticated;

-- ---------------------------------------------------------------------------
-- Ayudantes
-- ---------------------------------------------------------------------------
create or replace function public.puede_aprobar_estiba()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
$$;

-- Monto que hoy correspondería a una cuadrilla por un camión (0 si se canceló o ya no tiene cierre).
-- Solo tiene sentido para quien ve costos (calcular_estiba oculta los montos a los demás).
create or replace function public.monto_vivo_estiba(p_asignacion uuid, p_cuadrilla uuid)
returns numeric language plpgsql stable security definer
set search_path = public as $$
declare
  a record;
  v jsonb;
  m numeric;
begin
  if p_asignacion is null then return 0; end if;
  select fin_carga, etapa, tramo into a from public.asignaciones where id = p_asignacion;
  if not found or a.fin_carga is null or a.etapa = 'cancelado' or coalesce(a.tramo, 1) <> 1 then return 0; end if;
  v := public.calcular_estiba(public.semana_estiba(a.fin_carga));
  select (d ->> 'monto')::numeric into m
    from jsonb_array_elements(v -> 'cuadrillas') c, jsonb_array_elements(c -> 'detalle') d
   where (c ->> 'cuadrilla_id')::uuid = p_cuadrilla and (d ->> 'asignacion_id')::uuid = p_asignacion;
  return coalesce(m, 0);
end $$;

-- Diferencia todavía no liquidada de una línea congelada: lo que hoy corresponde − lo congelado − lo ya pasado.
create or replace function public.diferencia_linea_estiba(p_linea uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(public.monto_vivo_estiba(l.asignacion_id, l.cuadrilla_id) - l.monto_bs
               - coalesce((select sum(d.monto_bs) from public.diferencias_estiba d where d.linea_id = l.id), 0), 2)
    from public.lineas_estiba l where l.id = p_linea
$$;

-- Diferencias pendientes de una cuadrilla, de semanas cerradas anteriores a p_antes.
create or replace function public.diferencias_pendientes_estiba(p_cuadrilla uuid, p_antes date)
returns table (linea_id uuid, semana_origen date, asignacion_id uuid, placa text, mision text, monto numeric)
language sql stable security definer
set search_path = public as $$
  select x.id, x.semana, x.asignacion_id, x.placa, x.mision, x.dif
    from (select l.*, public.diferencia_linea_estiba(l.id) as dif
            from public.lineas_estiba l
           where l.cuadrilla_id = p_cuadrilla and l.revisar and l.semana < p_antes) x
   where x.dif <> 0
   order by x.semana, x.fin_carga
$$;

-- Liquidación congelada en el mismo formato que calcular_estiba (con estado y quién), sin montos
-- para quien no ve costos.
create or replace function public.liquidacion_congelada_estiba(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  q public.liquidaciones_estiba;
  c public.cuadrillas;
  v_ve boolean := public.puede_ver_costos();
  r jsonb;
begin
  select * into q from public.liquidaciones_estiba where id = p_id;
  if q.id is null then return null; end if;
  select * into c from public.cuadrillas where id = q.cuadrilla_id;
  r := jsonb_build_object(
    'cuadrilla_id', q.cuadrilla_id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
    'sin_tarifa', false, 'congelada', true, 'estado', q.estado,
    'cerrada_en', q.cerrada_en, 'cerrada_por', (select nombre from public.usuarios where id = q.cerrada_por),
    'aprobada_en', q.aprobada_en, 'aprobada_por', (select nombre from public.usuarios where id = q.aprobada_por),
    'pagada_en', q.pagada_en,
    'pagada_por', (select u.nombre from public.pagos_estiba p join public.usuarios u on u.id = p.pagada_por
                    where p.semana = q.semana and p.cuadrilla_id = q.cuadrilla_id),
    'puede_aprobar', q.estado = 'cerrada' and public.puede_aprobar_estiba() and auth.uid() is distinct from q.cerrada_por,
    'detalle', coalesce((select jsonb_agg(jsonb_build_object(
                 'asignacion_id', l.asignacion_id, 'mision_id', l.mision_id, 'mision', l.mision, 'placa', l.placa, 'fin_carga', l.fin_carga,
                 'unidades', l.unidades, 'compartido_con', l.compartido_con,
                 'trabajos', case when v_ve then l.trabajos
                                  else (select coalesce(jsonb_agg(t - 'monto'), '[]'::jsonb) from jsonb_array_elements(l.trabajos) t) end,
                 'base', case when v_ve then l.base_bs end, 'monto_trabajos', case when v_ve then l.trabajos_bs end,
                 'monto', case when v_ve then l.monto_bs end) order by l.fin_carga)
               from public.lineas_estiba l where l.liquidacion_id = q.id), '[]'::jsonb));
  if v_ve then
    r := r || jsonb_build_object(
      'monto', q.base_bs + q.trabajos_bs, 'monto_trabajos', q.trabajos_bs,
      'ajustes', coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo, 'creado_en', aj.creado_en)
                                            order by aj.creado_en)
                             from public.ajustes_estiba aj where aj.semana = q.semana and aj.cuadrilla_id = q.cuadrilla_id), '[]'::jsonb),
      'diferencias', coalesce((select jsonb_agg(jsonb_build_object('semana_origen', d.semana_origen, 'placa', l.placa, 'mision', l.mision,
                                                                    'monto', d.monto_bs, 'motivo', d.motivo) order by d.semana_origen, l.fin_carga)
                                 from public.diferencias_estiba d join public.lineas_estiba l on l.id = d.linea_id
                                where d.liquidacion_id = q.id), '[]'::jsonb),
      'total', q.total_bs,
      -- Cambios después del cierre que todavía no pasaron a otra semana.
      'cambios_despues', coalesce((select sum(public.diferencia_linea_estiba(l.id)) from public.lineas_estiba l
                                    where l.liquidacion_id = q.id and l.revisar), 0));
  end if;
  return r;
end $$;

-- ---------------------------------------------------------------------------
-- Escritura: cerrar, aprobar, reabrir, pagar
-- ---------------------------------------------------------------------------
create or replace function public.cerrar_estiba(p_semana date, p_cuadrilla uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cuadrillas;
  v jsonb;
  x jsonb;
  n integer;
  v_id uuid;
  v_dif numeric := 0;
  p record;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo logística, gerencia o el administrador cierran la semana.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > public.fecha_estiba(now()) then
    raise exception 'La semana todavía no terminó: se cierra desde el lunes siguiente.';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla for update;
  if c.id is null then raise exception 'No existe esa cuadrilla.'; end if;
  if c.tipo = 'planta' then raise exception 'La cuadrilla de planta no cobra estiba: no se cierra.'; end if;
  if exists (select 1 from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla) then
    raise exception 'Esa semana ya está cerrada para %.', c.nombre;
  end if;
  v := public.calcular_estiba(p_semana);
  n := jsonb_array_length(v -> 'sin_cuadrilla');
  if n > 0 then
    raise exception 'Hay % % sin cuadrilla en esta semana: asígnelos antes de cerrar.', n, case when n = 1 then 'camión' else 'camiones' end;
  end if;
  select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if x is not null and (x ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación o trabajo de esta semana: el administrador debe cargarla antes de cerrar.';
  end if;
  select coalesce(sum(monto), 0) into v_dif from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana);
  if x is null and v_dif = 0 then raise exception '% no tiene camiones, ajustes ni diferencias esa semana.', c.nombre; end if;

  insert into public.liquidaciones_estiba (semana, cuadrilla_id, camiones, unidades, base_bs, trabajos_bs, ajustes_bs, diferencias_bs, total_bs)
  values (p_semana, p_cuadrilla, coalesce((x ->> 'camiones')::integer, 0), coalesce(x -> 'unidades', '{}'::jsonb),
          coalesce((x ->> 'monto')::numeric, 0) - coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'total')::numeric, 0) - coalesce((x ->> 'monto')::numeric, 0),
          v_dif, coalesce((x ->> 'total')::numeric, 0) + v_dif)
  returning id into v_id;

  insert into public.lineas_estiba (liquidacion_id, semana, cuadrilla_id, asignacion_id, mision_id, mision, placa, fin_carga, compartido_con,
                                    unidades, trabajos, base_bs, trabajos_bs, monto_bs)
  select v_id, p_semana, p_cuadrilla, (d ->> 'asignacion_id')::uuid, (d ->> 'mision_id')::uuid, d ->> 'mision', d ->> 'placa',
         (d ->> 'fin_carga')::timestamptz, d ->> 'compartido_con', coalesce(d -> 'unidades', '{}'::jsonb), coalesce(d -> 'trabajos', '[]'::jsonb),
         coalesce((d ->> 'base')::numeric, 0), coalesce((d ->> 'monto_trabajos')::numeric, 0), coalesce((d ->> 'monto')::numeric, 0)
    from jsonb_array_elements(coalesce(x -> 'detalle', '[]'::jsonb)) d;

  for p in select * from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana) loop
    insert into public.diferencias_estiba (liquidacion_id, linea_id, semana_origen, monto_bs, motivo)
    values (v_id, p.linea_id, p.semana_origen, p.monto,
            format('Cambio después del cierre: %s · %s (semana del %s)', coalesce(p.placa, 'camión'), coalesce(p.mision, ''), to_char(p.semana_origen, 'DD/MM')));
  end loop;
  update public.lineas_estiba set revisar = false where cuadrilla_id = p_cuadrilla and revisar and semana < p_semana;

  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs)
  values (p_semana, p_cuadrilla, 'cerrada', coalesce((x ->> 'total')::numeric, 0) + v_dif);
  return v_id;
end $$;

create or replace function public.aprobar_estiba(p_semana date, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare q public.liquidaciones_estiba;
begin
  if not public.puede_aprobar_estiba() then
    raise exception 'Solo gerencia o el administrador aprueban la liquidación.' using errcode = '42501';
  end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Primero hay que cerrar la semana.'; end if;
  if q.estado <> 'cerrada' then raise exception 'La semana ya está %.', q.estado; end if;
  if auth.uid() is not distinct from q.cerrada_por then
    raise exception 'Quien cerró la semana no puede aprobarla: la aprueba otra persona (gerencia o administrador).';
  end if;
  update public.liquidaciones_estiba set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now() where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs) values (p_semana, p_cuadrilla, 'aprobada', q.total_bs);
end $$;

create or replace function public.reabrir_estiba(p_semana date, p_cuadrilla uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.liquidaciones_estiba;
  v_destino date;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo logística, gerencia o el administrador reabren la semana.' using errcode = '42501';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo para reabrir (al menos 5 letras).'; end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Esa semana está abierta.'; end if;
  if q.estado = 'pagada' then raise exception 'La semana ya está pagada: no se reabre.'; end if;
  if q.estado = 'aprobada' and not public.puede_aprobar_estiba() then
    raise exception 'La semana ya está aprobada: solo gerencia o el administrador la reabren.' using errcode = '42501';
  end if;
  select min(o.semana) into v_destino
    from public.diferencias_estiba d join public.lineas_estiba l on l.id = d.linea_id join public.liquidaciones_estiba o on o.id = d.liquidacion_id
   where l.liquidacion_id = q.id;
  if v_destino is not null then
    raise exception 'Cambios de esta semana ya entraron en la semana del %: reabra primero esa semana.', to_char(v_destino, 'DD/MM/YYYY');
  end if;
  -- Las diferencias que entraron aquí vuelven a quedar pendientes.
  update public.lineas_estiba set revisar = true where id in (select linea_id from public.diferencias_estiba where liquidacion_id = q.id);
  delete from public.liquidaciones_estiba where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, motivo, total_bs)
  values (p_semana, p_cuadrilla, 'reabierta', btrim(p_motivo), q.total_bs);
end $$;

-- Pago: ahora exige la semana aprobada y guarda la copia congelada.
create or replace function public.pagar_estiba(p_semana date, p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare q public.liquidaciones_estiba;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, gerencia o logística marcan la estiba como pagada.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if public.estiba_pagada(p_semana, p_cuadrilla) then raise exception 'Esa semana ya está pagada.'; end if;
  select * into q from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla for update;
  if q.id is null then raise exception 'Primero cierre y apruebe la semana.'; end if;
  if q.estado <> 'aprobada' then raise exception 'La semana está cerrada pero falta aprobarla (gerencia o administrador).'; end if;
  insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle)
  values (p_semana, p_cuadrilla, q.total_bs, public.liquidacion_congelada_estiba(q.id) || jsonb_build_object('tarifas', public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones'));
  update public.liquidaciones_estiba set estado = 'pagada', pagada_en = now() where id = q.id;
  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs) values (p_semana, p_cuadrilla, 'pagada', q.total_bs);
end $$;

-- ---------------------------------------------------------------------------
-- Lectura: liquidación con estados
-- ---------------------------------------------------------------------------
-- Por cuadrilla: la copia congelada si la semana está cerrada, aprobada o pagada; si no, el cálculo en
-- vivo más las diferencias pendientes de semanas cerradas anteriores (estado 'abierta').
create or replace function public.liquidacion_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v jsonb;
  v_ve boolean := public.puede_ver_costos();
  lista jsonb := '[]'::jsonb;
  r record;
  x jsonb;
  dif jsonb;
  sdif numeric;
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  v := public.calcular_estiba(p_semana);
  for r in
    select c.id, c.nombre from public.cuadrillas c
     where exists (select 1 from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = c.id)
        or exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = c.id)
        or exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = c.id)
        or (v_ve and exists (select 1 from public.lineas_estiba l where l.cuadrilla_id = c.id and l.revisar and l.semana < p_semana))
     order by c.nombre
  loop
    if exists (select 1 from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id) then
      x := public.liquidacion_congelada_estiba((select id from public.liquidaciones_estiba q where q.semana = p_semana and q.cuadrilla_id = r.id));
    elsif exists (select 1 from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id) then
      -- Pago anterior a P2 (sin liquidación congelada): la copia guardada al pagar.
      select (case when v_ve then pg.detalle
                   else pg.detalle - 'monto' - 'ajustes' - 'total' - 'tarifas'
                        || jsonb_build_object('detalle', (select coalesce(jsonb_agg(d - 'monto'), '[]'::jsonb) from jsonb_array_elements(pg.detalle -> 'detalle') d)) end)
             || jsonb_build_object('pagada_en', pg.pagada_en, 'pagada_por', (select nombre from public.usuarios where id = pg.pagada_por), 'estado', 'pagada')
        into x from public.pagos_estiba pg where pg.semana = p_semana and pg.cuadrilla_id = r.id;
    else
      select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = r.id;
      if x is null then
        x := (select jsonb_build_object('cuadrilla_id', c.id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', 0, 'unidades', '{}'::jsonb,
                                        'sin_tarifa', false, 'detalle', '[]'::jsonb,
                                        'monto', case when v_ve then 0 end, 'monto_trabajos', case when v_ve then 0 end,
                                        'ajustes', case when v_ve then '[]'::jsonb end, 'total', case when v_ve then 0 end)
                from public.cuadrillas c where c.id = r.id);
      end if;
      x := x || jsonb_build_object('estado', 'abierta');
      if v_ve then
        select coalesce(jsonb_agg(jsonb_build_object('semana_origen', d.semana_origen, 'placa', d.placa, 'mision', d.mision, 'monto', d.monto,
                                                     'motivo', format('Cambio después del cierre: %s · %s (semana del %s)', coalesce(d.placa, 'camión'),
                                                                      coalesce(d.mision, ''), to_char(d.semana_origen, 'DD/MM')))), '[]'::jsonb),
               coalesce(sum(d.monto), 0)
          into dif, sdif
          from public.diferencias_pendientes_estiba(r.id, p_semana) d;
        x := x || jsonb_build_object('diferencias', dif, 'total', coalesce((x ->> 'total')::numeric, 0) + sdif);
      end if;
    end if;
    lista := lista || jsonb_build_array(x);
  end loop;
  return jsonb_set(v, '{cuadrillas}', lista);
end $$;

-- ---------------------------------------------------------------------------
-- Bloqueos con la semana cerrada y marcas de «revisar»
-- ---------------------------------------------------------------------------
create or replace function public.estiba_cerrada(p_semana date, p_cuadrilla uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select p_cuadrilla is not null and exists (select 1 from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla)
$$;

create or replace function public.trg_estiba_bloqueo_asignacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_sem date := public.semana_estiba(old.fin_carga);
  v_nombre text;
begin
  select c.nombre into v_nombre from public.cuadrillas c
   where c.id in (old.cuadrilla_id, old.cuadrilla_relevo_id, new.cuadrilla_id, new.cuadrilla_relevo_id)
     and public.estiba_cerrada(v_sem, c.id)
   limit 1;
  if v_nombre is not null then
    raise exception 'La estiba de la semana del % ya está cerrada para %: pida que la reabran para cambiar la cuadrilla.', to_char(v_sem, 'DD/MM'), v_nombre;
  end if;
  return new;
end $$;
create trigger asignaciones_estiba_bloqueo
  before update of cuadrilla_id, cuadrilla_relevo_id, sacos_antes_relevo on public.asignaciones
  for each row when (old.fin_carga is not null and (old.cuadrilla_id is distinct from new.cuadrilla_id
                     or old.cuadrilla_relevo_id is distinct from new.cuadrilla_relevo_id
                     or old.sacos_antes_relevo is distinct from new.sacos_antes_relevo))
  execute function public.trg_estiba_bloqueo_asignacion();

create or replace function public.trg_estiba_bloqueo_trabajos()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  a record;
  v_nombre text;
begin
  select fin_carga, cuadrilla_id, cuadrilla_relevo_id into a from public.asignaciones
   where id = case when tg_op = 'DELETE' then old.asignacion_id else new.asignacion_id end;
  if a.fin_carga is not null then
    select c.nombre into v_nombre from public.cuadrillas c
     where c.id in (a.cuadrilla_id, a.cuadrilla_relevo_id) and public.estiba_cerrada(public.semana_estiba(a.fin_carga), c.id) limit 1;
    if v_nombre is not null then
      raise exception 'La estiba de la semana del % ya está cerrada para %: los trabajos del camión no cambian.', to_char(public.semana_estiba(a.fin_carga), 'DD/MM'), v_nombre;
    end if;
  end if;
  return null;
end $$;
-- AFTER: un guardado sin cambios (ON CONFLICT … WHERE falso) no dispara nada.
create trigger trabajos_camion_estiba_bloqueo
  after insert or update or delete on public.trabajos_camion
  for each row execute function public.trg_estiba_bloqueo_trabajos();

create or replace function public.trg_estiba_bloqueo_ajustes()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_semana date;
  v_cuadrilla uuid;
begin
  if tg_op = 'INSERT' then v_semana := new.semana; v_cuadrilla := new.cuadrilla_id;
  else v_semana := old.semana; v_cuadrilla := old.cuadrilla_id;
  end if;
  if public.estiba_cerrada(v_semana, v_cuadrilla) then
    raise exception 'La semana ya está cerrada para esa cuadrilla: reábrala para cambiar los ajustes.';
  end if;
  if tg_op = 'INSERT' then return new; end if;
  return old;
end $$;
create trigger ajustes_estiba_bloqueo
  before insert or delete on public.ajustes_estiba
  for each row execute function public.trg_estiba_bloqueo_ajustes();

-- Marca «revisar» las líneas congeladas de un camión cuando cambia algo que puede mover su monto.
create or replace function public.trg_estiba_revisar()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v_asig uuid;
begin
  if tg_table_name = 'asignaciones' then
    if tg_op = 'DELETE' then v_asig := old.id; else v_asig := new.id; end if;
  elsif tg_op = 'DELETE' then
    v_asig := old.asignacion_id;
  else
    v_asig := new.asignacion_id;
  end if;
  update public.lineas_estiba set revisar = true where asignacion_id = v_asig and not revisar;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;
create trigger asignaciones_estiba_revisar
  after update of sacos_contados, etapa, fin_carga, tramo, cuadrilla_id, cuadrilla_relevo_id, sacos_antes_relevo on public.asignaciones
  for each row execute function public.trg_estiba_revisar();
create trigger asignaciones_estiba_revisar_borrado
  before delete on public.asignaciones
  for each row execute function public.trg_estiba_revisar();
create trigger cargas_lote_estiba_revisar
  after insert or update or delete on public.cargas_lote
  for each row execute function public.trg_estiba_revisar();
create trigger trabajos_camion_estiba_revisar
  after insert or update or delete on public.trabajos_camion
  for each row execute function public.trg_estiba_revisar();

create or replace function public.trg_estiba_revisar_tarifa()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v_desde date;
begin
  if tg_op = 'INSERT' then v_desde := new.vigente_desde;
  elsif tg_op = 'DELETE' then v_desde := old.vigente_desde;
  else v_desde := least(old.vigente_desde, new.vigente_desde);
  end if;
  update public.lineas_estiba set revisar = true where not revisar and public.fecha_estiba(fin_carga) >= v_desde;
  return null;
end $$;
create trigger tarifas_estiba_vigencia_revisar
  after insert or update or delete on public.tarifas_estiba_vigencia
  for each row execute function public.trg_estiba_revisar_tarifa();

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.puede_aprobar_estiba(), public.monto_vivo_estiba(uuid, uuid), public.diferencia_linea_estiba(uuid),
  public.diferencias_pendientes_estiba(uuid, date), public.liquidacion_congelada_estiba(uuid), public.cerrar_estiba(date, uuid),
  public.aprobar_estiba(date, uuid), public.reabrir_estiba(date, uuid, text), public.estiba_cerrada(date, uuid),
  public.trg_estiba_bloqueo_asignacion(), public.trg_estiba_bloqueo_trabajos(), public.trg_estiba_bloqueo_ajustes(),
  public.trg_estiba_revisar(), public.trg_estiba_revisar_tarifa()
  from public, anon;
revoke execute on function public.monto_vivo_estiba(uuid, uuid), public.diferencia_linea_estiba(uuid), public.diferencias_pendientes_estiba(uuid, date),
  public.liquidacion_congelada_estiba(uuid), public.trg_estiba_bloqueo_asignacion(), public.trg_estiba_bloqueo_trabajos(),
  public.trg_estiba_bloqueo_ajustes(), public.trg_estiba_revisar(), public.trg_estiba_revisar_tarifa()
  from authenticated;
grant execute on function public.puede_aprobar_estiba(), public.cerrar_estiba(date, uuid), public.aprobar_estiba(date, uuid),
  public.reabrir_estiba(date, uuid, text), public.estiba_cerrada(date, uuid)
  to authenticated;
