-- Fase 0 · parte C · Base nueva sin rastros de la actual (plan aprobado el 12-dic-2026).
--
-- Antes: 16 migraciones escribían la dirección de esta base (https://<proyecto>.supabase.co) dentro de las tareas de
-- pg_cron que llaman a las funciones del servidor. Una base nueva armada con estas migraciones llamaba a las
-- funciones de la base de Yacuiba. Tampoco había forma de apagar un módulo (la SUNAT, WhatsApp, la IA) en otra base.
--
-- Ahora:
--   1. public.url_proyecto(): lee la dirección de la base del secreto «url_proyecto» de Vault. Las tareas la usan
--      cada vez que corren: url := public.url_proyecto() || '/functions/v1/<función>'.
--   2. En esta base (Yacuiba) la migración guarda el secreto con la dirección que ya usan sus tareas, SIN escribirla
--      aquí: la toma de cron.job. Solo lo hace si la base ya está en uso (tiene datos de trabajo: misiones, pedidos,
--      recepciones, lotes o cotizaciones; tener usuarios no basta). En una base recién creada
--      no la guarda (sus tareas traen la dirección de Yacuiba copiada de las migraciones viejas): las tareas que
--      llaman funciones del servidor no se programan y queda un aviso. Se guarda luego con
--      select * from public.guardar_url_proyecto('https://<proyecto-nuevo>.supabase.co');
--   3. public.configuracion_modulos: módulos que se pueden apagar por base (todos activos aquí).
--   4. public.tareas_programadas: lista de todas las tareas de pg_cron, con su módulo. public.programar_tareas()
--      deja pg_cron igual a la lista: programa las de módulos activos y quita las de módulos apagados o sin dirección.
--   5. public.cambiar_modulo(modulo, activo): el administrador prende o apaga un módulo (y sus tareas).
--   6. mercado_terminar_carga_inicial() también marca la tarea temporal «mercado-sunat-inicial» como detenida, para
--      que programar_tareas() no la vuelva a crear; lo mismo mercado_crudo_terminar_barrido() con «mercado-sunat-crudos».
--
-- En esta base el resultado es el mismo: las mismas tareas, con el mismo horario y el mismo comando; solo cambia la
-- dirección escrita por public.url_proyecto(), que devuelve esa misma dirección. Las tareas que hoy no existen
-- (por ejemplo, la carga inicial de la SUNAT que ya terminó) quedan detenidas y no se crean.
--
-- Para una tarea nueva (migraciones futuras): insert into public.tareas_programadas (...) y
-- select public.programar_tareas(); nunca escriba la dirección de la base (la prueba 415 lo impide).
-- Para volver a correr la carga inicial de la SUNAT: update public.tareas_programadas set encendida = true
-- where nombre = 'mercado-sunat-inicial'; select public.programar_tareas();
--
-- Reversión: supabase/revertir/20271002000100_base_nueva.sql (vuelve a escribir la dirección en las tareas).

-- ---------------------------------------------------------------------------
-- 1 · Dirección de la base (secreto «url_proyecto» de Vault)
-- ---------------------------------------------------------------------------
create or replace function public.url_proyecto()
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_url text;
begin
  -- SQL dinámico: así la función también existe donde no hay Vault (pruebas locales) y allí devuelve null.
  if not exists (select 1 from pg_namespace where nspname = 'vault') then return null; end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = ''url_proyecto'' limit 1' into v_url;
  return nullif(rtrim(btrim(v_url), '/'), '');
end $$;
comment on function public.url_proyecto() is
  'Dirección de esta base (https://<proyecto>.supabase.co), leída del secreto url_proyecto de Vault. Null si falta.';
revoke all on function public.url_proyecto() from public, anon, authenticated;
grant execute on function public.url_proyecto() to service_role;

-- Guarda (o cambia) la dirección de la base y vuelve a programar las tareas. Solo desde el SQL Editor o service_role.
create or replace function public.guardar_url_proyecto(p_url text)
returns table (tarea text, estado text)
language plpgsql security definer
set search_path = public as $$
declare
  v_url text := rtrim(lower(btrim(coalesce(p_url, ''))), '/');
  v_id  uuid;
begin
  if not public.es_llamada_interna() then
    raise exception 'La dirección de la base se guarda desde el SQL Editor de Supabase.' using errcode = '42501';
  end if;
  -- Solo la dirección de un proyecto de Supabase: https:// + la referencia del proyecto (20 letras minúsculas y
  -- números) + .supabase.co. Así no se guarda por error otra dirección (con ruta, http, un dominio propio…).
  if v_url !~ '^https://[a-z0-9]{20}\.supabase\.co$' then
    raise exception 'Escriba la dirección de la base así: https://<referencia>.supabase.co, donde <referencia> son las '
      '20 letras y números del proyecto (Supabase → Project Settings → API → Project URL), sin nada después. Recibido: «%».',
      coalesce(p_url, '') using errcode = '22023';
  end if;
  if not exists (select 1 from pg_namespace where nspname = 'vault') then
    raise exception 'Esta base no tiene Vault: no se puede guardar la dirección.';
  end if;
  execute 'select id from vault.secrets where name = ''url_proyecto'' limit 1' into v_id;
  if v_id is null then
    execute 'select vault.create_secret($1, ''url_proyecto'', ''Dirección de esta base: la usan las tareas de pg_cron.'')'
      using v_url;
  else
    execute 'select vault.update_secret($1, $2)' using v_id, v_url;
  end if;
  return query select * from public.programar_tareas();
end $$;
revoke all on function public.guardar_url_proyecto(text) from public, anon, authenticated;
grant execute on function public.guardar_url_proyecto(text) to service_role;

-- ¿La base ya tiene datos de trabajo? Devuelve la primera tabla con datos (o null si la base está recién creada).
-- Es la misma lista que usa supabase/nueva-base/preparar.sql. No se miran los usuarios: una base nueva puede tener
-- ya un administrador o una sesión anónima de la app del chofer y sigue siendo nueva.
create or replace function public.base_con_datos_de_trabajo()
returns text language plpgsql stable
set search_path = public as $$
declare
  v_tabla text;
  v_hay   boolean;
begin
  foreach v_tabla in array array['misiones', 'pedidos', 'recepciones_planta', 'lotes_producidos', 'cotizaciones'] loop
    if to_regclass('public.' || v_tabla) is not null then
      execute format('select exists (select 1 from public.%I)', v_tabla) into v_hay;
      if v_hay then return v_tabla; end if;
    end if;
  end loop;
  return null;
end $$;
comment on function public.base_con_datos_de_trabajo() is
  'Primera tabla de trabajo con datos (misiones, pedidos, recepciones_planta, lotes_producidos, cotizaciones), o null si la base es nueva.';
revoke all on function public.base_con_datos_de_trabajo() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Módulos por base
-- ---------------------------------------------------------------------------
create table public.configuracion_modulos (
  modulo         text primary key check (modulo ~ '^[a-z_]{2,30}$'),
  nombre         text not null check (length(btrim(nombre)) between 2 and 60),
  descripcion    text,
  activo         boolean not null default true,
  orden          integer not null default 0,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid
);
comment on table public.configuracion_modulos is
  'Módulos de esta base. Un módulo apagado no muestra su menú ni corre sus tareas programadas. Se cambia con cambiar_modulo().';

insert into public.configuracion_modulos (modulo, nombre, descripcion, orden) values
  ('despacho', 'Despacho', 'Programa de envíos, misiones, almacén, estiba, rastreo de camiones y rutas.', 1),
  ('planta', 'Planta', 'Recepciones, plan de producción, turnos, silos, mantenimiento, parte diario y balance.', 2),
  ('acopio', 'Acopio', 'Compra de materia prima a productores (Fase 1).', 3),
  ('comercial', 'Comercial', 'Cotizaciones, prospectos, tareas comerciales y precios.', 4),
  ('whatsapp', 'WhatsApp', 'Bandeja de WhatsApp, envíos automáticos, análisis con IA y resumen diario.', 5),
  ('inteligencia_mercado', 'Inteligencia de mercado', 'Lectura de la SUNAT, compradores del Perú y análisis de mercado con IA.', 6),
  ('alarmas', 'Alarmas', 'Centro de alarmas (Pendientes), resumen y avisos al celular.', 7);

alter table public.configuracion_modulos enable row level security;
-- El personal lee (el panel arma el menú con esto); nadie escribe directo: solo por cambiar_modulo().
create policy configuracion_modulos_leer on public.configuracion_modulos
  for select to authenticated using (public.es_personal());
revoke all on public.configuracion_modulos from anon;
revoke insert, update, delete, truncate on public.configuracion_modulos from authenticated;

-- ¿Está activo el módulo? (un módulo que no está en la tabla cuenta como activo)
create or replace function public.modulo_activo(p_modulo text)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select activo from public.configuracion_modulos where modulo = p_modulo), true)
$$;
revoke all on function public.modulo_activo(text) from public, anon;
grant execute on function public.modulo_activo(text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3 · Tareas programadas (la lista que manda sobre pg_cron)
-- ---------------------------------------------------------------------------
create table public.tareas_programadas (
  nombre         text primary key check (nombre ~ '^[a-z0-9-]{3,60}$'),
  modulo         text references public.configuracion_modulos (modulo) on update cascade on delete restrict,
  horario        text not null check (length(btrim(horario)) between 9 and 60),
  comando        text not null check (length(btrim(comando)) > 0),
  encendida      boolean not null default true,
  descripcion    text,
  actualizado_en timestamptz not null default now()
);
comment on table public.tareas_programadas is
  'Tareas de pg_cron de esta base. modulo vacío = siempre. encendida = false: no se programa (p. ej. una carga que terminó). '
  'Las que llaman funciones del servidor usan public.url_proyecto(), nunca la dirección escrita.';
alter table public.tareas_programadas enable row level security;
create policy tareas_programadas_leer on public.tareas_programadas
  for select to authenticated using (public.es_administrador());
revoke all on public.tareas_programadas from anon;
revoke insert, update, delete, truncate on public.tareas_programadas from authenticated;

-- Las definiciones de hoy (la última versión de cada una en las migraciones), con la dirección por url_proyecto().
-- La clave de las tareas se sigue leyendo de Vault en cada llamada (no queda escrita en cron.job).
insert into public.tareas_programadas (nombre, modulo, horario, comando, descripcion) values
('reynales-mantenimiento-mensual', null, '0 7 1 * *', 'select public.mantenimiento_mensual()',
 'Mantenimiento mensual de la base (día 1, 03:00 La Paz).'),
('rutas-google-30-dias', 'despacho', '0 7 * * *', $job$
        select public.limpiar_rutas_google();
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/calcular-ruta',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"modo": "renovar"}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$, 'Limpia y renueva las rutas de Google (03:00 La Paz).'),
('retencion-fotos-mensual', 'despacho', '0 8 2 * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/retencion-fotos',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$, 'Borra las fotos vencidas (día 2, 04:00 La Paz).'),
('sin-contacto-15-min', 'despacho', '*/15 * * * *', 'select public.revisar_sin_contacto()',
 'Avisa de camiones sin contacto.'),
('wa-eventos-30-dias', 'whatsapp', '15 8 * * *', $$delete from public.wa_eventos where recibido_en < now() - interval '30 days'$$,
 'Limpia la copia de avisos de WhatsApp.'),
('tipo-cambio-bcb', null, '0 2,11,23 * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/tipo-cambio-bcb',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 60000
        );
      $job$, 'Lee el tipo de cambio del BCB (19:00, 22:00 y 07:00 La Paz).'),
('mercado-sunat', 'inteligencia_mercado', '0 12,16,22 * * 2', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$, 'Lee las importaciones publicadas por la SUNAT (martes).'),
('mercado-sunat-inicial', 'inteligencia_mercado', '*/10 * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$, 'Carga inicial de la SUNAT: se detiene sola al terminar.'),
('mercado-sunat-crudos', 'inteligencia_mercado', '5-55/10 * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$, 'C0 · primer barrido de crudos de la SUNAT: se detiene solo al terminar.'),
('mercado-analisis', 'inteligencia_mercado', '0 23 * * 2', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/mercado-analisis',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$, 'Análisis de mercado con IA (martes 19:00 La Paz).'),
('wa-adjuntos-1-min', 'whatsapp', '* * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/whatsapp-media',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        )
        where exists (select 1 from public.wa_mensajes
                       where media_estado = 'pendiente'
                          or (media_estado = 'fallido' and media_intentos < 5 and media_intento_en < now() - interval '15 minutes')
                          or (media_estado = 'descargando' and media_intento_en < now() - interval '10 minutes'));
      $job$, 'Descarga los adjuntos de WhatsApp.'),
('wa-fuera-horario-1-min', 'whatsapp', '* * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "fuera_horario"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.wa_fuera_horario_pendientes());
      $job$, 'Mensaje de fuera de horario.'),
('wa-alertas-1-min', 'whatsapp', '* * * * *', 'select public.wa_revisar_alertas()', 'Alertas de la bandeja de WhatsApp.'),
('prospectos-revisar-diario', 'comercial', '0 11 * * *', 'select public.prospectos_revisar()', 'Revisión diaria de prospectos.'),
('wa-proforma-1-min', 'whatsapp', '* * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "proforma_respuestas"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.cotizacion_envios_wa where auto_estado in ('pendiente', 'enviando'));
      $job$, 'Respuestas automáticas a los botones de la proforma.'),
('wa-contrato-copia-1-min', 'whatsapp', '* * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "contrato_copias"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.contrato_enlaces where copia_estado in ('pendiente', 'enviando'));
      $job$, 'Copia final del contrato por WhatsApp.'),
('alarmas-1-min', 'alarmas', '* * * * *', 'select public.alarmas_sincronizar_cron()', 'Sincroniza el centro de alarmas.'),
('alarmas-resumen-5-min', 'alarmas', '*/5 * * * *', 'select public.alarmas_sincronizar_cron(true)', 'Resumen del centro de alarmas.'),
('alarmas-push-1-min', 'alarmas', '* * * * *', $job$
        select public.alarmas_encolar_push();
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/alarmas-push',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.alarma_push where estado = 'pendiente')
          and public.alarmas_vapid_publica() is not null;
      $job$, 'Avisos de alarmas al celular.'),
('wa-analizar-1-min', 'whatsapp', '* * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/wa-analizar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        )
        where public.wa_analisis_hay_pendientes();
      $job$, 'Análisis de conversaciones de WhatsApp con IA.'),
('wa-resumen-730', 'whatsapp', '30 11 * * 1-6', 'select public.wa_resumen_avisar()', 'Resumen de WhatsApp de las 07:30 La Paz.');

-- Reemplaza la dirección escrita de una tarea («'https://<proyecto>.supabase.co/functions/v1/x'») por url_proyecto().
create or replace function public.tarea_sin_direccion(p_comando text)
returns text language sql immutable
set search_path = public as $$
  select regexp_replace(p_comando,
    '''https://[a-z0-9]+\.supabase\.co(/functions/v1/[^'']*)''',
    'public.url_proyecto() || ''\1''', 'g')
$$;
revoke all on function public.tarea_sin_direccion(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Dejar pg_cron igual a la lista
-- ---------------------------------------------------------------------------
-- Devuelve una fila por tarea con lo que quedó: programada, modulo_apagado, detenida, falta_url_proyecto,
-- falta_pg_net, pausada o sin_pg_cron (base sin pg_cron: pruebas locales).
-- «pausada»: alguien la pausó a mano en pg_cron (cron.job.active = false). No se reactiva ni se quita: si su horario
-- o su comando cambiaron se actualizan con cron.alter_job (sigue pausada) y siempre se avisa.
create or replace function public.programar_tareas()
returns table (tarea text, estado text)
language plpgsql security definer
set search_path = public as $$
declare
  t           record;
  v_cron      boolean := exists (select 1 from pg_extension where extname = 'pg_cron');
  v_net       boolean := exists (select 1 from pg_extension where extname = 'pg_net');
  v_url       text := public.url_proyecto();
  v_jobid     bigint;
  v_activa    boolean;
  v_horario   text;
  v_comando   text;
  v_sin_url   text[] := '{}';
  v_pausadas  text[] := '{}';
begin
  perform public.exigir_permiso(public.es_administrador(), 'Solo el administrador vuelve a programar las tareas.');
  for t in
    select tp.nombre, tp.horario, tp.comando, tp.encendida, coalesce(m.activo, true) as modulo_activo,
           position('public.url_proyecto()' in tp.comando) > 0 as usa_url
      from public.tareas_programadas tp
      left join public.configuracion_modulos m on m.modulo = tp.modulo
     order by tp.nombre
  loop
    tarea := t.nombre;
    estado := case
      when not t.encendida then 'detenida'
      when not t.modulo_activo then 'modulo_apagado'
      when t.usa_url and v_url is null then 'falta_url_proyecto'
      when t.usa_url and not v_net then 'falta_pg_net'
      else 'programada' end;
    if not v_cron then
      estado := 'sin_pg_cron';
    else
      v_jobid := null; v_activa := null; v_horario := null; v_comando := null;
      select j.jobid, j.active, j.schedule, j.command into v_jobid, v_activa, v_horario, v_comando
        from cron.job j where j.jobname = t.nombre order by j.jobid limit 1;
      if v_jobid is not null and not v_activa then
        -- Pausada a mano: no se reactiva (cron.schedule la volvería a activar) ni se quita.
        if estado = 'programada' and (v_horario is distinct from t.horario or v_comando is distinct from t.comando) then
          perform cron.alter_job(v_jobid, schedule := t.horario, command := t.comando);
        end if;
        v_pausadas := v_pausadas || t.nombre;
        estado := 'pausada';
      elsif estado = 'programada' then
        if v_horario is distinct from t.horario or v_comando is distinct from t.comando then
          perform cron.schedule(t.nombre, t.horario, t.comando);
        end if;
      else
        perform cron.unschedule(j.jobid) from cron.job j where j.jobname = t.nombre;
      end if;
    end if;
    if estado = 'falta_url_proyecto' then v_sin_url := v_sin_url || t.nombre; end if;
    return next;
  end loop;
  if cardinality(v_pausadas) > 0 then
    raise warning 'Tarea(s) pausada(s) a mano en pg_cron: % (no se reactivaron ni se quitaron). Para reactivar una: '
      'select cron.alter_job(jobid, active := true) from cron.job where jobname = ''<tarea>''; y luego '
      'select * from public.programar_tareas();', array_to_string(v_pausadas, ', ');
  end if;
  if v_cron and cardinality(v_sin_url) > 0 then
    raise warning 'Falta la dirección de esta base (secreto url_proyecto): no se programaron % tarea(s): %. '
      'Guárdela en el SQL Editor con: select * from public.guardar_url_proyecto(''https://<proyecto>.supabase.co'');',
      cardinality(v_sin_url), array_to_string(v_sin_url, ', ');
  end if;
end $$;
revoke all on function public.programar_tareas() from public, anon, authenticated;
grant execute on function public.programar_tareas() to service_role;

-- El administrador prende o apaga un módulo; sus tareas se quitan o vuelven a programar en el acto.
create or replace function public.cambiar_modulo(p_modulo text, p_activo boolean)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_tareas jsonb;
begin
  perform public.exigir_permiso(public.es_administrador(), 'Solo el administrador prende o apaga módulos.');
  if p_activo is null then raise exception 'Indique si el módulo queda activo o apagado.'; end if;
  update public.configuracion_modulos
     set activo = p_activo, actualizado_en = now(), actualizado_por = auth.uid()
   where modulo = p_modulo;
  if not found then raise exception 'El módulo «%» no existe.', coalesce(p_modulo, ''); end if;
  select coalesce(jsonb_agg(jsonb_build_object('tarea', x.tarea, 'estado', x.estado)), '[]'::jsonb)
    into v_tareas from public.programar_tareas() x;
  return jsonb_build_object('modulo', p_modulo, 'activo', p_activo, 'tareas', v_tareas);
end $$;
revoke all on function public.cambiar_modulo(text, boolean) from public, anon;
grant execute on function public.cambiar_modulo(text, boolean) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5 · La carga inicial de la SUNAT, al terminar, queda detenida también en la lista
-- ---------------------------------------------------------------------------
create or replace function public.mercado_terminar_carga_inicial()
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.tareas_programadas set encendida = false, actualizado_en = now()
   where nombre = 'mercado-sunat-inicial' and encendida;
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
  perform public.mercado_detectar_oportunidades();
end $$;
revoke all on function public.mercado_terminar_carga_inicial() from public, anon, authenticated;
grant execute on function public.mercado_terminar_carga_inicial() to service_role;

-- Lo mismo con el primer barrido de crudos de la SUNAT (C0, 20270826000300_mercado_crudos.sql): si la tarea
-- «mercado-sunat-crudos» pasó a la lista (sección 6), al terminar el barrido queda detenida y no vuelve a programarse.
create or replace function public.mercado_crudo_terminar_barrido()
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.tareas_programadas set encendida = false, actualizado_en = now()
   where nombre = 'mercado-sunat-crudos' and encendida;
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-crudos';
  end if;
end $$;
revoke all on function public.mercado_crudo_terminar_barrido() from public, anon, authenticated;
grant execute on function public.mercado_crudo_terminar_barrido() to service_role;

-- ---------------------------------------------------------------------------
-- 6 · Esta base: guardar la dirección (solo si ya está en uso) y pasar las tareas a la lista
-- ---------------------------------------------------------------------------
do $tareas$
declare
  v_urls text[];
  -- «En uso» = tiene datos de trabajo (no basta con tener usuarios: ver base_con_datos_de_trabajo()).
  v_tabla_con_datos text := public.base_con_datos_de_trabajo();
  v_en_uso boolean := v_tabla_con_datos is not null;
  v_hay_url boolean;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    -- Lo que hay hoy en pg_cron manda: mismo horario y mismo comando (solo cambia la dirección escrita).
    update public.tareas_programadas tp
       set horario = j.schedule, comando = public.tarea_sin_direccion(j.command)
      from cron.job j
     where j.jobname = tp.nombre;
    -- Las de la lista que hoy no existen (p. ej. la carga inicial de la SUNAT que ya terminó) quedan detenidas.
    update public.tareas_programadas tp set encendida = false
     where not exists (select 1 from cron.job j where j.jobname = tp.nombre);
    -- Una tarea creada a mano que llama a una función del servidor también pasa a la lista (sin módulo).
    insert into public.tareas_programadas (nombre, horario, comando, descripcion)
    select j.jobname, j.schedule, public.tarea_sin_direccion(j.command), 'Tarea que ya existía en pg_cron.'
      from cron.job j
     where j.command ~ 'https://[a-z0-9]+\.supabase\.co/functions/v1/'
       and j.jobname ~ '^[a-z0-9-]{3,60}$'
       and not exists (select 1 from public.tareas_programadas tp where tp.nombre = j.jobname);

    select array_agg(distinct substring(j.command from 'https://[a-z0-9]+\.supabase\.co'))
      into v_urls
      from cron.job j where j.command ~ 'https://[a-z0-9]+\.supabase\.co/functions/v1/';
    v_hay_url := public.url_proyecto() is not null;
    if not v_hay_url and v_en_uso and cardinality(v_urls) > 1 then
      raise exception 'Las tareas de pg_cron usan más de una dirección (%): revíselas antes de aplicar esta migración.',
        array_to_string(v_urls, ', ');
    end if;
    if not v_hay_url and v_en_uso and cardinality(v_urls) = 1
       and not exists (select 1 from pg_namespace where nspname = 'vault') then
      -- Sin Vault se quitarían las tareas que hoy funcionan: mejor no aplicar nada.
      raise exception 'Esta base no tiene Vault: no se puede guardar su dirección. No se cambió nada.';
    elsif not v_hay_url and v_en_uso and cardinality(v_urls) = 1 then
      -- Base en uso: sus tareas ya llaman a su propia dirección; se guarda tal cual (no está escrita aquí).
      execute 'select vault.create_secret($1, ''url_proyecto'', ''Dirección de esta base: la usan las tareas de pg_cron.'')'
        using v_urls[1];
      raise notice 'Se guardó la dirección de esta base en el secreto url_proyecto (la que ya usaban sus tareas; la base '
        'está en uso: public.% tiene datos).', v_tabla_con_datos;
    elsif not v_hay_url and not v_en_uso then
      raise notice 'Base nueva (sin datos de trabajo): no se guardó ninguna dirección. Las tareas que llaman funciones del '
        'servidor quedan sin programar hasta que corra select * from public.guardar_url_proyecto(''https://<proyecto>.supabase.co'');';
    end if;
  end if;
  perform public.programar_tareas();
end
$tareas$;
