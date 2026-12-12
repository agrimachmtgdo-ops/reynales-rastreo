-- Revierte WhatsApp «Avisos confiables» (entrega 1): vuelven las funciones de A1, A2, A3 y P1, la escalada y la
-- supervisión de antes, y las tareas del Centro de alarmas sin el turno. Borra las alarmas nuevas de la IA.
set search_path = public, extensions;

-- Tareas del Centro de alarmas como antes.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('alarmas-1-min', 'alarmas-resumen-5-min');
    perform cron.schedule('alarmas-1-min', '* * * * *', 'select public.alarmas_sincronizar()');
    perform cron.schedule('alarmas-resumen-5-min', '*/5 * * * *', 'select public.alarmas_sincronizar(true)');
  end if;
end
$cron$;
drop function if exists public.alarmas_sincronizar_cron(boolean);

create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select '{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15}'::jsonb
         || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
$$;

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

create or replace function public.wa_resumen_avisar(p_domingo boolean default false)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_urg integer;
  v_cot integer;
  v_ton numeric;
  v_alarma uuid;
  v_n integer;
begin
  -- Domingo no se envía: el lunes cubre desde el sábado (p_domingo solo para las pruebas).
  if extract(isodow from v_dia) = 7 and not p_domingo then return 0; end if;
  if exists (select 1 from public.alarmas where tipo = 'whatsapp_resumen' and ref_id = v_dia::text) then return 0; end if;
  select desde, hasta into v_desde, v_hasta from public.wa_resumen_periodo(v_dia);
  with ult as (
    select distinct on (a.conversacion_id) a.*, w.pendiente_desde
      from public.wa_analisis a join public.wa_conversaciones w on w.id = a.conversacion_id
     where a.estado = 'hecho' and a.hasta_momento > v_desde and a.hasta_momento <= v_hasta
     order by a.conversacion_id, a.hasta_momento desc)
  select count(*) filter (where coalesce(correccion ->> 'prioridad', prioridad) = 'urgente' and pendiente_desde is not null),
         count(*) filter (where coalesce(correccion ->> 'prioridad', prioridad) <> 'urgente'
                            and coalesce(correccion ->> 'intencion', intencion) in ('cotizar', 'pedido')),
         coalesce(sum(public.wa_volumen_t(datos ->> 'volumen'))
                    filter (where coalesce(correccion ->> 'prioridad', prioridad) <> 'urgente'
                              and coalesce(correccion ->> 'intencion', intencion) in ('cotizar', 'pedido')), 0)
    into v_urg, v_cot, v_ton from ult;
  if v_urg + v_cot = 0 then return 0; end if;
  insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, estado, resuelta_en, resuelta_como, datos)
  values ('whatsapp_resumen', v_dia::text, 'decidir', 'comercial',
          left('Resumen WhatsApp: ' || concat_ws(', ',
               case when v_urg > 0 then v_urg || ' urgente' || case when v_urg > 1 then 's' else '' end || ' sin responder' end,
               case when v_cot > 0 then v_cot || ' quiere' || case when v_cot > 1 then 'n' else '' end || ' cotizar'
                                        || case when v_ton > 0 then ' (~' || round(v_ton) || ' t)' else '' end end), 200),
          'Toque para ver el orden de trabajo.', '/comercial/whatsapp/resumen', 'resuelta', now(), 'manual',
          jsonb_build_object('urgentes', v_urg, 'cotizar', v_cot, 'toneladas', v_ton))
  returning id into v_alarma;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select v_alarma, s.id, 'decidir' from public.alarma_suscripciones s
    join public.usuarios u on u.id = s.usuario_id and u.activo and 'gerencia' = any (u.perfiles)
   where s.activa;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.wa_analisis_motivo_urgente(p_conversacion uuid, p_intencion text, p_tipo_sugerido text)
returns text language sql stable security definer
set search_path = public as $$
  select case
    when p_intencion = 'reclamo' then 'Reclamo'
    when p_intencion in ('cotizar', 'pedido') and c.cliente_id is null
         and coalesce(c.tipo_contacto, p_tipo_sugerido, 'prospecto') = 'prospecto'
      then 'Prospecto nuevo que quiere comprar'
    when p_intencion in ('consulta_envio', 'consulta_pago') and jsonb_array_length(public.wa_pedidos_activos(c.cliente_id)) > 0
      then case when p_intencion = 'consulta_envio' then 'Cliente con pedido activo pregunta por su envío'
                else 'Cliente con pedido activo pregunta por su pago' end
  end
    from public.wa_conversaciones c where c.id = p_conversacion
$$;

create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
  v_escalar numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_escalar_min'), 45);
  v_esc uuid := (select nullif(valor #>> '{}', '')::uuid from public.configuracion where clave = 'whatsapp_escalar_a');
  v_esc2 uuid := (select nullif(valor #>> '{}', '')::uuid from public.configuracion where clave = 'whatsapp_escalar_respaldo');
  v_turno uuid := public.wa_responsable_actual(p_ahora);
  v_c record;
  v_min numeric;
  v_dest uuid;
  v_n integer := 0;
  v_filas integer;
begin
  -- P1 · 1.6: lo que espera sin responsable pasa a quien está de turno.
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada;
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada de un contacto sin clasificar, también.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
  loop
    v_min := public.minutos_laborales(v_c.pendiente_desde, p_ahora);
    continue when v_min < v_aviso;

    v_dest := public.wa_suplente(coalesce(v_c.asignado_a, v_turno), p_ahora);
    if v_dest is not null then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (v_c.id, 'aviso', v_c.pendiente_desde, v_dest) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;

    -- P1 · 1.3: sin clasificar avisa, pero no escala.
    continue when v_min < v_escalar or v_c.tipo_contacto is null;
    v_dest := case when v_esc is null or v_c.asignado_a = v_esc or v_turno = v_esc or public.wa_ausente(v_esc, p_ahora)
                   then coalesce(v_esc2, v_esc) else v_esc end;
    if v_dest is not null then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (v_c.id, 'escalada', v_c.pendiente_desde, v_dest) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;
  end loop;
  return v_n;
end $$;

create or replace function public.wa_escalada_actual(p_conversacion uuid, p_pendiente timestamptz)
returns table (destinatario uuid, creado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select a.destinatario, a.creado_en from public.wa_alertas a
   where public.wa_puede_ver(p_conversacion)
     and a.conversacion_id = p_conversacion and a.pendiente_desde = p_pendiente
     and a.nivel = 'escalada' and a.resuelta_en is null
   order by a.creado_en limit 1
$$;

revoke all on function public.alarmas_encolar_push(), public.wa_urgentes_encolar(), public.wa_avisos_config(),
  public.wa_analisis_motivo_urgente(uuid, text, text), public.wa_revisar_alertas(timestamptz), public.wa_resumen_avisar(boolean)
  from public, anon, authenticated;
drop function if exists public.wa_avisos_guardar(uuid[]);
drop function if exists public.wa_ia_vigilar();
drop function if exists public.wa_avisos_push(uuid, text);
drop function if exists public.wa_ia_fallos_seguidos();
drop function if exists public.wa_rafaga_habla_de_transporte(uuid);
drop function if exists public.wa_cliente_con_envio_reciente(uuid);
drop function if exists public.wa_escalada_destinos(uuid, numeric, timestamptz);
drop function if exists public.wa_suplente_del_dia(uuid, timestamptz);
drop function if exists public.wa_escalar_final();
drop function if exists public.wa_avisos_reciben();

delete from public.wa_alertas where nivel = 'gerencia';
alter table public.wa_alertas drop constraint if exists wa_alertas_nivel_check;
alter table public.wa_alertas add constraint wa_alertas_nivel_check check (nivel in ('aviso', 'escalada'));

delete from public.alarmas where tipo in ('whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos');
delete from public.alarma_tipos where tipo in ('whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos');

-- Escalada y supervisión de antes.
update public.configuracion c set valor = (select valor -> 'antes_e1' -> 'escalar_min' from public.configuracion where clave = 'whatsapp_avisos')
 where c.clave = 'whatsapp_escalar_min'
   and (select valor -> 'antes_e1' -> 'escalar_min' from public.configuracion where clave = 'whatsapp_avisos') is not null;
update public.configuracion c set valor = (select valor -> 'antes_e1' -> 'escalar_a' from public.configuracion where clave = 'whatsapp_avisos')
 where c.clave = 'whatsapp_escalar_a'
   and (select valor -> 'antes_e1' -> 'escalar_a' from public.configuracion where clave = 'whatsapp_avisos') is not null;
update public.configuracion set valor = valor - 'antes_e1' - 'reciben' where clave = 'whatsapp_avisos';
