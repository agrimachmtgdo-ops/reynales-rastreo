-- Almacenes de Yacuiba v2.0 (diseño aprobado por Gerencia): nave y sector, entrega del envasado, traslados y conteo por sector.
-- No crea un segundo libro. movimientos_lote sigue siendo el único libro de existencias; alm_ubicaciones solo dice en qué
-- sector quedó, o de qué sector salió, cada fila de ese libro. Lo que nadie ubicó se muestra «Ubicación por confirmar».
-- No cambia saldos, históricos, permisos, controles ni reglas de Calidad, y no toca las funciones que ya cargan, envasan,
-- reciben o ajustan. Nace sin sectores: hasta que Gerencia registre el primero, nada queda «pendiente de embodegar».
-- Reversión: supabase/revertir/20280901000100_almacenes_v2.sql
set lock_timeout = '15s';

-- ─── Tablas ───────────────────────────────────────────────────────────────────────────────────────────────────────
create table public.alm_sectores (
  id uuid primary key default gen_random_uuid(),
  nave text not null check (length(btrim(nave)) between 1 and 40),
  sector text not null check (length(btrim(sector)) between 1 and 40),
  activo boolean not null default true,
  creado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
create unique index alm_sectores_nombre on public.alm_sectores (lower(btrim(nave)), lower(btrim(sector)));
comment on table public.alm_sectores is 'Sectores de cada nave de Yacuiba. Los registra Gerencia, Producción o el administrador; no se inventa ninguno.';

create table public.alm_operaciones (
  id uuid primary key default gen_random_uuid(),
  uid uuid not null unique,
  tipo text not null check (tipo in ('ingreso', 'transferencia', 'embodegamiento', 'origen')),
  documento_tipo text not null check (documento_tipo in ('envasado', 'evento', 'movimiento', 'traslado')),
  documento_id uuid,
  documento text not null,
  producto_id uuid not null references public.productos(id) on delete restrict,
  lote_id uuid references public.lotes_producidos(id) on delete restrict,
  modalidad text not null default 'unico' check (modalidad in ('unico', 'dos')),
  metodo text not null check (metodo in ('individual', 'nominal', 'muestreo', 'registrado')),
  origen_sector_id uuid references public.alm_sectores(id) on delete restrict,
  destino_tipo text not null check (destino_tipo in ('sector', 'silo', 'directa', 'salida')),
  sector_id uuid references public.alm_sectores(id) on delete restrict,
  silo_id uuid references public.silos(id) on delete restrict,
  asignacion_id uuid references public.asignaciones(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  posicion text check (length(btrim(posicion)) between 1 and 40),
  esperado_unidades integer, esperado_kg numeric not null,
  recibido_unidades integer check (recibido_unidades >= 0), recibido_kg numeric not null check (recibido_kg >= 0),
  ubicado_unidades integer, ubicado_kg numeric(12,1) not null,
  completos integer check (completos >= 0),
  parciales jsonb not null default '[]',
  detalle jsonb not null default '{}',
  estado text not null default 'confirmada' check (estado in ('confirmada', 'con_diferencia', 'anulada')),
  entregado_por uuid references public.usuarios(id) on delete set null,
  entregado_en timestamptz,
  recibido_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  ocurrido_en timestamptz not null,
  registrado_en timestamptz not null default now(),
  observacion text check (length(observacion) <= 300),
  anulada_por uuid references public.usuarios(id) on delete set null,
  anulada_en timestamptz,
  motivo_anulacion text,
  check ((sector_id is not null) = (destino_tipo = 'sector') and (silo_id is not null) = (destino_tipo = 'silo')
     and (num_nonnulls(asignacion_id, nota_id) = 1) = (destino_tipo = 'directa')),
  check ((estado = 'anulada') = (anulada_en is not null) and (anulada_en is null) = (motivo_anulacion is null)),
  check (origen_sector_id is distinct from sector_id or sector_id is null)
);
create index alm_operaciones_documento on public.alm_operaciones (documento_id);
create index alm_operaciones_fecha on public.alm_operaciones (registrado_en desc);
create index alm_operaciones_lote on public.alm_operaciones (lote_id);
comment on table public.alm_operaciones is 'Una confirmación de Almacenes: qué documento, quién entregó, quién recibió, cómo se midió y a dónde fue. uid evita repetirla.';

create table public.alm_ubicaciones (
  id bigint generated always as identity primary key,
  movimiento_id uuid not null references public.movimientos_lote(id) on delete cascade,
  lote_id uuid not null references public.lotes_producidos(id) on delete cascade,
  sector_id uuid references public.alm_sectores(id) on delete restrict,
  unidades integer, kg numeric(12,1) not null,
  operacion_id uuid references public.alm_operaciones(id) on delete restrict,
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null
);
create index alm_ubicaciones_mov on public.alm_ubicaciones (movimiento_id);
create index alm_ubicaciones_lote on public.alm_ubicaciones (lote_id, sector_id);
create index alm_ubicaciones_operacion on public.alm_ubicaciones (operacion_id);
comment on table public.alm_ubicaciones is 'En qué sector entró o de cuál salió cada movimiento del libro. Solo se agregan filas. Sin sector: se confirmó que no entró a una nave (carga directa) o que salió de lo que estaba sin ubicar.';

create table public.alm_parciales (
  id uuid primary key default gen_random_uuid(),
  lote_id uuid not null references public.lotes_producidos(id) on delete cascade,
  sector_id uuid references public.alm_sectores(id) on delete restrict,
  kg numeric(8,2) not null check (kg > 0),
  operacion_id uuid not null references public.alm_operaciones(id) on delete restrict,
  ultimo_saco_id uuid references public.lotes_ultimo_saco(id) on delete set null,
  salida_en timestamptz,
  registrado_en timestamptz not null default now()
);
create index alm_parciales_lote on public.alm_parciales (lote_id) where salida_en is null;
comment on table public.alm_parciales is 'Envases incompletos pesados al recibir, cada uno con su lote y su sector. No agregan kilos: ya están en el saldo del lote.';

create table public.alm_conteo_detalle (
  id uuid primary key default gen_random_uuid(),
  corte_id uuid not null references public.conteos_corte(id) on delete cascade,
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  sector_id uuid references public.alm_sectores(id) on delete restrict,
  completos integer not null check (completos >= 0),
  parciales numeric[] not null default '{}',
  unidades integer not null check (unidades >= 0), kg numeric not null check (kg >= 0),
  metodo text not null check (metodo in ('individual', 'nominal', 'muestreo', 'vacio')),
  detalle jsonb not null default '{}',
  responsable text not null check (length(btrim(responsable)) between 3 and 80),
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now(),
  reemplazado_en timestamptz
);
create unique index alm_conteo_detalle_vigente on public.alm_conteo_detalle (corte_id, lote_id, coalesce(sector_id, '00000000-0000-0000-0000-000000000000'::uuid)) where reemplazado_en is null;
comment on table public.alm_conteo_detalle is 'Conteo físico de un lote, sector por sector. Su suma se anota en conteos_corte_partidas; no cambia existencias.';

-- Dos movimientos vinculados del mismo lote que suman cero.
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check check (tipo = any (array['produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion',
  'anulacion', 'consumo', 'anulacion_consumo', 'anulacion_envasado', 'rechazo', 'correccion', 'separacion', 'traslado']));

-- ─── Lectura ──────────────────────────────────────────────────────────────────────────────────────────────────────
create function public.alm_ve_saldos() returns boolean language sql stable security definer set search_path = public, pg_temp as $$
  select public.ve_balance_planta() or (public.puede_registrar_lotes() and not exists (select 1 from public.conteos_corte where estado = 'abierto')) $$;
comment on function public.alm_ve_saldos() is 'Conteo a ciegas: con un conteo abierto, solo Producción, Gerencia y el administrador ven saldos en Almacenes.';

create function public.alm__exigir(p_escribe boolean) returns void language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.puede_registrar_lotes() or (not p_escribe and public.ve_balance_planta())) then
    raise exception 'Solo almacén, producción, logística o el administrador usan Almacenes.' using errcode = '42501';
  end if;
  if not public.alm_ve_saldos() then
    raise exception 'Hay un conteo físico abierto: los saldos no se muestran a quien cuenta. Continúe cuando se cierre el conteo.' using errcode = 'P0001', hint = 'conteo_abierto';
  end if;
end $$;

alter table public.alm_sectores enable row level security;
alter table public.alm_operaciones enable row level security;
alter table public.alm_ubicaciones enable row level security;
alter table public.alm_parciales enable row level security;
alter table public.alm_conteo_detalle enable row level security;
create policy alm_sectores_leer on public.alm_sectores for select to authenticated using (public.lee_planta() or public.es_personal());
create policy alm_operaciones_leer on public.alm_operaciones for select to authenticated using (public.alm_ve_saldos());
create policy alm_ubicaciones_leer on public.alm_ubicaciones for select to authenticated using (public.alm_ve_saldos());
create policy alm_parciales_leer on public.alm_parciales for select to authenticated using (public.alm_ve_saldos());
create policy alm_conteo_detalle_leer on public.alm_conteo_detalle for select to authenticated using (public.ve_balance_planta());
revoke all on public.alm_sectores, public.alm_operaciones, public.alm_ubicaciones, public.alm_parciales, public.alm_conteo_detalle from public, anon, authenticated;
grant select on public.alm_sectores, public.alm_operaciones, public.alm_ubicaciones, public.alm_parciales, public.alm_conteo_detalle to authenticated;

-- El módulo empieza con el primer sector registrado: lo anterior no queda pendiente de recibir.
create function public.alm__inicio() returns timestamptz language sql stable security definer set search_path = public, pg_temp as $$
  select min(creado_en) from public.alm_sectores $$;

/** Lo que hay de un lote en un sector, según las filas ubicadas. */
create function public.alm__en_sector(p_lote uuid, p_sector uuid, out kg numeric, out unidades integer) language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(sum(u.kg), 0), coalesce(sum(u.unidades), 0)::integer from public.alm_ubicaciones u where u.lote_id = p_lote and u.sector_id = p_sector $$;

/** Lo que el libro tiene del lote y nadie ubicó todavía: en entrega, para carga directa o por confirmar. */
create function public.alm__sin_ubicar(p_lote uuid, out kg numeric, out unidades integer) language sql stable security definer set search_path = public, pg_temp as $$
  select l.saldo_kg - coalesce(u.kg, 0), (coalesce(l.saldo_unidades, 0) - coalesce(u.unidades, 0))::integer
    from public.lotes_producidos l left join lateral (select sum(x.kg) as kg, sum(x.unidades) as unidades from public.alm_ubicaciones x where x.lote_id = l.id and x.sector_id is not null) u on true
   where l.id = p_lote $$;

/** Ingresos que ya están en el libro y esperan que alguien confirme dónde quedaron. */
create function public.alm__pendientes(p_lote uuid default null)
returns table (movimiento_id uuid, lote_id uuid, clase text, documento_tipo text, documento_id uuid, unidades integer, kg numeric, creado_en timestamptz)
language sql stable security definer set search_path = public, pg_temp as $$
  with m as (
    select m.id, m.lote_id, m.creado_en, m.asignacion_id, m.nota_venta_id,
           case when m.tipo = 'produccion' then 'embodegamiento' else 'ingreso' end as clase,
           case when m.envasado_silo_id is not null then 'envasado' when m.evento_turno_id is not null then 'evento' else 'movimiento' end as documento_tipo,
           coalesce(m.envasado_silo_id, m.evento_turno_id, m.id) as documento_id,
           m.kg - coalesce(u.kg, 0) as kg, coalesce(m.unidades, 0) - coalesce(u.unidades, 0) as unidades, s.kg as libre_kg, s.unidades as libre_u
      from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
      left join lateral (select sum(x.kg) as kg, sum(x.unidades) as unidades from public.alm_ubicaciones x where x.movimiento_id = m.id) u on true
      cross join lateral public.alm__sin_ubicar(l.id) s
     where m.creado_en >= public.alm__inicio() and m.kg > 0 and l.saldo_kg > 0 and l.silo_id is null and (p_lote is null or l.id = p_lote)
       and (m.tipo in ('devolucion', 'inventario_inicial') or (m.tipo = 'produccion' and l.presentacion <> 'granel'))
       and not exists (select 1 from public.envasados_silo e where e.id = m.envasado_silo_id and e.anulado_en is not null)
       and not exists (select 1 from public.eventos_turno e where e.id = m.evento_turno_id and e.anulado_en is not null)
       and not exists (select 1 from public.movimientos_lote c where c.corrige_id = m.id)
  ), q as (
    -- Si parte ya salió sin ubicarse, lo que queda por recibir es lo más nuevo.
    select m.*, coalesce(sum(m.kg) over w, 0) as kg_antes, coalesce(sum(m.unidades) over w, 0) as u_antes from m where m.kg > 0.05 or m.unidades > 0
    window w as (partition by m.lote_id order by m.creado_en desc, m.id rows between unbounded preceding and 1 preceding)
  )
  select q.id, q.lote_id, q.clase, q.documento_tipo, q.documento_id, greatest(least(q.unidades, q.libre_u - q.u_antes), 0)::integer, greatest(least(q.kg, q.libre_kg - q.kg_antes), 0), q.creado_en
    from q where least(q.kg, q.libre_kg - q.kg_antes) > 0.05 $$;

/** Salidas de un lote repartido en varios lugares: falta decir de cuál salió. */
create function public.alm__origenes_por_confirmar(p_lote uuid default null) returns table (movimiento_id uuid, lote_id uuid, tipo text, unidades integer, kg numeric, creado_en timestamptz, asignacion_id uuid, nota_id uuid)
language sql stable security definer set search_path = public, pg_temp as $$
  select m.id, m.lote_id, m.tipo, -m.unidades, -m.kg, m.creado_en, m.asignacion_id, m.nota_venta_id
    from public.movimientos_lote m
   where m.kg < 0 and m.tipo not in ('traslado', 'correccion') and m.creado_en >= public.alm__inicio() and (p_lote is null or m.lote_id = p_lote)
     and exists (select 1 from public.alm_ubicaciones u where u.lote_id = m.lote_id and u.sector_id is not null and u.registrado_en <= m.creado_en)
     and not exists (select 1 from public.alm_ubicaciones u where u.movimiento_id = m.id group by u.movimiento_id having abs(sum(u.kg) - m.kg) <= 0.05)
     and not exists (select 1 from public.movimientos_lote c where c.corrige_id = m.id)
     -- Lo que se devolvió completo del mismo camión o nota ya no tiene origen que confirmar.
     and not (m.tipo = 'carga' and num_nonnulls(m.asignacion_id, m.nota_venta_id) > 0 and (select sum(x.kg) >= -0.05 from public.movimientos_lote x where x.lote_id = m.lote_id
              and x.tipo in ('carga', 'devolucion') and x.asignacion_id is not distinct from m.asignacion_id and x.nota_venta_id is not distinct from m.nota_venta_id)) $$;

create function public.alm__documento(p_tipo text, p_id uuid) returns text language sql stable security definer set search_path = public, pg_temp as $$
  select case p_tipo
    when 'envasado' then (select format('Envasado de %s · %s', s.codigo, to_char(e.envasado_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')) from public.envasados_silo e join public.silos s on s.id = e.silo_id where e.id = p_id)
    when 'evento' then (select format('Envasado del turno · %s', to_char(coalesce(e.ocurrido_en, e.registrado_en) at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')) from public.eventos_turno e where e.id = p_id)
    else (select concat_ws(' · ', case m.tipo when 'devolucion' then 'Devolución' when 'inventario_inicial' then 'Inventario inicial' when 'carga' then 'Carga' when 'consumo' then 'Consumo' else initcap(m.tipo) end,
                 coalesce((select mi.codigo from public.asignaciones a join public.misiones mi on mi.id = a.mision_id where a.id = m.asignacion_id), (select n.codigo from public.vl_notas n where n.id = m.nota_venta_id)),
                 to_char(m.creado_en at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')) from public.movimientos_lote m where m.id = p_id) end $$;

create function public.alm_existencias(p_corte timestamptz default null) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_corte timestamptz := coalesce(p_corte, now()); v_hoy boolean := p_corte is null;
begin
  perform public.alm__exigir(false);
  if v_corte > now() + interval '1 minute' then raise exception 'La hora consultada no puede ser futura.'; end if;
  return jsonb_build_object('corte', v_corte, 'actual', v_hoy, 'inicio', public.alm__inicio(), 'lotes', coalesce((
    with saldo as (
      select m.lote_id, sum(m.kg) as kg, sum(m.unidades) as unidades from public.movimientos_lote m where m.creado_en <= v_corte group by 1
    ), lugar as (
      select u.lote_id, u.sector_id, sum(u.kg) as kg, coalesce(sum(u.unidades), 0) as unidades from public.alm_ubicaciones u
       where u.sector_id is not null and u.registrado_en <= v_corte group by 1, 2 having abs(sum(u.kg)) > 0.05 or coalesce(sum(u.unidades), 0) <> 0
    ), pend as (
      select p.lote_id, sum(p.kg) as kg, sum(p.unidades) as unidades from public.alm__pendientes() p where v_hoy and p.clase = 'embodegamiento' group by 1
    ), directa as (
      select o.lote_id, greatest(sum(o.kg), 0) as kg, greatest(sum(o.unidades), 0) as unidades from (
        select u.lote_id, u.kg, u.unidades from public.alm_ubicaciones u join public.alm_operaciones p on p.id = u.operacion_id and p.destino_tipo = 'directa' and p.estado <> 'anulada'
        union all
        select m.lote_id, m.kg, m.unidades from public.movimientos_lote m where m.tipo = 'carga' and exists (select 1 from public.alm_ubicaciones u join public.alm_operaciones p on p.id = u.operacion_id
          where u.lote_id = m.lote_id and p.destino_tipo = 'directa' and p.estado <> 'anulada' and m.creado_en > p.registrado_en and (p.asignacion_id = m.asignacion_id or p.nota_id = m.nota_venta_id))) o
       where v_hoy group by 1
    ), parcial as (
      select x.lote_id, x.sector_id, jsonb_agg(jsonb_build_object('id', x.id, 'kg', x.kg) order by x.kg desc) as lista from (
        select a.id, a.lote_id, a.sector_id, a.kg from public.alm_parciales a where a.salida_en is null
        union all
        select s.id, s.lote_id, null, s.peso_bulto_kg from public.lotes_ultimo_saco s where s.anulado_en is null and s.salida_mov_id is null and s.diferencia_kg <> 0
          and not exists (select 1 from public.alm_parciales a where a.ultimo_saco_id = s.id)) x where v_hoy group by 1, 2
    ), origen as (select distinct o.lote_id from public.alm__origenes_por_confirmar() o where v_hoy)
    select jsonb_agg(jsonb_build_object(
      'lote_id', l.id, 'codigo', l.codigo, 'producto_id', pr.id, 'producto', pr.nombre, 'base_id', coalesce(b.id, pr.id), 'base', coalesce(b.nombre, pr.nombre), 'calibre', pr.clase_tamano,
      'clase', l.clase, 'tipo_material', pr.tipo_material, 'presentacion', l.presentacion, 'kg_unidad', case when l.presentacion <> 'granel' then public.kg_por_unidad(l.presentacion) end,
      'estado', l.estado, 'vence', l.vence, 'fecha_produccion', l.fecha_produccion, 'silo', si.codigo, 'silo_id', si.id, 'nave', l.nave,
      'kg', coalesce(s.kg, 0), 'unidades', case when l.presentacion <> 'granel' then coalesce(s.unidades, 0) end,
      'lugares', coalesce((select jsonb_agg(jsonb_build_object('sector_id', z.sector_id, 'nave', c.nave, 'sector', c.sector, 'kg', z.kg, 'unidades', z.unidades, 'parciales', coalesce(pa.lista, '[]')) order by c.nave, c.sector)
                             from lugar z join public.alm_sectores c on c.id = z.sector_id left join parcial pa on pa.lote_id = z.lote_id and pa.sector_id = z.sector_id where z.lote_id = l.id), '[]'),
      'parciales_sin_lugar', coalesce((select pa.lista from parcial pa where pa.lote_id = l.id and pa.sector_id is null), '[]'),
      'entrega_kg', coalesce(p.kg, 0), 'entrega_unidades', coalesce(p.unidades, 0), 'directa_kg', coalesce(d.kg, 0), 'directa_unidades', coalesce(d.unidades, 0),
      'origen_por_confirmar', o.lote_id is not null,
      'patio_kg', case when v_hoy then coalesce(e.en_carga_kg, 0) end, 'retenido_kg', e.retenido_kg, 'reservado_kg', e.reservado_kg, 'disponible_kg', e.disponible_kg, 'impedimento', e.impedimento,
      'comprobado', (select jsonb_build_object('en', k.en, 'metodo', k.metodo) from (
          select coalesce(q.contado_en, q.registrado_en) as en, q.metodo from public.conteos_corte_partidas q join public.conteos_corte cc on cc.id = q.corte_id and cc.estado = 'cerrado'
           where q.anulada_en is null and (q.lote_id = l.id or q.silo_id = l.silo_id)
          union all select coalesce(q.medido_en, q.contado_en), 'silo' from public.conteos_silo q where q.silo_id = l.silo_id and q.estado in ('ok', 'aprobado')) k where k.en <= v_corte order by k.en desc limit 1)
    ) order by coalesce(b.nombre, pr.nombre), l.codigo)
      from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id left join public.productos b on b.id = pr.producto_base_id left join public.silos si on si.id = l.silo_id
      left join saldo s on s.lote_id = l.id left join pend p on p.lote_id = l.id left join directa d on d.lote_id = l.id left join origen o on o.lote_id = l.id
      left join lateral (select x.* from public.exi__lotes(array[l.id]) x where v_hoy) e on true
     where coalesce(s.kg, 0) > 0.05 or coalesce(s.unidades, 0) > 0 or coalesce(e.en_carga_kg, 0) > 0), '[]'));
end $$;

create function public.alm_pendientes() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.alm__exigir(false);
  return jsonb_build_object('inicio', public.alm__inicio(),
    'documentos', coalesce((select jsonb_agg(to_jsonb(z) order by z.creado_en) from (
      select p.clase, p.documento_tipo, p.documento_id, public.alm__documento(p.documento_tipo, p.documento_id) as documento, min(p.creado_en) as creado_en, sum(p.unidades)::integer as unidades, sum(p.kg) as kg,
             pr.id as producto_id, pr.nombre as producto, l.presentacion, case when l.presentacion <> 'granel' then public.kg_por_unidad(l.presentacion) end as kg_unidad,
             coalesce(e.registrado_por, t.registrado_por, m.registrado_por) as entrego_id, u.nombre as entrego, coalesce(e.envasado_en, t.ocurrido_en, t.registrado_en, min(p.creado_en)) as ocurrido_en, coalesce(e.nave, max(l.nave)) as nave,
             jsonb_agg(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'unidades', p.unidades, 'kg', p.kg, 'origen', og.codigo) order by l.codigo) as lotes
        from public.alm__pendientes() p join public.movimientos_lote m on m.id = p.movimiento_id join public.lotes_producidos l on l.id = p.lote_id join public.productos pr on pr.id = l.producto_id
        left join public.lotes_producidos og on og.id = l.lote_origen_id
        left join public.envasados_silo e on e.id = m.envasado_silo_id left join public.eventos_turno t on t.id = m.evento_turno_id
        left join public.usuarios u on u.id = coalesce(e.registrado_por, t.registrado_por, m.registrado_por)
       group by p.clase, p.documento_tipo, p.documento_id, pr.id, pr.nombre, l.presentacion, e.registrado_por, t.registrado_por, m.registrado_por, u.nombre, e.envasado_en, t.ocurrido_en, t.registrado_en, e.nave) z), '[]'),
    'origenes', coalesce((select jsonb_agg(jsonb_build_object('movimiento_id', o.movimiento_id, 'lote_id', l.id, 'codigo', l.codigo, 'producto', pr.nombre, 'presentacion', l.presentacion, 'tipo', o.tipo, 'unidades', o.unidades, 'kg', o.kg,
                       'creado_en', o.creado_en, 'documento', public.alm__documento('movimiento', o.movimiento_id)) order by o.creado_en)
                  from public.alm__origenes_por_confirmar() o join public.lotes_producidos l on l.id = o.lote_id join public.productos pr on pr.id = l.producto_id), '[]'),
    'basculas', coalesce((select jsonb_agg(to_jsonb(z)) from (
      select r.id, coalesce(r.ticket_salida, r.ticket_entrada, r.guia) as ticket, r.salida_en, r.fecha, r.neto_kg, l.codigo as lote, l.id as lote_id, pr.nombre as producto, s.codigo as silo
        from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id join public.productos pr on pr.id = r.producto_id left join public.silos s on s.id = r.silo_id
       where r.estado = 'cerrada' and r.anulada_en is null order by coalesce(r.salida_en, r.fecha) desc limit 10) z), '[]'),
    'destinos', coalesce((select jsonb_agg(to_jsonb(z) order by z.texto) from (
      select 'camion' as tipo, a.id, concat_ws(' · ', v.placa, mi.codigo) as texto from public.asignaciones a join public.misiones mi on mi.id = a.mision_id join public.vehiculos v on v.id = a.vehiculo_id
       where coalesce(a.tramo, 1) = 1 and a.salida_porteria is null and a.etapa = 'programado'
      union all select 'nota', n.id, concat_ws(' · ', 'Nota ' || n.codigo, n.placa) from public.vl_notas n where n.estado = 'lista') z), '[]'));
end $$;

-- ─── Operaciones ──────────────────────────────────────────────────────────────────────────────────────────────────
create function public.alm__hora(p_datos jsonb) returns timestamptz language plpgsql stable set search_path = public, pg_temp as $$
declare v timestamptz := coalesce(nullif(p_datos ->> 'ocurrido_en', '')::timestamptz, now());
begin
  if v > now() + interval '10 minutes' then raise exception 'La fecha y hora de la operación no puede ser futura.'; end if;
  if v < now() - interval '30 days' then raise exception 'La operación es de hace más de 30 días: revise la fecha.'; end if;
  return v;
end $$;

/** Kilos y envases recibidos según el método. La muestra se extrapola una sola vez y un parcial nunca se suma dos veces. */
create function public.alm_calcular(p_datos jsonb, p_kg_unidad numeric, out completos integer, out unidades integer, out kg numeric, out parciales numeric[]) language plpgsql immutable set search_path = public, pg_temp as $$
declare v_metodo text := p_datos ->> 'metodo'; v_n numeric; v_kg numeric; v_c numeric;
begin
  v_c := coalesce(nullif(p_datos ->> 'completos', '')::numeric, 0);
  if v_c < 0 or v_c <> trunc(v_c) or v_c > 20000 then raise exception 'Los envases completos van en números enteros, de cero en adelante.'; end if;
  completos := v_c;
  select coalesce(array_agg(x::numeric), '{}') into parciales from jsonb_array_elements_text(case when jsonb_typeof(p_datos -> 'parciales') = 'array' then p_datos -> 'parciales' else '[]' end) x;
  if exists (select 1 from unnest(parciales) x where x is null or x <= 0 or x > p_kg_unidad * 2) then raise exception 'Escriba el peso neto de cada envase parcial.'; end if;
  if cardinality(parciales) > 60 then raise exception 'Son más de 60 parciales: regístrelos en partes.'; end if;
  unidades := completos + cardinality(parciales);
  if v_metodo = 'nominal' then
    kg := completos * p_kg_unidad + coalesce((select sum(x) from unnest(parciales) x), 0);
  elsif v_metodo = 'muestreo' then
    kg := coalesce((select sum(x) from unnest(parciales) x), 0);
    if completos > 0 then
      v_n := nullif(p_datos ->> 'muestra_n', '')::numeric; v_kg := nullif(p_datos ->> 'muestra_kg', '')::numeric;
      if v_n is null or v_n <> trunc(v_n) or v_n < 1 or v_n > completos then raise exception 'La muestra va de 1 a % envases completos.', completos; end if;
      if v_kg is null or v_kg <= 0 or v_kg > v_n * p_kg_unidad * 2 then raise exception 'Escriba el peso neto de los envases de la muestra.'; end if;
      kg := kg + completos * v_kg / v_n;
    end if;
  elsif v_metodo = 'individual' then
    -- Los parciales ya están dentro del total pesado: solo se identifican.
    if jsonb_typeof(p_datos -> 'pesos') = 'array' and jsonb_array_length(p_datos -> 'pesos') > 0 then
      select sum(x::numeric), count(*) into kg, v_n from jsonb_array_elements_text(p_datos -> 'pesos') x;
      if exists (select 1 from jsonb_array_elements_text(p_datos -> 'pesos') x where x::numeric <= 0 or x::numeric > p_kg_unidad * 2) then raise exception 'Revise los pesos: alguno no corresponde a un envase de % kg.', p_kg_unidad; end if;
      if v_n <> unidades then raise exception 'Hay % pesos y % envases: deben coincidir.', v_n, unidades; end if;
      if exists (select 1 from (select x, count(*) as n from unnest(parciales) x group by x) q where q.n > (select count(*) from jsonb_array_elements_text(p_datos -> 'pesos') y where y::numeric = q.x)) then
        raise exception 'El peso de cada parcial debe estar también en la lista de pesos.'; end if;
    else
      kg := nullif(p_datos ->> 'kg_total', '')::numeric;
      if kg is null or kg <= 0 then raise exception 'Escriba el peso de cada envase o el total del comprobante de pesaje.'; end if;
      if length(btrim(coalesce(p_datos ->> 'comprobante', ''))) < 3 then raise exception 'Escriba el número del comprobante de pesaje.'; end if;
      if kg > unidades * p_kg_unidad * 2 then raise exception 'Revise el total pesado: no corresponde a % envases.', unidades; end if;
      if kg < coalesce((select sum(x) from unnest(parciales) x), 0) then raise exception 'El total pesado incluye los parciales: no puede ser menor.'; end if;
    end if;
  else raise exception 'Elija cómo se midió.'; end if;
exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.';
end $$;

create function public.alm__sector_destino(p_id text, p_nave text default null) returns uuid language plpgsql stable security definer set search_path = public, pg_temp as $$
declare s public.alm_sectores;
begin
  select * into s from public.alm_sectores where id = nullif(p_id, '')::uuid and activo;
  if s.id is null then raise exception 'Elija la nave y el sector de destino.'; end if;
  return s.id;
exception when invalid_text_representation then raise exception 'Elija la nave y el sector de destino.';
end $$;

/** La nave del lote (texto que ya usan las pantallas de carga) sigue a los sectores solo cuando todo el lote está ubicado. */
create function public.alm__refrescar_nave(p_lote uuid) returns void language sql security definer set search_path = public, pg_temp as $$
  update public.lotes_producidos l set nave = z.nave from (
    select left(string_agg(distinct btrim(s.nave), ' y '), 40) as nave from public.alm_sectores s where (select kg from public.alm__en_sector(p_lote, s.id)) > 0.05) z
   where l.id = p_lote and z.nave is not null and l.nave is distinct from z.nave and (select kg from public.alm__sin_ubicar(p_lote)) <= 0.05 $$;

/** Recepción de lo que ya ingresó al libro (envasado, devolución, inventario inicial). Nunca crea otro ingreso. */
create function public.alm_recibir(p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_uid uuid; v_doc uuid; v_tipo text := p_datos ->> 'documento_tipo'; v_lote uuid; v_previa public.alm_operaciones; v_op uuid; v_hora timestamptz; v_dest text := coalesce(p_datos ->> 'destino', 'sector');
  v_sector uuid; v_silo uuid; v_asig uuid; v_nota uuid; v_modo text := coalesce(p_datos ->> 'modalidad', 'unico'); v_entrego uuid; v_entrego_en timestamptz; v_obs text := nullif(btrim(p_datos ->> 'observacion'), '');
  v_esp_u integer; v_esp_kg numeric; v_lotes integer; v_clase text; v_pres text; v_prod uuid; v_un numeric; c record; v_u integer; v_kg numeric; v_met text := p_datos ->> 'metodo'; p record;
  v_du integer; v_dkg numeric; v_falta_u integer; v_falta_kg numeric; v_x_u integer; v_x_kg numeric; s public.silos; pr public.productos; v_motivo text; x numeric; us public.lotes_ultimo_saco; v_ids uuid[];
begin
  perform public.alm__exigir(true);
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid; v_doc := nullif(p_datos ->> 'documento_id', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_asig := nullif(p_datos ->> 'asignacion_id', '')::uuid; v_nota := nullif(p_datos ->> 'nota_id', '')::uuid; v_silo := nullif(p_datos ->> 'silo_id', '')::uuid; v_hora := public.alm__hora(p_datos);
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise lo que escribió.'; end;
  if v_uid is null or v_doc is null then raise exception 'Elija el documento pendiente.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm:' || v_uid::text, 0));
  select * into v_previa from public.alm_operaciones where uid = v_uid;
  if v_previa.id is not null then return jsonb_build_object('estado', 'repetida', 'id', v_previa.id); end if;
  perform pg_advisory_xact_lock(hashtextextended('alm_doc:' || v_doc::text, 0));
  -- Los lotes se bloquean siempre en el mismo orden: quien llega segundo espera y ve lo que ya recibió el primero.
  select array_agg(distinct m.lote_id) into v_ids from public.movimientos_lote m where v_doc in (m.envasado_silo_id, m.evento_turno_id, m.id) and m.kg > 0;
  perform 1 from public.lotes_producidos where id = any (v_ids) order by id for update;
  select sum(q.unidades), sum(q.kg), count(distinct q.lote_id), min(q.clase), min(l.presentacion), (array_agg(l.producto_id))[1], coalesce(v_lote, case when count(distinct q.lote_id) = 1 then (array_agg(q.lote_id))[1] end)
    into v_esp_u, v_esp_kg, v_lotes, v_clase, v_pres, v_prod, v_lote
    from public.alm__pendientes() q join public.lotes_producidos l on l.id = q.lote_id where q.documento_tipo = v_tipo and q.documento_id = v_doc and (v_lote is null or q.lote_id = v_lote);
  if coalesce(v_lotes, 0) = 0 then raise exception 'Este documento ya quedó ubicado o se anuló: actualice la lista.'; end if;
  if v_pres = 'granel' then
    v_kg := round(v_esp_kg, 1); v_u := null; v_esp_u := null; v_met := 'registrado';
  else
    v_un := public.kg_por_unidad(v_pres);
    select * into c from public.alm_calcular(p_datos, v_un);
    v_u := c.unidades; v_kg := c.kg;
    if v_u = 0 then raise exception 'Escriba cuántos envases recibió.'; end if;
    -- El método nominal no mide: con los mismos envases y sin parciales, los kilos son los que ya tiene el libro.
    if v_met = 'nominal' and v_u = v_esp_u and cardinality(c.parciales) = 0 then v_kg := v_esp_kg; end if;
  end if;
  v_du := v_u - v_esp_u; v_dkg := v_kg - v_esp_kg;

  if v_clase = 'embodegamiento' then
    if v_tipo = 'envasado' then select registrado_por, registrado_en into v_entrego, v_entrego_en from public.envasados_silo where id = v_doc;
    else select registrado_por, registrado_en into v_entrego, v_entrego_en from public.eventos_turno where id = v_doc; end if;
    if v_modo not in ('unico', 'dos') then raise exception 'Elija quién recibe.'; end if;
    if v_modo = 'dos' and (v_entrego is null or v_entrego = auth.uid()) then
      raise exception 'La entrega entre áreas la confirma otra persona con su propia sesión: este envasado lo registró usted.';
    end if;
    if v_modo = 'unico' and v_entrego is distinct from auth.uid() and not public.opera_planta() then
      raise exception 'El responsable único es quien registró el envasado o el jefe de turno. Use «Entrega entre áreas».';
    end if;
  else v_modo := 'unico'; end if;

  if v_dest = 'sector' then v_sector := public.alm__sector_destino(p_datos ->> 'sector_id');
  elsif v_dest = 'silo' then
    if v_pres <> 'granel' then raise exception 'Un silo solo recibe granel.'; end if;
    select * into s from public.silos where id = v_silo and activo for update; select * into pr from public.productos where id = v_prod;
    if s.id is null then raise exception 'Elija un silo activo.'; end if;
    v_motivo := public.silo_rechaza_producto(s, pr, false);
    if v_motivo is not null then raise exception '%', v_motivo; end if;
  elsif v_dest = 'directa' then
    if num_nonnulls(v_asig, v_nota) <> 1 then raise exception 'Elija el camión o la nota de venta que se lleva el producto.'; end if;
    if v_asig is not null and not exists (select 1 from public.asignaciones where id = v_asig and etapa = 'programado' and salida_porteria is null and coalesce(tramo, 1) = 1) then raise exception 'Ese camión ya salió, se canceló o no carga en planta.'; end if;
    if v_nota is not null and not exists (select 1 from public.vl_notas where id = v_nota and estado = 'lista') then raise exception 'Esa nota no está lista para cargar.'; end if;
  else raise exception 'Elija el destino.'; end if;
  if v_dest <> 'silo' then v_silo := null; end if;
  if v_dest <> 'directa' then v_asig := null; v_nota := null; end if;

  if (coalesce(v_du, 0) <> 0 or abs(v_dkg) > 0.05) then
    if v_lotes > 1 then raise exception 'Lo recibido no coincide con lo declarado y el documento tiene % lotes. Reciba lote por lote para indicar en cuál está la diferencia.', v_lotes; end if;
    if length(coalesce(v_obs, '')) < 5 then raise exception 'Lo recibido no coincide con lo declarado: escriba qué pasó en la observación.'; end if;
  end if;
  -- Lo que se ubica nunca pasa de lo que ya está en el libro. Con todos los envases recibidos se ubica todo lo registrado y la diferencia de peso queda como incidencia.
  if v_u is null or v_u >= v_esp_u then v_falta_u := v_esp_u; v_falta_kg := v_esp_kg;
  else v_falta_u := v_u; v_falta_kg := least(round(v_kg, 1), v_esp_kg); end if;

  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento_id, documento, producto_id, lote_id, modalidad, metodo, destino_tipo, sector_id, silo_id, asignacion_id, nota_id, posicion, esperado_unidades, esperado_kg,
      recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, completos, parciales, detalle, estado, entregado_por, entregado_en, ocurrido_en, observacion)
  values (v_uid, v_clase, v_tipo, v_doc, public.alm__documento(v_tipo, v_doc), v_prod, v_lote, v_modo, v_met, v_dest, v_sector, v_silo, v_asig, v_nota, nullif(btrim(p_datos ->> 'posicion'), ''), v_esp_u, v_esp_kg,
      v_u, v_kg, v_falta_u, v_falta_kg, case when v_pres <> 'granel' then c.completos end, case when v_pres <> 'granel' then to_jsonb(c.parciales) else '[]' end,
      jsonb_strip_nulls(jsonb_build_object('pesos', p_datos -> 'pesos', 'muestra_n', p_datos -> 'muestra_n', 'muestra_kg', p_datos -> 'muestra_kg', 'comprobante', p_datos -> 'comprobante', 'lotes', v_lotes)),
      case when coalesce(v_du, 0) <> 0 or abs(v_dkg) > 0.05 then 'con_diferencia' else 'confirmada' end, v_entrego, v_entrego_en, v_hora, v_obs)
  returning id into v_op;

  for p in select q.* from public.alm__pendientes() q where q.documento_tipo = v_tipo and q.documento_id = v_doc and (v_lote is null or q.lote_id = v_lote) order by q.creado_en, q.movimiento_id loop
    exit when coalesce(v_falta_u, 0) <= 0 and v_falta_kg <= 0.05;
    v_x_u := case when v_pres <> 'granel' then least(p.unidades, v_falta_u) end;
    v_x_kg := least(p.kg, v_falta_kg);
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (p.movimiento_id, p.lote_id, v_sector, v_x_u, v_x_kg, v_op);
    v_falta_u := v_falta_u - v_x_u; v_falta_kg := v_falta_kg - v_x_kg;
  end loop;

  if v_dest = 'silo' then update public.lotes_producidos set silo_id = v_silo where id = v_lote and silo_id is null; end if;
  if v_pres <> 'granel' and v_dest <> 'directa' and cardinality(c.parciales) > 0 then
    if v_lote is null then raise exception 'Elija el lote al que pertenece cada parcial: los restos de distintos lotes no se juntan.'; end if;
    -- El último saco que ya declaró el envasado es el mismo envase: se enlaza, no se cuenta otra vez.
    select * into us from public.lotes_ultimo_saco u where u.lote_id = v_lote and u.anulado_en is null and u.salida_mov_id is null and not exists (select 1 from public.alm_parciales a where a.ultimo_saco_id = u.id);
    foreach x in array c.parciales loop
      insert into public.alm_parciales (lote_id, sector_id, kg, operacion_id, ultimo_saco_id) values (v_lote, v_sector, x, v_op, case when us.peso_bulto_kg = x then us.id end);
      if us.peso_bulto_kg = x then us := null; end if;
    end loop;
  end if;
  if v_sector is not null then perform public.alm__refrescar_nave(l.id) from unnest(v_ids) l(id); end if;
  return jsonb_build_object('estado', 'ok', 'id', v_op, 'diferencia_unidades', coalesce(v_du, 0), 'diferencia_kg', v_dkg, 'con_diferencia', coalesce(v_du, 0) <> 0 or abs(v_dkg) > 0.05);
end $$;

/** Traslado entre sectores: una confirmación, dos movimientos del mismo lote que suman cero. */
create function public.alm_transferir(p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_uid uuid; v_lote uuid; v_origen uuid; v_destino uuid; v_previa public.alm_operaciones; l public.lotes_producidos; h record; v_pend record; v_hora timestamptz; v_ids uuid[]; v_np integer; v_kp numeric; v_c numeric; v_un numeric;
  v_u integer; v_kg numeric; v_op uuid; v_m1 uuid; v_m2 uuid; v_todo boolean := false; v_txt text; v_falta numeric;
begin
  perform public.alm__exigir(true);
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid; v_lote := nullif(p_datos ->> 'lote_id', '')::uuid; v_origen := nullif(p_datos ->> 'origen_sector_id', '')::uuid; v_hora := public.alm__hora(p_datos);
    v_c := coalesce(nullif(p_datos ->> 'completos', '')::numeric, 0); v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    select coalesce(array_agg(distinct x::uuid), '{}') into v_ids from jsonb_array_elements_text(case when jsonb_typeof(p_datos -> 'parciales') = 'array' then p_datos -> 'parciales' else '[]' end) x;
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise los números.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm:' || v_uid::text, 0));
  select * into v_previa from public.alm_operaciones where uid = v_uid;
  if v_previa.id is not null then return jsonb_build_object('estado', 'repetida', 'id', v_previa.id); end if;
  v_destino := public.alm__sector_destino(p_datos ->> 'sector_id');
  if v_destino = v_origen then raise exception 'El destino debe ser distinto del origen.'; end if;
  select * into l from public.lotes_producidos where id = v_lote for update;
  if l.id is null then raise exception 'Elija el lote.'; end if;
  if l.silo_id is not null then raise exception 'El granel de un silo no se traslada aquí: sale del silo con un envasado o un consumo.'; end if;
  if v_origen is not null then select * into h from public.alm__en_sector(v_lote, v_origen);
  else
    select * into h from public.alm__sin_ubicar(v_lote);
    select coalesce(sum(q.kg), 0) as kg, coalesce(sum(q.unidades), 0) as unidades into v_pend from public.alm__pendientes(v_lote) q;
    h.kg := h.kg - v_pend.kg; h.unidades := h.unidades - v_pend.unidades;
    if h.kg <= 0.05 and v_pend.kg > 0 then raise exception 'Ese producto está en entrega: primero confirme la recepción del envasado o de la devolución.'; end if;
  end if;
  if h.kg <= 0.05 then raise exception 'No hay existencia del lote % en ese origen.', l.codigo; end if;
  if exists (select 1 from public.alm__origenes_por_confirmar(v_lote)) then raise exception 'El lote % tiene una salida sin origen confirmado. Confírmela primero para saber cuánto queda en cada sector.', l.codigo; end if;
  select count(*), coalesce(sum(kg), 0) into v_np, v_kp from public.alm_parciales where id = any (v_ids) and lote_id = v_lote and salida_en is null and sector_id is not distinct from v_origen;
  if v_np <> cardinality(v_ids) then raise exception 'Uno de los parciales ya no está en ese origen: actualice la pantalla.'; end if;
  if l.presentacion = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kilos que se trasladan.'; end if;
    if v_kg > h.kg then raise exception 'En el origen hay % kg.', to_char(h.kg, 'FM999G999G990D0'); end if;
    v_u := null; v_c := null;
  else
    if v_c < 0 or v_c <> trunc(v_c) then raise exception 'Los envases completos van en números enteros.'; end if;
    v_un := public.kg_por_unidad(l.presentacion); v_u := v_c::integer + v_np;
    if v_u = 0 then raise exception 'Escriba cuántos envases se trasladan.'; end if;
    if v_u > h.unidades then raise exception 'En el origen hay % envases.', h.unidades; end if;
    v_todo := v_u = h.unidades; v_kg := round(v_c * v_un + v_kp, 1);
    select count(*) into v_falta from public.alm_parciales where lote_id = v_lote and salida_en is null and sector_id is not distinct from v_origen and not id = any (v_ids);
    if v_c > h.unidades - v_np - v_falta then raise exception 'De los envases del origen, % son parciales: márquelos por separado.', v_falta + v_np; end if;
    -- Si se lleva todo, se llevan exactamente los kilos registrados.
    if v_todo then v_kg := h.kg;
    elsif v_kg >= h.kg then raise exception 'Los kilos registrados en el origen (% kg) no alcanzan para esos envases completos. Hay un conteo pendiente: identifique el parcial o pida el conteo del lote.', to_char(h.kg, 'FM999G999G990D0'); end if;
  end if;
  select format('%s a %s', coalesce((select nave || ' · ' || sector from public.alm_sectores where id = v_origen), 'Ubicación por confirmar'), (select nave || ' · ' || sector from public.alm_sectores where id = v_destino)) into v_txt;
  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, sector_id, posicion, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg,
      completos, parciales, detalle, ocurrido_en, observacion)
  values (v_uid, 'transferencia', 'traslado', 'Traslado de ' || v_txt, l.producto_id, v_lote, 'registrado', v_origen, 'sector', v_destino, nullif(btrim(p_datos ->> 'posicion'), ''), v_u, v_kg, v_u, v_kg, v_u, v_kg,
      v_c, coalesce((select jsonb_agg(kg) from public.alm_parciales where id = any (v_ids)), '[]'), jsonb_build_object('parciales_id', to_jsonb(v_ids)), v_hora, nullif(btrim(p_datos ->> 'observacion'), ''))
  returning id into v_op;
  -- Primero entra y después sale: el lote nunca queda en cero a mitad del traslado.
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (v_lote, 'traslado', v_u, v_kg, left('Traslado de ' || v_txt, 300)) returning id into v_m1;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (v_lote, 'traslado', -v_u, -v_kg, left('Traslado de ' || v_txt, 300)) returning id into v_m2;
  insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v_m1, v_lote, v_destino, v_u, v_kg, v_op), (v_m2, v_lote, v_origen, -v_u, -v_kg, v_op);
  update public.alm_parciales set sector_id = v_destino where id = any (v_ids);
  perform public.alm__refrescar_nave(v_lote);
  return jsonb_build_object('estado', 'ok', 'id', v_op, 'kg', v_kg, 'unidades', v_u);
end $$;

/** Dice de qué sector salió una carga o un consumo cuando el lote estaba en varios. No mueve kilos. */
create function public.alm_confirmar_origen(p_datos jsonb) returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_uid uuid; v_mov uuid; v_sector uuid; m public.movimientos_lote; v_previa public.alm_operaciones; h record; v_op uuid; l public.lotes_producidos;
begin
  perform public.alm__exigir(true);
  begin v_uid := nullif(p_datos ->> 'uid', '')::uuid; v_mov := nullif(p_datos ->> 'movimiento_id', '')::uuid; v_sector := nullif(p_datos ->> 'sector_id', '')::uuid;
  exception when data_exception then raise exception 'Elija de dónde salió.'; end;
  if v_uid is null then raise exception 'Falta el identificador: actualice la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('alm:' || v_uid::text, 0));
  select * into v_previa from public.alm_operaciones where uid = v_uid;
  if v_previa.id is not null then return jsonb_build_object('estado', 'repetida', 'id', v_previa.id); end if;
  select * into m from public.movimientos_lote where id = v_mov;
  select * into l from public.lotes_producidos where id = m.lote_id for update;
  if m.id is null or not exists (select 1 from public.alm__origenes_por_confirmar(m.lote_id) o where o.movimiento_id = v_mov) then raise exception 'Esa salida ya tiene su origen confirmado: actualice la lista.'; end if;
  if v_sector is not null then
    select * into h from public.alm__en_sector(m.lote_id, v_sector);
    if h.kg + 0.05 < -m.kg or h.unidades < coalesce(-m.unidades, 0) then raise exception 'En ese sector solo hay % kg del lote %: no pudo salir de ahí.', to_char(h.kg, 'FM999G999G990D0'), l.codigo; end if;
  elsif coalesce(p_datos ->> 'sin_ubicar', '') <> 'true' then raise exception 'Elija de dónde salió.'; end if;
  insert into public.alm_operaciones (uid, tipo, documento_tipo, documento_id, documento, producto_id, lote_id, metodo, origen_sector_id, destino_tipo, esperado_unidades, esperado_kg, recibido_unidades, recibido_kg, ubicado_unidades, ubicado_kg, ocurrido_en, observacion)
  values (v_uid, 'origen', 'movimiento', v_mov, public.alm__documento('movimiento', v_mov), l.producto_id, l.id, 'registrado', v_sector, 'salida', -m.unidades, -m.kg, -m.unidades, -m.kg, -m.unidades, -m.kg, m.creado_en, nullif(btrim(p_datos ->> 'observacion'), ''))
  returning id into v_op;
  insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v_mov, m.lote_id, v_sector, m.unidades, m.kg, v_op);
  if v_sector is not null and (select unidades from public.alm__en_sector(m.lote_id, v_sector)) <= 0 then update public.alm_parciales set salida_en = now() where lote_id = m.lote_id and sector_id = v_sector and salida_en is null; end if;
  perform public.alm__refrescar_nave(m.lote_id);
  return jsonb_build_object('estado', 'ok', 'id', v_op);
end $$;

/** Anula con contramovimiento. El original no se borra. */
create function public.alm_anular(p_id uuid, p_motivo text) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare o public.alm_operaciones; h record; v_motivo text := btrim(coalesce(p_motivo, '')); v_m1 uuid; v_m2 uuid; q record; v_ids uuid[];
begin
  perform public.alm__exigir(true);
  select * into o from public.alm_operaciones where id = p_id for update;
  if o.id is null then raise exception 'La operación no existe.'; end if;
  if o.estado = 'anulada' then raise exception 'La operación ya está anulada.'; end if;
  if o.recibido_por is distinct from auth.uid() and not public.ve_balance_planta() then raise exception 'La anula quien la registró, Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  if length(v_motivo) < 5 or length(v_motivo) > 250 then raise exception 'Escriba por qué se anula (de 5 a 250 letras).'; end if;
  if o.destino_tipo = 'silo' then raise exception 'El granel ya está en el silo: corríjalo desde el conteo o la recepción del silo.'; end if;
  perform 1 from public.lotes_producidos where id in (select lote_id from public.alm_ubicaciones where operacion_id = o.id) order by id for update;
  for q in select u.lote_id, u.sector_id, sum(u.kg) as kg, coalesce(sum(u.unidades), 0) as unidades from public.alm_ubicaciones u where u.operacion_id = o.id and u.sector_id is not null group by 1, 2 having sum(u.kg) > 0 loop
    select * into h from public.alm__en_sector(q.lote_id, q.sector_id);
    if h.kg + 0.05 < q.kg or h.unidades < q.unidades then raise exception 'Parte de lo que entró a ese sector ya salió: no se puede anular. Registre un traslado con lo que queda.'; end if;
  end loop;
  if o.destino_tipo = 'directa' and exists (select 1 from public.movimientos_lote m join public.alm_ubicaciones u on u.lote_id = m.lote_id and u.operacion_id = o.id
       where m.creado_en > o.registrado_en and (m.asignacion_id = o.asignacion_id or m.nota_venta_id = o.nota_id) and m.tipo in ('carga', 'devolucion') group by u.id having sum(m.kg) < -0.05) then
    raise exception 'El producto ya se cargó: descárguelo primero desde Preparación y carga.';
  end if;
  if o.tipo = 'transferencia' then
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (o.lote_id, 'traslado', o.ubicado_unidades, o.ubicado_kg, left('Anulado: ' || v_motivo, 300)) returning id into v_m1;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo) values (o.lote_id, 'traslado', -o.ubicado_unidades, -o.ubicado_kg, left('Anulado: ' || v_motivo, 300)) returning id into v_m2;
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) values (v_m1, o.lote_id, o.origen_sector_id, o.ubicado_unidades, o.ubicado_kg, o.id), (v_m2, o.lote_id, o.sector_id, -o.ubicado_unidades, -o.ubicado_kg, o.id);
    select coalesce(array_agg(x::uuid), '{}') into v_ids from jsonb_array_elements_text(o.detalle -> 'parciales_id') x;
    if exists (select 1 from public.alm_parciales where id = any (v_ids) and (salida_en is not null or sector_id is distinct from o.sector_id)) then raise exception 'Un parcial de este traslado ya se movió: anule primero ese movimiento.'; end if;
    update public.alm_parciales set sector_id = o.origen_sector_id where id = any (v_ids);
  else
    if exists (select 1 from public.alm_parciales where operacion_id = o.id and (salida_en is not null or sector_id is distinct from o.sector_id)) then raise exception 'Un parcial de esta recepción ya se movió: anule primero ese movimiento.'; end if;
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg, operacion_id) select movimiento_id, lote_id, sector_id, -unidades, -kg, o.id from public.alm_ubicaciones where operacion_id = o.id;
    update public.alm_parciales set salida_en = now(), ultimo_saco_id = null where operacion_id = o.id and salida_en is null;
  end if;
  update public.alm_operaciones set estado = 'anulada', anulada_por = auth.uid(), anulada_en = now(), motivo_anulacion = v_motivo where id = o.id;
end $$;

/** Cada salida del libro toma su sector sola cuando no hay duda; si la hay, queda por confirmar. Nunca impide la salida. */
create function public.alm__trg_ubicar() returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v_sector uuid; v_n integer; v_kg numeric; v_u integer; v_antes numeric; q record;
begin
  if new.tipo = 'traslado' or not exists (select 1 from public.alm_ubicaciones where lote_id = new.lote_id) then return null; end if;
  if new.corrige_id is not null or new.tipo = 'anulacion_envasado' then
    -- Lo que se deshace vuelve al sector donde estaba.
    for q in select u.sector_id, sum(u.kg) as kg, sum(u.unidades) as unidades from public.alm_ubicaciones u join public.movimientos_lote m on m.id = u.movimiento_id
              where u.lote_id = new.lote_id and (m.id = new.corrige_id or (new.tipo = 'anulacion_envasado' and m.tipo = 'produccion' and (m.envasado_silo_id = new.envasado_silo_id or m.evento_turno_id = new.evento_turno_id)))
              group by 1 having sum(u.kg) <> 0 loop
      select kg, unidades into v_kg, v_u from public.alm__en_sector(new.lote_id, q.sector_id);
      if q.sector_id is null or (v_kg - q.kg >= -0.05 and v_u - coalesce(q.unidades, 0) >= 0) then
        insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg) values (new.id, new.lote_id, q.sector_id, -q.unidades, -q.kg);
        if q.sector_id is not null and v_u - coalesce(q.unidades, 0) = 0 then update public.alm_parciales set salida_en = now() where lote_id = new.lote_id and sector_id = q.sector_id and salida_en is null; end if;
      end if;
    end loop;
    return null;
  end if;
  if new.kg > 0 then return null; end if;
  -- Lo que se destinó directo a ese camión o nota no salió de ninguna nave.
  if new.tipo = 'carga' and exists (select 1 from public.alm_ubicaciones u join public.alm_operaciones o on o.id = u.operacion_id where u.lote_id = new.lote_id and o.destino_tipo = 'directa' and o.estado <> 'anulada'
       and (o.asignacion_id = new.asignacion_id or o.nota_id = new.nota_venta_id) group by o.id having sum(u.kg) >= -new.kg) then
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg) values (new.id, new.lote_id, null, new.unidades, new.kg);
    return null;
  end if;
  select count(*), (array_agg(z.sector_id))[1], max(z.kg), max(z.unidades), coalesce(sum(z.kg), 0) into v_n, v_sector, v_kg, v_u, v_antes
    from (select u.sector_id, sum(u.kg) as kg, coalesce(sum(u.unidades), 0)::integer as unidades from public.alm_ubicaciones u where u.lote_id = new.lote_id and u.sector_id is not null group by 1 having sum(u.kg) > 0.05) z;
  if v_n = 1 and v_kg + new.kg >= -0.05 and v_u + coalesce(new.unidades, 0) >= 0
     and (select sum(m.kg) from public.movimientos_lote m where m.lote_id = new.lote_id) - new.kg - v_antes <= 0.05 then
    insert into public.alm_ubicaciones (movimiento_id, lote_id, sector_id, unidades, kg) values (new.id, new.lote_id, v_sector, new.unidades, new.kg);
    if v_u + coalesce(new.unidades, 0) = 0 then update public.alm_parciales set salida_en = now() where lote_id = new.lote_id and sector_id = v_sector and salida_en is null; end if;
  end if;
  return null;
end $$;
create trigger movimientos_lote_z_ubicar after insert on public.movimientos_lote for each row execute function public.alm__trg_ubicar();

create function public.alm_guardar_sector(p_id uuid, p_nave text, p_sector text, p_activo boolean default true) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v uuid; v_nave text := btrim(coalesce(p_nave, '')); v_sector text := btrim(coalesce(p_sector, ''));
begin
  if not public.ve_balance_planta() then raise exception 'Los sectores los registran Producción, Gerencia o el administrador.' using errcode = '42501'; end if;
  if v_nave = '' or v_sector = '' then raise exception 'Escriba la nave y el sector.'; end if;
  if p_id is null then insert into public.alm_sectores (nave, sector) values (v_nave, v_sector) returning id into v;
  else
    select id into v from public.alm_sectores where id = p_id for update;
    if v is null then raise exception 'El sector no existe.'; end if;
    if exists (select 1 from public.alm_ubicaciones where sector_id = p_id) and exists (select 1 from public.alm_sectores where id = p_id and (nave, sector) is distinct from (v_nave, v_sector)) then
      raise exception 'Ese sector ya tiene movimientos: no se le cambia el nombre. Desactívelo y registre otro.'; end if;
    if not p_activo and exists (select 1 from public.alm_ubicaciones where sector_id = p_id group by lote_id having abs(sum(kg)) > 0.05) then raise exception 'El sector todavía tiene producto: trasládelo antes de desactivarlo.'; end if;
    update public.alm_sectores set nave = v_nave, sector = v_sector, activo = p_activo, actualizado_en = now() where id = p_id;
  end if;
  return v;
exception when unique_violation then raise exception 'Ese sector ya está registrado en la nave.';
end $$;

-- ─── Inventario físico por sector ─────────────────────────────────────────────────────────────────────────────────
/** Antes de abrir: documentos en curso que pueden cruzar la hora de corte. Solo dice qué falta, sin kilos. */
create function public.alm_pendientes_corte() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.ve_balance_planta() or public.puede_registrar_lotes() or public.opera_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(z) order by z.orden, z.desde) from (
    select 1 as orden, 'Turno abierto' as clase, li.nombre as documento, t.abierto_en as desde, '/produccion/turnos/' || t.id as ruta from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id where t.estado = 'abierto'
    union all select 2, 'Envasado empezado', s.codigo, e.iniciado_en, '/produccion/envasado' from public.envasados_abiertos e join public.silos s on s.id = e.silo_id where e.envasado_id is null and e.descartado_en is null
    union all select 3, 'Camión en báscula', coalesce(r.ticket_entrada, r.placa), r.entrada_en, '/produccion/recepciones/' || r.id from public.recepciones_planta r where r.estado = 'en_planta' and r.anulada_en is null
    union all select 4, case p.clase when 'embodegamiento' then 'Envasado sin recibir' else 'Ingreso sin ubicar' end, public.alm__documento(p.documento_tipo, p.documento_id), min(p.creado_en), '/almacen/movimientos' from public.alm__pendientes() p group by 2, 3, p.clase
    union all select 5, 'Camión en carga', concat_ws(' · ', v.placa, mi.codigo), a.inicio_carga, '/almacen/' || a.id from public.asignaciones a join public.misiones mi on mi.id = a.mision_id join public.vehiculos v on v.id = a.vehiculo_id
               where a.inicio_carga is not null and a.fin_carga is null and a.etapa = 'programado' and a.salida_porteria is null
    union all select 6, 'Camión cargado en patio', concat_ws(' · ', v.placa, mi.codigo), a.fin_carga, '/almacen/' || a.id from public.asignaciones a join public.misiones mi on mi.id = a.mision_id join public.vehiculos v on v.id = a.vehiculo_id
               where a.fin_carga is not null and a.etapa in ('programado', 'cargado') and a.salida_porteria is null and coalesce(a.tramo, 1) = 1
    union all select 7, 'Nota local cargada sin salida', n.codigo, n.cargada_en, '/erp/ventas-locales/carga' from public.vl_notas n where n.estado = 'cargada') z), '[]');
end $$;

create function public.alm_conteo_anotar(p_conteo uuid, p_datos jsonb) returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.conteos_corte; l public.lotes_producidos; v_sector uuid; v_met text := coalesce(p_datos ->> 'metodo', ''); r record; v uuid; v_resp text := btrim(coalesce(p_datos ->> 'responsable', '')); t record;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes()) then raise exception 'El conteo lo anotan planta, producción, almacén o el administrador.' using errcode = '42501'; end if;
  select * into c from public.conteos_corte where id = p_conteo for update;
  if c.id is null or c.estado <> 'abierto' then raise exception 'El conteo ya no está abierto.'; end if;
  begin select * into l from public.lotes_producidos where id = nullif(p_datos ->> 'lote_id', '')::uuid; v_sector := nullif(p_datos ->> 'sector_id', '')::uuid;
  exception when data_exception then raise exception 'Elija el lote y el sector.'; end;
  if l.id is null or l.presentacion = 'granel' then raise exception 'Elija un lote en sacos o big bags; el granel se cuenta por silo.'; end if;
  if v_sector is null and coalesce(p_datos ->> 'sin_sector', '') <> 'true' then raise exception 'Elija la nave y el sector donde lo contó.'; end if;
  if v_sector is not null and not exists (select 1 from public.alm_sectores where id = v_sector) then raise exception 'El sector no existe.'; end if;
  if length(v_resp) < 3 then raise exception 'Escriba quién hizo el conteo.'; end if;
  if v_met = 'vacio' then select 0 as completos, 0 as unidades, 0::numeric as kg, '{}'::numeric[] as parciales into r;
  else
    select * into r from public.alm_calcular(p_datos, public.kg_por_unidad(l.presentacion));
    if r.unidades = 0 then raise exception 'Escriba lo contado. Si el lugar está vacío, elija «Vacío, comprobado».'; end if;
  end if;
  update public.alm_conteo_detalle set reemplazado_en = now() where corte_id = c.id and lote_id = l.id and sector_id is not distinct from v_sector and reemplazado_en is null;
  insert into public.alm_conteo_detalle (corte_id, lote_id, sector_id, completos, parciales, unidades, kg, metodo, detalle, responsable)
  values (c.id, l.id, v_sector, r.completos, r.parciales, r.unidades, r.kg, v_met, jsonb_strip_nulls(jsonb_build_object('muestra_n', p_datos -> 'muestra_n', 'muestra_kg', p_datos -> 'muestra_kg', 'comprobante', p_datos -> 'comprobante', 'pesos', p_datos -> 'pesos')), v_resp)
  returning id into v;
  select sum(d.unidades)::integer as unidades, round(sum(d.kg), 1) as kg, bool_and(d.metodo in ('individual', 'vacio')) as pesado, bool_or(d.metodo = 'muestreo') as muestra,
         left(string_agg(coalesce(s.nave || ' · ' || s.sector, 'Sin sector'), ', ' order by s.nave, s.sector), 80) as lugares into t
    from public.alm_conteo_detalle d left join public.alm_sectores s on s.id = d.sector_id where d.corte_id = c.id and d.lote_id = l.id and d.reemplazado_en is null;
  perform public.conteo_corte_anotar(c.id, jsonb_build_object('lote_id', l.id, 'unidades', t.unidades, 'kg', t.kg, 'metodo', case when t.unidades = 0 then 'vacio' when t.pesado then 'balanza' when t.muestra then 'muestra' else 'unidades' end,
    'responsable', v_resp, 'ubicacion', t.lugares, 'nota', p_datos ->> 'nota'));
  return v;
end $$;

/** Lo contado por sector. Los libros solo aparecen con el conteo cerrado y para quien los puede ver. */
create function public.alm_conteo_ver(p_conteo uuid) returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare c public.conteos_corte; v_ve boolean;
begin
  if not (public.opera_planta() or public.puede_registrar_lotes() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into c from public.conteos_corte where id = p_conteo;
  if c.id is null then return null; end if;
  v_ve := c.estado = 'cerrado' and public.ve_balance_planta();
  return jsonb_build_object('ve_libros', v_ve,
    'detalle', case when c.estado = 'cerrado' and not v_ve then '[]' else coalesce((select jsonb_agg(jsonb_build_object('id', d.id, 'lote_id', l.id, 'codigo', l.codigo, 'producto', pr.nombre, 'nave', s.nave, 'sector', s.sector, 'completos', d.completos, 'parciales', to_jsonb(d.parciales),
        'unidades', d.unidades, 'kg', d.kg, 'metodo', d.metodo, 'responsable', d.responsable, 'registrado_en', d.registrado_en) order by l.codigo, s.nave, s.sector)
      from public.alm_conteo_detalle d join public.lotes_producidos l on l.id = d.lote_id join public.productos pr on pr.id = l.producto_id left join public.alm_sectores s on s.id = d.sector_id where d.corte_id = c.id and d.reemplazado_en is null), '[]') end,
    'comparacion', case when v_ve then coalesce((
      select jsonb_agg(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'producto', pr.nombre, 'contado_unidades', p.unidades, 'libro_unidades', z.unidades, 'diferencia_unidades', p.unidades - z.unidades, 'contado_kg', p.contado_kg, 'libro_kg', p.teorico_kg,
          'diferencia_kg', p.contado_kg - p.teorico_kg, 'reconteo_unidades', r.unidades, 'reconteo_kg', r.contado_kg,
          'sectores', coalesce((select jsonb_agg(jsonb_build_object('nave', s.nave, 'sector', s.sector, 'contado_unidades', q.cu, 'contado_kg', q.ck, 'libro_unidades', q.lu, 'libro_kg', q.lk) order by s.nave, s.sector) from (
              select y.sector_id, sum(y.cu) as cu, sum(y.ck) as ck, sum(y.lu) as lu, sum(y.lk) as lk from (
                select d.sector_id, d.unidades as cu, d.kg as ck, null::numeric as lu, null::numeric as lk from public.alm_conteo_detalle d where d.corte_id = c.id and d.lote_id = l.id and d.reemplazado_en is null
                union all select u.sector_id, null, null, u.unidades, u.kg from public.alm_ubicaciones u where u.lote_id = l.id and u.sector_id is not null and u.registrado_en <= c.corte) y group by 1) q
              left join public.alm_sectores s on s.id = q.sector_id where q.cu is not null or q.lu <> 0 or abs(q.lk) > 0.05), '[]')) order by l.codigo)
        from public.conteos_corte_partidas p join public.lotes_producidos l on l.id = p.lote_id join public.productos pr on pr.id = l.producto_id
        cross join lateral (select coalesce(sum(m.unidades), 0)::integer as unidades from public.movimientos_lote m where m.lote_id = l.id and m.creado_en <= c.corte) z
        left join public.conteos_corte_partidas r on r.corte_id = c.id and r.lote_id = l.id and r.es_reconteo and r.anulada_en is null
       where p.corte_id = c.id and p.anulada_en is null and not p.es_reconteo and l.presentacion <> 'granel'), '[]') else '[]' end);
end $$;

-- ─── Permisos ─────────────────────────────────────────────────────────────────────────────────────────────────────
-- Los nombres de quienes entregaron, confirmaron o anularon una operación de Almacenes: la tabla de usuarios solo deja leer el propio.
create function public.alm_firmas() returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  perform public.alm__exigir(false);
  return coalesce((select jsonb_object_agg(u.id, u.nombre) from public.usuarios u where exists (
    select 1 from public.alm_operaciones o where u.id in (o.entregado_por, o.recibido_por, o.anulada_por))), '{}');
end $$;
comment on function public.alm_firmas() is 'Nombre de cada persona que figura en una operación de Almacenes, y de nadie más.';

revoke all on function public.alm_ve_saldos(), public.alm__exigir(boolean), public.alm__inicio(), public.alm__en_sector(uuid, uuid), public.alm__sin_ubicar(uuid), public.alm__pendientes(uuid), public.alm__origenes_por_confirmar(uuid),
  public.alm__documento(text, uuid), public.alm_existencias(timestamptz), public.alm_pendientes(), public.alm__hora(jsonb), public.alm_calcular(jsonb, numeric), public.alm__sector_destino(text, text), public.alm__refrescar_nave(uuid),
  public.alm_recibir(jsonb), public.alm_transferir(jsonb), public.alm_confirmar_origen(jsonb), public.alm_anular(uuid, text), public.alm__trg_ubicar(), public.alm_guardar_sector(uuid, text, text, boolean),
  public.alm_pendientes_corte(), public.alm_conteo_anotar(uuid, jsonb), public.alm_conteo_ver(uuid), public.alm_firmas() from public, anon, authenticated;
grant execute on function public.alm_ve_saldos(), public.alm_existencias(timestamptz), public.alm_pendientes(), public.alm_recibir(jsonb), public.alm_transferir(jsonb), public.alm_confirmar_origen(jsonb), public.alm_anular(uuid, text),
  public.alm_guardar_sector(uuid, text, text, boolean), public.alm_pendientes_corte(), public.alm_conteo_anotar(uuid, jsonb), public.alm_conteo_ver(uuid), public.alm_firmas() to authenticated;
