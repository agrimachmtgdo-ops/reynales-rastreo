-- WhatsApp A2: aviso urgente al celular.
--  · Alarma «WhatsApp urgente» en el Centro de alarmas («Pendientes»): una por conversación que espera respuesta
--    y cuyo último análisis es urgente (regla fija de A1: prospecto que quiere comprar, reclamo, cliente con pedido
--    activo que pregunta por envío o pago). Solo clientes, prospectos y sin clasificar. Se cierra sola al responder
--    o si alguien marca «No es urgente».
--  · Quién recibe el aviso en el celular:
--      en horario → quien atiende la conversación; si no se atiende en 30 min laborales, también Ronald (gerencia);
--      almuerzo, noche, domingo y feriado → solo gerencia (y se repite una vez a los 30 min si sigue abierta).
--  · Para que no moleste de más: un aviso por conversación y persona, a lo más uno cada 15 min por celular.
--  · Las comerciales pueden activar avisos en su celular (solo les llegan los de WhatsApp de sus conversaciones).
--  · «Lo veo a las 8:00» (pospone hasta la apertura) y «Enviarme un aviso de prueba».
-- No cambia tablas de origen ni la función «alarmas-push». Reversión: supabase/revertir/20270604000100_whatsapp_a2.sql
set search_path = public, extensions;

insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, orden) values
  ('whatsapp_urgente', 'WhatsApp urgente', 'urgente', 'comercial', '{comercial}', 'manual', 15),
  ('aviso_prueba', 'Aviso de prueba al celular', 'urgente', 'administracion', '{administrador}', 'manual', 999)
on conflict (tipo) do nothing;
-- «manual»: el sincronizador general no las crea ni las cierra (solo las vence a las 24 h); las maneja WhatsApp.

insert into public.configuracion (clave, valor, actualizado_en)
values ('whatsapp_avisos', '{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15}'::jsonb, now())
on conflict (clave) do nothing;

create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select '{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15}'::jsonb
         || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
$$;

-- Conversaciones con un urgente vigente (último análisis de la espera actual = urgente, sin corrección en contra).
create or replace function public.wa_urgentes_vigentes()
returns table (conversacion_id uuid, analisis_id uuid, pendiente_desde timestamptz, asignado_a uuid,
               titulo text, detalle text, quien text)
language sql stable security definer
set search_path = public as $$
  select c.id, a.id, c.pendiente_desde, c.asignado_a,
         'WhatsApp · ' || coalesce(cl.razon_social || coalesce(' (' || c.nombre_perfil || ')', ''), c.nombre_perfil, '+' || c.telefono),
         left(concat_ws(' · ', a.resumen, a.motivo_prioridad), 400),
         (select 'Atiende ' || u.nombre from public.usuarios u where u.id = c.asignado_a)
    from public.wa_conversaciones c
    left join public.clientes cl on cl.id = c.cliente_id
    cross join lateral (
      select x.* from public.wa_analisis x
       where x.conversacion_id = c.id and x.estado = 'hecho'
       order by x.hasta_momento desc limit 1
    ) a
   where c.pendiente_desde is not null
     and not c.archivada
     and (c.tipo_contacto is null or c.tipo_contacto in ('cliente', 'prospecto'))
     and coalesce(a.correccion ->> 'prioridad', a.prioridad) = 'urgente'
     and a.hasta_momento >= c.pendiente_desde
$$;

-- Crea, actualiza y cierra las alarmas «WhatsApp urgente». Una por espera: si alguien la cerró a mano,
-- no vuelve a abrirse para la misma espera.
create or replace function public.wa_urgentes_sincronizar()
returns integer language plpgsql security definer
set search_path = public as $$
declare n integer := 0; k integer;
begin
  if not exists (select 1 from public.alarma_tipos where tipo = 'whatsapp_urgente' and activa) then return 0; end if;

  with nuevas as (
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    select 'whatsapp_urgente', v.conversacion_id::text, 'urgente', 'comercial', left(v.titulo, 200), v.detalle, left(v.quien, 200),
           '/comercial/whatsapp?c=' || v.conversacion_id, v.pendiente_desde,
           jsonb_build_object('pendiente_desde', v.pendiente_desde, 'analisis_id', v.analisis_id)
      from public.wa_urgentes_vigentes() v
     where not exists (select 1 from public.alarmas a
                        where a.tipo = 'whatsapp_urgente' and a.ref_id = v.conversacion_id::text
                          and (a.estado <> 'resuelta' or (a.datos ->> 'pendiente_desde')::timestamptz = v.pendiente_desde))
    returning id
  ), ev as (insert into public.alarma_eventos (alarma_id, accion) select id, 'creada' from nuevas returning 1)
  select count(*) into k from ev;
  n := n + k;

  update public.alarmas a
     set titulo = left(v.titulo, 200), detalle = v.detalle, quien = left(v.quien, 200),
         datos = a.datos || jsonb_build_object('analisis_id', v.analisis_id)
    from public.wa_urgentes_vigentes() v
   where a.tipo = 'whatsapp_urgente' and a.ref_id = v.conversacion_id::text and a.estado <> 'resuelta'
     and (a.titulo, a.detalle, a.quien) is distinct from (left(v.titulo, 200), v.detalle, left(v.quien, 200));

  with cerradas as (
    update public.alarmas a
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
     where a.tipo = 'whatsapp_urgente' and a.estado <> 'resuelta'
       and not exists (select 1 from public.wa_urgentes_vigentes() v where v.conversacion_id::text = a.ref_id)
    returning a.id
  )
  insert into public.alarma_eventos (alarma_id, accion, nota)
  select id, 'resuelta', 'Respondida o ya no es urgente' from cerradas;
  get diagnostics k = row_count;
  return n + k;
end $$;

-- Avisos al celular de los urgentes de WhatsApp (ver reglas arriba). Devuelve cuántos puso en la cola.
create or replace function public.wa_urgentes_encolar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  cfg jsonb := public.wa_avisos_config();
  v_escalar integer := coalesce((cfg ->> 'escalar_min')::int, 30);
  v_repetir integer := coalesce((cfg ->> 'repetir_min')::int, 30);
  v_sep integer := coalesce((cfg ->> 'separacion_min')::int, 15);
  v_horario boolean := public.wa_en_horario(now());
  v_n integer;
begin
  with destinos as (
    -- 1.er aviso: en horario a quien atiende; fuera de horario (o sin responsable) a gerencia.
    select a.id as alarma_id, a.creada_en, s.id as suscripcion_id, 'urgente'::text as nivel
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and case when v_horario and c.asignado_a is not null
                then u.id = c.asignado_a
                else u.perfiles && array['gerencia', 'administrador'] and public.alarmas_suena_a(u.id) end
    union all
    -- 2.º aviso (una sola vez) a gerencia: en horario, si nadie la atendió en N min laborales;
    -- fuera de horario, repetición si sigue abierta N min después del primero.
    select a.id, a.creada_en, s.id, 'escalada'
      from public.alarmas a
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and u.perfiles && array['gerencia', 'administrador'] and public.alarmas_suena_a(u.id)
       and case when v_horario
                then public.minutos_laborales(a.creada_en, now()) >= v_escalar
                else exists (select 1 from public.alarma_push p where p.alarma_id = a.id and p.suscripcion_id = s.id
                              and p.nivel = 'urgente' and p.creado_en <= now() - make_interval(mins => v_repetir))
           end
  ), libres as (
    -- A lo más un aviso por celular cada N min: el más antiguo primero; los demás esperan su turno.
    select distinct on (d.suscripcion_id) d.*
      from destinos d
     where not exists (select 1 from public.alarma_push p
                        where p.alarma_id = d.alarma_id and p.suscripcion_id = d.suscripcion_id and p.nivel = d.nivel)
       and not exists (select 1 from public.alarma_push p
                         join public.alarmas x on x.id = p.alarma_id and x.tipo = 'whatsapp_urgente'
                        where p.suscripcion_id = d.suscripcion_id and p.creado_en > now() - make_interval(mins => v_sep))
     order by d.suscripcion_id, (d.nivel = 'urgente') desc, d.creada_en
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select alarma_id, suscripcion_id, nivel from libres
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- E3 con A2: el encolado general deja WhatsApp urgente y la prueba a sus reglas propias.
create or replace function public.alarmas_encolar_push()
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer; v_w integer := 0;
begin
  begin
    perform public.wa_urgentes_sincronizar();
    v_w := public.wa_urgentes_encolar();
  exception when others then
    raise warning 'WhatsApp urgente: %', sqlerrm;  -- nunca frena los demás avisos
  end;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.tipo not in ('whatsapp_urgente', 'aviso_prueba')
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n + v_w;
end $$;
revoke execute on function public.alarmas_encolar_push() from public, anon, authenticated;

-- Suscribirse: también las comerciales (solo les llegan los urgentes de WhatsApp de sus conversaciones).
create or replace function public.alarmas_suscribir(p_endpoint text, p_p256dh text, p_auth text, p_agente text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not (public.ve_pendientes() or exists (select 1 from public.usuarios u
                                              where u.id = auth.uid() and u.activo and u.perfiles && array['comercial'])) then
    raise exception 'Los avisos al celular son para gerencia, administración y comercial.';
  end if;
  insert into public.alarma_suscripciones (usuario_id, endpoint, p256dh, auth, agente)
  values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_agente, 200))
  on conflict (endpoint) do update
     set usuario_id = auth.uid(), p256dh = excluded.p256dh, auth = excluded.auth, agente = excluded.agente,
         activa = true, fallos = 0, baja_en = null, baja_motivo = null
  returning id into v_id;
  return v_id;
end $$;

-- «Lo veo a las 8:00»: calla la alarma de esta conversación hasta la apertura (en horario, 1 hora).
create or replace function public.wa_urgente_posponer(p_conversacion uuid)
returns timestamptz language plpgsql security definer
set search_path = public as $$
declare v_hasta timestamptz := coalesce(public.wa_proxima_apertura(), now() + interval '1 hour');
begin
  perform public.wa_exigir(p_conversacion);
  with p as (
    update public.alarmas set estado = 'pospuesta', pospuesta_hasta = v_hasta, actualizado_en = now()
     where tipo = 'whatsapp_urgente' and ref_id = p_conversacion::text and estado in ('abierta', 'en_atencion')
    returning id
  )
  insert into public.alarma_eventos (alarma_id, accion, usuario, nota)
  select id, 'pospuesta', auth.uid(), 'Lo veo a las ' || to_char(v_hasta at time zone 'America/La_Paz', 'HH24:MI') from p;
  return v_hasta;
end $$;

-- «Enviarme un aviso de prueba»: a los celulares activos de quien lo pide. Devuelve cuántos.
create or replace function public.wa_aviso_prueba()
returns integer language plpgsql security definer
set search_path = public as $$
declare v_alarma uuid; v_n integer;
begin
  if not exists (select 1 from public.alarma_suscripciones where usuario_id = auth.uid() and activa) then
    raise exception 'Este usuario no tiene avisos activados en ningún celular. Pulse primero «Activar avisos».';
  end if;
  if exists (select 1 from public.alarmas a join public.alarma_push p on p.alarma_id = a.id
              join public.alarma_suscripciones s on s.id = p.suscripcion_id and s.usuario_id = auth.uid()
             where a.tipo = 'aviso_prueba' and a.creada_en > now() - interval '1 minute') then
    raise exception 'Ya se envió una prueba hace menos de un minuto.';
  end if;
  insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, estado, resuelta_en, resuelta_como, datos)
  values ('aviso_prueba', gen_random_uuid()::text, 'urgente', 'administracion', 'Aviso de prueba',
          'Si ve esto en su celular, los avisos urgentes de WhatsApp le llegarán.', '/comercial/whatsapp/reglas',
          'resuelta', now(), 'manual', jsonb_build_object('prueba', true, 'por', auth.uid()))
  returning id into v_alarma;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select v_alarma, s.id, 'urgente' from public.alarma_suscripciones s where s.usuario_id = auth.uid() and s.activa;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Para Reglas de atención: celulares con avisos por persona (gerencia, administración y comercial).
create or replace function public.wa_avisos_estado()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'config', public.wa_avisos_config(),
    'yo', (select count(*) from public.alarma_suscripciones s where s.usuario_id = auth.uid() and s.activa),
    'personas', case when public.ve_pendientes() then coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'celulares', x.n, 'ultimo_ok', x.ok,
                                          'gerencia', u.perfiles && array['gerencia'])
                       order by (u.perfiles && array['gerencia']) desc, u.nombre)
        from public.usuarios u
        cross join lateral (select count(*) filter (where s.activa) as n, max(s.ultimo_ok_en) as ok
                              from public.alarma_suscripciones s where s.usuario_id = u.id) x
       where u.activo and u.perfiles && array['gerencia', 'comercial']), '[]'::jsonb) end,
    'semana', case when public.ve_pendientes() then (
      select jsonb_build_object('alarmas', count(distinct a.id),
                                'avisos', count(p.id) filter (where p.estado = 'enviado'),
                                'fallidos', count(p.id) filter (where p.estado = 'fallido'))
        from public.alarmas a left join public.alarma_push p on p.alarma_id = a.id
       where a.tipo = 'whatsapp_urgente' and a.creada_en > now() - interval '7 days') end)
$$;

revoke all on function public.wa_avisos_config(), public.wa_urgentes_vigentes(), public.wa_urgentes_sincronizar(),
  public.wa_urgentes_encolar() from public, anon, authenticated;
revoke all on function public.wa_urgente_posponer(uuid), public.wa_aviso_prueba(), public.wa_avisos_estado(),
  public.alarmas_suscribir(text, text, text, text) from public, anon;
grant execute on function public.wa_urgente_posponer(uuid), public.wa_aviso_prueba(), public.wa_avisos_estado(),
  public.alarmas_suscribir(text, text, text, text) to authenticated;

-- Primera vuelta (los urgentes que ya esperan quedan en Pendientes; los avisos salen con la tarea de cada minuto).
select public.wa_urgentes_sincronizar();
