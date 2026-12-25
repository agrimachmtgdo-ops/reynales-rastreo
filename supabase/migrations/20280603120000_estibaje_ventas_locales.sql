-- Estibaje de ventas locales dentro del módulo de estiba existente (instrucción de Gerencia, 24-dic). Solo Yacuiba.
-- Mismas cuadrillas, mismas tarifas con vigencia, misma liquidación (erp_estiba) y mismo pago por Tesorería que los camiones.
-- 1) estiba_labores: quién cargó cada venta local (cuadrilla, planta, comprador o máquina) y los trabajos adicionales sin camión de misión.
-- 2) vl_cargar_estiba: la carga y su estibaje se registran juntos o no se registra nada. vl_cargar no cambia.
-- 3) La semana de estiba, los pendientes y la liquidación del ERP leen también esas labores. Un trabajo sin tarifa no se liquida.
-- 4) Correcciones documentadas y aprobadas; una anulación comercial no borra un trabajo ya hecho.
-- No crea misiones ni camiones, no registra estibajes de ventas pasadas, no mueve dinero y no toca saldos.
-- Reversión: supabase/revertir/20280603120000_estibaje_ventas_locales.sql

-- ── 1. Tablas ────────────────────────────────────────────────────────────────────────────────
create table public.estiba_labores (
  id uuid primary key default gen_random_uuid(),
  origen text not null check (origen in ('venta_local', 'interno')),
  nota_id uuid references public.vl_notas (id) on delete restrict,
  referencia text check (referencia is null or length(btrim(referencia)) between 3 and 120),
  trabajo_id uuid references public.trabajos_estiba (id) on delete restrict,
  modalidad text not null check (modalidad in ('cuadrilla', 'planta', 'comprador', 'mecanizada')),
  cuadrilla_id uuid references public.cuadrillas (id) on delete restrict,
  responsable text check (responsable is null or length(btrim(responsable)) between 3 and 80),
  metodo text check (metodo is null or length(btrim(metodo)) between 3 and 80),
  producto_id uuid references public.productos (id) on delete restrict,
  presentacion text check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel')),
  cantidad integer not null check (cantidad > 0),
  cantidad_real integer check (cantidad_real >= 0),
  ejecutado_en timestamptz not null,
  paga boolean not null,
  tarifa numeric(10,2) check (tarifa >= 0),
  importe numeric(12,2) check (importe >= 0),
  observaciones text check (observaciones is null or length(observaciones) <= 300),
  regularizada boolean not null default false,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  anulada_en timestamptz,
  constraint estiba_labores_origen_ck check ((origen = 'venta_local') = (nota_id is not null) and (origen = 'interno') = (referencia is not null)),
  constraint estiba_labores_carga_ck check (trabajo_id is not null or (nota_id is not null and producto_id is not null and presentacion is not null)),
  constraint estiba_labores_cuadrilla_ck check ((modalidad <> 'cuadrilla' or cuadrilla_id is not null) and (modalidad in ('cuadrilla', 'planta') or cuadrilla_id is null)),
  constraint estiba_labores_paga_ck check ((not paga or modalidad = 'cuadrilla') and (tarifa is null) = (importe is null) and (paga or tarifa is null))
);
comment on table public.estiba_labores is 'Estibaje sin camión de misión: participaciones en la carga de ventas locales (trabajo_id nulo) y trabajos adicionales. Conserva la tarifa aplicada.';
comment on column public.estiba_labores.cantidad_real is 'Cantidad corregida cuando el trabajo ya estaba liquidado: la diferencia de dinero va en un ajuste, lo liquidado no cambia.';
create index estiba_labores_nota_idx on public.estiba_labores (nota_id);
create index estiba_labores_cuadrilla_idx on public.estiba_labores (cuadrilla_id, ejecutado_en) where anulada_en is null;
create index estiba_labores_trabajo_idx on public.estiba_labores (trabajo_id);

create table public.estiba_correcciones (
  id uuid primary key default gen_random_uuid(),
  labor_id uuid not null references public.estiba_labores (id) on delete restrict,
  cantidad_antes integer not null,
  cantidad_nueva integer not null check (cantidad_nueva >= 0),
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  estado text not null default 'propuesta' check (estado in ('propuesta', 'aprobada', 'rechazada')),
  ajuste_id uuid references public.ajustes_estiba (id) on delete restrict,
  registrado_por uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios (id) on delete set null,
  decidido_en timestamptz,
  motivo_decision text
);
comment on table public.estiba_correcciones is 'Corrección de una labor de estiba: la propone una persona y la aprueba otra. Cantidad nueva 0 = no hubo trabajo físico.';
create unique index estiba_correcciones_una on public.estiba_correcciones (labor_id) where estado = 'propuesta';
create index estiba_correcciones_labor_idx on public.estiba_correcciones (labor_id);

alter table public.estiba_labores enable row level security;
alter table public.estiba_correcciones enable row level security;
revoke all on public.estiba_labores, public.estiba_correcciones from public, anon, authenticated;
grant select on public.estiba_labores, public.estiba_correcciones to authenticated;
-- Tienen tarifas e importes: los lee quien maneja el dinero. Almacén y Portería ven lo suyo por funciones, sin montos.
create policy estiba_labores_leer on public.estiba_labores for select to authenticated using (public.puede_dinero_estiba() or public.erp_liquida_fletes());
create policy estiba_correcciones_leer on public.estiba_correcciones for select to authenticated using (public.puede_dinero_estiba() or public.erp_liquida_fletes());

-- La liquidación del ERP acepta un camión, una labor o un ajuste, y guarda la cantidad y la tarifa con que se liquidó.
alter table public.erp_estiba_cargas drop constraint erp_estiba_cargas_pkey;
alter table public.erp_estiba_cargas
  alter column asignacion_id drop not null,
  add column labor_id uuid constraint erp_estiba_cargas_labor_fkey references public.estiba_labores (id) on delete restrict,
  add column ajuste_id uuid constraint erp_estiba_cargas_ajuste_fkey references public.ajustes_estiba (id) on delete restrict,
  add column cantidad numeric,
  add column tarifa numeric(10,2),
  add constraint erp_estiba_cargas_una check (num_nonnulls(asignacion_id, labor_id, ajuste_id) = 1);
create unique index erp_estiba_cargas_sin_repetir on public.erp_estiba_cargas (liquidacion_id, cuadrilla_id, coalesce(asignacion_id, labor_id, ajuste_id));
create index erp_estiba_cargas_labor_idx on public.erp_estiba_cargas (labor_id) where labor_id is not null;
create index erp_estiba_cargas_ajuste_idx on public.erp_estiba_cargas (ajuste_id) where ajuste_id is not null;

-- El detalle congelado de la semana dice de dónde vino cada línea (nulo = camión, como hasta ahora).
alter table public.lineas_estiba
  add column origen text not null default 'camion' constraint lineas_estiba_origen_ck check (origen in ('camion', 'venta_local', 'interno')),
  add column origen_id uuid;

-- ── 2. Piezas internas ───────────────────────────────────────────────────────────────────────
-- Importe de una labor. A granel se registran kilos y se paga por tonelada, como en los camiones.
create function public.estiba__importe(p_presentacion text, p_trabajo uuid, p_cantidad numeric, p_tarifa numeric)
returns numeric language sql immutable set search_path = public as $$
  select round(case when p_presentacion = 'granel' and p_trabajo is null then round(p_cantidad / 1000, 3) else p_cantidad end * p_tarifa, 2)
$$;

-- Liquidación vigente (registrada o aprobada) en la que está una labor o un ajuste.
create function public.estiba__liquidacion_de(p_labor uuid, p_ajuste uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select e.id from public.erp_estiba_cargas c join public.erp_estiba e on e.id = c.liquidacion_id
   where e.estado in ('registrada', 'aprobada') and (c.labor_id = p_labor or c.ajuste_id = p_ajuste) limit 1
$$;

-- Lo que hoy vale, en una semana, el trabajo sin camión de una cuadrilla en una nota (o en un trabajo interno).
create function public.estiba__vivo(p_origen_id uuid, p_cuadrilla uuid, p_semana date)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce(sum(l.importe), 0) from public.estiba_labores l
   where coalesce(l.nota_id, l.id) = p_origen_id and l.cuadrilla_id = p_cuadrilla and l.anulada_en is null and public.semana_estiba(l.ejecutado_en) = p_semana
$$;

-- Todos los trabajos de estiba entre dos fechas: camiones, ventas locales, internos y ajustes. Una fila por cuadrilla, producto o presentación
-- y concepto. Con importes: solo para uso interno. «importe» nulo en un trabajo que se paga = falta la tarifa.
create function public.estiba__trabajos(p_desde date, p_hasta date)
returns table (clave text, clase text, origen text, fecha date, ocurrido timestamptz, documento text, placa text, cliente text, producto text, presentacion text,
               concepto text, cantidad numeric, unidad text, kg numeric, cuadrilla_id uuid, cuadrilla text, modalidad text, responsable text, paga boolean,
               tarifa numeric, importe numeric, asignacion_id uuid, mision_id uuid, nota_id uuid, labor_id uuid, ajuste_id uuid, observaciones text)
language sql stable security definer set search_path = public as $$
  with cam as (
    select a.id, a.cuadrilla_id, a.cuadrilla_relevo_id, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia, m.id as mision_id, m.codigo, v.placa,
           cl.razon_social as cliente, case when coalesce(cl.pais, 'BO') <> 'BO' then 'exportacion' else 'venta_nacional' end as origen
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.clientes cl on cl.id = m.cliente_id left join public.vehiculos v on v.id = a.vehiculo_id
     where a.fin_carga >= (p_desde::timestamp at time zone 'America/La_Paz') and a.fin_carga < ((p_hasta + 1)::timestamp at time zone 'America/La_Paz')
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
  ), carga as (
    select cam.*, x.cuadrilla_id as cua, x.presentacion, x.cantidad, public.tarifa_estiba_en(x.presentacion, null, cam.dia) as tarifa,
           (select string_agg(distinct p.nombre, ', ') from public.cargas_lote c join public.productos p on p.id = c.producto_id where c.asignacion_id = cam.id and c.presentacion = x.presentacion) as producto
      from cam cross join lateral public.reparto_estiba(cam.id) x where x.cantidad > 0
  ), extra as (
    select cam.*, case when tc.cuadrilla_id in (cam.cuadrilla_id, cam.cuadrilla_relevo_id) then tc.cuadrilla_id else coalesce(cam.cuadrilla_relevo_id, cam.cuadrilla_id) end as cua,
           te.id as trabajo_id, te.nombre, te.unidad, tc.cantidad, public.tarifa_estiba_en(null, te.id, cam.dia) as tarifa
      from cam join public.trabajos_camion tc on tc.asignacion_id = cam.id join public.trabajos_estiba te on te.id = tc.trabajo_id
  ), todo as (
    select 'c:' || c.id || ':' || coalesce(c.cua::text, '-') || ':' || c.presentacion as clave, 'camion' as clase, c.origen, c.dia as fecha, c.fin_carga as ocurrido, c.codigo as documento, c.placa, c.cliente,
           c.producto, c.presentacion, 'Carga' as concepto, c.cantidad, case c.presentacion when 'granel' then 'tonelada' else 'saco' end as unidad,
           case c.presentacion when 'granel' then c.cantidad * 1000 else c.cantidad * public.kg_por_unidad(c.presentacion) end as kg,
           c.cua, null::text as modalidad, null::text as responsable, c.tarifa, c.id as asignacion_id, c.mision_id, null::uuid as nota_id, null::uuid as labor_id, null::uuid as ajuste_id, null::text as observaciones
      from carga c
    union all
    select 't:' || e.id || ':' || e.trabajo_id, 'camion', e.origen, e.dia, e.fin_carga, e.codigo, e.placa, e.cliente, null, null, e.nombre, e.cantidad, e.unidad, null,
           e.cua, null, null, e.tarifa, e.id, e.mision_id, null, null, null, null
      from extra e
  ), fijo as (
    -- Lo que ya se liquidó de un camión conserva su monto aunque después cambie la tarifa.
    select c.asignacion_id, c.cuadrilla_id, sum(c.monto) as monto from public.erp_estiba_cargas c join public.erp_estiba e on e.id = c.liquidacion_id and e.estado in ('registrada', 'aprobada')
     where c.asignacion_id in (select cam.id from cam) group by 1, 2
  ), vivo as (
    select t.*, coalesce(f.monto / nullif(sum(t.cantidad * t.tarifa) over (partition by t.asignacion_id, t.cua), 0), 1) as factor
      from todo t left join fijo f on f.asignacion_id = t.asignacion_id and f.cuadrilla_id = t.cua
  )
  select t.clave, t.clase, t.origen, t.fecha, t.ocurrido, t.documento, t.placa, t.cliente, t.producto, t.presentacion, t.concepto, t.cantidad, t.unidad, t.kg, t.cua, q.nombre,
         case when t.cua is null then null when k.tipo = 'planta' then 'planta' else 'cuadrilla' end, q.jefe, t.cua is not null and k.tipo <> 'planta',
         case when k.tipo <> 'planta' then round(t.tarifa * t.factor, 2) end, case when t.cua is null then null when k.tipo = 'planta' then 0 when t.factor = 1 then t.cantidad * t.tarifa else round(t.cantidad * t.tarifa * t.factor, 2) end,
         t.asignacion_id, t.mision_id, t.nota_id, t.labor_id, t.ajuste_id, t.observaciones
    from vivo t left join public.cuadrillas q on q.id = t.cua
    left join lateral (select case when t.cua is not null then public.tipo_cuadrilla_en(t.cua, t.fecha) end as tipo) k on true
  union all
  select 'l:' || l.id, 'labor', l.origen, public.fecha_estiba(l.ejecutado_en), l.ejecutado_en, coalesce(n.codigo, l.referencia), n.placa, te.nombre, p.nombre, l.presentacion,
         coalesce(w.nombre, 'Carga'), case when l.presentacion = 'granel' and l.trabajo_id is null then round(l.cantidad / 1000.0, 3) else l.cantidad end,
         case when w.unidad is not null then w.unidad when l.presentacion = 'granel' then 'tonelada' else 'saco' end,
         case when l.trabajo_id is null then coalesce(l.cantidad_real, l.cantidad) * coalesce(public.kg_por_unidad(l.presentacion), 1) end,
         l.cuadrilla_id, q.nombre, l.modalidad, coalesce(l.responsable, q.jefe), l.paga, l.tarifa, case when l.paga then l.importe else 0 end, null, null, l.nota_id, l.id, null,
         nullif(concat_ws(' · ', l.metodo, l.observaciones), '')
    from public.estiba_labores l left join public.vl_notas n on n.id = l.nota_id left join public.terceros te on te.id = n.tercero_id left join public.productos p on p.id = l.producto_id
    left join public.trabajos_estiba w on w.id = l.trabajo_id left join public.cuadrillas q on q.id = l.cuadrilla_id
   where l.anulada_en is null and l.ejecutado_en >= (p_desde::timestamp at time zone 'America/La_Paz') and l.ejecutado_en < ((p_hasta + 1)::timestamp at time zone 'America/La_Paz')
  union all
  select 'a:' || j.id, 'ajuste', 'ajuste', f.dia, j.creado_en, coalesce(n.codigo, 'Ajuste de la semana del ' || to_char(j.semana, 'DD/MM/YYYY')), null, te.nombre, null, null,
         case j.tipo when 'extra' then 'Extra' when 'sacos_rotos' then 'Descuento por sacos rotos' when 'faltante' then 'Descuento por faltante' when 'multa' then 'Multa' else 'Otro ajuste' end,
         1, 'ajuste', null, j.cuadrilla_id, q.nombre, 'cuadrilla', q.jefe, true, null, j.monto_bs, null, null, n.id, null, j.id, j.motivo
    from public.ajustes_estiba j join public.cuadrillas q on q.id = j.cuadrilla_id
    -- El ajuste de una corrección conserva la venta de la que viene.
    left join public.estiba_correcciones k on k.ajuste_id = j.id left join public.estiba_labores l on l.id = k.labor_id left join public.vl_notas n on n.id = l.nota_id left join public.terceros te on te.id = n.tercero_id
    cross join lateral (select least(greatest(public.fecha_estiba(j.creado_en), j.semana), j.semana + 6) as dia) f
   where f.dia between p_desde and p_hasta
$$;

-- Valida y registra el estibaje de una nota: p = {efectiva, observaciones, participaciones: [...], trabajos: [...]}. La nota llega bloqueada.
-- Las participaciones deben sumar exactamente lo cargado que todavía no tiene estibaje, por producto y presentación.
create function public.estiba__registrar(p_nota uuid, p jsonb, p_regularizada boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  x jsonb;
  q public.cuadrillas;
  t public.trabajos_estiba;
  v_en timestamptz := coalesce(nullif(p ->> 'efectiva', '')::timestamptz, now());
  v_dia date;
  v_obs text := nullif(btrim(p ->> 'observaciones'), '');
  v_mod text;
  v_cant integer;
  v_prod uuid;
  v_pres text;
  v_paga boolean;
  v_tar numeric;
  v_sacos bigint;
  v_ya bigint;
  v_falta text;
begin
  select * into n from public.vl_notas where id = p_nota;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Indique quién hizo la carga.'; end if;
  if v_en > now() + interval '5 minutes' then raise exception 'La hora de la carga no puede ser futura.'; end if;
  v_dia := public.fecha_estiba(v_en);
  if v_dia < n.fecha then raise exception 'La fecha de la carga no puede ser anterior a la nota (%).', to_char(n.fecha, 'DD/MM/YYYY'); end if;
  if jsonb_typeof(coalesce(p -> 'participaciones', '[]')) <> 'array' or jsonb_typeof(coalesce(p -> 'trabajos', '[]')) <> 'array' then raise exception 'El estibaje no tiene el formato esperado.'; end if;
  if exists (select 1 from jsonb_array_elements(coalesce(p -> 'participaciones', '[]')) e
              group by e ->> 'producto_id', e ->> 'presentacion', e ->> 'modalidad', nullif(e ->> 'cuadrilla_id', ''), lower(btrim(e ->> 'responsable')), lower(btrim(e ->> 'metodo')) having count(*) > 1) then
    raise exception 'La misma cuadrilla o modalidad está dos veces en un producto: junte sus sacos en una sola fila.';
  end if;

  for x in select * from jsonb_array_elements(coalesce(p -> 'participaciones', '[]')) loop
    v_mod := x ->> 'modalidad'; v_cant := nullif(x ->> 'cantidad', '')::integer; v_prod := nullif(x ->> 'producto_id', '')::uuid; v_pres := x ->> 'presentacion';
    if v_mod is null or v_mod not in ('cuadrilla', 'planta', 'comprador', 'mecanizada') then raise exception 'Elija la modalidad de carga.'; end if;
    if v_cant is null or v_cant <= 0 then raise exception 'Escriba los sacos que cargó cada participante.'; end if;
    if not exists (select 1 from public.vl_lineas where nota_id = p_nota and producto_id = v_prod and presentacion = v_pres) then raise exception 'El estibaje nombra un producto que no es de esta nota.'; end if;
    select * into q from public.cuadrillas where id = nullif(x ->> 'cuadrilla_id', '')::uuid;
    if v_mod = 'cuadrilla' then
      if q.id is null then raise exception 'Elija la cuadrilla que cargó.'; end if;
      if public.tipo_cuadrilla_en(q.id, v_dia) = 'planta' then raise exception '% es personal de planta: elija «Personal propio de planta».', q.nombre; end if;
    elsif v_mod = 'planta' then
      if q.id is not null and public.tipo_cuadrilla_en(q.id, v_dia) <> 'planta' then raise exception '% es una cuadrilla externa: elija «Cuadrilla externa».', q.nombre; end if;
      if q.id is null and nullif(btrim(x ->> 'responsable'), '') is null then raise exception 'Escriba el responsable del personal de planta.'; end if;
    elsif q.id is not null then raise exception 'La cuadrilla solo va con cuadrilla externa o personal de planta.';
    elsif v_mod = 'mecanizada' and nullif(btrim(x ->> 'metodo'), '') is null then raise exception 'Escriba el método de la carga mecanizada (por ejemplo, montacargas).';
    end if;
    if q.id is not null and not q.activa and not p_regularizada then raise exception 'La cuadrilla % está inactiva.', q.nombre; end if;
    if q.id is not null and public.estiba_cerrada(public.semana_estiba(v_en), q.id) then
      raise exception 'La estiba de la semana del % ya está cerrada para %: pida que la reabran.', to_char(public.semana_estiba(v_en), 'DD/MM'), q.nombre;
    end if;
    v_paga := v_mod = 'cuadrilla';
    v_tar := case when v_paga then public.tarifa_estiba_en(v_pres, null, v_dia) end;
    insert into public.estiba_labores (origen, nota_id, modalidad, cuadrilla_id, responsable, metodo, producto_id, presentacion, cantidad, ejecutado_en, paga, tarifa, importe, observaciones, regularizada)
    values ('venta_local', p_nota, v_mod, q.id, nullif(btrim(x ->> 'responsable'), ''), case when v_mod = 'mecanizada' then btrim(x ->> 'metodo') end, v_prod, v_pres, v_cant, v_en, v_paga, v_tar,
            public.estiba__importe(v_pres, null, v_cant, v_tar), v_obs, p_regularizada);
  end loop;

  select string_agg(format('%s: %s de %s', pr.nombre, coalesce(d.n, 0), c.n), '; ' order by pr.nombre) into v_falta
    from (select li.producto_id, li.presentacion, sum(k.sacos) as n from public.vl_cargas k join public.vl_lineas li on li.id = k.linea_id where k.nota_id = p_nota group by 1, 2) c
    left join (select l.producto_id, l.presentacion, sum(coalesce(l.cantidad_real, l.cantidad)) as n from public.estiba_labores l
                where l.nota_id = p_nota and l.trabajo_id is null and l.anulada_en is null group by 1, 2) d on d.producto_id = c.producto_id and d.presentacion = c.presentacion
    join public.productos pr on pr.id = c.producto_id
   where coalesce(d.n, 0) <> c.n;
  if v_falta is not null then raise exception 'Los sacos del estibaje no coinciden con los cargados (%).', v_falta; end if;

  select coalesce(sum(k.sacos), 0) into v_sacos from public.vl_cargas k join public.vl_lineas li on li.id = k.linea_id where k.nota_id = p_nota and li.presentacion <> 'granel';
  for x in select * from jsonb_array_elements(coalesce(p -> 'trabajos', '[]')) loop
    select * into t from public.trabajos_estiba where id = nullif(x ->> 'trabajo_id', '')::uuid;
    if t.id is null then raise exception 'Elija el trabajo adicional.'; end if;
    if not t.activo then raise exception 'El trabajo % está inactivo.', t.nombre; end if;
    select * into q from public.cuadrillas where id = nullif(x ->> 'cuadrilla_id', '')::uuid;
    if q.id is null then raise exception 'Elija la cuadrilla que hizo el trabajo %.', lower(t.nombre); end if;
    if not q.activa and not p_regularizada then raise exception 'La cuadrilla % está inactiva.', q.nombre; end if;
    if public.estiba_cerrada(public.semana_estiba(v_en), q.id) then
      raise exception 'La estiba de la semana del % ya está cerrada para %: pida que la reabran.', to_char(public.semana_estiba(v_en), 'DD/MM'), q.nombre;
    end if;
    v_cant := case when t.unidad = 'saco' then nullif(x ->> 'cantidad', '')::integer else 1 end;
    -- Un mismo trabajo no se paga dos veces por los mismos sacos: lo ya registrado cuenta.
    select coalesce(sum(coalesce(l.cantidad_real, l.cantidad)), 0) into v_ya from public.estiba_labores l
     where l.nota_id = p_nota and l.trabajo_id = t.id and l.anulada_en is null and (t.unidad = 'saco' or l.cuadrilla_id = q.id);
    if t.unidad = 'saco' and (v_cant is null or v_cant < 1 or v_ya + v_cant > v_sacos) then
      raise exception 'Los sacos con % van de 1 a % en esta nota%.', lower(t.nombre), v_sacos, case when v_ya > 0 then format(' y ya hay %s registrados', v_ya) else '' end;
    elsif t.unidad <> 'saco' and v_ya > 0 then raise exception 'El trabajo % de % ya está registrado en esta nota.', lower(t.nombre), q.nombre;
    end if;
    v_paga := public.tipo_cuadrilla_en(q.id, v_dia) <> 'planta';
    v_tar := case when v_paga then public.tarifa_estiba_en(null, t.id, v_dia) end;
    insert into public.estiba_labores (origen, nota_id, trabajo_id, modalidad, cuadrilla_id, cantidad, ejecutado_en, paga, tarifa, importe, observaciones, regularizada)
    values ('venta_local', p_nota, t.id, case when v_paga then 'cuadrilla' else 'planta' end, q.id, v_cant, v_en, v_paga, v_tar, public.estiba__importe(null, t.id, v_cant, v_tar),
            coalesce(nullif(btrim(x ->> 'observaciones'), ''), v_obs), p_regularizada);
  end loop;
end $$;

-- ── 3. Registro ──────────────────────────────────────────────────────────────────────────────
-- Carga de una venta local con su estibaje, en una sola transacción: si algo falla, no queda ni la carga ni el descuento de sacos.
create function public.vl_cargar_estiba(p_nota uuid, p_cargas jsonb, p_estiba jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if jsonb_array_length(case when jsonb_typeof(p_estiba -> 'participaciones') = 'array' then p_estiba -> 'participaciones' else '[]' end) = 0 then
    raise exception 'Indique quién hizo la carga: cuadrilla, personal de planta, comprador o máquina.';
  end if;
  perform public.vl_cargar(p_nota, p_cargas);
  perform public.estiba__registrar(p_nota, p_estiba, false);
end $$;

-- Estibaje de una nota ya cargada: lo que faltó identificar, lo que quedó libre por una corrección o un trabajo posterior (una descarga).
-- El mismo día lo registra Almacén; de días anteriores, Administración o Gerencia, con el respaldo en observaciones.
create function public.estiba_nota_registrar(p_nota uuid, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  v_hoy boolean;
begin
  if not (public.vl_carga() or public.puede_dinero_estiba() or public.erp_registra()) then raise exception 'El estibaje lo registra almacén o administración.' using errcode = '42501'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found or not exists (select 1 from public.vl_cargas where nota_id = p_nota) then raise exception 'Esa nota todavía no tiene una carga registrada.'; end if;
  v_hoy := public.fecha_estiba(n.cargada_en) = public.erp__hoy();
  if not v_hoy and not (public.puede_dinero_estiba() or public.erp_registra()) then raise exception 'El estibaje de una carga de días anteriores lo regulariza administración o gerencia.' using errcode = '42501'; end if;
  if not v_hoy and length(btrim(coalesce(p ->> 'observaciones', ''))) < 5 then raise exception 'Escriba en observaciones quién lo confirmó o qué lo respalda.'; end if;
  if jsonb_array_length(coalesce(p -> 'participaciones', '[]')) + jsonb_array_length(coalesce(p -> 'trabajos', '[]')) = 0 then raise exception 'Indique quién hizo la carga o qué trabajo se hizo.'; end if;
  perform public.estiba__registrar(p_nota, case when nullif(p ->> 'efectiva', '') is null then p || jsonb_build_object('efectiva', case when jsonb_array_length(coalesce(p -> 'participaciones', '[]')) > 0 then n.cargada_en else now() end) else p end, not v_hoy);
end $$;

-- Trabajo adicional que no es de una venta ni de un camión (traslado, apilado, reclasificación…). Pide a qué corresponde.
create function public.estiba_trabajo_interno(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  t public.trabajos_estiba;
  q public.cuadrillas;
  v_en timestamptz := coalesce(nullif(p ->> 'efectiva', '')::timestamptz, now());
  v_ref text := nullif(btrim(p ->> 'referencia'), '');
  v_cant integer;
  v_paga boolean;
  v_tar numeric;
  v_id uuid;
begin
  if not (public.vl_carga() or public.puede_dinero_estiba()) then raise exception 'Los trabajos de estiba los registra almacén.' using errcode = '42501'; end if;
  select * into t from public.trabajos_estiba where id = nullif(p ->> 'trabajo_id', '')::uuid and activo;
  if t.id is null then raise exception 'Elija el trabajo adicional.'; end if;
  select * into q from public.cuadrillas where id = nullif(p ->> 'cuadrilla_id', '')::uuid and activa for update;
  if q.id is null then raise exception 'Elija la cuadrilla.'; end if;
  if length(coalesce(v_ref, '')) < 3 then raise exception 'Escriba a qué corresponde el trabajo (lote, nave, turno o documento).'; end if;
  if v_en > now() + interval '5 minutes' or v_en < now() - interval '31 days' then raise exception 'La fecha del trabajo va desde hace 31 días hasta hoy.'; end if;
  if public.estiba_cerrada(public.semana_estiba(v_en), q.id) then raise exception 'La estiba de la semana del % ya está cerrada para %: pida que la reabran.', to_char(public.semana_estiba(v_en), 'DD/MM'), q.nombre; end if;
  v_cant := case when t.unidad = 'saco' then nullif(p ->> 'cantidad', '')::integer else 1 end;
  if v_cant is null or v_cant < 1 or v_cant > 100000 then raise exception 'Escriba la cantidad de sacos.'; end if;
  if exists (select 1 from public.estiba_labores l where l.origen = 'interno' and l.trabajo_id = t.id and l.cuadrilla_id = q.id and lower(l.referencia) = lower(v_ref)
                and public.fecha_estiba(l.ejecutado_en) = public.fecha_estiba(v_en) and l.anulada_en is null) then
    raise exception 'Ese trabajo de % ya está registrado ese día para «%».', q.nombre, v_ref;
  end if;
  v_paga := public.tipo_cuadrilla_en(q.id, public.fecha_estiba(v_en)) <> 'planta';
  v_tar := case when v_paga then public.tarifa_estiba_en(null, t.id, public.fecha_estiba(v_en)) end;
  insert into public.estiba_labores (origen, referencia, trabajo_id, modalidad, cuadrilla_id, cantidad, ejecutado_en, paga, tarifa, importe, observaciones)
  values ('interno', v_ref, t.id, case when v_paga then 'cuadrilla' else 'planta' end, q.id, v_cant, v_en, v_paga, v_tar, public.estiba__importe(null, t.id, v_cant, v_tar), nullif(btrim(p ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- ── 4. Correcciones ──────────────────────────────────────────────────────────────────────────
create function public.estiba_correccion_proponer(p_labor uuid, p_cantidad integer, p_motivo text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  l public.estiba_labores;
  v_id uuid;
begin
  if not (public.vl_carga() or public.puede_dinero_estiba() or public.erp_registra()) then raise exception 'La corrección la propone almacén o administración.' using errcode = '42501'; end if;
  select * into l from public.estiba_labores where id = p_labor for update;
  if l.id is null or l.anulada_en is not null then raise exception 'Ese trabajo no existe o ya está anulado.'; end if;
  if p_cantidad is null or p_cantidad < 0 or p_cantidad > 100000 then raise exception 'Escriba la cantidad correcta (0 si no hubo trabajo).'; end if;
  if p_cantidad = coalesce(l.cantidad_real, l.cantidad) then raise exception 'La cantidad es la misma que ya está registrada.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo de la corrección.'; end if;
  if exists (select 1 from public.estiba_correcciones where labor_id = p_labor and estado = 'propuesta') then raise exception 'Ese trabajo ya tiene una corrección por aprobar.'; end if;
  insert into public.estiba_correcciones (labor_id, cantidad_antes, cantidad_nueva, motivo) values (p_labor, coalesce(l.cantidad_real, l.cantidad), p_cantidad, btrim(p_motivo)) returning id into v_id;
  return v_id;
end $$;

-- Sin liquidar: cambia el trabajo (0 = se anula). Ya liquidado o pagado: no se toca; la diferencia entra como ajuste a la cuenta de la cuadrilla.
create function public.estiba_correccion_decidir(p_id uuid, p_aprobar boolean, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.estiba_correcciones;
  l public.estiba_labores;
  v_liq uuid;
  v_dif numeric;
  v_aj uuid;
begin
  select * into c from public.estiba_correcciones where id = p_id for update;
  if c.id is null or c.estado <> 'propuesta' then raise exception 'Esa corrección ya fue decidida.'; end if;
  if not public.erp_puede_aprobar('estiba', null, c.registrado_por) then
    raise exception 'La corrección la aprueba el Jefe administrativo financiero o el Gerente General, y nadie aprueba lo que registró.' using errcode = '42501';
  end if;
  if not p_aprobar then
    if length(btrim(coalesce(p_motivo, ''))) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.estiba_correcciones set estado = 'rechazada', decidido_por = auth.uid(), decidido_en = now(), motivo_decision = btrim(p_motivo) where id = p_id;
    return;
  end if;
  select * into l from public.estiba_labores where id = c.labor_id for update;
  v_liq := public.estiba__liquidacion_de(l.id, null);
  if v_liq is not null and (select estado from public.erp_estiba where id = v_liq) = 'registrada' then
    raise exception 'El trabajo está en una liquidación que espera aprobación: decida primero esa liquidación.';
  end if;
  if v_liq is null then
    update public.estiba_labores set cantidad = case when c.cantidad_nueva = 0 then cantidad else c.cantidad_nueva end, anulada_en = case when c.cantidad_nueva = 0 then now() end,
           importe = case when c.cantidad_nueva = 0 then importe else public.estiba__importe(presentacion, trabajo_id, c.cantidad_nueva, tarifa) end where id = l.id;
  else
    v_dif := public.estiba__importe(l.presentacion, l.trabajo_id, c.cantidad_nueva, l.tarifa) - public.estiba__importe(l.presentacion, l.trabajo_id, coalesce(l.cantidad_real, l.cantidad), l.tarifa);
    if coalesce(v_dif, 0) <> 0 then
      insert into public.ajustes_estiba (semana, cuadrilla_id, monto_bs, motivo, tipo)
      values (public.semana_estiba(now()), l.cuadrilla_id, v_dif, left(format('Corrección de %s: %s', coalesce((select codigo from public.vl_notas where id = l.nota_id), l.referencia), c.motivo), 200), 'otro')
      returning id into v_aj;
    end if;
    update public.estiba_labores set cantidad_real = c.cantidad_nueva where id = l.id;
  end if;
  update public.estiba_correcciones set estado = 'aprobada', ajuste_id = v_aj, decidido_por = auth.uid(), decidido_en = now(), motivo_decision = nullif(btrim(p_motivo), '') where id = p_id;
end $$;

-- ── 5. Protecciones ──────────────────────────────────────────────────────────────────────────
create function public.trg_estiba_labor()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then raise exception 'Un trabajo de estiba no se borra: se corrige con aprobación.'; end if;
  if tg_op = 'UPDATE' and (old.cantidad, old.tarifa, old.importe, old.cuadrilla_id, old.paga, old.anulada_en) is distinct from (new.cantidad, new.tarifa, new.importe, new.cuadrilla_id, new.paga, new.anulada_en)
     and public.estiba__liquidacion_de(old.id, null) is not null then
    raise exception 'Ese trabajo ya está en una liquidación: no se cambia directamente.';
  end if;
  -- Si su semana ya se cerró, el cambio pasa como diferencia a la siguiente, igual que en los camiones.
  update public.lineas_estiba set revisar = true where origen_id = coalesce(new.nota_id, new.id) and cuadrilla_id = new.cuadrilla_id and not revisar;
  return new;
end $$;
create trigger estiba_labores_cuidar before insert or update or delete on public.estiba_labores for each row execute function public.trg_estiba_labor();

-- Un ajuste que ya entró en una liquidación vigente no se quita.
create function public.trg_estiba_ajuste_liquidado()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.estiba__liquidacion_de(null, old.id) is not null then raise exception 'Ese ajuste ya está en una liquidación: no se quita.'; end if;
  if exists (select 1 from public.estiba_correcciones where ajuste_id = old.id) then raise exception 'Ese ajuste viene de una corrección aprobada: no se quita.'; end if;
  return old;
end $$;
create trigger ajustes_estiba_liquidado before delete on public.ajustes_estiba for each row execute function public.trg_estiba_ajuste_liquidado();

-- Al cargar o corregir una tarifa se valoran los trabajos de esas fechas que todavía no se liquidaron. Lo liquidado o pagado conserva la suya.
create function public.trg_estiba_valorar_labores()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v public.tarifas_estiba_vigencia;
begin
  if tg_op = 'DELETE' then v := old; else v := new; end if;
  update public.estiba_labores l set tarifa = x.t, importe = public.estiba__importe(l.presentacion, l.trabajo_id, l.cantidad, x.t)
    from (select k.id, public.tarifa_estiba_en(case when k.trabajo_id is null then k.presentacion end, k.trabajo_id, public.fecha_estiba(k.ejecutado_en)) as t
            from public.estiba_labores k
           where k.paga and k.anulada_en is null and ((v.trabajo_id is null and k.trabajo_id is null and k.presentacion = v.presentacion) or k.trabajo_id = v.trabajo_id)
             and public.fecha_estiba(k.ejecutado_en) >= case when tg_op = 'UPDATE' then least(old.vigente_desde, new.vigente_desde) else v.vigente_desde end) x
   where l.id = x.id and l.tarifa is distinct from x.t and public.estiba__liquidacion_de(l.id, null) is null;
  return null;
end $$;
create trigger tarifas_estiba_vigencia_labores after insert or update or delete on public.tarifas_estiba_vigencia for each row execute function public.trg_estiba_valorar_labores();

create function public.trg_estiba_trabajo_unidad()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.estiba_labores where trabajo_id = old.id) then raise exception 'El trabajo ya se usó: no se cambia su unidad. Cree otro trabajo.'; end if;
  return new;
end $$;
create trigger trabajos_estiba_unidad before update of unidad on public.trabajos_estiba for each row when (old.unidad is distinct from new.unidad) execute function public.trg_estiba_trabajo_unidad();

-- ── 6. La semana de estiba suma también las ventas locales ──────────────────────────────────
-- Son las funciones de siempre con las labores agregadas: una sola cuenta por cuadrilla. Los camiones se calculan igual que antes.
CREATE OR REPLACE FUNCTION public.calcular_estiba(p_semana date, p_interno boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  porcam_c as (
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
  -- Ventas locales y trabajos internos de la semana: una fila por nota (o trabajo) y cuadrilla, junto a los camiones.
  lab as (
    select coalesce(l.nota_id, l.id) as id, l.cuadrilla_id as cua, l.origen, l.nota_id, coalesce(n.codigo, l.referencia) as documento, n.placa,
           l.ejecutado_en, l.trabajo_id, w.nombre, w.unidad, l.presentacion, l.cantidad, l.paga, l.importe
      from public.estiba_labores l left join public.vl_notas n on n.id = l.nota_id left join public.trabajos_estiba w on w.id = l.trabajo_id
     where l.anulada_en is null and l.cuadrilla_id is not null and l.ejecutado_en >= v_ini and l.ejecutado_en < v_fin
  ),
  porcam as (
    select c.id, c.cua, c.otra, c.fin_carga, c.placa, c.mision_id, c.mision, c.unidades, c.base, c.extra, c.sin_tarifa, c.trabajos,
           'camion'::text as origen, null::uuid as nota_id from porcam_c c
    union all
    select b.id, b.cua, null, max(b.ejecutado_en), min(b.placa), null, min(b.documento),
           coalesce((select jsonb_object_agg(k.presentacion, k.n) from (
              select u.presentacion, case when u.presentacion = 'granel' then round(sum(u.cantidad) / 1000.0, 3) else sum(u.cantidad) end as n
                from lab u where u.id = b.id and u.cua = b.cua and u.trabajo_id is null group by u.presentacion) k), '{}'::jsonb),
           coalesce(sum(b.importe) filter (where b.trabajo_id is null), 0), coalesce(sum(b.importe) filter (where b.trabajo_id is not null), 0),
           bool_or(b.paga and b.importe is null),
           jsonb_agg(jsonb_build_object('nombre', b.nombre, 'unidad', b.unidad, 'cantidad', b.cantidad, 'monto', case when v_ve then coalesce(b.importe, case when not b.paga then 0 end) end) order by b.nombre)
             filter (where b.trabajo_id is not null),
           b.origen, b.nota_id
      from lab b group by b.id, b.cua, b.origen, b.nota_id
  ),
  porcua as (
    select c.id, c.nombre, c.jefe, c.tipo,
           count(p.id) filter (where p.origen = 'camion') as camiones, count(p.id) filter (where p.origen <> 'camion') as locales,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cua = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.base + p.extra) as monto,
           sum(p.extra) as monto_trabajos,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', case when p.origen = 'camion' then p.id end, 'origen', p.origen, 'origen_id', case when p.origen <> 'camion' then p.id end, 'nota_id', p.nota_id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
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
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'tipo', q.tipo, 'camiones', q.camiones, 'locales', q.locales, 'unidades', q.unidades,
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
       where q.camiones > 0 or q.locales > 0 or exists (select 1 from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id)), '[]'::jsonb),
    'sin_cuadrilla', coalesce((
      select jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades, 'trabajos', coalesce(p.trabajos, '[]'::jsonb),
                                          'monto', case when v_ve and not p.sin_tarifa then p.base + p.extra end) order by p.fin_carga)
        from porcam p where p.cua is null), '[]'::jsonb)
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.cerrar_estiba(p_semana date, p_cuadrilla uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
                                    unidades, trabajos, base_bs, trabajos_bs, monto_bs, origen, origen_id)
  select v_id, p_semana, p_cuadrilla, (d ->> 'asignacion_id')::uuid, (d ->> 'mision_id')::uuid, d ->> 'mision', d ->> 'placa',
         (d ->> 'fin_carga')::timestamptz, d ->> 'compartido_con', coalesce(d -> 'unidades', '{}'::jsonb), coalesce(d -> 'trabajos', '[]'::jsonb),
         coalesce((d ->> 'base')::numeric, 0), coalesce((d ->> 'monto_trabajos')::numeric, 0), coalesce((d ->> 'monto')::numeric, 0),
         coalesce(d ->> 'origen', 'camion'), (d ->> 'origen_id')::uuid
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
end $function$;

CREATE OR REPLACE FUNCTION public.diferencias_pendientes_estiba(p_cuadrilla uuid, p_antes date)
 RETURNS TABLE(linea_id uuid, semana_origen date, asignacion_id uuid, placa text, mision text, monto numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare
  calc jsonb := '{}'::jsonb;
  r record;
  s text;
  m numeric;
begin
  for r in
    select l.id as l_id, l.semana as l_semana, l.asignacion_id as l_asig, l.placa as l_placa, l.mision as l_mision, l.monto_bs as l_monto,
           a.fin_carga as a_fin, a.etapa as a_etapa, a.tramo as a_tramo, l.origen_id as l_origen
      from public.lineas_estiba l left join public.asignaciones a on a.id = l.asignacion_id
     where l.cuadrilla_id = p_cuadrilla and l.revisar and l.semana < p_antes
     order by l.semana, l.fin_carga
  loop
    -- Lo mismo que monto_vivo_estiba, con el cálculo de cada semana guardado para las líneas siguientes.
    m := 0;
    if r.l_origen is not null then
      m := public.estiba__vivo(r.l_origen, p_cuadrilla, r.l_semana);
    elsif r.l_asig is not null and r.a_fin is not null and r.a_etapa <> 'cancelado' and coalesce(r.a_tramo, 1) = 1 then
      s := public.semana_estiba(r.a_fin)::text;
      if not calc ? s then calc := calc || jsonb_build_object(s, public.calcular_estiba(s::date, true)); end if;
      select (d ->> 'monto')::numeric into m
        from jsonb_array_elements(calc -> s -> 'cuadrillas') c, jsonb_array_elements(c -> 'detalle') d
       where (c ->> 'cuadrilla_id')::uuid = p_cuadrilla and (d ->> 'asignacion_id')::uuid = r.l_asig;
      m := coalesce(m, 0);
    end if;
    m := round(m - r.l_monto - coalesce((select sum(x.monto_bs) from public.diferencias_estiba x where x.linea_id = r.l_id), 0), 2);
    if m <> 0 then
      linea_id := r.l_id; semana_origen := r.l_semana; asignacion_id := r.l_asig; placa := r.l_placa; mision := r.l_mision; monto := m;
      return next;
    end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.diferencia_linea_estiba(p_linea uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select round(case when l.origen_id is null then public.monto_vivo_estiba(l.asignacion_id, l.cuadrilla_id) else public.estiba__vivo(l.origen_id, l.cuadrilla_id, l.semana) end - l.monto_bs
               - coalesce((select sum(d.monto_bs) from public.diferencias_estiba d where d.linea_id = l.id), 0), 2)
    from public.lineas_estiba l where l.id = p_linea
$function$;

CREATE OR REPLACE FUNCTION public.liquidacion_congelada_estiba(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  q public.liquidaciones_estiba;
  c public.cuadrillas;
  v_ve boolean := public.puede_dinero_estiba();
  r jsonb;
begin
  select * into q from public.liquidaciones_estiba where id = p_id;
  if q.id is null then return null; end if;
  select * into c from public.cuadrillas where id = q.cuadrilla_id;
  r := jsonb_build_object(
    'cuadrilla_id', q.cuadrilla_id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', q.camiones,
    'locales', (select count(*) from public.lineas_estiba l where l.liquidacion_id = q.id and l.origen <> 'camion'), 'unidades', q.unidades,
    'sin_tarifa', false, 'congelada', true, 'estado', q.estado,
    'cerrada_en', q.cerrada_en, 'cerrada_por', (select nombre from public.usuarios where id = q.cerrada_por),
    'aprobada_en', q.aprobada_en, 'aprobada_por', (select nombre from public.usuarios where id = q.aprobada_por),
    'pagada_en', q.pagada_en,
    'pagada_por', (select u.nombre from public.pagos_estiba p join public.usuarios u on u.id = p.pagada_por
                    where p.semana = q.semana and p.cuadrilla_id = q.cuadrilla_id and p.anulado_en is null),
    'puede_aprobar', q.estado = 'cerrada' and public.puede_aprobar_estiba() and auth.uid() is distinct from q.cerrada_por,
    'detalle', coalesce((select jsonb_agg(jsonb_build_object(
                 'asignacion_id', l.asignacion_id, 'origen', l.origen, 'origen_id', l.origen_id, 'nota_id', case when l.origen = 'venta_local' then l.origen_id end, 'mision_id', l.mision_id, 'mision', l.mision, 'placa', l.placa, 'fin_carga', l.fin_carga,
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
end $function$;

CREATE OR REPLACE FUNCTION public.pendientes_estiba()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_ve boolean := public.puede_dinero_estiba();
  v_actual date := public.semana_estiba(now());
  v_desde timestamptz := now() - interval '120 days';
  v_lista jsonb := '[]'::jsonb;
  s date;
  v jsonb;
  sc jsonb;
  pc jsonb;
  pa jsonb;
  pp jsonb;
  v_aprobar jsonb := '[]'::jsonb;
  v_firmar jsonb := '[]'::jsonb;
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where a.fin_carga is not null and a.fin_carga > v_desde and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
       and public.semana_estiba(a.fin_carga) < v_actual
    union
    select public.semana_estiba(lb.ejecutado_en) from public.estiba_labores lb
     where v_ve and lb.anulada_en is null and lb.cuadrilla_id is not null and lb.ejecutado_en > v_desde and public.semana_estiba(lb.ejecutado_en) < v_actual
    union
    select l.semana from public.liquidaciones_estiba l where v_ve and l.estado <> 'pagada' and l.semana < v_actual
    union
    select an.semana from public.anticipos_estiba an
     where v_ve and an.anulado_en is null and an.semana < v_actual and an.creado_en > v_desde
       and not exists (select 1 from public.liquidaciones_estiba l where l.semana = an.semana and l.cuadrilla_id = an.cuadrilla_id)
    order by 1
  loop
    select coalesce(jsonb_agg(jsonb_build_object('asignacion_id', a.id, 'placa', ve.placa, 'mision', m.codigo, 'fin_carga', a.fin_carga)
                              order by a.fin_carga), '[]'::jsonb)
      into sc
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos ve on ve.id = a.vehiculo_id
     where a.fin_carga >= (s::timestamp at time zone 'America/La_Paz') and a.fin_carga < ((s + 7)::timestamp at time zone 'America/La_Paz')
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null;
    pc := '[]'::jsonb; pa := '[]'::jsonb; pp := '[]'::jsonb;
    if v_ve then
      v := public.calcular_estiba(s, true);
      -- Sin cerrar: cuadrillas externas con camiones de esa semana, o con anticipos, sin liquidación ni pago anterior a P2.
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', c.id, 'nombre', c.nombre, 'camiones', x.camiones, 'locales', x.locales, 'monto', x.total)
                                order by c.nombre), '[]'::jsonb)
        into pc
        from public.cuadrillas c
        cross join lateral (
          select (e ->> 'camiones')::int as camiones, (e ->> 'locales')::int as locales, (e ->> 'total')::numeric as total
            from jsonb_array_elements(v -> 'cuadrillas') e
           where (e ->> 'cuadrilla_id')::uuid = c.id) x
       where public.tipo_cuadrilla_en(c.id, s + 6) <> 'planta'
         and (x.camiones > 0 or x.locales > 0 or exists (select 1 from public.anticipos_estiba an where an.semana = s and an.cuadrilla_id = c.id and an.anulado_en is null))
         and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = c.id)
         and not exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = c.id and pg.anulado_en is null);
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs,
                                                   'puede_aprobar', public.puede_aprobar_estiba() and auth.uid() is distinct from l.cerrada_por)
                                order by c.nombre) filter (where l.estado = 'cerrada'), '[]'::jsonb),
             coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs)
                                order by c.nombre) filter (where l.estado = 'aprobada'), '[]'::jsonb)
        into pa, pp
        from public.liquidaciones_estiba l join public.cuadrillas c on c.id = l.cuadrilla_id
       where l.semana = s and l.estado in ('cerrada', 'aprobada');
    end if;
    if jsonb_array_length(sc) + jsonb_array_length(pc) + jsonb_array_length(pa) + jsonb_array_length(pp) > 0 then
      v_lista := v_lista || jsonb_build_array(jsonb_build_object('semana', s, 'sin_cuadrilla', sc, 'por_cerrar', pc, 'por_aprobar', pa, 'por_pagar', pp));
    end if;
  end loop;
  if v_ve then
    select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                                 'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs,
                                                 'puede_aprobar', a.creado_por is distinct from auth.uid()) order by a.creado_en), '[]'::jsonb)
      into v_aprobar
      from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
     where a.anulado_en is null and a.por_aprobar and a.aprobado_en is null;
    select coalesce(jsonb_agg(x order by x ->> 'numero'), '[]'::jsonb) into v_firmar from (
      select jsonb_build_object('tipo', 'anticipo', 'id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs) as x
        from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
       where a.anulado_en is null and a.comprobante is null and (not a.por_aprobar or a.aprobado_en is not null)
      union all
      select jsonb_build_object('tipo', 'pago', 'id', p.id, 'numero', p.numero, 'semana', p.semana, 'cuadrilla_id', p.cuadrilla_id,
                                'nombre', coalesce(p.cuadrilla_nombre, c.nombre), 'monto', p.total_bs)
        from public.pagos_estiba p join public.cuadrillas c on c.id = p.cuadrilla_id
       where p.anulado_en is null and p.comprobante is null and p.numero is not null and p.total_bs > 0) z;
  end if;
  return jsonb_build_object('semanas', v_lista, 'anticipos_por_aprobar', case when v_ve then v_aprobar end,
                            'por_firmar', case when v_ve then v_firmar end);
end $function$;

CREATE OR REPLACE FUNCTION public.cuenta_cuadrilla_estiba(p_cuadrilla uuid, p_semanas integer DEFAULT 26)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actual date := public.semana_estiba(now());
  v_desde date := public.semana_estiba(now()) - 7 * least(greatest(coalesce(p_semanas, 26), 1), 104);
  v_lista jsonb := '[]'::jsonb;
  s date;
  x jsonb;
  v_ant numeric;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador ven la cuenta de la cuadrilla.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where p_cuadrilla in (a.cuadrilla_id, a.cuadrilla_relevo_id) and a.fin_carga is not null
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and public.semana_estiba(a.fin_carga) >= v_desde
    union
    select public.semana_estiba(lb.ejecutado_en) from public.estiba_labores lb
     where lb.cuadrilla_id = p_cuadrilla and lb.anulada_en is null and public.semana_estiba(lb.ejecutado_en) >= v_desde
    union
    select an.semana from public.anticipos_estiba an
     where an.cuadrilla_id = p_cuadrilla and an.anulado_en is null and an.semana >= v_desde
    order by 1 desc
  loop
    continue when exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = p_cuadrilla)
               or exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = p_cuadrilla and pg.anulado_en is null);
    select e into x from jsonb_array_elements(public.calcular_estiba(s, true) -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
    v_ant := public.anticipos_semana_estiba(s, p_cuadrilla);
    v_lista := v_lista || jsonb_build_array(jsonb_build_object(
      'semana', s, 'en_curso', s = v_actual, 'camiones', coalesce((x ->> 'camiones')::int, 0), 'locales', coalesce((x ->> 'locales')::int, 0), 'unidades', coalesce(x -> 'unidades', '{}'::jsonb),
      'total', coalesce((x ->> 'total')::numeric, 0), 'anticipos', v_ant));
  end loop;
  return jsonb_build_object(
    'semanas_abiertas', v_lista,
    'saldo_en_contra', public.saldo_pendiente_estiba(p_cuadrilla, v_actual + 7),
    'diferencias', (select coalesce(sum(d.monto), 0) from public.diferencias_pendientes_estiba(p_cuadrilla, v_actual + 7) d));
end $function$;

-- ── 7. Liquidación y consultas ───────────────────────────────────────────────────────────────
-- Lo que falta liquidar: por camión y cuadrilla (como hasta ahora), por labor y por ajuste autorizado. Un trabajo sin tarifa se muestra, pero no se liquida.
drop function public.erp_estiba_pendientes();
create function public.erp_estiba_pendientes()
returns table (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric,
               labor_id uuid, ajuste_id uuid, nota_id uuid, origen text, concepto text, cliente text, detalle text, cantidad numeric, tarifa numeric, sin_tarifa boolean)
language sql stable security definer set search_path = public as $$
  with t as (
    select * from public.estiba__trabajos('2000-01-01', public.erp__hoy() + 1) x where public.erp_liquida_fletes() and x.paga
  ), g as (
    select t.asignacion_id, t.cuadrilla_id, min(t.fecha) as fecha, min(t.documento) as documento, min(t.placa) as placa, round(coalesce(sum(t.importe), 0), 2) as monto,
           null::uuid as labor_id, null::uuid as ajuste_id, null::uuid as nota_id, min(t.origen) as origen,
           case when count(*) filter (where t.concepto <> 'Carga') = 0 then 'Carga' else 'Carga y trabajos' end as concepto, min(t.cliente) as cliente,
           string_agg(case when t.concepto = 'Carga' then concat_ws(' ', t.producto, t.presentacion) else t.concepto end, ' · ' order by t.concepto <> 'Carga', t.clave) as detalle,
           sum(t.cantidad) filter (where t.concepto = 'Carga') as cantidad, case when count(distinct t.tarifa) = 1 and count(*) = 1 then min(t.tarifa) end as tarifa, bool_or(t.importe is null) as sin_tarifa
      from t where t.clase = 'camion' group by t.asignacion_id, t.cuadrilla_id
    union all
    select null, t.cuadrilla_id, t.fecha, t.documento, t.placa, coalesce(t.importe, 0), t.labor_id, t.ajuste_id, t.nota_id, t.origen, t.concepto, t.cliente,
           coalesce(concat_ws(' ', t.producto, t.presentacion), t.observaciones), t.cantidad, t.tarifa, t.importe is null
      from t where t.clase <> 'camion'
  )
  select g.asignacion_id, g.cuadrilla_id, cu.tercero_id, cu.nombre, g.fecha, g.documento, g.placa, g.monto, g.labor_id, g.ajuste_id, g.nota_id, g.origen, g.concepto, g.cliente, nullif(g.detalle, ''), g.cantidad, g.tarifa, g.sin_tarifa
    from g join public.cuadrillas cu on cu.id = g.cuadrilla_id
   where (g.monto <> 0 or g.sin_tarifa)
     and not exists (select 1 from public.erp_estiba_cargas ec join public.erp_estiba e on e.id = ec.liquidacion_id
                      where e.estado in ('registrada', 'aprobada') and ec.cuadrilla_id = g.cuadrilla_id
                        and coalesce(ec.asignacion_id, ec.labor_id, ec.ajuste_id) = coalesce(g.asignacion_id, g.labor_id, g.ajuste_id))
   order by 4, 5, 6
$$;

create or replace function public.erp_estiba_liquidar(p_modalidad text, p_cargas jsonb, p_nota text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cuadrillas uuid[];
  v_tercero uuid;
  v_total numeric;
  v_id uuid;
  v_n integer := jsonb_array_length(coalesce(p_cargas, '[]'));
  v_sin text;
begin
  if not public.erp_liquida_fletes() then raise exception 'No tiene permiso para liquidar estiba.'; end if;
  -- F6 (T18, A06): quien liquida lo mismo a la vez espera aquí y después lo encuentra ya liquidado. Siempre en el mismo orden.
  perform 1 from public.asignaciones where id in (select (j ->> 'asignacion_id')::uuid from jsonb_array_elements(p_cargas) j) order by id for no key update;
  perform 1 from public.estiba_labores where id in (select (j ->> 'labor_id')::uuid from jsonb_array_elements(p_cargas) j) order by id for no key update;
  perform 1 from public.ajustes_estiba where id in (select (j ->> 'ajuste_id')::uuid from jsonb_array_elements(p_cargas) j) order by id for no key update;
  create temp table if not exists erp_tmp_estiba (asignacion_id uuid, labor_id uuid, ajuste_id uuid, cuadrilla_id uuid, tercero_id uuid, fecha date, documento text, cantidad numeric, tarifa numeric, monto numeric, sin_tarifa boolean) on commit drop;
  delete from erp_tmp_estiba;
  insert into erp_tmp_estiba
  select p.asignacion_id, p.labor_id, p.ajuste_id, p.cuadrilla_id, p.tercero_id, p.fecha, p.mision, p.cantidad, p.tarifa, p.monto_bs, p.sin_tarifa from public.erp_estiba_pendientes() p
   where exists (select 1 from jsonb_array_elements(p_cargas) j
                  where ((j ->> 'asignacion_id')::uuid = p.asignacion_id and (j ->> 'cuadrilla_id')::uuid = p.cuadrilla_id)
                     or (j ->> 'labor_id')::uuid = p.labor_id or (j ->> 'ajuste_id')::uuid = p.ajuste_id);
  if v_n = 0 or (select count(*) from erp_tmp_estiba) <> v_n then raise exception 'Alguna carga ya está liquidada o no tiene monto.'; end if;
  select string_agg(distinct documento, ', ') into v_sin from erp_tmp_estiba where sin_tarifa;
  if v_sin is not null then raise exception 'Falta la tarifa de %: cárguela antes de liquidar.', v_sin; end if;
  select string_agg(distinct t.documento, ', ') into v_sin from erp_tmp_estiba t join public.estiba_correcciones c on c.labor_id = t.labor_id and c.estado = 'propuesta';
  if v_sin is not null then raise exception 'Hay una corrección por aprobar en %: decídala antes de liquidar.', v_sin; end if;
  select array_agg(distinct cuadrilla_id), max(tercero_id::text)::uuid, sum(monto) into v_cuadrillas, v_tercero, v_total from erp_tmp_estiba;
  if cardinality(v_cuadrillas) <> 1 then raise exception 'Liquide las cargas de una sola cuadrilla.'; end if;
  if v_tercero is null then raise exception 'La cuadrilla no está ligada a un tercero; regístrela primero.'; end if;
  perform public.erp__exigir_documento(v_tercero);
  if p_modalidad = 'dia' and (select count(distinct fecha) from erp_tmp_estiba where ajuste_id is null) <> 1 then
    raise exception 'La liquidación del día lleva cargas de un solo día.';
  end if;
  if v_total <= 0 then raise exception 'Los descuentos superan los trabajos marcados: marque más trabajos.'; end if;
  insert into public.erp_estiba (cuadrilla_id, tercero_id, modalidad, total, nota)
  values (v_cuadrillas[1], v_tercero, p_modalidad, v_total, nullif(btrim(p_nota), '')) returning id into v_id;
  insert into public.erp_estiba_cargas (liquidacion_id, asignacion_id, cuadrilla_id, monto, labor_id, ajuste_id, cantidad, tarifa)
  select v_id, asignacion_id, cuadrilla_id, monto, labor_id, ajuste_id, cantidad, tarifa from erp_tmp_estiba;
  return v_id;
end $function$;

-- Las liquidaciones con su detalle congelado y lo que falta pagar de cada una.
drop function public.erp_estiba_lista();
create function public.erp_estiba_lista()
returns table (id uuid, numero bigint, tercero_id uuid, cuadrilla text, modalidad text, cargas bigint, total numeric, estado text, registrado_por text,
               registrado_en timestamptz, motivo text, nota text, puedo_aprobar boolean, saldo numeric, detalle jsonb)
language sql stable security definer set search_path = public as $$
  select e.id, e.numero, e.tercero_id, cu.nombre, e.modalidad, (select count(*) from public.erp_estiba_cargas c where c.liquidacion_id = e.id),
         e.total, e.estado, u.nombre, e.registrado_en, e.motivo, e.nota,
         e.estado = 'registrada' and public.erp_puede_aprobar('estiba', e.total, e.registrado_por),
         case when e.estado = 'aprobada' then r.saldo end,
         (select jsonb_agg(jsonb_build_object('documento', coalesce(m.codigo, n.codigo, l.referencia, 'Ajuste'), 'concepto', coalesce(w.nombre, case when c.ajuste_id is null then 'Carga' else j.motivo end),
                                              'cantidad', c.cantidad, 'tarifa', c.tarifa, 'monto', c.monto) order by c.monto < 0, coalesce(m.codigo, n.codigo, l.referencia))
            from public.erp_estiba_cargas c left join public.asignaciones a on a.id = c.asignacion_id left join public.misiones m on m.id = a.mision_id
            left join public.estiba_labores l on l.id = c.labor_id left join public.vl_notas n on n.id = l.nota_id left join public.trabajos_estiba w on w.id = l.trabajo_id
            left join public.ajustes_estiba j on j.id = c.ajuste_id where c.liquidacion_id = e.id)
    from public.erp_estiba e join public.cuadrillas cu on cu.id = e.cuadrilla_id left join public.usuarios u on u.id = e.registrado_por
    left join (select x.id, x.saldo from public.erp__compras_recorrido() x where x.tipo = 'estiba') r on r.id = e.id
   where public.erp_liquida_fletes()
   order by e.numero desc
$$;

-- Cuenta de cada cuadrilla para el resumen de la liquidación. El saldo anterior ya tiene descontados los pagos y anticipos aplicados: no se restan otra vez.
create function public.erp_estiba_resumen()
returns table (cuadrilla_id uuid, saldo_anterior numeric, pagado numeric, por_aprobar numeric, anticipos numeric, tiene_documento boolean)
language sql stable security definer set search_path = public as $$
  select c.id, coalesce(d.saldo, 0), coalesce(d.pagado, 0), coalesce((select sum(e.total) from public.erp_estiba e where e.cuadrilla_id = c.id and e.estado = 'registrada'), 0),
         coalesce((select sum(p.saldo) from public.fin__partidas(public.erp__hoy(), c.tercero_id) p where p.rubro = 'anticipos_proveedores' and p.moneda = 'BOB'), 0),
         t.documento_norm is not null
    from public.cuadrillas c join public.terceros t on t.id = c.tercero_id
    left join lateral (select sum(r.saldo) as saldo, sum(r.pagado + r.anticipos) filter (where r.saldo > 0) as pagado from public.erp__compras_recorrido() r
                         join public.erp_estiba e on e.id = r.id where r.tipo = 'estiba' and e.estado = 'aprobada' and e.cuadrilla_id = c.id) d on true
   where public.erp_liquida_fletes() and c.tipo <> 'planta'
$$;

-- Trabajos de un período, con su estado. Los montos solo para quien maneja el dinero de la estiba.
create function public.estiba_trabajos_lista(p_desde date, p_hasta date)
returns table (clave text, clase text, origen text, fecha date, ocurrido timestamptz, documento text, placa text, cliente text, producto text, presentacion text,
               concepto text, cantidad numeric, unidad text, kg numeric, cuadrilla_id uuid, cuadrilla text, modalidad text, responsable text,
               tarifa numeric, importe numeric, estado text, liquidacion bigint, asignacion_id uuid, nota_id uuid, labor_id uuid, observaciones text, correccion jsonb)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare
  v_ve boolean := public.puede_dinero_estiba() or public.erp_liquida_fletes();
begin
  if not (public.puede_cargar() or v_ve) then raise exception 'Sin permiso para ver la estiba.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  return query
    with liq as (
      select c.cuadrilla_id, coalesce(c.asignacion_id, c.labor_id, c.ajuste_id) as que, e.numero, e.estado, r.saldo
        from public.erp_estiba_cargas c join public.erp_estiba e on e.id = c.liquidacion_id and e.estado in ('registrada', 'aprobada')
        left join (select x.id, x.saldo from public.erp__compras_recorrido() x where x.tipo = 'estiba') r on r.id = e.id
    )
    select t.clave, t.clase, t.origen, t.fecha, t.ocurrido, t.documento, t.placa, t.cliente, t.producto, t.presentacion, t.concepto, t.cantidad, t.unidad, t.kg, t.cuadrilla_id, t.cuadrilla, t.modalidad, t.responsable,
           case when v_ve then t.tarifa end, case when v_ve then round(t.importe, 2) end,
           case when t.modalidad is null then 'sin_cuadrilla' when not t.paga then 'no_genera_pago' when l.estado = 'registrada' then 'por_aprobar'
                when l.estado = 'aprobada' and l.saldo <= 0 then 'pagado' when l.estado = 'aprobada' then 'por_pagar' when t.importe is null then 'sin_tarifa' else 'pendiente' end,
           l.numero, t.asignacion_id, t.nota_id, t.labor_id, t.observaciones,
           (select jsonb_build_object('id', c.id, 'cantidad', c.cantidad_nueva, 'motivo', c.motivo, 'quien', u.nombre, 'puedo_aprobar', public.erp_puede_aprobar('estiba', null, c.registrado_por))
              from public.estiba_correcciones c left join public.usuarios u on u.id = c.registrado_por where c.labor_id = t.labor_id and c.estado = 'propuesta')
      from public.estiba__trabajos(p_desde, p_hasta) t
      left join liq l on l.cuadrilla_id = t.cuadrilla_id and l.que = coalesce(t.asignacion_id, t.labor_id, t.ajuste_id)
     where v_ve or t.clase <> 'ajuste'
     order by t.fecha desc, t.documento desc, t.clave;
end $$;

-- Lo que necesita la pantalla de carga: cuadrillas, trabajos y qué tarifa falta (sin decir cuánto se paga).
create function public.estiba_opciones()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_ve boolean := public.puede_dinero_estiba() or public.erp_liquida_fletes();
begin
  if not (public.puede_cargar() or v_ve) then raise exception 'Sin permiso para ver la estiba.' using errcode = '42501'; end if;
  return jsonb_build_object(
    've_montos', v_ve,
    'cuadrillas', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo) order by c.nombre) from public.cuadrillas c where c.activa), '[]'),
    'trabajos', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre, 'unidad', t.unidad, 'con_tarifa', x.m is not null, 'tarifa', case when v_ve then x.m end) order by t.nombre)
                            from public.trabajos_estiba t cross join lateral (select public.tarifa_estiba_en(null, t.id, public.erp__hoy()) as m) x where t.activo), '[]'),
    'presentaciones', (select jsonb_object_agg(p, jsonb_build_object('con_tarifa', x.m is not null, 'tarifa', case when v_ve then x.m end))
                         from unnest(array['saco_50', 'saco_40', 'big_bag_1200', 'granel']) p cross join lateral (select public.tarifa_estiba_en(p, null, public.erp__hoy()) as m) x));
end $$;

-- Quién cargó cada nota de la planta y qué falta identificar. Sin montos: la ven almacén, portería y ventas.
create function public.vl_estiba_notas(p_unidad uuid)
returns table (nota_id uuid, codigo text, cliente text, estado text, cargada_en timestamptz, faltan jsonb, labores jsonb)
language sql stable security definer set search_path = public as $$
  select n.id, n.codigo, t.nombre, n.estado, n.cargada_en,
         (select jsonb_agg(jsonb_build_object('producto_id', c.producto_id, 'producto', p.nombre, 'presentacion', c.presentacion, 'cargados', c.n, 'faltan', c.n - coalesce(d.n, 0)) order by p.nombre)
            from (select li.producto_id, li.presentacion, sum(k.sacos) as n from public.vl_cargas k join public.vl_lineas li on li.id = k.linea_id where k.nota_id = n.id group by 1, 2) c
            join public.productos p on p.id = c.producto_id
            left join (select l.producto_id, l.presentacion, sum(coalesce(l.cantidad_real, l.cantidad)) as n from public.estiba_labores l where l.nota_id = n.id and l.trabajo_id is null and l.anulada_en is null group by 1, 2) d
              on d.producto_id = c.producto_id and d.presentacion = c.presentacion
           where c.n <> coalesce(d.n, 0)),
         (select jsonb_agg(jsonb_build_object('id', l.id, 'modalidad', l.modalidad, 'cuadrilla', q.nombre, 'responsable', coalesce(l.responsable, q.jefe), 'metodo', l.metodo, 'producto', p.nombre, 'presentacion', l.presentacion,
                                              'trabajo', w.nombre, 'cantidad', coalesce(l.cantidad_real, l.cantidad), 'ejecutado_en', l.ejecutado_en) order by l.trabajo_id is not null, l.registrado_en, l.id)
            from public.estiba_labores l left join public.cuadrillas q on q.id = l.cuadrilla_id left join public.productos p on p.id = l.producto_id left join public.trabajos_estiba w on w.id = l.trabajo_id
           where l.nota_id = n.id and l.anulada_en is null)
    from public.vl_notas n join public.terceros t on t.id = n.tercero_id
   where (public.vl_carga() or public.vl_porteria() or public.vl_ve() or public.puede_dinero_estiba()) and n.unidad_id = p_unidad and n.cargada_en is not null
   order by n.numero desc
$$;

-- Costo de estiba por fecha del trabajo (no por fecha de pago). Es la fuente para la rentabilidad por venta y para F8.
create function public.estiba_costos(p_desde date, p_hasta date)
returns table (fecha date, origen text, documento text, cliente text, producto text, presentacion text, cuadrilla text, concepto text, sacos numeric, kg numeric, importe numeric, sin_tarifa boolean, asignacion_id uuid, nota_id uuid)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
begin
  if not public.puede_dinero_estiba() then raise exception 'El costo de la estiba lo ven gerencia y el administrador.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then raise exception 'Elija un período de hasta 400 días.'; end if;
  return query
    select t.fecha, t.origen, t.documento, t.cliente, t.producto, t.presentacion, coalesce(t.cuadrilla, case t.modalidad when 'planta' then 'Personal de planta' when 'comprador' then 'Personal del comprador' when 'mecanizada' then 'Carga mecanizada' else 'Sin cuadrilla' end),
           t.concepto, case when t.concepto = 'Carga' and t.unidad = 'saco' then t.cantidad end, t.kg, round(coalesce(t.importe, 0), 2), t.paga and t.importe is null, t.asignacion_id, t.nota_id
      from public.estiba__trabajos(p_desde, p_hasta) t order by t.fecha, t.documento, t.clave;
end $$;

-- ── 8. Alertas en el panel que ya existe (Reportes › Registros que no coinciden) ─────────────
create function public.estiba__integridad()
returns table (regla text, modulo text, cruce text, gravedad text, titulo text, referencia text, detalle text, propuesta text, desde date, enlace text)
language sql stable security definer set search_path = public, pg_temp as $$
  with inicio as (select coalesce(min(registrado_en), now()) as en from public.estiba_labores where origen = 'venta_local' and not regularizada),
  nota as (
    select n.id, n.codigo, n.estado, n.cargada_en, public.fecha_estiba(n.cargada_en) as dia, c.sacos, coalesce(d.sacos, 0) as identificados
      from public.vl_notas n
      cross join lateral (select sum(k.sacos) as sacos from public.vl_cargas k where k.nota_id = n.id) c
      cross join lateral (select sum(coalesce(l.cantidad_real, l.cantidad)) as sacos from public.estiba_labores l where l.nota_id = n.id and l.trabajo_id is null and l.anulada_en is null) d
     where c.sacos > 0
  ),
  trab as materialized (select * from public.estiba__trabajos(public.erp__hoy() - 120, public.erp__hoy() + 1)),
  liq as (select e.*, q.nombre, r.saldo from public.erp_estiba e join public.cuadrillas q on q.id = e.cuadrilla_id left join (select x.id, x.saldo from public.erp__compras_recorrido() x where x.tipo = 'estiba') r on r.id = e.id),
  suelto as (
    select t.* from trab t where t.paga and t.clase <> 'ajuste'
       and not exists (select 1 from public.erp_estiba_cargas c join liq l on l.id = c.liquidacion_id and l.estado in ('registrada', 'aprobada')
                        where c.cuadrilla_id = t.cuadrilla_id and coalesce(c.asignacion_id, c.labor_id) = coalesce(t.asignacion_id, t.labor_id))
  )
  select 'estiba_sin_identificar', 'Almacén', 'Finanzas', 'alta', 'Ventas locales cargadas sin estibaje identificado', n.codigo, n.sacos || ' sacos cargados y nadie anotado.',
         'Registrar quién hizo la carga en Estiba › Trabajos.', n.dia, '/almacen/estiba?vista=trabajos#por-identificar' from nota n, inicio i where n.identificados = 0 and n.cargada_en >= i.en
  union all
  select 'estiba_por_regularizar', 'Almacén', 'Finanzas', 'media', 'Ventas locales anteriores al control, por regularizar', n.codigo, n.sacos || ' sacos cargados antes de que se anotara el estibaje.',
         'Administración y Gerencia confirman quién cargó y si ya se pagó. El sistema no supone la cuadrilla.', n.dia, '/almacen/estiba?vista=trabajos#por-identificar' from nota n, inicio i where n.identificados = 0 and n.cargada_en < i.en
  union all
  select 'estiba_sacos_distintos', 'Almacén', 'Finanzas', 'alta', 'Sacos cargados distintos de los repartidos entre cuadrillas', n.codigo, 'Cargados ' || n.sacos || ', con estibaje ' || n.identificados || '.',
         'Identificar los sacos que faltan o proponer una corrección.', n.dia, '/almacen/estiba?vista=trabajos#por-identificar' from nota n where n.identificados > 0 and n.identificados <> n.sacos
  union all
  select 'estiba_carga_anulada', 'Almacén', 'Comercial', 'media', 'Ventas anuladas después de cargar, con estibaje pendiente', n.codigo, 'La nota se anuló, pero la carga se había hecho.',
         'Si la cuadrilla trabajó, se liquida. Si no hubo trabajo, proponer la corrección a cero.', n.dia, '/almacen/estiba?vista=trabajos'
    from nota n where n.estado = 'anulada' and exists (select 1 from suelto s where s.nota_id = n.id)
  union all
  select 'estiba_sin_tarifa', 'Finanzas', 'Almacén', 'alta', 'Trabajos de estiba sin tarifa', s.documento, s.concepto || ' de ' || s.cuadrilla || coalesce(', ' || replace(s.presentacion, '_', ' '), '') || '.',
         'Cargar la tarifa en Estiba › Tarifas y trabajos: hasta entonces no se liquida.', s.fecha, '/almacen/estiba?vista=tarifas' from suelto s where s.importe is null
  union all
  select 'estiba_por_liquidar', 'Finanzas', 'Almacén', 'media', 'Estiba pendiente de liquidación', s.cuadrilla, count(*) || case count(*) when 1 then ' trabajo' else ' trabajos' end || ' desde el ' || to_char(min(s.fecha), 'DD/MM/YYYY') || '.',
         'Se liquida cuando el jefe de la cuadrilla pide su pago.', min(s.fecha), '/erp/estiba' from suelto s where s.importe > 0 group by s.cuadrilla_id, s.cuadrilla
  union all
  select 'estiba_por_aprobar', 'Finanzas', 'Finanzas', 'media', 'Liquidaciones de estiba por aprobar', 'E-' || l.numero || ' · ' || l.nombre, 'Registrada el ' || to_char(l.registrado_en at time zone 'America/La_Paz', 'DD/MM/YYYY') || '.',
         'La aprueba el Jefe administrativo financiero o el Gerente General.', public.fecha_estiba(l.registrado_en), '/erp/estiba' from liq l where l.estado = 'registrada'
  union all
  select 'estiba_por_pagar', 'Finanzas', 'Finanzas', 'media', 'Liquidaciones de estiba aprobadas por pagar', 'E-' || l.numero || ' · ' || l.nombre, 'Aprobada el ' || to_char(l.aprobado_en at time zone 'America/La_Paz', 'DD/MM/YYYY') || '.',
         'Registrar el pago en Finanzas › Tesorería.', public.fecha_estiba(l.aprobado_en), '/erp/pagos' from liq l where l.estado = 'aprobada' and l.saldo > 0
  union all
  select 'estiba_correccion', 'Finanzas', 'Almacén', 'media', 'Correcciones de estiba por aprobar', coalesce(n.codigo, l.referencia), 'De ' || c.cantidad_antes || ' a ' || c.cantidad_nueva || ': ' || c.motivo,
         'La aprueba el Jefe administrativo financiero o el Gerente General, no quien la propuso.', public.fecha_estiba(c.registrado_en), '/almacen/estiba?vista=trabajos'
    from public.estiba_correcciones c join public.estiba_labores l on l.id = c.labor_id left join public.vl_notas n on n.id = l.nota_id where c.estado = 'propuesta'
  union all
  -- Mismo trabajo, cuadrilla, día y cantidad en dos registros, o la misma placa como camión de misión y como venta local.
  select 'estiba_posible_duplicado', 'Almacén', 'Finanzas', 'media', 'Posibles trabajos de estiba repetidos', a.documento || ' y ' || b.documento, a.concepto || ' de ' || a.cuadrilla || ': ' || trunc(a.cantidad) || ' en los dos registros.',
         'Pueden ser dos trabajos reales: revisarlos antes de liquidar.', a.fecha, '/almacen/estiba?vista=trabajos'
    from trab a join trab b on b.clase = 'labor' and b.cuadrilla_id = a.cuadrilla_id and b.fecha = a.fecha and b.concepto = a.concepto and b.cantidad = a.cantidad
     and ((a.clase = 'labor' and a.concepto <> 'Carga' and a.clave < b.clave) or (a.clase = 'camion' and a.placa = b.placa))
$$;

create or replace function public.integridad_operaciones()
returns table (regla text, modulo text, cruce text, gravedad text, titulo text, referencia text, detalle text, propuesta text, desde date, enlace text)
language sql stable security definer set search_path = public, pg_temp as $$
  select b.* from (select * from public.integridad_base() union all select * from public.estiba__integridad()) b
   where public.es_administrador() or public.tiene_perfil('gerencia')
   order by case b.gravedad when 'alta' then 0 else 1 end, b.modulo, b.regla, b.desde, b.referencia
$$;

-- ── 9. Permisos ──────────────────────────────────────────────────────────────────────────────
revoke all on function public.estiba__importe(text, uuid, numeric, numeric), public.estiba__liquidacion_de(uuid, uuid), public.estiba__vivo(uuid, uuid, date), public.estiba__trabajos(date, date),
  public.estiba__registrar(uuid, jsonb, boolean), public.estiba__integridad(), public.trg_estiba_labor(), public.trg_estiba_ajuste_liquidado(), public.trg_estiba_valorar_labores(), public.trg_estiba_trabajo_unidad(),
  public.vl_cargar_estiba(uuid, jsonb, jsonb), public.estiba_nota_registrar(uuid, jsonb), public.estiba_trabajo_interno(jsonb), public.estiba_correccion_proponer(uuid, integer, text), public.estiba_correccion_decidir(uuid, boolean, text),
  public.erp_estiba_pendientes(), public.erp_estiba_lista(), public.erp_estiba_resumen(), public.estiba_trabajos_lista(date, date), public.estiba_opciones(), public.vl_estiba_notas(uuid), public.estiba_costos(date, date)
  from public, anon, authenticated;
grant execute on function public.vl_cargar_estiba(uuid, jsonb, jsonb), public.estiba_nota_registrar(uuid, jsonb), public.estiba_trabajo_interno(jsonb), public.estiba_correccion_proponer(uuid, integer, text),
  public.estiba_correccion_decidir(uuid, boolean, text), public.erp_estiba_pendientes(), public.erp_estiba_lista(), public.erp_estiba_resumen(), public.estiba_trabajos_lista(date, date), public.estiba_opciones(),
  public.vl_estiba_notas(uuid), public.estiba_costos(date, date) to authenticated;
