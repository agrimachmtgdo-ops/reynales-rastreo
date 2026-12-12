-- WhatsApp · Entrega 1 «Avisos confiables» (informe de QA 2026-12-06, diseño aprobado por Ronald 2026-12-07).
--  1. Quién recibe fuera de horario: lista elegida en Reglas de atención (whatsapp_avisos.reciben; al inicio solo
--     Ronald). Antes sonaba a toda gerencia y administración, y a Ronald (administrador) en la práctica no le llegaba
--     nada porque «alarmas_suena_a» se lo daba solo a gerencia. La misma lista recibe el resumen de las 7:30 (antes
--     solo perfil gerencia: el 7-dic no le llegó) y las alarmas nuevas de la IA (punto 4).
--  2. Una sola escalada para bandeja y celular: a los N min laborales (30) pasa a la suplente del día (la pareja del
--     turno: días de Rosalia → Isabel, días de Isabel → Rosalia); a los 2·N min, a quien se elija en «Después pasa a»
--     (Ronald). La bandeja escalaba a los 45 min a Rosalia y el celular a los 30 min a gerencia.
--  3. Urgente ampliado: cliente con camión o envío en los últimos 15 días que pregunta por él (aunque no tenga pedido
--     cargado), y mensaje de un cliente que habla de chofer, camión, descarga o frontera.
--  4. Gasto de la IA: aviso al 80 % del límite, alarma cuando se apaga por el límite y se vuelve a encender sola el
--     día 1 si la apagó el límite. Alarma si fallan 3 análisis o 3 audios seguidos.
--  5. Arreglo interno: las dos tareas del Centro de alarmas (cada minuto y cada 5 min) ya no corren a la vez (choque
--     «alarmas_viva» del 6-dic 03:20 UTC).
-- Reversión: supabase/revertir/20270620000100_whatsapp_avisos_confiables.sql
set search_path = public, extensions;

-- ── 1. Configuración ────────────────────────────────────────────────────────────────────────
-- Guarda lo de antes (para la reversión) y deja: escalada 30 min, «después pasa a» = respaldo actual (Ronald),
-- reciben fuera de horario = ese mismo usuario.
insert into public.configuracion (clave, valor, actualizado_en)
values ('whatsapp_avisos', '{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15}'::jsonb, now())
on conflict (clave) do nothing;

update public.configuracion c
   set valor = c.valor
       || jsonb_build_object('antes_e1', jsonb_build_object(
            'escalar_min', (select valor from public.configuracion where clave = 'whatsapp_escalar_min'),
            'escalar_a', (select valor from public.configuracion where clave = 'whatsapp_escalar_a')))
       || jsonb_build_object('reciben', coalesce(
            (select jsonb_build_array(u.id::text) from public.usuarios u
              where u.activo and u.id::text = (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_respaldo')),
            (select jsonb_agg(u.id::text) from public.usuarios u where u.activo and u.perfiles && array['gerencia']),
            '[]'::jsonb)),
       actualizado_en = now()
 where c.clave = 'whatsapp_avisos' and not (c.valor ? 'reciben');

insert into public.configuracion (clave, valor, actualizado_en) values ('whatsapp_escalar_min', '30'::jsonb, now())
on conflict (clave) do update set valor = '30'::jsonb, actualizado_en = now();

update public.configuracion set valor = r.valor, actualizado_en = now()
  from (select valor from public.configuracion where clave = 'whatsapp_escalar_respaldo' and nullif(valor #>> '{}', '') is not null) r
 where clave = 'whatsapp_escalar_a';

-- Configuración de avisos: escalar_min sale de whatsapp_escalar_min (la misma de la bandeja).
create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select ('{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15, "reciben": []}'::jsonb
          || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
          || jsonb_build_object('escalar_min',
               coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'whatsapp_escalar_min'), 30)))
         - 'antes_e1'
$$;

-- Quién recibe fuera de horario (y el resumen 7:30 y las alarmas de la IA): solo usuarios activos.
create or replace function public.wa_avisos_reciben()
returns uuid[] language sql stable security definer
set search_path = public as $$
  select coalesce(array_agg(u.id order by u.nombre), '{}')
    from public.usuarios u
   where u.activo
     and u.id::text in (select jsonb_array_elements_text(coalesce(public.wa_avisos_config() -> 'reciben', '[]'::jsonb)))
$$;

-- Último escalón («después pasa a»): whatsapp_escalar_a, o el respaldo si no hay.
create or replace function public.wa_escalar_final()
returns uuid language sql stable security definer
set search_path = public as $$
  select coalesce(
    (select u.id from public.usuarios u where u.activo
        and u.id::text = (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_a')),
    (select u.id from public.usuarios u where u.activo
        and u.id::text = (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_respaldo')))
$$;

-- Suplente del día de quien atiende: su pareja de turno de hoy (responsable ↔ respaldo). Si quien atiende no es del
-- turno, el responsable del día. Nulo si no hay otra persona disponible.
create or replace function public.wa_suplente_del_dia(p_atiende uuid, p_momento timestamptz default now())
returns uuid language plpgsql stable security definer
set search_path = public as $$
declare
  v_resp uuid;
  v_resp2 uuid;
  v_otro uuid;
begin
  select responsable, respaldo into v_resp, v_resp2 from public.wa_turno_de((p_momento at time zone 'America/La_Paz')::date);
  v_otro := case when p_atiende is not null and p_atiende = v_resp then v_resp2
                 when p_atiende is not null and p_atiende = v_resp2 then v_resp
                 when v_resp is distinct from p_atiende then v_resp
                 else v_resp2 end;
  if v_otro is null or v_otro = p_atiende or public.wa_ausente(v_otro, p_momento) then return null; end if;
  return v_otro;
end $$;

-- La escalada de una espera de p_min minutos laborales: a la suplente del día a los N min y a «después pasa a» a
-- los 2·N min. Sin suplente, a los N min va directo al último escalón. Nunca a quien ya atiende.
create or replace function public.wa_escalada_destinos(p_atiende uuid, p_min numeric, p_momento timestamptz default now())
returns table (destinatario uuid, nivel text) language plpgsql stable security definer
set search_path = public as $$
declare
  v_esc numeric := coalesce((public.wa_avisos_config() ->> 'escalar_min')::numeric, 30);
  v_sup uuid;
  v_fin uuid := public.wa_escalar_final();
begin
  if p_min < v_esc then return; end if;
  v_sup := public.wa_suplente_del_dia(p_atiende, p_momento);
  if v_sup is not null and v_sup is distinct from v_fin then
    destinatario := v_sup; nivel := 'escalada'; return next;
    if p_min >= 2 * v_esc and v_fin is not null and v_fin is distinct from p_atiende then
      destinatario := v_fin; nivel := 'gerencia'; return next;
    end if;
  elsif v_fin is not null and v_fin is distinct from p_atiende then
    destinatario := v_fin; nivel := 'escalada'; return next;
  end if;
end $$;

-- ── 2. Bandeja: una sola escalada ───────────────────────────────────────────────────────────
alter table public.wa_alertas drop constraint if exists wa_alertas_nivel_check;
alter table public.wa_alertas add constraint wa_alertas_nivel_check check (nivel in ('aviso', 'escalada', 'gerencia'));
comment on column public.wa_alertas.nivel is 'aviso (a quien atiende), escalada (suplente del día, N min), gerencia («después pasa a», 2·N min).';

create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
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
    continue when v_c.tipo_contacto is null;
    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
    select v_c.id, d.nivel, v_c.pendiente_desde, d.destinatario
      from public.wa_escalada_destinos(coalesce(v_c.asignado_a, v_turno), v_min, p_ahora) d
    on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;
  return v_n;
end $$;

-- La bandeja muestra la última escalada (suplente o «después pasa a»).
create or replace function public.wa_escalada_actual(p_conversacion uuid, p_pendiente timestamptz)
returns table (destinatario uuid, creado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select a.destinatario, a.creado_en from public.wa_alertas a
   where public.wa_puede_ver(p_conversacion)
     and a.conversacion_id = p_conversacion and a.pendiente_desde = p_pendiente
     and a.nivel in ('escalada', 'gerencia') and a.resuelta_en is null
   order by a.creado_en desc, a.nivel = 'gerencia' desc limit 1
$$;

-- ── 3. Urgente ampliado ─────────────────────────────────────────────────────────────────────
-- ¿El cliente tuvo un camión (misión) o un envío programado en los últimos 15 días (o en los próximos 3)?
create or replace function public.wa_cliente_con_envio_reciente(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select p_cliente is not null and (
    exists (select 1 from public.misiones m
             where m.cliente_id = p_cliente and m.creado_en >= now() - interval '15 days')
    or exists (select 1 from public.programa_envios e join public.pedidos p on p.id = e.pedido_id
                where p.cliente_id = p_cliente
                  and e.fecha_carga_planificada between (now() at time zone 'America/La_Paz')::date - 15
                                                    and (now() at time zone 'America/La_Paz')::date + 3))
$$;

-- ¿Los mensajes del cliente en la ráfaga que se analiza hablan de chofer, camión, descarga o frontera?
create or replace function public.wa_rafaga_habla_de_transporte(p_conversacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  with r as (
    select coalesce((select a.desde_momento from public.wa_analisis a
                      where a.conversacion_id = p_conversacion and a.estado = 'pendiente'
                      order by a.hasta_momento desc limit 1), now() - interval '2 hours') as desde,
           coalesce((select a.hasta_momento from public.wa_analisis a
                      where a.conversacion_id = p_conversacion and a.estado = 'pendiente'
                      order by a.hasta_momento desc limit 1), now()) as hasta
  )
  select exists (
    select 1 from public.wa_mensajes m, r
     where m.conversacion_id = p_conversacion and m.direccion = 'entrante'
       and m.momento between r.desde - interval '1 second' and r.hasta + interval '1 second'
       and public.wa_normalizar(concat_ws(' ', m.texto, m.transcripcion))
           ~ '(^| )(chofer|choferes|conductor|camion|camiones|descarga|descargar|descargo|frontera)( |$)')
$$;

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
    when p_intencion = 'consulta_envio' and public.wa_cliente_con_envio_reciente(c.cliente_id)
      then 'Cliente con camión o envío reciente pregunta por él'
    when c.cliente_id is not null and coalesce(c.tipo_contacto, 'cliente') = 'cliente'
         and p_intencion not in ('cierre', 'proveedor', 'interno')
         and public.wa_rafaga_habla_de_transporte(c.id)
      then 'Cliente habla de chofer, camión, descarga o frontera'
  end
    from public.wa_conversaciones c where c.id = p_conversacion
$$;

-- ── 4. Celular: misma escalada y lista de fuera de horario ──────────────────────────────────
create or replace function public.wa_urgentes_encolar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  cfg jsonb := public.wa_avisos_config();
  v_repetir integer := coalesce((cfg ->> 'repetir_min')::int, 30);
  v_sep integer := coalesce((cfg ->> 'separacion_min')::int, 15);
  v_horario boolean := public.wa_en_horario(now());
  v_reciben uuid[] := public.wa_avisos_reciben();
  v_turno uuid := public.wa_responsable_actual(now());
  v_n integer;
begin
  with destinos as (
    -- 1.er aviso: en horario a quien atiende (o al turno); fuera de horario a la lista «quién recibe».
    select a.id as alarma_id, a.creada_en, s.id as suscripcion_id, 'urgente'::text as nivel
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and case when v_horario and coalesce(c.asignado_a, v_turno) is not null
                then u.id = coalesce(c.asignado_a, v_turno)
                else u.id = any (v_reciben) end
    union all
    -- En horario: la misma escalada de la bandeja (suplente del día a los N min, «después pasa a» a los 2·N).
    select a.id, a.creada_en, s.id, 'escalada'
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      cross join lateral public.wa_escalada_destinos(coalesce(c.asignado_a, v_turno),
                                                     public.minutos_laborales(a.creada_en, now())) d
      join public.alarma_suscripciones s on s.activa and s.usuario_id = d.destinatario
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
    union all
    -- Fuera de horario: se repite una vez a la lista si sigue abierta N min después del primero.
    select a.id, a.creada_en, s.id, 'escalada'
      from public.alarmas a
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where not v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and u.id = any (v_reciben)
       and exists (select 1 from public.alarma_push p where p.alarma_id = a.id and p.suscripcion_id = s.id
                    and p.nivel = 'urgente' and p.creado_en <= now() - make_interval(mins => v_repetir))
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

-- ── 5. Alarmas de la IA: gasto, apagado por límite y fallos seguidos ───────────────────────
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, orden) values
  ('whatsapp_ia_gasto', 'Análisis IA: 80 % del límite de gasto', 'decidir', 'comercial', '{gerencia,administrador}', 'manual', 17),
  ('whatsapp_ia_apagada', 'Análisis IA apagado por límite', 'urgente', 'comercial', '{gerencia,administrador}', 'manual', 18),
  ('whatsapp_ia_fallos', 'Análisis IA o audios con fallos seguidos', 'urgente', 'comercial', '{gerencia,administrador}', 'manual', 19)
on conflict (tipo) do nothing;

-- Fallos seguidos desde el último acierto: análisis y transcripción de audios.
create or replace function public.wa_ia_fallos_seguidos()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'analisis', (select count(*) from public.wa_analisis x
                  where x.estado = 'error'
                    and x.creado_en > coalesce((select max(h.creado_en) from public.wa_analisis h where h.estado = 'hecho'), '-infinity')),
    'audios', (select count(*) from public.wa_mensajes m
                where m.tipo = 'audio' and m.transcripcion_error is not null and m.transcripcion_error <> 'Audio sin voz.'
                  and m.momento > now() - interval '30 days'
                  and m.momento > coalesce((select max(k.momento) from public.wa_mensajes k
                                             where k.tipo = 'audio' and (k.transcripcion is not null or k.transcripcion_error = 'Audio sin voz.')),
                                           '-infinity')),
    'ultimo_error_analisis', (select left(x.error, 160) from public.wa_analisis x where x.estado = 'error' order by x.creado_en desc limit 1),
    'ultimo_error_audio', (select left(m.transcripcion_error, 160) from public.wa_mensajes m
                            where m.tipo = 'audio' and m.transcripcion_error is not null and m.transcripcion_error <> 'Audio sin voz.'
                            order by m.momento desc limit 1))
$$;

-- Pone una alarma en el celular de la lista «quién recibe».
create or replace function public.wa_avisos_push(p_alarma uuid, p_nivel text)
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer;
begin
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select p_alarma, s.id, p_nivel from public.alarma_suscripciones s
   where s.activa and s.usuario_id = any (public.wa_avisos_reciben())
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Cada minuto (dentro de alarmas_encolar_push): vigila el gasto y los fallos de la IA.
create or replace function public.wa_ia_vigilar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  cfg jsonb := public.wa_analisis_config();
  v_activo boolean := coalesce((cfg ->> 'activo')::boolean, false);
  v_motivo text := cfg ->> 'apagado_motivo';
  v_limite numeric := coalesce((cfg ->> 'limite_usd')::numeric, 50);
  v_gasto numeric := public.wa_analisis_gasto_mes();
  v_inicio_mes timestamptz := date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz';
  v_mes text := to_char(now() at time zone 'America/La_Paz', 'YYYY-MM');
  v_fallos jsonb := public.wa_ia_fallos_seguidos();
  v_id uuid;
  v_n integer := 0;
begin
  -- Día 1: si lo apagó el límite (no una persona) y ya hay saldo en el mes nuevo, se vuelve a encender.
  if not v_activo and v_motivo = 'limite' and coalesce((cfg ->> 'apagado_en')::timestamptz, '-infinity') < v_inicio_mes
     and v_gasto < v_limite then
    update public.configuracion
       set valor = valor || jsonb_build_object('activo', true, 'apagado_motivo', null, 'reencendido_en', now()),
           actualizado_en = now()
     where clave = 'whatsapp_analisis';
    v_activo := true;
  end if;
  if v_activo then
    with r as (
      update public.alarmas set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
       where tipo = 'whatsapp_ia_apagada' and estado <> 'resuelta' returning id)
    insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'resuelta', 'El análisis volvió a encenderse' from r;
  end if;

  -- 80 % del límite: una vez por mes.
  if v_activo and v_gasto >= 0.8 * v_limite
     and not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_gasto' and ref_id = v_mes) then
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, desde, datos)
    values ('whatsapp_ia_gasto', v_mes, 'decidir', 'comercial',
            'Análisis IA: ' || round(100 * v_gasto / nullif(v_limite, 0)) || ' % del límite del mes',
            'Gastado US$ ' || round(v_gasto, 2) || ' de US$ ' || v_limite || '. Al llegar al límite se apaga solo. Suba el límite en Reglas de atención si hace falta.',
            '/comercial/whatsapp/reglas', now(), jsonb_build_object('gasto', v_gasto, 'limite', v_limite))
    returning id into v_id;
    insert into public.alarma_eventos (alarma_id, accion) values (v_id, 'creada');
    v_n := v_n + public.wa_avisos_push(v_id, 'decidir');
  end if;

  -- Apagado por el límite.
  if not v_activo and v_motivo = 'limite'
     and not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_apagada' and estado <> 'resuelta') then
    v_id := null;
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, desde, datos)
    values ('whatsapp_ia_apagada', v_mes, 'urgente', 'comercial', 'Análisis IA apagado: llegó al límite de gasto',
            'Los mensajes nuevos no se analizan ni avisan urgentes. Suba el límite en Reglas de atención o espere al día 1.',
            '/comercial/whatsapp/reglas', coalesce((cfg ->> 'apagado_en')::timestamptz, now()),
            jsonb_build_object('gasto', v_gasto, 'limite', v_limite))
    on conflict do nothing
    returning id into v_id;
    if v_id is not null then
      insert into public.alarma_eventos (alarma_id, accion) values (v_id, 'creada');
      v_n := v_n + public.wa_avisos_push(v_id, 'urgente');
    end if;
  end if;

  -- 3 fallos seguidos (análisis o audios). Se cierra sola con el siguiente acierto.
  if coalesce((v_fallos ->> 'analisis')::int, 0) >= 3 or coalesce((v_fallos ->> 'audios')::int, 0) >= 3 then
    if not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_fallos' and estado <> 'resuelta') then
      v_id := null;
      insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, desde, datos)
      values ('whatsapp_ia_fallos', to_char(now(), 'YYYYMMDDHH24MISS'), 'urgente', 'comercial',
              case when coalesce((v_fallos ->> 'analisis')::int, 0) >= 3
                   then 'Análisis IA: ' || (v_fallos ->> 'analisis') || ' fallos seguidos'
                   else 'Audios de WhatsApp: ' || (v_fallos ->> 'audios') || ' fallos seguidos' end,
              left(coalesce(case when coalesce((v_fallos ->> 'analisis')::int, 0) >= 3 then v_fallos ->> 'ultimo_error_analisis'
                                 else v_fallos ->> 'ultimo_error_audio' end, 'Error desconocido')
                   || '. Puede faltar saldo o una clave vencida (Anthropic u OpenAI).', 400),
              '/comercial/whatsapp/reglas', now(), v_fallos)
      on conflict do nothing
      returning id into v_id;
      if v_id is not null then
        insert into public.alarma_eventos (alarma_id, accion) values (v_id, 'creada');
        v_n := v_n + public.wa_avisos_push(v_id, 'urgente');
      end if;
    end if;
  else
    with r as (
      update public.alarmas set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
       where tipo = 'whatsapp_ia_fallos' and estado <> 'resuelta' returning id)
    insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'resuelta', 'Volvió a funcionar' from r;
  end if;
  return v_n;
end $$;

-- Encolado general (E3 + A2): suma la vigilancia de la IA; las alarmas de WhatsApp van solo por sus reglas.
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
  begin
    v_w := v_w + public.wa_ia_vigilar();
  exception when others then
    raise warning 'WhatsApp IA: %', sqlerrm;
  end;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.tipo not in ('whatsapp_urgente', 'aviso_prueba', 'whatsapp_resumen',
                        'whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos')
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n + v_w;
end $$;
revoke execute on function public.alarmas_encolar_push() from public, anon, authenticated;

-- ── 6. Resumen de las 7:30 a la lista «quién recibe» ───────────────────────────────────────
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
  return public.wa_avisos_push(v_alarma, 'decidir');
end $$;

-- ── 7. Reglas de atención: guardar la lista y ver el estado ────────────────────────────────
create or replace function public.wa_avisos_guardar(p_reciben uuid[])
returns void language plpgsql security definer
set search_path = public as $$
declare v_validos uuid[];
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  select coalesce(array_agg(u.id), '{}') into v_validos from public.usuarios u
   where u.id = any (coalesce(p_reciben, '{}')) and u.activo and u.perfiles && array['gerencia', 'administrador', 'comercial'];
  if cardinality(v_validos) = 0 then
    raise exception 'Marque al menos una persona: si no, ningún urgente de la noche le llegaría a nadie.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('whatsapp_avisos', jsonb_build_object('reciben', to_jsonb(v_validos::text[])), now())
  on conflict (clave) do update
     set valor = public.configuracion.valor || jsonb_build_object('reciben', to_jsonb(v_validos::text[])), actualizado_en = now();
end $$;

create or replace function public.wa_avisos_estado()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'config', public.wa_avisos_config(),
    'yo', (select count(*) from public.alarma_suscripciones s where s.usuario_id = auth.uid() and s.activa),
    'reciben', to_jsonb(public.wa_avisos_reciben()),
    'final', public.wa_escalar_final(),
    'personas', case when public.ve_pendientes() then coalesce((
      select jsonb_agg(jsonb_build_object('id', u.id, 'nombre', u.nombre, 'celulares', x.n, 'ultimo_ok', x.ok,
                                          'gerencia', u.perfiles && array['gerencia'],
                                          'perfiles', to_jsonb(u.perfiles),
                                          'recibe', u.id = any (public.wa_avisos_reciben()))
                       order by (u.id = any (public.wa_avisos_reciben())) desc, u.nombre)
        from public.usuarios u
        cross join lateral (select count(*) filter (where s.activa) as n, max(s.ultimo_ok_en) as ok
                              from public.alarma_suscripciones s where s.usuario_id = u.id) x
       where u.activo and u.perfiles && array['gerencia', 'administrador', 'comercial']), '[]'::jsonb) end,
    'fallos', case when public.ve_pendientes() then public.wa_ia_fallos_seguidos() end,
    'semana', case when public.ve_pendientes() then (
      select jsonb_build_object('alarmas', count(distinct a.id),
                                'avisos', count(p.id) filter (where p.estado = 'enviado'),
                                'fallidos', count(p.id) filter (where p.estado = 'fallido'))
        from public.alarmas a left join public.alarma_push p on p.alarma_id = a.id
       where a.tipo = 'whatsapp_urgente' and a.creada_en > now() - interval '7 days') end)
$$;

-- ── 8. Centro de alarmas: las dos tareas ya no corren a la vez ─────────────────────────────
create or replace function public.alarmas_sincronizar_cron(p_todas boolean default false)
returns integer language plpgsql security definer
set search_path = public as $$
begin
  -- Espera a que termine la otra vuelta (cada minuto y cada 5 min chocaban: «alarmas_viva»).
  perform pg_advisory_xact_lock(hashtext('alarmas_sincronizar'));
  return public.alarmas_sincronizar(p_todas);
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('alarmas-1-min', 'alarmas-resumen-5-min');
    perform cron.schedule('alarmas-1-min', '* * * * *', 'select public.alarmas_sincronizar_cron()');
    perform cron.schedule('alarmas-resumen-5-min', '*/5 * * * *', 'select public.alarmas_sincronizar_cron(true)');
  end if;
end
$cron$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.wa_avisos_config(), public.wa_avisos_reciben(), public.wa_escalar_final(),
  public.wa_suplente_del_dia(uuid, timestamptz), public.wa_escalada_destinos(uuid, numeric, timestamptz),
  public.wa_cliente_con_envio_reciente(uuid), public.wa_rafaga_habla_de_transporte(uuid),
  public.wa_ia_fallos_seguidos(), public.wa_avisos_push(uuid, text), public.wa_ia_vigilar(),
  public.wa_urgentes_encolar(), public.wa_resumen_avisar(boolean), public.alarmas_sincronizar_cron(boolean),
  public.wa_analisis_motivo_urgente(uuid, text, text), public.wa_revisar_alertas(timestamptz)
  from public, anon, authenticated;
revoke all on function public.wa_avisos_guardar(uuid[]), public.wa_avisos_estado() from public, anon;
grant execute on function public.wa_avisos_guardar(uuid[]), public.wa_avisos_estado() to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_resumen_avisar(boolean) to service_role;
  end if;
end
$roles$;
