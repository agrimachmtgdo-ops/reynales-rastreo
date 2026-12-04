-- W2c WhatsApp: responder desde el panel (función «whatsapp-enviar», 360dialog).
--   1. Modo de envío (configuración whatsapp_envio_modo):
--        «prueba»  (inicial) solo administración puede enviar, para probar con su propio celular;
--        «activo»  administración, gerencia y comercial;
--        «apagado» nadie (se vuelve a responder solo desde el celular).
--   2. Mensaje automático fuera de horario (whatsapp_fuera_horario_activo, apagado al inicio): se
--      enciende el mismo día que se apaga el mensaje de ausencia de la app WhatsApp Business.
--      Va una vez por conversación cada 12 h, no abre ni cierra esperas y no cuenta como respuesta.
--   3. wa_registrar_envio(): la función de envío guarda lo enviado. Una respuesta del panel mide
--      el tiempo igual que una del celular (origen «panel»); el mensaje automático no.
--   4. wa_mensajes.plantilla: nombre de la plantilla aprobada por Meta, si el envío fue con plantilla.
-- Reversión: supabase/revertir/20270425000100_whatsapp_w2c.sql.

insert into public.configuracion (clave, valor) values
  ('whatsapp_envio_modo', to_jsonb('prueba'::text)),
  ('whatsapp_fuera_horario_activo', 'false'::jsonb)
on conflict (clave) do nothing;

alter table public.wa_conversaciones add column fuera_horario_en timestamptz;
comment on column public.wa_conversaciones.fuera_horario_en is 'Último mensaje automático fuera de horario enviado (W2c).';
alter table public.wa_mensajes add column plantilla text check (plantilla is null or length(plantilla) <= 512);
comment on column public.wa_mensajes.plantilla is 'Plantilla aprobada por Meta con la que se envió (W2c).';

-- ¿Puede esta persona enviar desde el panel ahora?
create or replace function public.wa_puede_enviar()
returns boolean language sql stable security definer
set search_path = public as $$
  select case coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_envio_modo'), 'prueba')
           when 'activo' then public.wa_puede_atender()
           when 'prueba' then public.es_administrador()
           else false end
$$;

-- Cambiar el modo de envío y el mensaje fuera de horario (solo administración).
create or replace function public.wa_configurar_envio(p_modo text, p_fuera_horario boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then raise exception 'Solo administración.' using errcode = '42501'; end if;
  if p_modo is not null then
    if p_modo not in ('prueba', 'activo', 'apagado') then raise exception 'Modo de envío no válido.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_envio_modo', to_jsonb(p_modo))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_fuera_horario is not null then
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario_activo', to_jsonb(p_fuera_horario))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
end $$;

-- Guarda lo que la función «whatsapp-enviar» ya envió por 360dialog.
create or replace function public.wa_registrar_envio(
  p_conversacion uuid, p_wa_id text, p_tipo text, p_texto text, p_usuario uuid,
  p_plantilla text default null, p_automatico boolean default false)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_conv record;
  v_id uuid;
begin
  select id, telefono, bsuid into v_conv from public.wa_conversaciones where id = p_conversacion;
  if not found then raise exception 'Conversación no encontrada.'; end if;
  if coalesce(p_wa_id, '') = '' then raise exception 'Falta el identificador del mensaje.'; end if;

  if p_automatico then
    -- Fuera de horario: no abre ni cierra la espera y no entra en los tiempos.
    insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, estado, momento, plantilla)
    values (p_conversacion, p_wa_id, 'saliente', 'panel', p_tipo, p_texto, 'enviado', now(), p_plantilla)
    on conflict (wa_id) do nothing
    returning id into v_id;
    update public.wa_conversaciones set fuera_horario_en = now() where id = p_conversacion;
    return v_id;
  end if;

  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', p_wa_id, 'timestamp', extract(epoch from now())::bigint::text, 'type', 'text',
                       'text', jsonb_build_object('body', p_texto)),
    'saliente', 'panel', v_conv.telefono, null, v_conv.bsuid);
  update public.wa_mensajes set enviado_por = p_usuario, tipo = p_tipo, plantilla = p_plantilla
   where wa_id = p_wa_id
  returning id into v_id;
  return v_id;
end $$;

-- Conversaciones que deben recibir el mensaje fuera de horario ahora.
create or replace function public.wa_fuera_horario_pendientes()
returns table (conversacion_id uuid, telefono text, texto text)
language sql stable security definer
set search_path = public as $$
  select w.id, w.telefono, (select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario')
    from public.wa_conversaciones w
   where coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'whatsapp_fuera_horario_activo'), false)
     and public.minutos_laborales(now() - interval '1 minute', now()) = 0
     and w.telefono is not null
     and not w.archivada
     and w.pendiente_desde is not null
     and w.ultimo_entrante_en > now() - interval '30 minutes'
     and coalesce(w.tipo_contacto, '') <> 'interno'
     and (w.fuera_horario_en is null or w.fuera_horario_en < now() - interval '12 hours')
   order by w.ultimo_entrante_en
   limit 20
$$;

revoke all on function public.wa_puede_enviar() from public, anon;
revoke all on function public.wa_configurar_envio(text, boolean) from public, anon;
revoke all on function public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.wa_fuera_horario_pendientes() from public, anon, authenticated;
grant execute on function public.wa_puede_enviar(), public.wa_configurar_envio(text, boolean) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean),
                              public.wa_fuera_horario_pendientes() to service_role;
  end if;
end
$roles$;

-- El estado de la bandeja dice también si se puede enviar y cómo está configurado.
create or replace function public.wa_estado_bandeja()
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when not public.wa_puede_atender() then null else jsonb_build_object(
    'responsable', t.responsable,
    'respaldo', t.respaldo,
    'atiende_ahora', public.wa_responsable_actual(),
    'escalar_a', (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_a'),
    'escalar_respaldo', (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_respaldo'),
    'aviso_min', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15),
    'escalar_min', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_escalar_min'), 45),
    'abierto', public.minutos_laborales(now() - interval '1 minute', now()) > 0,
    'yo_ausente', public.wa_ausente(auth.uid()),
    'puede_configurar', public.wa_puede_configurar(),
    'es_admin', public.es_administrador(),
    'puede_enviar', public.wa_puede_enviar(),
    'envio_modo', coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_envio_modo'), 'prueba'),
    'fuera_horario_activo', coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'whatsapp_fuera_horario_activo'), false))
  end
    from (select 1) x
    left join lateral public.wa_turno_de((now() at time zone 'America/La_Paz')::date) t on true
$$;

-- ── Mensaje fuera de horario cada minuto (solo donde existen pg_cron y pg_net: Supabase) ─────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-fuera-horario-1-min';
    perform cron.schedule(
      'wa-fuera-horario-1-min',
      '* * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "fuera_horario"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.wa_fuera_horario_pendientes());
      $job$
    );
  end if;
end
$cron$;
