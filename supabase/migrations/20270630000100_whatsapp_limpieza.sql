-- WhatsApp · Entrega 2 «limpieza» (diseño «Entrega 2 - limpieza: horario único, reintentos y datos de prueba»).
-- Aprobada por Ronald el 2026-12-08 sin el punto 5 (borrar datos de prueba), que pide un OK aparte.
--
-- 1. Horario único: el mensaje fuera de horario se arma solo con el horario de Reglas de atención, y la IA
--    recibe ese mismo horario en los datos (wa_horario_texto). Ya no se escribe a mano.
-- 2. Ningún mensaje queda sin analizar: lo que falló 3 veces ya no cuenta como analizado. Espera a «Reintentar»
--    (wa_analisis_reintentar) o a que el contacto vuelva a escribir, y entonces entra como mensaje nuevo.
--    Candado: una sola toma de mensajes a la vez (evita analizar dos veces lo mismo).
-- 3. Compañeros, proveedores, transportistas y «otro» no quedan esperando respuesta: al marcarlos se cierra su
--    espera, y sus mensajes nuevos no abren espera.
-- 4. Gasto real de la IA: precio del modelo que respondió y costo de los audios (OpenAI) dentro del límite del mes.
--
-- Reversión: supabase/revertir/20270630000100_whatsapp_limpieza.sql

-- ── 1. Horario único ────────────────────────────────────────────────────────────────────────
create or replace function public.wa_hora_corta(p text)
returns text language sql immutable
set search_path = public as $$
  select regexp_replace(btrim(coalesce(p, '')), '^0([0-9]):', '\1:')
$$;

-- «de lunes a viernes de 8:00 a 12:00 y de 14:00 a 18:00, y sábados de 8:00 a 12:00». Agrupa días seguidos
-- con el mismo horario. Sin horario cargado devuelve null.
create or replace function public.wa_horario_texto(p_horario jsonb default null)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  h jsonb := coalesce(p_horario, (select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_uno text[] := array['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  v_varios text[] := array['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábados', 'domingos'];
  v_dias text[] := '{}';
  v_grupos text[] := '{}';
  v_dato jsonb;
  v_txt text;
  d integer;
  i integer;
  j integer;
  n integer;
begin
  for d in 1..7 loop
    v_txt := null;
    v_dato := h -> d::text;
    if jsonb_typeof(v_dato) = 'array' and jsonb_array_length(v_dato) > 0 then
      if jsonb_typeof(v_dato -> 0) = 'string' then v_dato := jsonb_build_array(v_dato); end if;
      select string_agg('de ' || public.wa_hora_corta(x ->> 0) || ' a ' || public.wa_hora_corta(x ->> 1), ' y ' order by k)
        into v_txt from jsonb_array_elements(v_dato) with ordinality e(x, k);
    end if;
    v_dias := v_dias || coalesce(v_txt, '');
  end loop;
  i := 1;
  while i <= 7 loop
    if v_dias[i] = '' then i := i + 1; continue; end if;
    j := i;
    while j < 7 and v_dias[j + 1] = v_dias[i] loop j := j + 1; end loop;
    v_grupos := v_grupos || (case when j = i then v_varios[i]
                                  when j = i + 1 then v_varios[i] || ' y ' || v_varios[j]
                                  else 'de ' || v_uno[i] || ' a ' || v_uno[j] end || ' ' || v_dias[i]);
    i := j + 1;
  end loop;
  n := cardinality(v_grupos);
  if n = 0 then return null; end if;
  if n = 1 then return v_grupos[1]; end if;
  return array_to_string(v_grupos[1:n - 1], ', ') || ', y ' || v_grupos[n];
end $$;

create or replace function public.wa_fuera_horario_texto(p_horario jsonb default null)
returns text language sql stable security definer
set search_path = public as $$
  select 'Gracias por escribir a Industrias Reynales. '
         || coalesce('Atendemos ' || public.wa_horario_texto(p_horario) || ' (hora de Bolivia; una hora menos en Perú). Le responderemos apenas abramos.',
                     'Le responderemos apenas podamos.')
$$;

-- Guarda el texto en la configuración de siempre: el envío automático y la detección del mensaje de la app
-- lo siguen leyendo de ahí.
create or replace function public.wa_fuera_horario_sincronizar()
returns text language plpgsql security definer
set search_path = public as $$
declare
  v text := public.wa_fuera_horario_texto(null);
begin
  insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario', to_jsonb(v))
  on conflict (clave) do update set valor = excluded.valor;
  return v;
end $$;

select public.wa_fuera_horario_sincronizar();


-- ── 2. Ningún mensaje queda sin analizar ────────────────────────────────────────────────────
-- Solo cuenta como analizado lo que salió bien o está en curso. Lo que falló 3 veces no se reintenta solo
-- (evita gastar sin fin), pero tampoco se pierde: vuelve con «Reintentar» o cuando el contacto escribe de nuevo,
-- y entonces esos mensajes van como nuevos, junto con los que llegaron después.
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
           greatest(case when rt.desde is not null then least((select desde from cfg), rt.desde - interval '1 microsecond')
                         else (select desde from cfg) end,
                    coalesce(ok.hasta, '-infinity')) as analizado
      from public.wa_conversaciones c
      left join lateral (select max(a.hasta_momento) as hasta from public.wa_analisis a
                          where a.conversacion_id = c.id and a.estado <> 'error') ok on true
      left join lateral (select max(a.hasta_momento) as hasta from public.wa_analisis a
                          where a.conversacion_id = c.id and a.estado = 'error' and a.intentos >= 3) fa on true
      left join lateral (select min(a.desde_momento) as desde from public.wa_analisis a
                          where a.conversacion_id = c.id and a.estado = 'error' and a.intentos = 0) rt on true
     where (c.tipo_contacto is null or c.tipo_contacto in ('cliente', 'prospecto'))
       and (c.ultimo_entrante_en > (select desde from cfg) or rt.desde is not null)
       and c.ultimo_entrante_en <= now() - interval '20 seconds'
       -- Falló 3 veces: espera a «Reintentar» o a un mensaje nuevo del contacto.
       and (rt.desde is not null or fa.hasta is null or c.ultimo_entrante_en > fa.hasta)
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
  -- Entrega 2: una sola revisión a la vez (si otra ya está tomando mensajes, esta no hace nada).
  if not pg_try_advisory_xact_lock(hashtext('wa_analisis_tomar')) then return '[]'::jsonb; end if;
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
      -- Entrega 2: el horario sale de Reglas de atención (ya no está fijo en las instrucciones de la IA).
      'horario_atencion', public.wa_horario_texto(null),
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
-- Conversaciones cuyo último análisis falló 3 veces (las que ve quien pregunta).
create or replace function public.wa_analisis_fallidos()
returns table (conversacion_id uuid, analisis_id uuid, mensajes integer, error text, desde_momento timestamptz, hasta_momento timestamptz)
language sql stable security definer
set search_path = public as $$
  select u.conversacion_id, u.id, u.mensajes, u.error, u.desde_momento, u.hasta_momento
    from (select distinct on (a.conversacion_id) a.*
            from public.wa_analisis a
           where a.creado_en > now() - interval '14 days'
           order by a.conversacion_id, a.creado_en desc, a.hasta_momento desc) u
   where u.estado = 'error' and u.intentos >= 3
     and public.wa_puede_atender() and public.wa_puede_ver(u.conversacion_id)
$$;

-- «Reintentar»: el próximo minuto se vuelve a analizar (con todo lo que llegó después).
create or replace function public.wa_analisis_reintentar(p_conversacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  perform public.wa_exigir(p_conversacion);
  select f.analisis_id into v_id from public.wa_analisis_fallidos() f where f.conversacion_id = p_conversacion;
  if v_id is null then raise exception 'Esta conversación no tiene mensajes sin analizar.'; end if;
  update public.wa_analisis set intentos = 0, error = 'Reintento pedido desde la bandeja.' where id = v_id;
  insert into public.wa_notas (conversacion_id, autor, texto)
  values (p_conversacion, auth.uid(), 'Se pidió volver a analizar los mensajes que la IA no pudo leer.');
end $$;

-- ── 3. Compañeros y proveedores no quedan «esperando» ──────────────────────────────────────
alter table public.wa_sin_respuesta drop constraint if exists wa_sin_respuesta_motivo_check;
alter table public.wa_sin_respuesta add constraint wa_sin_respuesta_motivo_check
  check (motivo in ('cerro', 'llamada', 'otro_numero', 'otro', 'automatico', 'analisis', 'no_comercial'));

-- Interno, proveedor, transportista u «otro»: sin espera. Al cambiar el tipo se cierra la que había (queda en
-- wa_sin_respuesta) y un mensaje nuevo de ese contacto ya no abre espera. Vale para todos los caminos
-- (Clasificar, la ficha, el análisis automático).
create or replace function public.wa_conversacion_no_comercial()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.pendiente_desde is not null and not public.wa_cuenta_meta(new.tipo_contacto) then
    if old.pendiente_desde is not null and new.tipo_contacto is distinct from old.tipo_contacto then
      insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle, usuario)
      values (new.id, old.pendiente_desde, 'no_comercial', 'Marcado como ' || new.tipo_contacto, auth.uid());
      update public.wa_alertas set resuelta_en = now() where conversacion_id = new.id and resuelta_en is null;
    end if;
    new.pendiente_desde := null;
  end if;
  return new;
end $$;

drop trigger if exists wa_conversacion_no_comercial on public.wa_conversaciones;
create trigger wa_conversacion_no_comercial
  before update of pendiente_desde, tipo_contacto on public.wa_conversaciones
  for each row execute function public.wa_conversacion_no_comercial();

-- Las que hoy esperan siendo de compañeros o proveedores se cierran una vez.
insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle)
select id, pendiente_desde, 'no_comercial', 'Cierre al aplicar la entrega 2: ' || tipo_contacto
  from public.wa_conversaciones where pendiente_desde is not null and not public.wa_cuenta_meta(tipo_contacto);
update public.wa_alertas a set resuelta_en = now()
  from public.wa_conversaciones w
 where w.id = a.conversacion_id and a.resuelta_en is null and w.pendiente_desde is not null and not public.wa_cuenta_meta(w.tipo_contacto);
update public.wa_conversaciones set pendiente_desde = null
 where pendiente_desde is not null and not public.wa_cuenta_meta(tipo_contacto);

-- ── 4. Gasto real de la IA ──────────────────────────────────────────────────────────────────
-- US$ por millón de tokens según el modelo que respondió. Se puede corregir sin programar con
-- configuracion.whatsapp_analisis.precios = {"<modelo>": {"entrada": n, "salida": n}}.
create or replace function public.wa_ia_precio(p_modelo text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce(
    public.wa_analisis_config() -> 'precios' -> p_modelo,
    case
      when p_modelo like 'claude-opus-5-5%' then '{"entrada": 4, "salida": 20}'
      when p_modelo like 'claude-opus%' then '{"entrada": 5, "salida": 25}'
      when p_modelo like 'claude-fable-5-2%' or p_modelo like 'claude-mythos-5-2%' then '{"entrada": 8, "salida": 40}'
      when p_modelo like 'claude-fable%' or p_modelo like 'claude-mythos%' then '{"entrada": 10, "salida": 50}'
      when p_modelo like 'claude-sonnet%' then '{"entrada": 2, "salida": 10}'
      when p_modelo like 'claude-haiku-5%' then '{"entrada": 0.1, "salida": 0.5}'
      when p_modelo like 'claude-haiku%' then '{"entrada": 1, "salida": 5}'
    end::jsonb,
    jsonb_build_object('entrada', coalesce((public.wa_analisis_config() ->> 'precio_entrada')::numeric, 4),
                       'salida', coalesce((public.wa_analisis_config() ->> 'precio_salida')::numeric, 20)))
$$;

create or replace function public.wa_ia_costo(p_modelo text, p_entrada integer, p_salida integer)
returns numeric language sql stable security definer
set search_path = public as $$
  select round((greatest(0, coalesce(p_entrada, 0)) * coalesce((public.wa_ia_precio(p_modelo) ->> 'entrada')::numeric, 4)
              + greatest(0, coalesce(p_salida, 0)) * coalesce((public.wa_ia_precio(p_modelo) ->> 'salida')::numeric, 20)) / 1000000.0, 5)
$$;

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
    -- Entrega 2: precio del modelo que respondió de verdad (puede ser el de respaldo).
    costo_usd = a.costo_usd + public.wa_ia_costo(coalesce(nullif(p ->> 'modelo', ''), v_cfg ->> 'modelo'), v_tin, v_tout)
   where id = p_id;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
end $$;
drop function if exists public.wa_analisis_error(uuid, text, integer, integer);
create or replace function public.wa_analisis_error(p_id uuid, p_error text, p_tokens_entrada integer default 0,
                                                    p_tokens_salida integer default 0, p_modelo text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.wa_analisis set estado = 'error', error = left(coalesce(p_error, 'Error desconocido.'), 500),
         tokens_entrada = tokens_entrada + greatest(0, coalesce(p_tokens_entrada, 0)),
         tokens_salida = tokens_salida + greatest(0, coalesce(p_tokens_salida, 0)),
         costo_usd = costo_usd + public.wa_ia_costo(coalesce(nullif(p_modelo, ''), public.wa_analisis_config() ->> 'modelo'),
                                                    p_tokens_entrada, p_tokens_salida)
   where id = p_id;
end $$;

-- Audios: lo que cobra OpenAI por cada transcripción (lo calcula la función wa-analizar).
alter table public.wa_mensajes
  add column if not exists transcripcion_costo_usd numeric(10, 5),
  add column if not exists transcripcion_modelo text,
  add column if not exists transcripcion_en timestamptz;

drop function if exists public.wa_mensaje_transcripcion(uuid, text, text);
create or replace function public.wa_mensaje_transcripcion(p_id uuid, p_texto text, p_error text default null,
                                                           p_costo numeric default null, p_modelo text default null)
returns void language sql security definer
set search_path = public as $$
  update public.wa_mensajes
     set transcripcion = case when nullif(btrim(coalesce(p_texto, '')), '') is not null then left(btrim(p_texto), 4000) else transcripcion end,
         transcripcion_error = case when p_error is not null then left(p_error, 300) end,
         transcripcion_costo_usd = case when p_costo is not null then coalesce(transcripcion_costo_usd, 0) + greatest(0, round(p_costo, 5))
                                        else transcripcion_costo_usd end,
         transcripcion_modelo = coalesce(left(nullif(p_modelo, ''), 60), transcripcion_modelo),
         transcripcion_en = case when p_costo is not null or p_texto is not null then now() else transcripcion_en end
   where id = p_id and tipo = 'audio'
$$;

-- Audios ya transcritos este mes, antes de este cambio: costo estimado por el tamaño del archivo
-- (voz de WhatsApp ≈ 2 KB por segundo, US$ 0,0045 por minuto).
update public.wa_mensajes
   set transcripcion_costo_usd = round(greatest(coalesce(media_bytes, 0), 2000) / 2000.0 / 60 * 0.0045, 5),
       transcripcion_en = momento
 where tipo = 'audio' and transcripcion is not null and transcripcion_costo_usd is null
   and momento >= date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz';

create or replace function public.wa_audios_gasto_mes()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(transcripcion_costo_usd), 0) from public.wa_mensajes
   where transcripcion_costo_usd is not null
     and transcripcion_en >= (date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')
$$;

-- El límite del mes cuenta análisis y audios.
create or replace function public.wa_analisis_gasto_mes()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select sum(costo_usd) from public.wa_analisis
                    where creado_en >= (date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')), 0)
         + public.wa_audios_gasto_mes()
$$;

create or replace function public.wa_analisis_estado()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  v_hoy timestamptz := ((now() at time zone 'America/La_Paz')::date)::timestamp at time zone 'America/La_Paz';
  v_mes timestamptz := date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz';
  v_audios numeric := public.wa_audios_gasto_mes();
  v_total numeric := public.wa_analisis_gasto_mes();
begin
  if not public.wa_puede_atender() then return null; end if;
  return jsonb_build_object(
    'activo', coalesce((v_cfg ->> 'activo')::boolean, false),
    'modelo', v_cfg ->> 'modelo',
    'limite_usd', coalesce((v_cfg ->> 'limite_usd')::numeric, 50),
    'solo_sugerir_hasta', v_cfg ->> 'solo_sugerir_hasta',
    'apagado_motivo', v_cfg ->> 'apagado_motivo',
    'activado_en', v_cfg ->> 'activado_en',
    'gasto_mes', v_total,
    'gasto_analisis', v_total - v_audios,
    'gasto_audios', v_audios,
    'analizados_hoy', (select count(*) from public.wa_analisis where estado = 'hecho' and creado_en >= v_hoy),
    'analizados_mes', (select count(*) from public.wa_analisis where estado = 'hecho' and creado_en >= v_mes),
    'corregidos_mes', (select count(*) from public.wa_analisis where corregido_en >= v_mes),
    'errores_hoy', (select count(*) from public.wa_analisis where estado = 'error' and creado_en >= v_hoy),
    'ultimo_error', (select error from public.wa_analisis where estado = 'error' order by creado_en desc limit 1),
    'sin_analizar', (select count(*) from public.wa_analisis_fallidos()),
    'horario_texto', public.wa_horario_texto(null),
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
    if coalesce(p_aviso_min, 15) not between 5 and 120 or coalesce(p_escalar_min, 60) not between 10 and 240
       or coalesce(p_escalar_min, 60) <= coalesce(p_aviso_min, 15) then
      raise exception 'Los minutos de escalada deben ser más que los de aviso (aviso 5–120, escalada 10–240).';
    end if;
    insert into public.configuracion (clave, valor) values
      ('whatsapp_alerta_min', to_jsonb(coalesce(p_aviso_min, 15))), ('whatsapp_escalar_min', to_jsonb(coalesce(p_escalar_min, 60)))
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
  -- Entrega 2: el mensaje fuera de horario ya no se escribe a mano: se arma con el horario (p_fuera_texto se ignora).
  perform public.wa_fuera_horario_sincronizar();
  if p_fuera_activo is not null then
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario_activo', to_jsonb(p_fuera_activo))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
end $$;
-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.wa_hora_corta(text) from public, anon;
revoke all on function public.wa_horario_texto(jsonb), public.wa_fuera_horario_texto(jsonb) from public, anon;
revoke all on function public.wa_fuera_horario_sincronizar() from public, anon, authenticated;
revoke all on function public.wa_analisis_candidatas(), public.wa_analisis_tomar(integer), public.wa_analisis_guardar(uuid, jsonb),
  public.wa_analisis_error(uuid, text, integer, integer, text), public.wa_mensaje_transcripcion(uuid, text, text, numeric, text),
  public.wa_ia_precio(text), public.wa_ia_costo(text, integer, integer), public.wa_audios_gasto_mes(),
  public.wa_analisis_gasto_mes(), public.wa_conversacion_no_comercial() from public, anon, authenticated;
revoke all on function public.wa_analisis_fallidos(), public.wa_analisis_reintentar(uuid), public.wa_analisis_estado(),
  public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) from public, anon;
grant execute on function public.wa_hora_corta(text), public.wa_horario_texto(jsonb), public.wa_fuera_horario_texto(jsonb),
  public.wa_analisis_fallidos(), public.wa_analisis_reintentar(uuid), public.wa_analisis_estado(),
  public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) to authenticated;

do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_analisis_tomar(integer), public.wa_analisis_guardar(uuid, jsonb),
      public.wa_analisis_error(uuid, text, integer, integer, text), public.wa_mensaje_transcripcion(uuid, text, text, numeric, text),
      public.wa_analisis_gasto_mes(), public.wa_audios_gasto_mes() to service_role;
  end if;
end
$roles$;
