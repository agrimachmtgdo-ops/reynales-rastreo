-- =============================================================================
-- Precios → Mercado · C0 parte A: guardar el archivo crudo de cada semana de la SUNAT
-- (fase C0 del plan del Centro de Inteligencia Comercial AGRIMACH, aprobado por Ronald el 2026-12-12).
--
--   * La SUNAT solo deja publicadas unas 8 semanas de detalle en Aduanet. Lo que no se guarda se
--     pierde. Desde ahora la función «mercado-sunat» guarda cada archivo semanal (ma y mb) tal como
--     lo publica Aduanet, comprimido, antes de leerlo.
--   * Almacenamiento privado «mercado-crudo» (hasta 50 MB por archivo, solo ZIP). Sin acceso para
--     anon ni para usuarios con sesión: solo la clave de servicio (la función) lee y escribe.
--     Ruta: SUNAT_PE/<año>/<semana>/<archivo>. Si la SUNAT vuelve a publicar el mismo archivo con
--     otro contenido, la nueva versión va en SUNAT_PE/<año>/<semana>/<12 letras del hash>/<archivo>.
--   * Tabla mercado_crudos: un renglón por archivo guardado (fuente, semana, archivo, tipo, bytes,
--     SHA-256, cuándo se guardó y si se pudo procesar). El mismo hash no se guarda dos veces.
--   * Barrido: en cada corrida la función guarda el crudo de toda semana visible que aún no lo
--     tenga, aunque ya tenga lectura correcta. Una tarea temporal (mercado-sunat-crudos, cada
--     10 minutos) hace el primer barrido y se borra sola cuando no queda nada por guardar.
--   * Reprocesar: un administrador (o la clave de servicio) puede pedir a la función que vuelva a
--     leer un crudo guardado (cuerpo {"reprocesar": <id>}).
--   * Precios → Mercado muestra «Semanas SUNAT aseguradas» (estado_mercado() trae «crudos»).
--   * Centro de alarmas: «Semanas de la SUNAT sin guardar» si pasan 9 días sin una semana nueva guardada.
--
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270826000300_mercado_crudos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Archivos crudos guardados.
-- ---------------------------------------------------------------------------
create table public.mercado_crudos (
  id           bigint generated always as identity primary key,
  fuente       text not null default 'SUNAT_PE' check (fuente ~ '^[A-Z][A-Z0-9_]{1,19}$'),
  semana       text not null check (semana ~ '^[0-9]{8}$'),
  archivo      text not null check (archivo ~ '^[A-Za-z0-9._-]{1,80}$'),
  tipo         text not null check (tipo in ('ma', 'mb')),
  bytes        bigint not null check (bytes > 0),
  sha256       text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  ruta         text not null unique check (ruta ~ '^[A-Za-z0-9._/-]{3,200}$' and ruta !~ '\.\.'),
  guardado_en  timestamptz not null default now(),
  procesado_ok boolean,
  procesado_en timestamptz,
  mensaje      text,
  unique (fuente, sha256)
);
comment on table public.mercado_crudos is
  'Archivos semanales de la SUNAT guardados tal como los publica Aduanet (almacenamiento «mercado-crudo»). procesado_ok: null = guardado sin procesar en esta versión; true/false = resultado de la última lectura de este archivo.';
comment on column public.mercado_crudos.semana is 'Semana de la SUNAT, «DDDDMMAA» (ej. 23291126 = del 23 al 29/11/2026).';
create index mercado_crudos_semana on public.mercado_crudos (fuente, semana);
create index mercado_crudos_archivo on public.mercado_crudos (archivo);

alter table public.mercado_crudos enable row level security;
create policy mercado_crudos_leer on public.mercado_crudos for select to authenticated using (public.puede_ver_mercado());
revoke all on public.mercado_crudos from anon;
revoke insert, update, delete, truncate on public.mercado_crudos from authenticated;
grant select on public.mercado_crudos to authenticated;
grant select, insert, update, delete on public.mercado_crudos to service_role;

-- Desde cuándo se cuenta el atraso si todavía no se guardó ninguna semana.
insert into public.configuracion (clave, valor, actualizado_en)
values ('mercado_crudo_desde', to_jsonb(now()), now())
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- 2. Almacenamiento privado. Sin políticas: anon y authenticated no ven ni suben nada;
--    la clave de servicio pasa por encima de las políticas.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('mercado-crudo', 'mercado-crudo', false, 52428800, array['application/zip'])
on conflict (id) do nothing;

-- ---------------------------------------------------------------------------
-- 3. Lo que usa la función (solo clave de servicio).
-- ---------------------------------------------------------------------------
/** «23291126» → «261129» (año, mes, día del fin de semana) para ordenar las semanas. */
create or replace function public.mercado_semana_orden(p_semana text)
returns text language sql immutable
set search_path = public as $$
  select case when p_semana ~ '^[0-9]{8}$' then substr(p_semana, 7, 2) || substr(p_semana, 5, 2) || substr(p_semana, 3, 2) end
$$;

/** Anota un crudo ya subido al almacenamiento. Si el mismo hash ya estaba, no hace nada. Devuelve el id. */
create or replace function public.mercado_crudo_registrar(
  p_semana text, p_archivo text, p_tipo text, p_bytes bigint, p_sha256 text, p_ruta text, p_fuente text default 'SUNAT_PE')
returns bigint language plpgsql security definer
set search_path = public as $$
declare v bigint;
begin
  insert into public.mercado_crudos (fuente, semana, archivo, tipo, bytes, sha256, ruta)
  values (coalesce(p_fuente, 'SUNAT_PE'), p_semana, p_archivo, p_tipo, p_bytes, lower(p_sha256), p_ruta)
  on conflict (fuente, sha256) do nothing
  returning id into v;
  if v is null then
    select id into v from public.mercado_crudos where fuente = coalesce(p_fuente, 'SUNAT_PE') and sha256 = lower(p_sha256);
  end if;
  return v;
end $$;

/** Resultado de leer (o volver a leer) un crudo. */
create or replace function public.mercado_crudo_procesado(p_id bigint, p_ok boolean, p_mensaje text)
returns void language sql security definer
set search_path = public as $$
  update public.mercado_crudos
     set procesado_ok = coalesce(p_ok, false), procesado_en = now(), mensaje = left(p_mensaje, 500)
   where id = p_id;
$$;

/** El primer barrido terminó: se borra la tarea temporal. */
create or replace function public.mercado_crudo_terminar_barrido()
returns void language plpgsql security definer
set search_path = public as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-crudos';
  end if;
end $$;

revoke all on function public.mercado_semana_orden(text) from public, anon;
grant execute on function public.mercado_semana_orden(text) to authenticated, service_role;
revoke all on function public.mercado_crudo_registrar(text, text, text, bigint, text, text, text),
  public.mercado_crudo_procesado(bigint, boolean, text), public.mercado_crudo_terminar_barrido()
  from public, anon, authenticated;
grant execute on function public.mercado_crudo_registrar(text, text, text, bigint, text, text, text),
  public.mercado_crudo_procesado(bigint, boolean, text), public.mercado_crudo_terminar_barrido()
  to service_role;

-- ---------------------------------------------------------------------------
-- 4. ¿Hace cuánto no entra una semana nueva? La semana más reciente guardada y cuándo se guardó
--    por primera vez; sin crudos, se cuenta desde que se aplicó esta migración.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_crudo_atraso()
returns table (semana text, desde timestamptz, atrasado boolean)
language sql stable security definer
set search_path = public as $$
  with s as (
    select c.semana, min(c.guardado_en) as primera
      from public.mercado_crudos c where c.fuente = 'SUNAT_PE'
     group by c.semana
     order by public.mercado_semana_orden(c.semana) desc limit 1
  ), base as (
    select (select s.semana from s) as semana,
           coalesce((select s.primera from s),
                    (select (valor #>> '{}')::timestamptz from public.configuracion where clave = 'mercado_crudo_desde'),
                    now()) as desde
  )
  select b.semana, b.desde, b.desde < now() - interval '9 days' from base b
$$;
revoke all on function public.mercado_crudo_atraso() from public, anon, authenticated;
grant execute on function public.mercado_crudo_atraso() to service_role;

-- ---------------------------------------------------------------------------
-- 5. Estado para el panel: lo de antes más «crudos» (semanas aseguradas).
--    Una semana está asegurada cuando tiene guardados sus dos archivos (ma y mb).
-- ---------------------------------------------------------------------------
create or replace function public.estado_mercado()
returns jsonb language sql stable security definer
set search_path = public as $$
  with u as (select * from public.mercado_lecturas order by leido_en desc limit 1),
       ok as (select max(leido_en) as en from public.mercado_lecturas where ok),
       hoy as (select (now() at time zone 'America/La_Paz') as ahora),
       cs as (select c.semana, public.mercado_semana_orden(c.semana) as orden, count(distinct c.tipo) = 2 as completa
                from public.mercado_crudos c where c.fuente = 'SUNAT_PE' group by c.semana),
       at as (select * from public.mercado_crudo_atraso())
  select jsonb_build_object(
    'ultima_lectura', (select jsonb_build_object('leido_en', u.leido_en, 'ok', u.ok, 'archivo', u.archivo, 'mensaje', u.mensaje) from u),
    'ultima_lectura_ok', (select en from ok),
    'ultima_semana', (select max(semana) filter (where ok) from public.mercado_lecturas),
    'declaraciones', (select count(*) from public.mercado_importaciones),
    'desde', (select min(fecha_numeracion) from public.mercado_importaciones),
    'hasta', (select max(fecha_numeracion) from public.mercado_importaciones),
    'alerta', coalesce((select not u.ok from u), false)
              or ((select en from ok) is not null
                  and (select extract(isodow from ahora) >= 3 from hoy)
                  and (select en from ok) < now() - interval '9 days'),
    'crudos', jsonb_build_object(
      'semanas', (select count(*) from cs where completa),
      'parciales', (select count(*) from cs where not completa),
      'mas_antigua', (select semana from cs where completa order by orden limit 1),
      'mas_reciente', (select semana from cs where completa order by orden desc limit 1),
      'ultimo_guardado', (select max(guardado_en) from public.mercado_crudos where fuente = 'SUNAT_PE'),
      'atrasado', coalesce((select atrasado from at), false))
  )
  where public.puede_ver_mercado()
$$;
revoke all on function public.estado_mercado() from public, anon;
grant execute on function public.estado_mercado() to authenticated;

-- ---------------------------------------------------------------------------
-- 6. Centro de alarmas: 9 días sin una semana nueva guardada (fuente lenta, cada 5 minutos).
-- ---------------------------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('mercado_crudo_atrasado', 'Semanas de la SUNAT sin guardar', 'resumen', 'precios', '{administrador,comercial}', 'origen', 600, false, 191)
on conflict (tipo) do nothing;

create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado.
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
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
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 7. Primer barrido: cada 10 minutos hasta guardar el crudo de las semanas visibles
--    (la función borra la tarea cuando no queda nada; la lectura de los martes sigue igual).
-- ---------------------------------------------------------------------------
do $cron$
declare
  v_llamada text := $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-crudos';
    perform cron.schedule('mercado-sunat-crudos', '5-55/10 * * * *', v_llamada);
  end if;
end
$cron$;
