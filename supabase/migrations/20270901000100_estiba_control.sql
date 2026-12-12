-- Estiba · Control y pagos, PR 1 (base de datos). Revisión del 12 de diciembre de 2026.
-- Plan aprobado por Ronald el 2026-12-12 («Aprobar con mis supuestos»):
--   * C3 · El dinero de la estiba (ver montos, cerrar la semana, anticipos, ajustes y pagos) queda SOLO para
--     el administrador y gerencia: puede_dinero_estiba(). Logística, almacén y comercial siguen viendo
--     sacos y camiones, sin montos. El costo del flete (puede_ver_costos) no cambia.
--   * C2 · Un camión sin cuadrilla ya no traba el cierre de las demás cuadrillas. Si después se le asigna
--     una cuadrilla cuya semana está cerrada, el bloqueo que ya existe pide reabrirla.
--   * C4 · Cambiar una cuadrilla de planta a externa (o al revés) solo con el permiso de dinero, con
--     historial de quién y cuándo, y rige desde el día del cambio: los camiones anteriores (y las
--     semanas ya cerradas) siguen con el tipo que tenían.
--   * I2 · Cierre de carga en una sola función (conteo, cuadrilla, relevo, trabajos y precintos): se
--     guarda todo junto o nada.
--   * I3 · Solo se marca «por revisar» una línea ya cerrada si cambia lo que cambia el pago (sacos,
--     cuadrilla, relevo, fin de carga, cancelación o tramo, lotes cargados); la alarma de diferencias
--     cuenta solo diferencias distintas de cero.
--   * C1 y I5 · Alarmas nuevas: «Semana de estiba sin cerrar», «Camiones sin cuadrilla» y «Falta tarifa
--     de estiba».
-- No cambia datos de camiones, liquidaciones ni pagos. Las definiciones anteriores de las funciones que se
-- reescriben quedan guardadas en estiba_control_respaldo para la reversión:
-- supabase/revertir/20270901000100_estiba_control.sql
set search_path = public, extensions;

-- ── Respaldo de las funciones que se cambian (para revertir exacto) ─────────────────────────
create table if not exists public.estiba_control_respaldo (
  firma      text primary key,
  definicion text not null,
  guardado_en timestamptz not null default now()
);
alter table public.estiba_control_respaldo enable row level security;
revoke all on public.estiba_control_respaldo from public, anon, authenticated;

insert into public.estiba_control_respaldo (firma, definicion)
select p.oid::regprocedure::text, pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('pago_estiba_json', 'pagos_anulados_estiba', 'calcular_estiba', 'quitar_ajuste_estiba', 'liquidacion_estiba',
                     'tarifas_estiba_en', 'cerrar_estiba', 'reabrir_estiba', 'liquidacion_congelada_estiba', 'registrar_pago_estiba',
                     'agregar_ajuste_estiba', 'anticipos_json_estiba', 'registrar_anticipo_estiba', 'guardar_cuadrilla',
                     'trg_estiba_revisar', 'alarmas_fuentes', 'monto_vivo_estiba')
on conflict (firma) do nothing;

-- ── C3 · Permiso de dinero de la estiba ─────────────────────────────────────────────────────
create or replace function public.puede_dinero_estiba()
returns boolean
language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
$$;
revoke all on function public.puede_dinero_estiba() from public, anon;
grant execute on function public.puede_dinero_estiba() to authenticated;

-- Las funciones de dinero de la estiba pasan de puede_ver_costos() a puede_dinero_estiba(), con el mensaje al día.
do $$
declare
  r record;
  d text;
begin
  for r in
    select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname in ('pago_estiba_json', 'pagos_anulados_estiba', 'quitar_ajuste_estiba', 'liquidacion_estiba', 'tarifas_estiba_en',
                         'reabrir_estiba', 'liquidacion_congelada_estiba', 'registrar_pago_estiba', 'agregar_ajuste_estiba',
                         'anticipos_json_estiba', 'registrar_anticipo_estiba')
  loop
    d := pg_get_functiondef(r.oid);
    if position('puede_ver_costos()' in d) = 0 then continue; end if;
    d := replace(d, 'public.puede_ver_costos()', 'public.puede_dinero_estiba()');
    d := replace(d, 'Solo administración, gerencia o logística', 'Solo gerencia o el administrador');
    d := replace(d, 'Solo logística, gerencia o el administrador', 'Solo gerencia o el administrador');
    execute d;
  end loop;
end $$;

-- Lectura de las tablas de dinero de la estiba y de los comprobantes.
drop policy if exists tarifas_estiba_leer on public.tarifas_estiba;
create policy tarifas_estiba_leer on public.tarifas_estiba for select using (public.puede_dinero_estiba());
drop policy if exists tarifas_estiba_vigencia_leer on public.tarifas_estiba_vigencia;
create policy tarifas_estiba_vigencia_leer on public.tarifas_estiba_vigencia for select using (public.puede_dinero_estiba());
drop policy if exists ajustes_estiba_leer on public.ajustes_estiba;
create policy ajustes_estiba_leer on public.ajustes_estiba for select using (public.puede_dinero_estiba());
drop policy if exists pagos_estiba_leer on public.pagos_estiba;
create policy pagos_estiba_leer on public.pagos_estiba for select using (public.puede_dinero_estiba());
drop policy if exists liquidaciones_estiba_leer on public.liquidaciones_estiba;
create policy liquidaciones_estiba_leer on public.liquidaciones_estiba for select using (public.puede_dinero_estiba());
drop policy if exists lineas_estiba_leer on public.lineas_estiba;
create policy lineas_estiba_leer on public.lineas_estiba for select using (public.puede_dinero_estiba());
drop policy if exists diferencias_estiba_leer on public.diferencias_estiba;
create policy diferencias_estiba_leer on public.diferencias_estiba for select using (public.puede_dinero_estiba());
drop policy if exists historial_liquidacion_estiba_leer on public.historial_liquidacion_estiba;
create policy historial_liquidacion_estiba_leer on public.historial_liquidacion_estiba for select using (public.puede_dinero_estiba());
drop policy if exists anticipos_estiba_leer on public.anticipos_estiba;
create policy anticipos_estiba_leer on public.anticipos_estiba for select using (public.puede_dinero_estiba());

drop policy if exists estiba_archivo_leer on storage.objects;
create policy estiba_archivo_leer on storage.objects for select
  using (bucket_id = 'estiba' and public.puede_dinero_estiba());
drop policy if exists estiba_archivo_subir on storage.objects;
create policy estiba_archivo_subir on storage.objects for insert
  with check (bucket_id = 'estiba' and public.puede_dinero_estiba()
              and split_part(name, '/', 1) ~ '^\d{4}-\d{2}-\d{2}$'
              and exists (select 1 from public.cuadrillas c where c.id::text = split_part(name, '/', 2)));

-- ── C4 · Tipo de la cuadrilla con historial: rige desde el día del cambio ────────────────────
create table if not exists public.cuadrillas_tipo_historial (
  id            uuid primary key default gen_random_uuid(),
  cuadrilla_id  uuid not null references public.cuadrillas (id) on delete cascade,
  tipo          text not null check (tipo in ('planta', 'externa')),
  anterior      text check (anterior in ('planta', 'externa')),
  vigente_desde date not null,
  cambiado_por  uuid default auth.uid(),
  cambiado_en   timestamptz not null default now(),
  unique (cuadrilla_id, vigente_desde)
);
alter table public.cuadrillas_tipo_historial enable row level security;
revoke all on public.cuadrillas_tipo_historial from public, anon, authenticated;
grant select on public.cuadrillas_tipo_historial to authenticated;
drop policy if exists cuadrillas_tipo_historial_leer on public.cuadrillas_tipo_historial;
create policy cuadrillas_tipo_historial_leer on public.cuadrillas_tipo_historial for select
  using (public.puede_cargar() or public.puede_dinero_estiba());

-- Punto de partida: cada cuadrilla con su tipo de hoy, desde siempre.
insert into public.cuadrillas_tipo_historial (cuadrilla_id, tipo, vigente_desde, cambiado_por, cambiado_en)
select c.id, c.tipo, date '2000-01-01', null, now() from public.cuadrillas c
on conflict (cuadrilla_id, vigente_desde) do nothing;

create or replace function public.tipo_cuadrilla_en(p_cuadrilla uuid, p_fecha date)
returns text
language sql stable security definer
set search_path = public as $$
  select coalesce(
    (select h.tipo from public.cuadrillas_tipo_historial h
      where h.cuadrilla_id = p_cuadrilla and h.vigente_desde <= coalesce(p_fecha, public.fecha_estiba(now()))
      order by h.vigente_desde desc limit 1),
    (select c.tipo from public.cuadrillas c where c.id = p_cuadrilla))
$$;
revoke all on function public.tipo_cuadrilla_en(uuid, date) from public, anon;
grant execute on function public.tipo_cuadrilla_en(uuid, date) to authenticated;

create or replace function public.guardar_cuadrilla(p_id uuid, p_nombre text, p_jefe text, p_telefono text, p_activa boolean, p_tipo text)
returns uuid
language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tel text := nullif(btrim(coalesce(p_telefono, '')), '');
  v_antes public.cuadrillas;
  v_hoy date := public.fecha_estiba(now());
begin
  if not public.puede_cargar() and not public.puede_dinero_estiba() then
    raise exception 'Solo almacén, logística, gerencia o el administrador registran cuadrillas.' using errcode = '42501';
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
    insert into public.cuadrillas_tipo_historial (cuadrilla_id, tipo, vigente_desde)
    values (v_id, coalesce(p_tipo, 'externa'), date '2000-01-01');
  else
    select * into v_antes from public.cuadrillas where id = p_id for update;
    if v_antes.id is null then raise exception 'No existe esa cuadrilla.'; end if;
    -- C4: el tipo decide si la cuadrilla cobra (planta = Bs 0): solo quien maneja el dinero lo cambia.
    if p_tipo is not null and p_tipo <> v_antes.tipo then
      if not public.puede_dinero_estiba() then
        raise exception 'Solo gerencia o el administrador cambian una cuadrilla de planta a externa (o al revés): cambia lo que se paga.'
          using errcode = '42501';
      end if;
      -- Rige desde hoy: los camiones cargados antes siguen con el tipo que tenían.
      insert into public.cuadrillas_tipo_historial (cuadrilla_id, tipo, anterior, vigente_desde)
      values (p_id, p_tipo, v_antes.tipo, v_hoy)
      on conflict (cuadrilla_id, vigente_desde)
        do update set tipo = excluded.tipo, cambiado_por = auth.uid(), cambiado_en = now();
    end if;
    update public.cuadrillas set nombre = btrim(p_nombre), jefe = btrim(p_jefe), telefono = v_tel, activa = coalesce(p_activa, true),
                                 tipo = coalesce(p_tipo, tipo)
     where id = p_id returning id into v_id;
  end if;
  return v_id;
end $$;

-- calcular_estiba: igual que antes, con tres cambios: el tipo de cada cuadrilla es el del día de la carga (C4),
-- los montos los ve solo quien maneja el dinero (C3) y, para los cálculos internos (diferencias y alarmas, que
-- pueden correr sin usuario), p_interno da los montos. No la llama nadie desde afuera: solo otras funciones.
drop function if exists public.calcular_estiba(date);
create or replace function public.calcular_estiba(p_semana date, p_interno boolean default false)
returns jsonb
language plpgsql stable security definer
set search_path = public as $$
declare
  v_ve boolean := coalesce(p_interno, false) or public.puede_dinero_estiba();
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
    select cam.id, cam.cuadrilla_id as cua, cam.cuadrilla_relevo_id as otra, cam.fin_carga, cam.dia, cam.placa, cam.mision_id, cam.mision from cam
    union all
    select cam.id, cam.cuadrilla_relevo_id, cam.cuadrilla_id, cam.fin_carga, cam.dia, cam.placa, cam.mision_id, cam.mision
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
           coalesce((select sum(u.cantidad * case when tq.tipo = 'planta' then 0 else u.tarifa end)
                       from u where u.id = p.id and u.cua is not distinct from p.cua), 0) as base,
           coalesce((select sum(tr.cantidad * case when tq.tipo = 'planta' then 0 else tr.tarifa end)
                       from tr where tr.id = p.id and tr.cua is not distinct from p.cua), 0) as extra,
           coalesce(tq.tipo, 'externa') <> 'planta' and (
             exists (select 1 from u where u.id = p.id and u.cua is not distinct from p.cua and u.cantidad > 0 and u.tarifa is null)
             or exists (select 1 from tr where tr.id = p.id and tr.cua is not distinct from p.cua and tr.tarifa is null)) as sin_tarifa,
           (select jsonb_agg(jsonb_build_object('nombre', tr.nombre, 'unidad', tr.unidad, 'cantidad', tr.cantidad,
                                                'monto', case when v_ve then tr.cantidad * case when tq.tipo = 'planta' then 0 else tr.tarifa end end)
                             order by tr.nombre)
              from tr where tr.id = p.id and tr.cua is not distinct from p.cua) as trabajos
      from partes p
      cross join lateral (select case when p.cua is null then null else public.tipo_cuadrilla_en(p.cua, p.dia) end as tipo) tq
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

revoke all on function public.calcular_estiba(date, boolean) from public, anon, authenticated;

-- Monto de un camión «en vivo» para comparar con lo cerrado: siempre con montos, aunque no haya usuario
-- (antes, desde una alarma sin usuario daba 0 y toda línea por revisar parecía una diferencia).
create or replace function public.monto_vivo_estiba(p_asignacion uuid, p_cuadrilla uuid)
returns numeric
language plpgsql stable security definer
set search_path = public as $$
declare
  a record;
  v jsonb;
  m numeric;
begin
  if p_asignacion is null then return 0; end if;
  select fin_carga, etapa, tramo into a from public.asignaciones where id = p_asignacion;
  if not found or a.fin_carga is null or a.etapa = 'cancelado' or coalesce(a.tramo, 1) <> 1 then return 0; end if;
  v := public.calcular_estiba(public.semana_estiba(a.fin_carga), true);
  select (d ->> 'monto')::numeric into m
    from jsonb_array_elements(v -> 'cuadrillas') c, jsonb_array_elements(c -> 'detalle') d
   where (c ->> 'cuadrilla_id')::uuid = p_cuadrilla and (d ->> 'asignacion_id')::uuid = p_asignacion;
  return coalesce(m, 0);
end $$;
revoke all on function public.monto_vivo_estiba(uuid, uuid) from public, anon, authenticated;

-- ── C2 · Cerrar la semana de una cuadrilla aunque haya camiones sin cuadrilla ───────────────
create or replace function public.cerrar_estiba(p_semana date, p_cuadrilla uuid)
returns uuid
language plpgsql security definer
set search_path = public as $$
declare
  c public.cuadrillas;
  v jsonb;
  x jsonb;
  v_id uuid;
  v_dif numeric := 0;
  v_ant numeric := 0;
  v_saldo numeric := 0;
  v_neto numeric;
  p record;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador cierran la semana.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > public.fecha_estiba(now()) then
    raise exception 'La semana todavía no terminó: se cierra desde el lunes siguiente.';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla for update;
  if c.id is null then raise exception 'No existe esa cuadrilla.'; end if;
  -- C4: cuenta el tipo que tenía la cuadrilla esa semana (si cambió después, la semana no cambia).
  if public.tipo_cuadrilla_en(p_cuadrilla, p_semana + 6) = 'planta' then
    raise exception 'La cuadrilla de planta no cobra estiba: no se cierra.';
  end if;
  if exists (select 1 from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla) then
    raise exception 'Esa semana ya está cerrada para %.', c.nombre;
  end if;
  v := public.calcular_estiba(p_semana);
  -- C2: los camiones sin cuadrilla ya no traban esta cuadrilla. Si después se le asigna uno a ella,
  -- el bloqueo de asignaciones pide reabrir la semana.
  select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if x is not null and (x ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación o trabajo de esta semana: el administrador debe cargarla antes de cerrar.';
  end if;
  select coalesce(sum(monto), 0) into v_dif from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana);
  v_ant := public.anticipos_semana_estiba(p_semana, p_cuadrilla);
  v_saldo := public.saldo_pendiente_estiba(p_cuadrilla, p_semana);
  if x is null and v_dif = 0 and v_ant = 0 and v_saldo = 0 then
    raise exception '% no tiene camiones, ajustes, anticipos ni diferencias esa semana.', c.nombre;
  end if;
  -- P4: a pagar = carga + ajustes + diferencias + saldo en contra anterior − anticipos; si queda negativo,
  -- se paga 0 y el saldo en contra pasa a la semana siguiente.
  v_neto := coalesce((x ->> 'total')::numeric, 0) + v_dif + v_saldo - v_ant;

  insert into public.liquidaciones_estiba (semana, cuadrilla_id, camiones, unidades, base_bs, trabajos_bs, ajustes_bs, diferencias_bs, total_bs,
                                           anticipos_bs, saldo_anterior_bs, saldo_bs)
  values (p_semana, p_cuadrilla, coalesce((x ->> 'camiones')::integer, 0), coalesce(x -> 'unidades', '{}'::jsonb),
          coalesce((x ->> 'monto')::numeric, 0) - coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'total')::numeric, 0) - coalesce((x ->> 'monto')::numeric, 0),
          v_dif, greatest(v_neto, 0), v_ant, v_saldo, least(v_neto, 0))
  returning id into v_id;
  update public.liquidaciones_estiba set saldo_llevado_a = v_id
   where cuadrilla_id = p_cuadrilla and saldo_bs < 0 and saldo_llevado_a is null and semana < p_semana;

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
  values (p_semana, p_cuadrilla, 'cerrada', greatest(v_neto, 0));
  return v_id;
end $$;

-- ── I2 · Cierre de carga en una sola transacción ────────────────────────────────────────────
-- Hace lo mismo que las cinco llamadas que hacía el panel, en el mismo orden y con las mismas reglas
-- (cada paso revisa sus permisos), pero si uno falla no queda nada guardado.
--   p_sacos:    null = no se toca; {"contados": n, "rotos": n, "lote_repuesto": "…"}
--   p_cuadrilla: null = no se toca
--   p_relevo:   solo si p_con_relevo; null = sin relevo; {"cuadrilla": uuid, "sacos": n, "hora": iso}
--   p_trabajos: null = no se toca; si no, la lista completa [{"trabajo_id", "cantidad", "cuadrilla_id"}]
create or replace function public.cerrar_carga_estiba(
  p_asignacion uuid,
  p_sacos jsonb,
  p_cuadrilla uuid,
  p_con_relevo boolean,
  p_relevo jsonb,
  p_trabajos jsonb,
  p_precintos jsonb,
  p_muestra text,
  p_fotos_precinto text[] default null,
  p_fotos_carga text[] default null)
returns void
language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_cargar() then
    raise exception 'Solo almacén, logística o el administrador cierran la carga.' using errcode = '42501';
  end if;
  if p_sacos is not null and jsonb_typeof(p_sacos) = 'object' then
    perform public.registrar_conteo_sacos(p_asignacion, (p_sacos ->> 'contados')::integer, coalesce((p_sacos ->> 'rotos')::integer, 0),
                                          nullif(p_sacos ->> 'lote_repuesto', ''));
  end if;
  if p_cuadrilla is not null then
    perform public.asignar_cuadrilla(p_asignacion, p_cuadrilla);
  end if;
  if coalesce(p_con_relevo, false) then
    perform public.registrar_relevo_estiba(p_asignacion,
                                           nullif(p_relevo ->> 'cuadrilla', '')::uuid,
                                           (p_relevo ->> 'sacos')::integer,
                                           nullif(p_relevo ->> 'hora', '')::timestamptz);
  end if;
  if p_trabajos is not null then
    perform public.guardar_trabajos_camion(p_asignacion, p_trabajos);
  end if;
  perform public.cerrar_carga(p_asignacion, p_precintos, p_muestra, p_fotos_precinto, p_fotos_carga);
end $$;
revoke all on function public.cerrar_carga_estiba(uuid, jsonb, uuid, boolean, jsonb, jsonb, jsonb, text, text[], text[]) from public, anon;
grant execute on function public.cerrar_carga_estiba(uuid, jsonb, uuid, boolean, jsonb, jsonb, jsonb, text, text[], text[]) to authenticated;

-- ── I3 · «Por revisar» solo cuando cambia lo que cambia el pago ─────────────────────────────
create or replace function public.trg_estiba_revisar()
returns trigger
language plpgsql security definer
set search_path = public as $$
declare v_asig uuid[];
begin
  if tg_table_name = 'asignaciones' then
    if tg_op = 'DELETE' then v_asig := array[old.id]; else v_asig := array[new.id]; end if;
  elsif tg_op = 'DELETE' then
    v_asig := array[old.asignacion_id];
  elsif tg_op = 'UPDATE' then
    -- Un lote que pasa de un camión a otro cambia los dos.
    v_asig := array[old.asignacion_id, new.asignacion_id];
  else
    v_asig := array[new.asignacion_id];
  end if;
  update public.lineas_estiba set revisar = true where asignacion_id = any (v_asig) and not revisar;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

drop trigger if exists asignaciones_estiba_revisar on public.asignaciones;
create trigger asignaciones_estiba_revisar
  after update of sacos_contados, etapa, fin_carga, tramo, cuadrilla_id, cuadrilla_relevo_id, sacos_antes_relevo on public.asignaciones
  for each row
  when (old.sacos_contados is distinct from new.sacos_contados
        or old.fin_carga is distinct from new.fin_carga
        or old.tramo is distinct from new.tramo
        or old.cuadrilla_id is distinct from new.cuadrilla_id
        or old.cuadrilla_relevo_id is distinct from new.cuadrilla_relevo_id
        or old.sacos_antes_relevo is distinct from new.sacos_antes_relevo
        or (old.etapa = 'cancelado') is distinct from (new.etapa = 'cancelado'))
  execute function public.trg_estiba_revisar();

drop trigger if exists cargas_lote_estiba_revisar on public.cargas_lote;
create trigger cargas_lote_estiba_revisar
  after insert or delete on public.cargas_lote
  for each row execute function public.trg_estiba_revisar();
drop trigger if exists cargas_lote_estiba_revisar_cambio on public.cargas_lote;
create trigger cargas_lote_estiba_revisar_cambio
  after update on public.cargas_lote
  for each row
  when (old.asignacion_id is distinct from new.asignacion_id
        or old.presentacion is distinct from new.presentacion
        or old.unidades is distinct from new.unidades
        or old.kg is distinct from new.kg)
  execute function public.trg_estiba_revisar();

-- ── C1 e I5 · Alarmas ───────────────────────────────────────────────────────────────────────
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('estiba_semana_sin_cerrar', 'Semana de estiba terminada sin cerrar', 'decidir', 'almacen', '{gerencia,administrador}', 'origen', null, false, 61),
  ('estiba_sin_cuadrilla',     'Camiones cargados sin cuadrilla de estiba', 'decidir', 'almacen', '{almacen,logistica,administrador}', 'origen', null, false, 62),
  ('estiba_sin_tarifa',        'Falta la tarifa de estiba de una presentación', 'decidir', 'almacen', '{administrador}', 'origen', null, false, 63)
on conflict (tipo) do nothing;

create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado,
  -- y menos la diferencia de estiba de la base (abajo va la que cuenta solo diferencias distintas de cero).
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
     and f.tipo <> 'estiba_diferencias'
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
  union all
  -- C0 · Pasaron 9 días sin guardar una semana nueva de la SUNAT (lo que no se guarda se pierde).
  select 'mercado_crudo_atrasado', coalesce(x.semana, 'sin_crudos'),
         'Semanas de la SUNAT sin guardar hace ' || floor(extract(epoch from now() - x.desde) / 86400)::int || ' días',
         case when x.semana is null then 'Todavía no se guardó ninguna semana.'
              else 'La última semana guardada es la del ' || substr(x.semana, 1, 2) || ' al ' || substr(x.semana, 3, 2) || '/'
                   || substr(x.semana, 5, 2) || '/20' || substr(x.semana, 7, 2) || '.' end
           || ' La SUNAT solo publica unas 8 semanas: revise la lectura de Aduanet.',
         null::text, '/precios/mercado', x.desde + interval '9 days',
         jsonb_build_object('semana', x.semana)
    from public.mercado_crudo_atraso() x
   where p_todas and x.atrasado
  union all
  -- C0 · El crudo de un archivo falló demasiadas veces: la función ya no lo reintenta sola.
  select 'mercado_crudo_fallido', f.archivo,
         'Crudo de la SUNAT que no se pudo guardar · ' || f.archivo,
         'Falló ' || f.fallos || ' veces y ya no se reintenta solo. Último error: ' || coalesce(f.ultimo_error, 'sin detalle')
           || ' · La SUNAT lo deja publicado unas 8 semanas. Para reintentar: select public.mercado_crudo_reintentar('''
           || f.archivo || ''');',
         null::text, '/precios/mercado', f.ultimo_intento,
         jsonb_build_object('semana', f.semana, 'fallos', f.fallos)
    from public.mercado_crudo_fallos f
   where p_todas
     and f.fallos >= public.config_entero('mercado_crudo_max_fallos', 3)
     and not exists (select 1 from public.mercado_crudos c where c.fuente = f.fuente and lower(c.archivo) = f.archivo)
     and public.mercado_semana_orden(f.semana) >= to_char((now() at time zone 'America/La_Paz') - interval '70 days', 'YYMMDD')
  union all
  -- I3: camiones de una semana de estiba ya cerrada que cambiaron después y SÍ cambian el pago.
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión con diferencia' else ' camiones con diferencia' end,
         null::text, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar and public.diferencia_linea_estiba(le.id) <> 0
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- C1: semana terminada (lunes a domingo) con cuadrillas externas que cargaron y no se cerró ni se pagó.
  select 'estiba_semana_sin_cerrar', s.semana::text,
         'Estiba sin cerrar · semana del ' || to_char(s.semana, 'DD/MM'),
         string_agg(distinct s.nombre, ', ') || ' · ' || count(distinct s.asig)
           || case when count(distinct s.asig) = 1 then ' camión' else ' camiones' end,
         null::text, '/almacen/estiba?semana=' || s.semana, ((s.semana + 7) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from (
      select public.semana_estiba(a.fin_carga) as semana, c.id as cua, c.nombre, a.id as asig, public.fecha_estiba(a.fin_carga) as dia
        from public.asignaciones a
        cross join lateral (values (a.cuadrilla_id), (a.cuadrilla_relevo_id)) x(cua)
        join public.cuadrillas c on c.id = x.cua
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.semana + 7 <= public.fecha_estiba(now())
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s.semana and l.cuadrilla_id = s.cua)
     and not exists (select 1 from public.pagos_estiba pg where pg.semana = s.semana and pg.cuadrilla_id = s.cua and pg.anulado_en is null)
   group by s.semana
  union all
  -- C1: camiones con la carga cerrada y sin cuadrilla de estiba (una alarma por semana).
  select 'estiba_sin_cuadrilla', public.semana_estiba(a.fin_carga)::text,
         'Camiones sin cuadrilla de estiba · semana del ' || to_char(public.semana_estiba(a.fin_carga), 'DD/MM'),
         count(*) || case when count(*) = 1 then ' camión: ' else ' camiones: ' end
           || string_agg(coalesce(v.placa, m.codigo), ', ' order by a.fin_carga),
         null::text, '/almacen/estiba?semana=' || public.semana_estiba(a.fin_carga), min(a.fin_carga), '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null
   group by public.semana_estiba(a.fin_carga)
  union all
  -- I5: presentación cargada por una cuadrilla externa sin tarifa para ese día (el monto saldría en cero).
  select 'estiba_sin_tarifa', s.presentacion,
         'Falta la tarifa de estiba · ' || case s.presentacion when 'saco_50' then 'saco de 50 kg' when 'saco_40' then 'saco de 40 kg'
                                                              when 'big_bag_1200' then 'big bag' when 'granel' then 'granel'
                                                              else s.presentacion end,
         count(distinct s.asig) || case when count(distinct s.asig) = 1 then ' camión cargado' else ' camiones cargados' end
           || ' desde el ' || to_char(min(s.dia), 'DD/MM') || ' sin tarifa',
         null::text, '/almacen/estiba?vista=tarifas', min(s.fin_carga), '{}'::jsonb
    from (
      select a.id as asig, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia, x.cuadrilla_id as cua, x.presentacion, x.cantidad
        from public.asignaciones a
        cross join lateral public.reparto_estiba(a.id) x
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.cua is not null and s.cantidad > 0
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and public.tarifa_estiba_en(s.presentacion, null, s.dia) is null
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = public.semana_estiba(s.fin_carga) and l.cuadrilla_id = s.cua)
   group by s.presentacion
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
