-- W2b WhatsApp: lo que la bandeja necesita leer y que hoy solo ve el administrador.
--   1. wa_equipo(): nombres de quienes atienden (comercial, gerencia, administración) y si están
--      ausentes. La tabla usuarios solo deja ver la propia ficha; sin esto, Isabel no vería a quién
--      pasar una conversación ni quién está de turno.
--   2. wa_estado_bandeja(): turno de hoy, a quién se escala, los minutos de aviso y escalada, si
--      ahora es horario de atención y si quien consulta está ausente.
--   3. wa_esperas(): minutos de horario laboral de cada conversación que espera respuesta y que la
--      persona puede ver (respeta las reglas de acceso: corre con los permisos de quien consulta).
--   4. wa_ultimos_mensajes(ids): el último mensaje de cada conversación de la lista (también con
--      los permisos de quien consulta).
-- Sin tablas ni columnas nuevas. Reversión: supabase/revertir/20270424000100_whatsapp_w2b.sql.

create or replace function public.wa_equipo()
returns table (id uuid, nombre text, perfiles text[], ausente boolean)
language sql stable security definer
set search_path = public as $$
  select u.id, coalesce(nullif(btrim(u.nombre), ''), 'Sin nombre'), u.perfiles::text[], public.wa_ausente(u.id)
    from public.usuarios u
   where public.wa_puede_atender()
     and u.activo
     and u.perfiles && array['comercial', 'gerencia', 'administrador']
   order by 2
$$;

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
    'puede_configurar', public.wa_puede_configurar())
  end
    from (select 1) x
    left join lateral public.wa_turno_de((now() at time zone 'America/La_Paz')::date) t on true
$$;

create or replace function public.wa_esperas()
returns table (conversacion_id uuid, minutos numeric)
language sql stable security invoker
set search_path = public as $$
  select w.id, public.minutos_laborales(w.pendiente_desde, now())
    from public.wa_conversaciones w
   where w.pendiente_desde is not null and not w.archivada
$$;

create or replace function public.wa_ultimos_mensajes(p_ids uuid[])
returns table (conversacion_id uuid, direccion text, tipo text, texto text, nombre_archivo text, estado text, momento timestamptz)
language sql stable security invoker
set search_path = public as $$
  select u.conversacion_id, u.direccion, u.tipo, u.texto, u.nombre_archivo, u.estado, u.momento
    from unnest(coalesce(p_ids, '{}'::uuid[])) as i(id)
    cross join lateral (
      select m.conversacion_id, m.direccion, m.tipo, m.texto, m.nombre_archivo, m.estado, m.momento
        from public.wa_mensajes m
       where m.conversacion_id = i.id and m.borrado_en is null
       order by m.momento desc
       limit 1) u
$$;

revoke all on function public.wa_equipo() from public, anon;
revoke all on function public.wa_estado_bandeja() from public, anon;
revoke all on function public.wa_esperas() from public, anon;
revoke all on function public.wa_ultimos_mensajes(uuid[]) from public, anon;
grant execute on function public.wa_equipo(), public.wa_estado_bandeja(), public.wa_esperas(),
  public.wa_ultimos_mensajes(uuid[]) to authenticated;
