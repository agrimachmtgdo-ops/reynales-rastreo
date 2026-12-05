-- Centro de alarmas E3: avisos al celular (Web Push), silencio nocturno y tiempo de respuesta por área.
--  · alarma_suscripciones: un celular o computadora con avisos activados (solo gerencia o administración).
--  · alarma_push: cola de avisos por enviar. La función «alarmas-push» los envía con la clave VAPID.
--  · Silencio (configuracion 'alarmas_silencio', 19:00–07:00): de noche solo avisan las urgentes;
--    el resto queda para el resumen de las 7:30.
--  · alarmas_tiempos_detalle(): una fila por alarma con minutos laborales hasta resolverse (reporte).
--  · Meta de «resueltas a tiempo» (configuracion 'alarmas_meta_a_tiempo', 90 %).
-- No toca las tablas de origen. Reversión: supabase/revertir/20270527000100_centro_alarmas_e3.sql
set search_path = public, extensions;

-- ── Configuración ──────────────────────────────────────────────────────────────────────────
insert into public.configuracion (clave, valor, actualizado_en) values
  ('alarmas_silencio', '{"desde": "19:00", "hasta": "07:00"}'::jsonb, now()),
  ('alarmas_meta_a_tiempo', '90'::jsonb, now())
on conflict (clave) do nothing;

-- ¿Ahora es horario de silencio? (hora de La Paz; el tramo puede cruzar la medianoche)
create or replace function public.alarmas_en_silencio(p_en timestamptz default now())
returns boolean language sql stable security definer
set search_path = public as $$
  with c as (
    select coalesce((valor ->> 'desde')::time, '19:00') as desde, coalesce((valor ->> 'hasta')::time, '07:00') as hasta
      from (select (select valor from public.configuracion where clave = 'alarmas_silencio') as valor) x
  ), h as (select (p_en at time zone 'America/La_Paz')::time as ahora)
  select case
           when c.desde = c.hasta then false
           when c.desde < c.hasta then h.ahora >= c.desde and h.ahora < c.hasta
           else h.ahora >= c.desde or h.ahora < c.hasta
         end
    from c, h
$$;
revoke execute on function public.alarmas_en_silencio(timestamptz) from public, anon;
grant execute on function public.alarmas_en_silencio(timestamptz) to authenticated;

create or replace function public.fijar_alarmas_silencio(p_desde text, p_hasta text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración cambian el horario de silencio.'; end if;
  if coalesce(p_desde, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or coalesce(p_hasta, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception 'Escriba las horas como 19:00 y 07:00.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('alarmas_silencio', jsonb_build_object('desde', p_desde, 'hasta', p_hasta), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

create or replace function public.fijar_alarmas_meta(p_pct integer)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración cambian la meta.'; end if;
  if p_pct is null or p_pct not between 50 and 100 then raise exception 'La meta va de 50 a 100 %%.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('alarmas_meta_a_tiempo', to_jsonb(p_pct), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ── Suscripciones (un navegador = una suscripción) ─────────────────────────────────────────
create table public.alarma_suscripciones (
  id           uuid primary key default gen_random_uuid(),
  usuario_id   uuid not null references public.usuarios (id) on delete cascade,
  endpoint     text not null unique check (endpoint ~ '^https://' and length(endpoint) <= 1000),
  p256dh       text not null check (length(p256dh) between 20 and 200),
  auth         text not null check (length(auth) between 8 and 100),
  agente       text check (agente is null or length(agente) <= 200),
  activa       boolean not null default true,
  fallos       smallint not null default 0,
  creada_en    timestamptz not null default now(),
  ultimo_ok_en timestamptz,
  baja_en      timestamptz,
  baja_motivo  text
);
comment on table public.alarma_suscripciones is 'Centro de alarmas E3: celulares y computadoras con avisos activados (Web Push).';
create index alarma_suscripciones_usuario on public.alarma_suscripciones (usuario_id) where activa;
alter table public.alarma_suscripciones enable row level security;
create policy alarma_suscripciones_propias on public.alarma_suscripciones for select to authenticated
  using (usuario_id = auth.uid() or public.ve_pendientes());
revoke all on public.alarma_suscripciones from anon, authenticated;
grant select on public.alarma_suscripciones to authenticated;

create or replace function public.alarmas_suscribir(p_endpoint text, p_p256dh text, p_auth text, p_agente text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not public.ve_pendientes() then raise exception 'Los avisos al celular son para gerencia o administración.'; end if;
  insert into public.alarma_suscripciones (usuario_id, endpoint, p256dh, auth, agente)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_agente, 200))
  on conflict (endpoint) do update
     set usuario_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth, agente = excluded.agente,
         activa = true, fallos = 0, baja_en = null, baja_motivo = null
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.alarmas_desuscribir(p_endpoint text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.alarma_suscripciones
     set activa = false, baja_en = now(), baja_motivo = 'Desactivada por la persona'
   where endpoint = p_endpoint and (usuario_id = auth.uid() or public.ve_pendientes()) and activa;
end $$;

-- Clave pública VAPID (no es secreta): la carga quien publica la función «alarmas-push».
create or replace function public.alarmas_vapid_publica()
returns text language sql stable security definer
set search_path = public as $$
  select valor #>> '{}' from public.configuracion where clave = 'alarmas_vapid_publica'
$$;

-- ── Cola de avisos ─────────────────────────────────────────────────────────────────────────
create table public.alarma_push (
  id             bigint generated always as identity primary key,
  alarma_id      uuid not null references public.alarmas (id) on delete cascade,
  suscripcion_id uuid not null references public.alarma_suscripciones (id) on delete cascade,
  nivel          text not null check (nivel in ('urgente', 'decidir', 'escalada')),
  estado         text not null default 'pendiente' check (estado in ('pendiente', 'enviado', 'fallido')),
  intentos       smallint not null default 0,
  error          text,
  creado_en      timestamptz not null default now(),
  enviado_en     timestamptz,
  unique (alarma_id, suscripcion_id, nivel)
);
comment on table public.alarma_push is 'Centro de alarmas E3: avisos al celular por enviar y enviados.';
create index alarma_push_pendientes on public.alarma_push (creado_en) where estado = 'pendiente';
alter table public.alarma_push enable row level security;
create policy alarma_push_leer on public.alarma_push for select to authenticated using (public.ve_pendientes());
revoke all on public.alarma_push from anon, authenticated;
grant select on public.alarma_push to authenticated;

-- ¿Le suena a este usuario una alarma que no es urgente? (misma regla que la campana de E2)
create or replace function public.alarmas_suena_a(p_usuario uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((
    select u.perfiles && array['gerencia'] and not public.alarmas_fuera_oficina()
           or u.perfiles && array['administrador'] and (public.alarmas_fuera_oficina() or not exists (
                select 1 from public.usuarios g where g.activo and g.perfiles && array['gerencia']))
      from public.usuarios u where u.id = p_usuario and u.activo), false)
$$;
revoke execute on function public.alarmas_suena_a(uuid) from public, anon, authenticated;

-- Pone en la cola los avisos nuevos. Urgentes: siempre, a todos los suscritos.
-- Por decidir y escaladas: solo a quien le suenan y fuera del silencio. Solo alarmas de los últimos 30 min
-- (lo de la noche queda para el resumen de las 7:30).
create or replace function public.alarmas_encolar_push()
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer;
begin
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke execute on function public.alarmas_encolar_push() from public, anon, authenticated;

-- Para la función «alarmas-push» (solo service_role): lo pendiente con lo necesario para enviar.
create or replace function public.alarmas_push_pendientes(p_limite integer default 50)
returns table (id bigint, endpoint text, p256dh text, auth text, nivel text, titulo text, detalle text, enlace text, alarma_id uuid)
language sql stable security definer
set search_path = public as $$
  select p.id, s.endpoint, s.p256dh, s.auth, p.nivel, a.titulo, a.detalle, a.enlace, a.id
    from public.alarma_push p
    join public.alarma_suscripciones s on s.id = p.suscripcion_id and s.activa
    join public.alarmas a on a.id = p.alarma_id
   where p.estado = 'pendiente'
   order by (p.nivel = 'urgente') desc, p.creado_en
   limit greatest(1, least(coalesce(p_limite, 50), 200))
$$;
revoke execute on function public.alarmas_push_pendientes(integer) from public, anon, authenticated;
grant execute on function public.alarmas_push_pendientes(integer) to service_role;

-- Resultado de un envío. 404/410 = el navegador ya no existe: la suscripción se da de baja.
create or replace function public.alarmas_push_resultado(p_id bigint, p_ok boolean, p_codigo integer default null, p_error text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare v_sus uuid;
begin
  update public.alarma_push
     set estado = case when p_ok then 'enviado'
                       when p_codigo in (404, 410) or intentos + 1 >= 3 then 'fallido' else 'pendiente' end,
         intentos = intentos + 1,
         enviado_en = case when p_ok then now() end,
         error = case when p_ok then null else left(concat_ws(' · ', p_codigo::text, p_error), 300) end
   where id = p_id
   returning suscripcion_id into v_sus;
  if v_sus is null then return; end if;
  if p_ok then
    update public.alarma_suscripciones set fallos = 0, ultimo_ok_en = now() where id = v_sus;
  elsif p_codigo in (404, 410) then
    update public.alarma_suscripciones set activa = false, baja_en = now(), baja_motivo = 'El navegador ya no recibe avisos'
     where id = v_sus;
    update public.alarma_push set estado = 'fallido', error = 'Suscripción dada de baja'
     where suscripcion_id = v_sus and estado = 'pendiente';
  else
    update public.alarma_suscripciones set fallos = fallos + 1 where id = v_sus;
  end if;
end $$;
revoke execute on function public.alarmas_push_resultado(bigint, boolean, integer, text) from public, anon, authenticated;
grant execute on function public.alarmas_push_resultado(bigint, boolean, integer, text) to service_role;

-- ── Campana: también dice si es horario de silencio ────────────────────────────────────────
create or replace function public.alarmas_campana()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'suena', u.perfiles && array['gerencia'] and not public.alarmas_fuera_oficina()
             or u.perfiles && array['administrador'] and (public.alarmas_fuera_oficina() or not exists (
                  select 1 from public.usuarios g where g.activo and g.perfiles && array['gerencia'])),
    'fuera_oficina', public.alarmas_fuera_oficina(),
    'silencio', public.alarmas_en_silencio(),
    'resumen', (select r.fecha from public.alarma_resumenes r
                 where r.fecha = (now() at time zone 'America/La_Paz')::date))
    from public.usuarios u
   where u.id = auth.uid() and u.activo and u.perfiles && array['gerencia', 'administrador']
$$;

-- ── Reporte: tiempo de respuesta ───────────────────────────────────────────────────────────
-- Una fila por alarma creada en el período (fechas de La Paz). «Del equipo» = nace en «resumen» y
-- tiene plazo; a tiempo = resuelta dentro del plazo en minutos laborales. Las abiertas que ya pasaron
-- su plazo cuentan como fuera de plazo; las abiertas dentro del plazo no se evalúan todavía.
create or replace function public.alarmas_tiempos_detalle(p_desde date, p_hasta date)
returns table (
  id uuid, tipo text, nombre text, area text, nivel text, nivel_origen text, titulo text, estado text,
  creada_en timestamptz, tomada_en timestamptz, resuelta_en timestamptz, resuelta_como text, escalada_en timestamptz,
  plazo_min integer, min_laborales numeric, min_toma numeric, a_tiempo boolean
)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración ven este reporte.'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Revise las fechas.'; end if;
  if p_hasta - p_desde > 400 then raise exception 'El período va hasta 400 días.'; end if;
  return query
  select a.id, a.tipo, t.nombre, a.area, a.nivel, coalesce(a.nivel_origen, a.nivel), a.titulo, a.estado,
         a.creada_en, a.tomada_en, a.resuelta_en, a.resuelta_como, a.escalada_en, t.plazo_min,
         public.minutos_laborales(a.creada_en, coalesce(a.resuelta_en, now())),
         round(extract(epoch from (coalesce(a.tomada_en, a.resuelta_en) - a.creada_en)) / 60, 1),
         case
           when coalesce(a.nivel_origen, a.nivel) <> 'resumen' or t.plazo_min is null then null
           when a.estado = 'resuelta' and a.resuelta_como = 'tipo_apagado' then null
           when a.estado = 'resuelta' then a.escalada_en is null
                and public.minutos_laborales(a.creada_en, a.resuelta_en) <= t.plazo_min
           when a.escalada_en is not null or public.minutos_laborales(a.creada_en, now()) > t.plazo_min then false
           else null
         end
    from public.alarmas a
    join public.alarma_tipos t on t.tipo = a.tipo
   where a.creada_en >= (p_desde::timestamp at time zone 'America/La_Paz')
     and a.creada_en < ((p_hasta + 1)::timestamp at time zone 'America/La_Paz')
   order by a.creada_en;
end $$;
revoke execute on function public.alarmas_tiempos_detalle(date, date) from public, anon;
grant execute on function public.alarmas_tiempos_detalle(date, date) to authenticated;

-- Datos de la tarjeta «Avisos al celular» y la meta.
create or replace function public.alarmas_avisos_resumen(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_pendientes() then raise exception 'Solo gerencia o administración ven este reporte.'; end if;
  return jsonb_build_object(
    'suscripciones', (select count(*) from public.alarma_suscripciones where activa),
    'enviados', (select count(*) from public.alarma_push
                  where estado = 'enviado'
                    and enviado_en >= (p_desde::timestamp at time zone 'America/La_Paz')
                    and enviado_en < ((p_hasta + 1)::timestamp at time zone 'America/La_Paz')),
    'silencio', coalesce((select valor from public.configuracion where clave = 'alarmas_silencio'),
                         '{"desde": "19:00", "hasta": "07:00"}'::jsonb),
    'meta', coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'alarmas_meta_a_tiempo'), 90));
end $$;
revoke execute on function public.alarmas_avisos_resumen(date, date) from public, anon;
grant execute on function public.alarmas_avisos_resumen(date, date) to authenticated;

revoke execute on function public.fijar_alarmas_silencio(text, text) from public, anon;
revoke execute on function public.fijar_alarmas_meta(integer) from public, anon;
revoke execute on function public.alarmas_suscribir(text, text, text, text) from public, anon;
revoke execute on function public.alarmas_desuscribir(text) from public, anon;
revoke execute on function public.alarmas_vapid_publica() from public, anon;
grant execute on function public.fijar_alarmas_silencio(text, text), public.fijar_alarmas_meta(integer),
  public.alarmas_suscribir(text, text, text, text), public.alarmas_desuscribir(text), public.alarmas_vapid_publica() to authenticated;

-- ── Tarea cada minuto: encolar y, si hay algo pendiente, llamar a la función de envío ──────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-push-1-min';
    perform cron.schedule(
      'alarmas-push-1-min',
      '* * * * *',
      $job$
        select public.alarmas_encolar_push();
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/alarmas-push',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.alarma_push where estado = 'pendiente')
          and public.alarmas_vapid_publica() is not null;
      $job$
    );
  end if;
end
$cron$;
