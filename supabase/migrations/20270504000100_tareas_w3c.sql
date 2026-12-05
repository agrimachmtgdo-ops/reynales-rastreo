-- W3c · Tareas de seguimiento comercial (plan W3 aprobado por Ronald el 2026-12-04; diseño «W3 - mis tareas»).
--
-- * tareas_comerciales: «qué hago y cuándo» de cada comercial, ligada (opcional) a un prospecto, un cliente,
--   una cotización o una conversación de WhatsApp.
-- * Ver: cada uno sus tareas; administración y gerencia todas. Nadie escribe directo: todo pasa por tarea_*.
-- * Al marcar «hecha» se anota el resultado y, si se indica, el siguiente paso (nueva tarea). Si está ligada
--   a un prospecto, queda en su historial y cuenta como movimiento (reinicia los 15/60 días de W3a).
-- * La fecha «próximo seguimiento» de una cotización crea o mueve sola su tarea (origen 'cotizacion');
--   se cancela si la fecha se borra o la cotización queda aprobada, perdida o reemplazada.
-- * El aviso es solo en el panel (decisión 5): tarea_avisada marca que el aviso ya se mostró.
--
-- No borra ni cambia datos existentes (solo crea tareas para las cotizaciones abiertas con seguimiento).
-- Reversión: supabase/revertir/20270504000100_tareas_w3c.sql
set search_path = public, extensions;

-- ── Tabla ───────────────────────────────────────────────────────────────────────────────────
create table public.tareas_comerciales (
  id              uuid primary key default gen_random_uuid(),
  titulo          text not null check (length(btrim(titulo)) between 1 and 120),
  detalle         text check (detalle is null or length(detalle) <= 500),
  vence_en        timestamptz not null,
  responsable_id  uuid not null references public.usuarios (id) on delete cascade,
  prospecto_id    uuid references public.prospectos (id) on delete set null,
  cliente_id      uuid references public.clientes (id) on delete set null,
  cotizacion_id   uuid references public.cotizaciones (id) on delete set null,
  conversacion_id uuid references public.wa_conversaciones (id) on delete set null,
  origen          text not null default 'manual' check (origen in ('manual', 'cotizacion')),
  estado          text not null default 'pendiente' check (estado in ('pendiente', 'hecha', 'cancelada')),
  resultado       text check (resultado is null or length(resultado) <= 300),
  hecha_en        timestamptz,
  hecha_por       uuid references public.usuarios (id) on delete set null,
  avisada_en      timestamptz,
  creado_por      uuid references public.usuarios (id) on delete set null,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint tareas_cierre check ((estado = 'pendiente') = (hecha_en is null))
);
create index tareas_comerciales_responsable_idx on public.tareas_comerciales (responsable_id, estado, vence_en);
create index tareas_comerciales_prospecto_idx on public.tareas_comerciales (prospecto_id) where estado = 'pendiente';
create index tareas_comerciales_cliente_idx on public.tareas_comerciales (cliente_id) where estado = 'pendiente';
create unique index tareas_comerciales_cotizacion_idx on public.tareas_comerciales (cotizacion_id)
  where estado = 'pendiente' and origen = 'cotizacion';
comment on table public.tareas_comerciales is 'Tareas de seguimiento comercial (W3c). Se escriben solo con las funciones tarea_*.';

-- ── Quién ve ────────────────────────────────────────────────────────────────────────────────
create or replace function public.tarea_puede_ver(p_responsable uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
      or (public.es_comercial() and p_responsable = auth.uid())
$$;

alter table public.tareas_comerciales enable row level security;
create policy tareas_comerciales_leer on public.tareas_comerciales for select to authenticated
  using (public.tarea_puede_ver(responsable_id));
revoke all on public.tareas_comerciales from anon;
revoke insert, update, delete on public.tareas_comerciales from authenticated;
grant select on public.tareas_comerciales to authenticated;

-- ── Ayudas internas ─────────────────────────────────────────────────────────────────────────
create or replace function public.tarea_exigir(p_id uuid)
returns public.tareas_comerciales language plpgsql stable security definer
set search_path = public as $$
declare
  v public.tareas_comerciales;
begin
  select * into v from public.tareas_comerciales where id = p_id;
  if v.id is null or not public.tarea_puede_ver(v.responsable_id) then
    raise exception 'No tiene acceso a esta tarea.' using errcode = '42501';
  end if;
  return v;
end $$;

-- Quién puede recibir la tarea: el comercial solo a sí mismo; administración y gerencia a cualquiera del equipo.
create or replace function public.tarea_responsable_valido(p_usuario uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select case
    when p_usuario = auth.uid() then public.wa_puede_atender()
    when public.es_administrador() or public.tiene_perfil('gerencia') then exists (
      select 1 from public.usuarios u
       where u.id = p_usuario and u.activo and u.perfiles && array['comercial', 'gerencia', 'administrador'])
    else false end
$$;

-- La cotización guarda su «próximo seguimiento» igual que la tarea (el disparador no vuelve a moverla).
create or replace function public.tarea_a_cotizacion(p_cotizacion uuid, p_cuando timestamptz)
returns void language sql security definer
set search_path = public as $$
  update public.cotizaciones set proximo_seguimiento = p_cuando
   where id = p_cotizacion and estado in ('borrador', 'pendiente_aprobacion', 'enviada')
     and proximo_seguimiento is distinct from p_cuando;
$$;

-- ── Crear y editar ──────────────────────────────────────────────────────────────────────────
-- p_datos: {titulo, detalle, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id, conversacion_id}
-- Al editar solo cambian título, detalle, fecha y responsable; las ligas quedan.
create or replace function public.tarea_guardar(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tarea  public.tareas_comerciales;
  v_titulo text := public.prospecto_texto(p_datos, 'titulo');
  v_vence  timestamptz := nullif(p_datos ->> 'vence_en', '')::timestamptz;
  v_resp   uuid := nullif(p_datos ->> 'responsable_id', '')::uuid;
  v_pros   uuid := nullif(p_datos ->> 'prospecto_id', '')::uuid;
  v_cli    uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_cot    uuid := nullif(p_datos ->> 'cotizacion_id', '')::uuid;
  v_conv   uuid := nullif(p_datos ->> 'conversacion_id', '')::uuid;
  v_id     uuid;
begin
  if not public.wa_puede_atender() then
    raise exception 'No tiene acceso a las tareas comerciales.' using errcode = '42501';
  end if;
  if v_titulo is null then raise exception 'Escriba qué hay que hacer.'; end if;
  if v_vence is null then raise exception 'Indique para cuándo es la tarea.'; end if;
  if p_id is not null then
    v_tarea := public.tarea_exigir(p_id);
    if v_tarea.estado <> 'pendiente' then raise exception 'La tarea ya está cerrada.'; end if;
  end if;
  v_resp := coalesce(v_resp, v_tarea.responsable_id, auth.uid());
  if v_resp is distinct from v_tarea.responsable_id and not public.tarea_responsable_valido(v_resp) then
    raise exception 'Solo puede asignarse tareas a sí mismo.' using errcode = '42501';
  end if;

  if p_id is null then
    if v_pros is not null then perform public.prospecto_exigir(v_pros); end if;
    if v_cli is not null and not public.puede_ver_precio(v_cli) then
      raise exception 'No tiene acceso a este cliente.' using errcode = '42501';
    end if;
    if v_cot is not null and not exists (select 1 from public.cotizaciones c where c.id = v_cot and public.puede_ver_precio(c.cliente_id)) then
      raise exception 'No tiene acceso a esta cotización.' using errcode = '42501';
    end if;
    if v_conv is not null then perform public.wa_exigir(v_conv); end if;
    if v_cli is null and v_cot is not null then select cliente_id into v_cli from public.cotizaciones where id = v_cot; end if;
    if v_cli is null and v_pros is not null then select cliente_id into v_cli from public.prospectos where id = v_pros; end if;

    insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id,
                                           conversacion_id, creado_por)
    values (v_titulo, public.prospecto_texto(p_datos, 'detalle'), v_vence, v_resp, v_pros, v_cli, v_cot, v_conv, auth.uid())
    returning id into v_id;
    if v_pros is not null then perform public.prospecto_anotar(v_pros, 'Tarea: ' || v_titulo); end if;
    return v_id;
  end if;

  update public.tareas_comerciales
     set titulo = v_titulo, detalle = public.prospecto_texto(p_datos, 'detalle'), vence_en = v_vence,
         responsable_id = v_resp, avisada_en = case when v_vence is distinct from vence_en then null else avisada_en end,
         actualizado_en = now()
   where id = p_id;
  if v_tarea.origen = 'cotizacion' then perform public.tarea_a_cotizacion(v_tarea.cotizacion_id, v_vence); end if;
  return p_id;
end $$;

-- ── Marcar hecha y siguiente paso ───────────────────────────────────────────────────────────
-- Devuelve el id de la siguiente tarea (o null si no hay siguiente paso).
create or replace function public.tarea_hecha(p_id uuid, p_resultado text, p_siguiente_titulo text default null,
                                              p_siguiente_vence timestamptz default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tarea public.tareas_comerciales := public.tarea_exigir(p_id);
  v_res   text := nullif(btrim(p_resultado), '');
  v_sig   text := nullif(btrim(p_siguiente_titulo), '');
  v_id    uuid;
begin
  if v_tarea.estado <> 'pendiente' then raise exception 'La tarea ya está cerrada.'; end if;
  if v_res is null then raise exception 'Anote qué pasó.'; end if;
  if (v_sig is null) <> (p_siguiente_vence is null) then
    raise exception 'Para el siguiente paso indique qué hacer y cuándo.';
  end if;

  update public.tareas_comerciales
     set estado = 'hecha', resultado = left(v_res, 300), hecha_en = now(), hecha_por = auth.uid(), actualizado_en = now()
   where id = p_id;

  if v_sig is not null then
    insert into public.tareas_comerciales (titulo, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id,
                                           conversacion_id, origen, creado_por)
    values (left(v_sig, 120), p_siguiente_vence, v_tarea.responsable_id, v_tarea.prospecto_id, v_tarea.cliente_id,
            v_tarea.cotizacion_id, v_tarea.conversacion_id, v_tarea.origen, auth.uid())
    returning id into v_id;
  end if;

  if v_tarea.origen = 'cotizacion' then
    perform public.tarea_a_cotizacion(v_tarea.cotizacion_id, p_siguiente_vence);
  end if;
  if v_tarea.prospecto_id is not null then
    perform public.prospecto_anotar(v_tarea.prospecto_id,
      'Hecho: ' || v_tarea.titulo || ' — ' || v_res || coalesce('. Siguiente: ' || v_sig, ''));
  end if;
  return v_id;
end $$;

create or replace function public.tarea_posponer(p_id uuid, p_minutos integer)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_tarea public.tareas_comerciales := public.tarea_exigir(p_id);
  v_nueva timestamptz;
begin
  if v_tarea.estado <> 'pendiente' then raise exception 'La tarea ya está cerrada.'; end if;
  if p_minutos is null or p_minutos not between 5 and 60 * 24 * 30 then raise exception 'Plazo no válido.'; end if;
  v_nueva := now() + make_interval(mins => p_minutos);
  update public.tareas_comerciales set vence_en = v_nueva, avisada_en = null, actualizado_en = now() where id = p_id;
  if v_tarea.origen = 'cotizacion' then perform public.tarea_a_cotizacion(v_tarea.cotizacion_id, v_nueva); end if;
end $$;

create or replace function public.tarea_cancelar(p_id uuid, p_motivo text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_tarea public.tareas_comerciales := public.tarea_exigir(p_id);
begin
  if v_tarea.estado <> 'pendiente' then raise exception 'La tarea ya está cerrada.'; end if;
  update public.tareas_comerciales
     set estado = 'cancelada', resultado = left(coalesce(nullif(btrim(p_motivo), ''), 'Cancelada'), 300),
         hecha_en = now(), hecha_por = auth.uid(), actualizado_en = now()
   where id = p_id;
  if v_tarea.origen = 'cotizacion' then perform public.tarea_a_cotizacion(v_tarea.cotizacion_id, null); end if;
  if v_tarea.prospecto_id is not null then
    perform public.prospecto_anotar(v_tarea.prospecto_id, 'Tarea cancelada: ' || v_tarea.titulo);
  end if;
end $$;

-- El aviso del panel ya se mostró (solo el responsable).
create or replace function public.tarea_avisada(p_id uuid)
returns void language sql security definer
set search_path = public as $$
  update public.tareas_comerciales set avisada_en = now()
   where id = p_id and responsable_id = auth.uid() and estado = 'pendiente' and avisada_en is null;
$$;

-- ── Equipo hoy (administración y gerencia) ──────────────────────────────────────────────────
create or replace function public.tareas_equipo_hoy()
returns table (responsable_id uuid, nombre text, hoy_total integer, hoy_hechas integer, vencidas integer)
language sql stable security definer
set search_path = public as $$
  with dia as (
    select (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz') as desde
  )
  select u.id, coalesce(nullif(btrim(u.nombre), ''), 'Sin nombre'),
         count(*) filter (where t.estado <> 'cancelada' and t.vence_en >= d.desde and t.vence_en < d.desde + interval '1 day')::integer,
         count(*) filter (where t.estado = 'hecha' and t.vence_en >= d.desde and t.vence_en < d.desde + interval '1 day')::integer,
         count(*) filter (where t.estado = 'pendiente' and t.vence_en < now())::integer
    from public.usuarios u
    cross join dia d
    left join public.tareas_comerciales t on t.responsable_id = u.id
   where (public.es_administrador() or public.tiene_perfil('gerencia'))
     and u.activo and u.perfiles && array['comercial', 'gerencia', 'administrador']
   group by u.id, u.nombre
   order by 2
$$;

-- ── Seguimiento de cotizaciones ─────────────────────────────────────────────────────────────
create or replace function public.tarea_titulo_cotizacion(p_cotizacion public.cotizaciones)
returns text language sql stable security definer
set search_path = public as $$
  select left('Seguimiento cotización ' || coalesce(public.codigo_cotizacion(p_cotizacion.anio, p_cotizacion.numero), 'borrador')
              || coalesce(' · ' || (select c.razon_social from public.clientes c where c.id = p_cotizacion.cliente_id), ''), 120)
$$;

create or replace function public.tarea_desde_cotizacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_abierta boolean := new.estado in ('borrador', 'pendiente_aprobacion', 'enviada');
  v_motivo  text;
  v_pros    uuid;
begin
  if tg_op = 'UPDATE' and new.proximo_seguimiento is not distinct from old.proximo_seguimiento
     and new.estado is not distinct from old.estado then
    return new;
  end if;

  if not v_abierta or new.proximo_seguimiento is null then
    v_motivo := case new.estado
      when 'aprobada' then 'Cotización aprobada'
      when 'perdida' then 'Cotización perdida'
      when 'reemplazada' then 'Reemplazada por una nueva versión'
      else 'Seguimiento quitado de la cotización' end;
    update public.tareas_comerciales
       set estado = 'cancelada', resultado = v_motivo, hecha_en = now(), hecha_por = auth.uid(), actualizado_en = now()
     where cotizacion_id = new.id and origen = 'cotizacion' and estado = 'pendiente';
    return new;
  end if;

  update public.tareas_comerciales
     set vence_en = new.proximo_seguimiento,
         titulo = case when titulo like 'Seguimiento cotización %' then public.tarea_titulo_cotizacion(new) else titulo end,
         avisada_en = case when vence_en is distinct from new.proximo_seguimiento then null else avisada_en end,
         actualizado_en = now()
   where cotizacion_id = new.id and origen = 'cotizacion' and estado = 'pendiente';
  if found or new.comercial_id is null then return new; end if;

  select p.id into v_pros from public.prospectos p
   where p.cliente_id = new.cliente_id and p.estado <> 'perdido' order by p.movimiento_en desc limit 1;
  insert into public.tareas_comerciales (titulo, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id, origen, creado_por)
  values (public.tarea_titulo_cotizacion(new), new.proximo_seguimiento, new.comercial_id, v_pros, new.cliente_id, new.id,
          'cotizacion', auth.uid());
  return new;
end $$;

create trigger tareas_desde_cotizacion after insert or update of proximo_seguimiento, estado on public.cotizaciones
  for each row execute function public.tarea_desde_cotizacion();

-- Cotizaciones abiertas que ya tienen fecha de seguimiento: su tarea (las vencidas no hacen sonar el aviso).
insert into public.tareas_comerciales (titulo, vence_en, responsable_id, prospecto_id, cliente_id, cotizacion_id, origen, avisada_en)
select public.tarea_titulo_cotizacion(c), c.proximo_seguimiento, c.comercial_id,
       (select p.id from public.prospectos p where p.cliente_id = c.cliente_id and p.estado <> 'perdido'
         order by p.movimiento_en desc limit 1),
       c.cliente_id, c.id, 'cotizacion', case when c.proximo_seguimiento < now() then now() end
  from public.cotizaciones c
 where c.estado in ('borrador', 'pendiente_aprobacion', 'enviada')
   and c.proximo_seguimiento is not null and c.comercial_id is not null;

-- ── Permisos de las funciones ───────────────────────────────────────────────────────────────
revoke all on function public.tarea_puede_ver(uuid), public.tarea_exigir(uuid), public.tarea_responsable_valido(uuid),
  public.tarea_a_cotizacion(uuid, timestamptz), public.tarea_guardar(uuid, jsonb),
  public.tarea_hecha(uuid, text, text, timestamptz), public.tarea_posponer(uuid, integer), public.tarea_cancelar(uuid, text),
  public.tarea_avisada(uuid), public.tareas_equipo_hoy(), public.tarea_titulo_cotizacion(public.cotizaciones),
  public.tarea_desde_cotizacion() from public, anon;
grant execute on function public.tarea_puede_ver(uuid), public.tarea_guardar(uuid, jsonb),
  public.tarea_hecha(uuid, text, text, timestamptz), public.tarea_posponer(uuid, integer), public.tarea_cancelar(uuid, text),
  public.tarea_avisada(uuid), public.tareas_equipo_hoy() to authenticated;
