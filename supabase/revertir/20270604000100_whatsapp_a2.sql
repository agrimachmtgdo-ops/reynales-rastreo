-- Revierte WhatsApp A2: vuelve el encolado y la suscripción de E3, y quita la alarma «WhatsApp urgente».
-- Borra las alarmas «WhatsApp urgente» y «Aviso de prueba» (y sus avisos) y desactiva las suscripciones de comerciales.
set search_path = public, extensions;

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
revoke all on function public.alarmas_suscribir(text, text, text, text) from public, anon;
grant execute on function public.alarmas_suscribir(text, text, text, text) to authenticated;

update public.alarma_suscripciones s set activa = false, baja_en = now(), baja_motivo = 'Reversión de WhatsApp A2'
 where s.activa and not exists (select 1 from public.usuarios u where u.id = s.usuario_id and u.perfiles && array['gerencia', 'administrador']);
delete from public.alarmas where tipo in ('whatsapp_urgente', 'aviso_prueba');
delete from public.alarma_tipos where tipo in ('whatsapp_urgente', 'aviso_prueba');
delete from public.configuracion where clave = 'whatsapp_avisos';
drop function if exists public.wa_avisos_estado();
drop function if exists public.wa_aviso_prueba();
drop function if exists public.wa_urgente_posponer(uuid);
drop function if exists public.wa_urgentes_encolar();
drop function if exists public.wa_urgentes_sincronizar();
drop function if exists public.wa_urgentes_vigentes();
drop function if exists public.wa_avisos_config();
