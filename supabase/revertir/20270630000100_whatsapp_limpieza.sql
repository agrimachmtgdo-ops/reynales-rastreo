-- Reversión de 20270630000100_whatsapp_limpieza (entrega 2): vuelve a las funciones de A1/A1b/A1c.
-- Quita el costo guardado de los audios (columnas nuevas) y el motivo «no_comercial» (esos registros pasan a «otro»).
-- Las esperas que se cerraron no se reabren.

drop trigger if exists wa_conversacion_no_comercial on public.wa_conversaciones;
drop function if exists public.wa_conversacion_no_comercial();
update public.wa_sin_respuesta set motivo = 'otro' where motivo = 'no_comercial';
alter table public.wa_sin_respuesta drop constraint if exists wa_sin_respuesta_motivo_check;
alter table public.wa_sin_respuesta add constraint wa_sin_respuesta_motivo_check
  check (motivo in ('cerro', 'llamada', 'otro_numero', 'otro', 'automatico', 'analisis'));

drop function if exists public.wa_analisis_reintentar(uuid);
drop function if exists public.wa_analisis_fallidos();
update public.wa_analisis set intentos = 3 where estado = 'error' and intentos = 0;

create or replace function public.wa_analisis_candidatas()
returns table (conversacion_id uuid, desde_momento timestamptz, hasta_momento timestamptz, hasta_mensaje uuid, mensajes integer)
language sql stable security definer
set search_path = public as $$
  with cfg as (
    select greatest(now() - interval '24 hours',
                    coalesce((public.wa_analisis_config() ->> 'activado_en')::timestamptz - interval '12 hours', now() - interval '24 hours')) as desde
  ),
  conv as (
    select c.id,
           greatest((select c2.desde from cfg c2),
                    coalesce((select max(a.hasta_momento) from public.wa_analisis a
                               where a.conversacion_id = c.id and (a.estado <> 'error' or a.intentos >= 3)), '-infinity')) as analizado
      from public.wa_conversaciones c
     where (c.tipo_contacto is null or c.tipo_contacto in ('cliente', 'prospecto'))
       and c.ultimo_entrante_en > (select desde from cfg)
       and c.ultimo_entrante_en <= now() - interval '20 seconds'
  )
  select v.id, r.desde_momento, r.hasta_momento, r.hasta_mensaje, r.mensajes
    from conv v
    cross join lateral (
      select min(m.momento) as desde_momento, max(m.momento) as hasta_momento, count(*)::int as mensajes,
             (array_agg(m.id order by m.momento desc))[1] as hasta_mensaje,
             count(*) filter (where m.media_estado in ('pendiente', 'descargando')
                                 or (m.media_estado = 'fallido' and m.media_intentos < 5)) as media_pendiente
        from public.wa_mensajes m
       where m.conversacion_id = v.id and m.direccion = 'entrante' and m.borrado_en is null and m.momento > v.analizado
    ) r
   where r.mensajes > 0
     and (r.media_pendiente = 0 or r.hasta_momento < now() - interval '10 minutes')
$$;

create or replace function public.wa_analisis_tomar(p_limite integer default 8)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  v_c record;
  v_id uuid;
  v_conv public.wa_conversaciones;
  v_salida jsonb := '[]'::jsonb;
  v_cliente text;
  v_prospecto jsonb;
begin
  if not coalesce((v_cfg ->> 'activo')::boolean, false) then return '[]'::jsonb; end if;
  if public.wa_analisis_gasto_mes() >= coalesce((v_cfg ->> 'limite_usd')::numeric, 50) then
    update public.configuracion
       set valor = valor || jsonb_build_object('activo', false, 'apagado_motivo', 'limite', 'apagado_en', now())
     where clave = 'whatsapp_analisis';
    return '[]'::jsonb;
  end if;
  -- Los que quedaron colgados (la función se cortó) pasan a error para reintentar.
  update public.wa_analisis set estado = 'error', error = 'Sin respuesta de la función (se reintenta).'
   where estado = 'pendiente' and creado_en < now() - interval '5 minutes';

  for v_c in select * from public.wa_analisis_candidatas() order by hasta_momento limit greatest(1, least(coalesce(p_limite, 8), 20)) loop
    -- Un error anterior de la misma ráfaga se reintenta en la misma fila.
    update public.wa_analisis a
       set estado = 'pendiente', intentos = a.intentos + 1, error = null, creado_en = now(),
           hasta_mensaje = v_c.hasta_mensaje, hasta_momento = v_c.hasta_momento, mensajes = v_c.mensajes
     where a.conversacion_id = v_c.conversacion_id and a.estado = 'error' and a.intentos < 3
       and a.desde_momento = v_c.desde_momento
    returning a.id into v_id;
    if v_id is null then
      insert into public.wa_analisis (conversacion_id, hasta_mensaje, desde_momento, hasta_momento, mensajes, fuera_horario)
      values (v_c.conversacion_id, v_c.hasta_mensaje, v_c.desde_momento, v_c.hasta_momento, v_c.mensajes,
              not public.wa_en_horario(v_c.hasta_momento))
      returning id into v_id;
    end if;

    select * into v_conv from public.wa_conversaciones where id = v_c.conversacion_id;
    select razon_social into v_cliente from public.clientes where id = v_conv.cliente_id;
    select jsonb_build_object('empresa', p.empresa, 'estado', p.estado, 'pais', p.pais) into v_prospecto
      from public.prospectos p where p.conversacion_id = v_conv.id order by p.creado_en desc limit 1;

    v_salida := v_salida || jsonb_build_array(jsonb_build_object(
      'analisis_id', v_id,
      'ahora_la_paz', to_char(now() at time zone 'America/La_Paz', 'Dy DD/MM/YYYY HH24:MI'),
      'en_horario', public.wa_en_horario(now()),
      'contacto', jsonb_build_object(
        'nombre_perfil', v_conv.nombre_perfil,
        'prefijo_telefono', case when v_conv.telefono like '591%' then '591 (Bolivia)'
                                 when v_conv.telefono like '51%' then '51 (Perú)'
                                 when v_conv.telefono like '56%' then '56 (Chile)'
                                 when v_conv.telefono like '54%' then '54 (Argentina)'
                                 when v_conv.telefono like '55%' then '55 (Brasil)'
                                 when v_conv.telefono like '595%' then '595 (Paraguay)'
                                 else left(coalesce(v_conv.telefono, ''), 3) end,
        'tipo_registrado', v_conv.tipo_contacto,
        'cliente', v_cliente,
        'prospecto', v_prospecto,
        'pedidos_activos', public.wa_pedidos_activos(v_conv.cliente_id),
        'cotizaciones_abiertas', (select count(*) from public.cotizaciones q
                                   where v_conv.cliente_id is not null and q.cliente_id = v_conv.cliente_id
                                     and q.estado in ('pendiente_aprobacion', 'enviada'))),
      'mensajes', (
        select coalesce(jsonb_agg(x.m order by x.momento), '[]'::jsonb) from (
          select m.momento, jsonb_strip_nulls(jsonb_build_object(
                   'ref', 'm' || row_number() over (order by m.momento),
                   'id', m.id,
                   'de', case when m.direccion = 'entrante' then 'contacto' else 'reynales' end,
                   'hora', to_char(m.momento at time zone 'America/La_Paz', 'Dy DD/MM HH24:MI'),
                   'tipo', m.tipo,
                   'texto', left(coalesce(m.texto, case when m.nombre_archivo is not null then '[archivo: ' || m.nombre_archivo || ']'
                                                       else '[' || m.tipo || ']' end), 800),
                   'transcripcion', left(m.transcripcion, 2000),
                   'contenido_leido', left(m.media_lectura, 1000),
                   'nuevo', m.direccion = 'entrante' and m.momento >= v_c.desde_momento,
                   -- Adjunto para que la IA lo vea (solo los nuevos, ya descargados y aún sin leer).
                   'adjunto', case when m.direccion = 'entrante' and m.momento >= v_c.desde_momento
                                     and m.media_estado = 'descargado' and m.media_ruta is not null and m.media_lectura is null
                                     and m.tipo in ('image', 'document', 'audio', 'sticker')
                                   then jsonb_build_object('ruta', m.media_ruta, 'mime', m.media_mime, 'bytes', m.media_bytes,
                                                           'nombre', m.nombre_archivo) end)) as m
            from public.wa_mensajes m
           where m.conversacion_id = v_conv.id and m.borrado_en is null and m.momento <= v_c.hasta_momento
           order by m.momento desc limit 20) x)));
    v_id := null;
  end loop;
  return v_salida;
end $$;

create or replace function public.wa_analisis_guardar(p_id uuid, p jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  a public.wa_analisis;
  c public.wa_conversaciones;
  v_intencion text := p ->> 'intencion';
  v_tipo text := nullif(p ->> 'tipo_sugerido', '');
  v_conf numeric := least(1, greatest(0, coalesce((p ->> 'confianza')::numeric, 0)));
  v_requiere boolean := coalesce((p ->> 'requiere_respuesta')::boolean, true);
  v_motivo text;
  v_prioridad text;
  v_accion text;
  v_tin integer := greatest(0, coalesce((p ->> 'tokens_entrada')::integer, 0));
  v_tout integer := greatest(0, coalesce((p ->> 'tokens_salida')::integer, 0));
  v_datos jsonb := '{}'::jsonb;
  v_k text;
begin
  select * into a from public.wa_analisis where id = p_id for update;
  if a.id is null then raise exception 'Análisis no encontrado.'; end if;
  select * into c from public.wa_conversaciones where id = a.conversacion_id for update;
  if v_intencion is null or v_intencion not in ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                                                'informacion', 'cierre', 'proveedor', 'interno', 'otro') then
    v_intencion := 'otro';
  end if;
  if v_tipo is not null and v_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then v_tipo := null; end if;
  foreach v_k in array array['producto', 'volumen', 'destino', 'incoterm', 'presentacion'] loop
    if nullif(btrim(coalesce(p -> 'datos' ->> v_k, '')), '') is not null then
      v_datos := v_datos || jsonb_build_object(v_k, left(btrim(p -> 'datos' ->> v_k), 120));
    end if;
  end loop;

  v_motivo := public.wa_analisis_motivo_urgente(a.conversacion_id, v_intencion, v_tipo);
  v_prioridad := case when v_motivo is not null then 'urgente' when not v_requiere then 'no_requiere' else 'normal' end;
  if v_prioridad = 'no_requiere' then v_motivo := left(nullif(btrim(coalesce(p ->> 'motivo', '')), ''), 200); end if;

  -- Quita la espera solo si es un cierre con confianza alta, la espera es de esta ráfaga y no llegó nada después.
  if v_prioridad = 'no_requiere' and v_intencion = 'cierre'
     and v_conf >= coalesce((v_cfg ->> 'cerrar_confianza')::numeric, 0.85)
     and c.pendiente_desde is not null and c.pendiente_desde >= a.desde_momento - interval '1 second'
     and c.ultimo_entrante_en <= a.hasta_momento then
    update public.wa_conversaciones set pendiente_desde = null, actualizado_en = now() where id = c.id;
    insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle)
    values (c.id, c.pendiente_desde, 'analisis', left(coalesce(p ->> 'resumen', 'Cierre del contacto'), 300));
    insert into public.wa_notas (conversacion_id, autor, texto)
    values (c.id, null, 'Análisis automático: no requiere respuesta (' || left(coalesce(p ->> 'resumen', 'cierre del contacto'), 200) || '). Si no es así, corrija el análisis.');
    update public.wa_alertas set resuelta_en = now() where conversacion_id = c.id and resuelta_en is null;
    v_accion := 'cerro_espera';
  -- Tipo de contacto: después del período de solo sugerir, con confianza alta (nunca «cliente», que pide elegir cuál).
  elsif c.tipo_contacto is null and v_tipo in ('prospecto', 'proveedor', 'otro')
        and v_conf >= coalesce((v_cfg ->> 'tipo_confianza')::numeric, 0.9)
        and (now() at time zone 'America/La_Paz')::date >= coalesce((v_cfg ->> 'solo_sugerir_hasta')::date, '2027-01-02') then
    update public.wa_conversaciones set tipo_contacto = v_tipo, actualizado_en = now() where id = c.id;
    v_accion := 'puso_tipo';
  end if;

  -- Lo que la IA leyó de cada foto o documento queda en el mensaje (se muestra y no se vuelve a leer).
  update public.wa_mensajes m set media_lectura = left(btrim(x ->> 'lectura'), 1000)
    from jsonb_array_elements(case when jsonb_typeof(p -> 'adjuntos') = 'array' then p -> 'adjuntos' else '[]'::jsonb end) x
   where m.id = (x ->> 'id')::uuid and m.conversacion_id = a.conversacion_id
     and nullif(btrim(coalesce(x ->> 'lectura', '')), '') is not null;

  update public.wa_analisis set
    estado = 'hecho', error = null, analizado_en = now(),
    resumen = left(nullif(btrim(coalesce(p ->> 'resumen', '')), ''), 400),
    intencion = v_intencion, requiere_respuesta = v_requiere, prioridad = v_prioridad, motivo_prioridad = v_motivo,
    tipo_sugerido = v_tipo, confianza = round(v_conf, 2),
    pais = left(nullif(btrim(coalesce(p ->> 'pais', '')), ''), 40),
    idioma = left(nullif(btrim(coalesce(p ->> 'idioma', '')), ''), 40),
    datos = v_datos, accion = v_accion, modelo = left(p ->> 'modelo', 60),
    tokens_entrada = a.tokens_entrada + v_tin, tokens_salida = a.tokens_salida + v_tout,
    costo_usd = a.costo_usd + round((v_tin * coalesce((v_cfg ->> 'precio_entrada')::numeric, 4)
                                    + v_tout * coalesce((v_cfg ->> 'precio_salida')::numeric, 20)) / 1000000.0, 5)
   where id = p_id;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
end $$;

drop function if exists public.wa_analisis_error(uuid, text, integer, integer, text);
create or replace function public.wa_analisis_error(p_id uuid, p_error text, p_tokens_entrada integer default 0, p_tokens_salida integer default 0)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
begin
  update public.wa_analisis set estado = 'error', error = left(coalesce(p_error, 'Error desconocido.'), 500),
         tokens_entrada = tokens_entrada + greatest(0, coalesce(p_tokens_entrada, 0)),
         tokens_salida = tokens_salida + greatest(0, coalesce(p_tokens_salida, 0)),
         costo_usd = costo_usd + round((greatest(0, coalesce(p_tokens_entrada, 0)) * coalesce((v_cfg ->> 'precio_entrada')::numeric, 4)
                                      + greatest(0, coalesce(p_tokens_salida, 0)) * coalesce((v_cfg ->> 'precio_salida')::numeric, 20)) / 1000000.0, 5)
   where id = p_id;
end $$;

drop function if exists public.wa_mensaje_transcripcion(uuid, text, text, numeric, text);
create or replace function public.wa_mensaje_transcripcion(p_id uuid, p_texto text, p_error text default null)
returns void language sql security definer
set search_path = public as $$
  update public.wa_mensajes
     set transcripcion = case when nullif(btrim(coalesce(p_texto, '')), '') is not null then left(btrim(p_texto), 4000) else transcripcion end,
         transcripcion_error = case when p_error is not null then left(p_error, 300) end
   where id = p_id and tipo = 'audio'
$$;

create or replace function public.wa_analisis_gasto_mes()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(costo_usd), 0) from public.wa_analisis
   where creado_en >= (date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')
$$;

create or replace function public.wa_analisis_estado()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  v_hoy timestamptz := ((now() at time zone 'America/La_Paz')::date)::timestamp at time zone 'America/La_Paz';
  v_mes timestamptz := date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz';
begin
  if not public.wa_puede_atender() then return null; end if;
  return jsonb_build_object(
    'activo', coalesce((v_cfg ->> 'activo')::boolean, false),
    'modelo', v_cfg ->> 'modelo',
    'limite_usd', coalesce((v_cfg ->> 'limite_usd')::numeric, 50),
    'solo_sugerir_hasta', v_cfg ->> 'solo_sugerir_hasta',
    'apagado_motivo', v_cfg ->> 'apagado_motivo',
    'activado_en', v_cfg ->> 'activado_en',
    'gasto_mes', public.wa_analisis_gasto_mes(),
    'analizados_hoy', (select count(*) from public.wa_analisis where estado = 'hecho' and creado_en >= v_hoy),
    'analizados_mes', (select count(*) from public.wa_analisis where estado = 'hecho' and creado_en >= v_mes),
    'corregidos_mes', (select count(*) from public.wa_analisis where corregido_en >= v_mes),
    'errores_hoy', (select count(*) from public.wa_analisis where estado = 'error' and creado_en >= v_hoy),
    'ultimo_error', (select error from public.wa_analisis where estado = 'error' order by creado_en desc limit 1),
    'en_horario', public.wa_en_horario(now()),
    'proxima_apertura', public.wa_proxima_apertura(),
    'puede_configurar', public.wa_puede_configurar());
end $$;

create or replace function public.wa_guardar_reglas(
  p_horario jsonb, p_aviso_min integer, p_escalar_min integer, p_escalar_a uuid,
  p_fuera_texto text, p_fuera_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_dia text;
  v_dato jsonb;
  v_t jsonb;
  v_normal jsonb := '{}'::jsonb;
  v_tramos jsonb;
  v_previo time;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p_horario is not null then
    if jsonb_typeof(p_horario) <> 'object' then raise exception 'Horario no válido.'; end if;
    for v_dia, v_dato in select * from jsonb_each(p_horario) loop
      if v_dia !~ '^[1-7]$' or jsonb_typeof(v_dato) <> 'array' then raise exception 'Horario no válido para el día %.', v_dia; end if;
      continue when jsonb_array_length(v_dato) = 0;
      if jsonb_typeof(v_dato -> 0) = 'string' then v_dato := jsonb_build_array(v_dato); end if;
      if jsonb_array_length(v_dato) > 3 then raise exception 'Hasta 3 tramos por día (día %).', v_dia; end if;
      v_tramos := '[]'::jsonb;
      v_previo := null;
      for v_t in select value from jsonb_array_elements(v_dato) loop
        if jsonb_typeof(v_t) <> 'array' or jsonb_array_length(v_t) <> 2
           or (v_t ->> 0) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or (v_t ->> 1) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
           or (v_t ->> 0)::time >= (v_t ->> 1)::time then
          raise exception 'Horario no válido para el día %: la hora de cierre debe ser después de la de apertura.', v_dia;
        end if;
        if v_previo is not null and (v_t ->> 0)::time < v_previo then
          raise exception 'Horario no válido para el día %: los tramos deben ir en orden y sin superponerse.', v_dia;
        end if;
        v_previo := (v_t ->> 1)::time;
        v_tramos := v_tramos || jsonb_build_array(v_t);
      end loop;
      v_normal := v_normal || jsonb_build_object(v_dia, v_tramos);
    end loop;
    insert into public.configuracion (clave, valor) values ('whatsapp_horario', v_normal)
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_aviso_min is not null or p_escalar_min is not null then
    if coalesce(p_aviso_min, 15) not between 5 and 120 or coalesce(p_escalar_min, 45) not between 10 and 240
       or coalesce(p_escalar_min, 45) <= coalesce(p_aviso_min, 15) then
      raise exception 'Los minutos de escalada deben ser más que los de aviso (aviso 5–120, escalada 10–240).';
    end if;
    insert into public.configuracion (clave, valor) values
      ('whatsapp_alerta_min', to_jsonb(coalesce(p_aviso_min, 15))), ('whatsapp_escalar_min', to_jsonb(coalesce(p_escalar_min, 45)))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_escalar_a is not null then
    if not exists (select 1 from public.usuarios where id = p_escalar_a and activo
                     and perfiles && array['comercial', 'gerencia', 'administrador']) then
      raise exception 'La escalada debe ir a alguien de comercial, gerencia o administración.';
    end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_escalar_a', to_jsonb(p_escalar_a::text))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_fuera_texto is not null then
    if length(btrim(p_fuera_texto)) not between 20 and 1000 then raise exception 'El mensaje fuera de horario debe tener entre 20 y 1000 caracteres.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario', to_jsonb(btrim(p_fuera_texto)))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_fuera_activo is not null then
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario_activo', to_jsonb(p_fuera_activo))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
end $$;

drop function if exists public.wa_audios_gasto_mes();
drop function if exists public.wa_ia_costo(text, integer, integer);
drop function if exists public.wa_ia_precio(text);
alter table public.wa_mensajes drop column if exists transcripcion_costo_usd, drop column if exists transcripcion_modelo,
  drop column if exists transcripcion_en;

drop function if exists public.wa_fuera_horario_sincronizar();
drop function if exists public.wa_fuera_horario_texto(jsonb);
drop function if exists public.wa_horario_texto(jsonb);
drop function if exists public.wa_hora_corta(text);
update public.configuracion set valor = to_jsonb('Gracias por escribir a Industrias Reynales. Atendemos de lunes a viernes de 8:00 a 18:00 y sábados de 8:00 a 12:00 (hora de Bolivia; 7:00 a 17:00 y 7:00 a 11:00 hora de Perú). Le responderemos a primera hora.'::text) where clave = 'whatsapp_fuera_horario';

revoke all on function public.wa_analisis_candidatas(), public.wa_analisis_tomar(integer), public.wa_analisis_guardar(uuid, jsonb),
  public.wa_analisis_error(uuid, text, integer, integer), public.wa_mensaje_transcripcion(uuid, text, text),
  public.wa_analisis_gasto_mes() from public, anon, authenticated;
revoke all on function public.wa_analisis_estado(), public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) from public, anon;
grant execute on function public.wa_analisis_estado(), public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_analisis_tomar(integer), public.wa_analisis_guardar(uuid, jsonb),
      public.wa_analisis_error(uuid, text, integer, integer), public.wa_mensaje_transcripcion(uuid, text, text),
      public.wa_analisis_gasto_mes() to service_role;
  end if;
end
$roles$;
