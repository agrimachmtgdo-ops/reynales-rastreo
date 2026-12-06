-- WhatsApp A1: análisis 24/7 con IA y horario con almuerzo (plan A1–A3 aprobado por Ronald 2026-12-05 22:08 La Paz;
-- diseño «A1 - bandeja escritorio: análisis 24/7» y «A1 - configuración: análisis con IA y horario» aprobado 22:12).
--
--   1. Horario con varios tramos por día: {"1": [["08:00","12:00"],["14:00","18:00"]], …}. El formato anterior
--      (["08:00","18:00"]) sigue valiendo. El almuerzo 12–14 queda fuera del horario: no cuenta espera ni alertas.
--      minutos_laborales, wa_proxima_apertura y wa_guardar_reglas leen los tramos (wa_tramos_horario).
--      Horario real cargado: lunes a viernes 8–12 y 14–18, sábado 8–12.
--   2. wa_analisis: cada ráfaga de mensajes entrantes (sin mensajes nuevos por 20 s) se analiza con Claude, de día y
--      de noche: resumen, qué quiere, prioridad, tipo de contacto sugerido, país, idioma y datos para cotizar.
--      La IA NUNCA responde al cliente. Urgente lo decide una regla fija (decisión 4): prospecto nuevo con intención
--      de compra, reclamo, o cliente con pedido activo que pregunta por su envío o su pago.
--   3. Solo con confianza alta y si el mensaje es un cierre («gracias», «ok»), quita la espera («No requiere respuesta»
--      con motivo «analisis»). Corregir el análisis la devuelve a pendientes.
--   4. Tipo de contacto: hasta el 2-ene solo se sugiere (un clic para confirmar); después, con confianza ≥ 0,9, se
--      pone solo prospecto, proveedor u otro. Cliente siempre lo confirma una persona.
--   5. Gasto: precio por millón de tokens en la configuración; al llegar al límite del mes (US$ 50) se apaga solo.
--   6. Cron wa-analizar-1-min → función wa-analizar (clave x-clave-tarea), solo cuando hay algo por analizar.
--      Empieza APAGADO: se enciende en Reglas de atención.
-- Reversión: supabase/revertir/20270530000100_whatsapp_a1.sql

-- ── 1. Horario con tramos ───────────────────────────────────────────────────────────────────
-- Tramos de atención (hora de La Paz) entre dos fechas, sin feriados. Acepta ["08:00","18:00"] o [["08:00","12:00"],…].
create or replace function public.wa_tramos_horario(p_desde date, p_hasta date)
returns table (ini timestamptz, fin timestamptz)
language plpgsql stable
set search_path = public as $$
declare
  v_horario jsonb := coalesce((select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_dia date;
  v_dato jsonb;
  v_t jsonb;
begin
  if p_desde is null or p_hasta is null or p_hasta < p_desde then return; end if;
  for v_dia in select generate_series(p_desde, least(p_hasta, p_desde + 120), interval '1 day')::date loop
    continue when exists (select 1 from public.feriados f where f.fecha = v_dia);
    v_dato := v_horario -> extract(isodow from v_dia)::int::text;
    continue when v_dato is null or jsonb_typeof(v_dato) <> 'array' or jsonb_array_length(v_dato) = 0;
    if jsonb_typeof(v_dato -> 0) = 'string' then v_dato := jsonb_build_array(v_dato); end if;
    for v_t in select value from jsonb_array_elements(v_dato) loop
      continue when jsonb_typeof(v_t) <> 'array' or jsonb_array_length(v_t) < 2;
      ini := (v_dia + (v_t ->> 0)::time) at time zone 'America/La_Paz';
      fin := (v_dia + (v_t ->> 1)::time) at time zone 'America/La_Paz';
      continue when fin <= ini;
      return next;
    end loop;
  end loop;
end $$;

-- Minutos dentro del horario de atención entre dos momentos (mismo nombre y uso que antes; ahora con tramos).
create or replace function public.minutos_laborales(p_desde timestamptz, p_hasta timestamptz)
returns numeric language sql stable
set search_path = public as $$
  select case when p_desde is null or p_hasta is null or p_hasta <= p_desde then 0
    else round(coalesce((
      select sum(greatest(0, extract(epoch from (least(t.fin, p_hasta) - greatest(t.ini, p_desde)))) / 60)
        from public.wa_tramos_horario((p_desde at time zone 'America/La_Paz')::date,
                                      (p_hasta at time zone 'America/La_Paz')::date) t), 0), 1) end
$$;

-- ¿Está abierto en ese momento?
create or replace function public.wa_en_horario(p_momento timestamptz default now())
returns boolean language sql stable
set search_path = public as $$
  select exists (select 1 from public.wa_tramos_horario((p_momento at time zone 'America/La_Paz')::date,
                                                        (p_momento at time zone 'America/La_Paz')::date) t
                  where p_momento >= t.ini and p_momento < t.fin)
$$;

-- «Cerrado · abre 14:00»: la próxima apertura (nulo si ahora está abierto).
create or replace function public.wa_proxima_apertura()
returns timestamptz language sql stable
set search_path = public as $$
  select case when public.wa_en_horario(now()) then null else
    (select min(t.ini) from public.wa_tramos_horario((now() at time zone 'America/La_Paz')::date,
                                                     (now() at time zone 'America/La_Paz')::date + 14) t
      where t.ini > now()) end
$$;

-- El último rato cerrado: desde el último cierre hasta la apertura actual (o hasta ahora, si sigue cerrado).
create or replace function public.wa_periodo_cerrado()
returns table (desde timestamptz, hasta timestamptz)
language plpgsql stable
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_abierto timestamptz;
begin
  select t.ini into v_abierto from public.wa_tramos_horario(v_hoy, v_hoy) t where now() >= t.ini and now() < t.fin;
  hasta := v_abierto;
  select max(t.fin) into desde from public.wa_tramos_horario(v_hoy - 14, v_hoy) t where t.fin <= coalesce(v_abierto, now());
  return next;
end $$;

-- Reglas de atención: el horario acepta hasta 3 tramos por día, en orden y sin superponerse.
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

-- Horario real del equipo (Ronald, 2026-12-05): lunes a viernes 8–12 y 14–18, sábado 8–12.
insert into public.configuracion (clave, valor) values ('whatsapp_horario',
  '{"1": [["08:00","12:00"],["14:00","18:00"]], "2": [["08:00","12:00"],["14:00","18:00"]],
    "3": [["08:00","12:00"],["14:00","18:00"]], "4": [["08:00","12:00"],["14:00","18:00"]],
    "5": [["08:00","12:00"],["14:00","18:00"]], "6": [["08:00","12:00"]]}'::jsonb)
on conflict (clave) do update set valor = excluded.valor;

-- ── 2. Configuración del análisis ───────────────────────────────────────────────────────────
insert into public.configuracion (clave, valor) values ('whatsapp_analisis', jsonb_build_object(
  'activo', false,
  'modelo', 'claude-opus-5-5',
  'limite_usd', 50,
  'precio_entrada', 4,     -- US$ por millón de tokens de entrada (Claude Opus 5.5)
  'precio_salida', 20,     -- US$ por millón de tokens de salida
  'solo_sugerir_hasta', '2027-01-02',
  'cerrar_confianza', 0.85,
  'tipo_confianza', 0.9,
  'activado_en', null,
  'apagado_motivo', null))
on conflict (clave) do nothing;

create or replace function public.wa_analisis_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce((select valor from public.configuracion where clave = 'whatsapp_analisis'), '{}'::jsonb)
$$;

-- ── 3. Tabla ────────────────────────────────────────────────────────────────────────────────
create table public.wa_analisis (
  id                 uuid primary key default gen_random_uuid(),
  conversacion_id    uuid not null references public.wa_conversaciones(id) on delete cascade,
  hasta_mensaje      uuid references public.wa_mensajes(id) on delete set null,
  desde_momento      timestamptz not null,
  hasta_momento      timestamptz not null,
  mensajes           integer not null default 0,
  fuera_horario      boolean not null default false,
  estado             text not null default 'pendiente' check (estado in ('pendiente', 'hecho', 'error')),
  intentos           integer not null default 1,
  resumen            text check (resumen is null or length(resumen) <= 400),
  intencion          text check (intencion is null or intencion in
                       ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                        'informacion', 'cierre', 'proveedor', 'interno', 'otro')),
  requiere_respuesta boolean,
  prioridad          text check (prioridad is null or prioridad in ('urgente', 'normal', 'no_requiere')),
  motivo_prioridad   text,
  tipo_sugerido      text check (tipo_sugerido is null or tipo_sugerido in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro')),
  confianza          numeric(3,2) check (confianza is null or confianza between 0 and 1),
  pais               text,
  idioma             text,
  datos              jsonb not null default '{}'::jsonb,
  accion             text check (accion is null or accion in ('cerro_espera', 'puso_tipo')),
  modelo             text,
  tokens_entrada     integer not null default 0,
  tokens_salida      integer not null default 0,
  costo_usd          numeric(10,5) not null default 0,
  error              text,
  corregido_por      uuid references public.usuarios(id) on delete set null,
  corregido_en       timestamptz,
  correccion         jsonb,
  creado_en          timestamptz not null default now(),
  analizado_en       timestamptz
);
create index wa_analisis_conversacion on public.wa_analisis (conversacion_id, hasta_momento desc);
create index wa_analisis_creado on public.wa_analisis (creado_en desc);
comment on table public.wa_analisis is 'Análisis 24/7 de los mensajes entrantes con IA (A1). La IA no responde al cliente.';

alter table public.wa_sin_respuesta drop constraint if exists wa_sin_respuesta_motivo_check;
alter table public.wa_sin_respuesta add constraint wa_sin_respuesta_motivo_check
  check (motivo in ('cerro', 'llamada', 'otro_numero', 'otro', 'automatico', 'analisis'));

-- ── 4. Qué falta analizar ───────────────────────────────────────────────────────────────────
-- Ráfagas de mensajes entrantes sin analizar: sin mensajes nuevos hace 20 s, de las últimas 24 h y desde que se
-- encendió el análisis (12 h antes, para cubrir la noche). Contactos internos no se analizan.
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
     where c.tipo_contacto is distinct from 'interno'
       and c.ultimo_entrante_en > (select desde from cfg)
       and c.ultimo_entrante_en <= now() - interval '20 seconds'
  )
  select v.id, r.desde_momento, r.hasta_momento, r.hasta_mensaje, r.mensajes
    from conv v
    cross join lateral (
      select min(m.momento) as desde_momento, max(m.momento) as hasta_momento, count(*)::int as mensajes,
             (array_agg(m.id order by m.momento desc))[1] as hasta_mensaje
        from public.wa_mensajes m
       where m.conversacion_id = v.id and m.direccion = 'entrante' and m.borrado_en is null and m.momento > v.analizado
    ) r
   where r.mensajes > 0
$$;

-- Para el cron: ¿hay algo que mandar a la función?
create or replace function public.wa_analisis_hay_pendientes()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((public.wa_analisis_config() ->> 'activo')::boolean, false)
     and exists (select 1 from public.wa_analisis_candidatas())
$$;

create or replace function public.wa_analisis_gasto_mes()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(costo_usd), 0) from public.wa_analisis
   where creado_en >= (date_trunc('month', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')
$$;

-- ¿Cliente con pedido activo? (para la regla de urgente)
create or replace function public.wa_pedidos_activos(p_cliente uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('codigo', p.codigo, 'estado', p.estado, 'producto', p.producto,
                                               'toneladas', p.toneladas, 'incoterm', p.incoterm,
                                               'entrega_hasta', p.entrega_hasta) order by p.creado_en desc), '[]'::jsonb)
    from public.pedidos p
   where p_cliente is not null and p.cliente_id = p_cliente and p.estado in ('confirmado', 'en_ejecucion')
$$;

-- Toma hasta p_limite ráfagas, las marca «pendiente» y devuelve lo que la IA necesita leer. Solo la función.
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
          select m.momento, jsonb_build_object(
                   'de', case when m.direccion = 'entrante' then 'contacto' else 'reynales' end,
                   'hora', to_char(m.momento at time zone 'America/La_Paz', 'Dy DD/MM HH24:MI'),
                   'tipo', m.tipo,
                   'texto', left(coalesce(m.texto, case when m.nombre_archivo is not null then '[archivo: ' || m.nombre_archivo || ']'
                                                       else '[' || m.tipo || ']' end), 800),
                   'nuevo', m.direccion = 'entrante' and m.momento >= v_c.desde_momento) as m
            from public.wa_mensajes m
           where m.conversacion_id = v_conv.id and m.borrado_en is null and m.momento <= v_c.hasta_momento
           order by m.momento desc limit 20) x)));
    v_id := null;
  end loop;
  return v_salida;
end $$;

-- Urgente (decisión 4 del plan, regla fija): prospecto nuevo con intención de compra, reclamo, o cliente con pedido
-- activo que pregunta por su envío o su pago.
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

-- Guarda la respuesta de la IA. Solo la función.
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

-- Error de la IA (se reintenta hasta 3 veces). Lo gastado igual se cuenta.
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

-- ── 5. Lo que usa el panel ──────────────────────────────────────────────────────────────────
-- «¿Algo está mal? Corregir»: deja constancia para medir la calidad. Si el análisis quitó la espera y no era un
-- cierre, la conversación vuelve a pendientes.
create or replace function public.wa_analisis_corregir(p_id uuid, p_prioridad text, p_intencion text, p_tipo text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.wa_analisis;
  c public.wa_conversaciones;
  v_espera timestamptz;
begin
  select * into a from public.wa_analisis where id = p_id for update;
  if a.id is null then raise exception 'Análisis no encontrado.'; end if;
  perform public.wa_exigir(a.conversacion_id);
  if p_prioridad is not null and p_prioridad not in ('urgente', 'normal', 'no_requiere') then raise exception 'Prioridad no válida.'; end if;
  if p_intencion is not null and p_intencion not in ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                                                     'informacion', 'cierre', 'proveedor', 'interno', 'otro') then
    raise exception 'Intención no válida.';
  end if;
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then raise exception 'Tipo no válido.'; end if;
  if length(coalesce(p_nota, '')) > 300 then raise exception 'La nota puede tener hasta 300 caracteres.'; end if;

  update public.wa_analisis set corregido_por = auth.uid(), corregido_en = now(),
         correccion = jsonb_strip_nulls(jsonb_build_object('prioridad', p_prioridad, 'intencion', p_intencion, 'tipo', p_tipo,
                                                           'nota', nullif(btrim(coalesce(p_nota, '')), '')))
   where id = p_id;

  if a.accion = 'cerro_espera' and coalesce(p_prioridad, 'no_requiere') <> 'no_requiere' then
    select * into c from public.wa_conversaciones where id = a.conversacion_id for update;
    select s.pendiente_desde into v_espera from public.wa_sin_respuesta s
     where s.conversacion_id = c.id and s.motivo = 'analisis' order by s.creado_en desc limit 1;
    if c.pendiente_desde is null and v_espera is not null
       and (c.ultimo_saliente_en is null or c.ultimo_saliente_en < a.desde_momento) then
      update public.wa_conversaciones set pendiente_desde = v_espera, actualizado_en = now() where id = c.id;
      insert into public.wa_notas (conversacion_id, autor, texto)
      values (c.id, auth.uid(), 'Análisis corregido: sí requiere respuesta. Vuelve a pendientes.');
    end if;
  end if;
end $$;

-- Estado para la cabecera de la bandeja y la tarjeta de Reglas de atención.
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

-- Interruptor y límite de gasto (administración y gerencia).
create or replace function public.wa_analisis_configurar(p_activo boolean, p_limite numeric)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  v_limite numeric := coalesce(p_limite, (v_cfg ->> 'limite_usd')::numeric, 50);
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if v_limite not between 5 and 500 then raise exception 'El límite de gasto debe estar entre US$ 5 y US$ 500 al mes.'; end if;
  if coalesce(p_activo, false) and public.wa_analisis_gasto_mes() >= v_limite then
    raise exception 'Este mes ya se gastó el límite (US$ %). Suba el límite para volver a encender.', v_limite;
  end if;
  v_cfg := v_cfg || jsonb_build_object('limite_usd', v_limite);
  if p_activo is not null then
    v_cfg := v_cfg || jsonb_build_object('activo', p_activo, 'apagado_motivo', case when p_activo then null else 'manual' end);
    if p_activo and not coalesce((public.wa_analisis_config() ->> 'activo')::boolean, false) then
      v_cfg := v_cfg || jsonb_build_object('activado_en', now());
    end if;
  end if;
  insert into public.configuracion (clave, valor) values ('whatsapp_analisis', v_cfg)
  on conflict (clave) do update set valor = excluded.valor;
end $$;

-- Banda «Mientras estaba cerrado»: lo que llegó en el último rato cerrado (último análisis de cada conversación).
-- Con los permisos de quien mira (cada comercial ve sus conversaciones).
create or replace function public.wa_resumen_cerrado()
returns jsonb language plpgsql stable security invoker
set search_path = public as $$
declare
  v_desde timestamptz;
  v_hasta timestamptz;
  v jsonb;
begin
  select desde, hasta into v_desde, v_hasta from public.wa_periodo_cerrado();
  if v_desde is null then return null; end if;
  with ult as (
    select distinct on (a.conversacion_id) a.*
      from public.wa_analisis a
     where a.estado = 'hecho' and a.hasta_momento > v_desde and a.hasta_momento <= coalesce(v_hasta, now())
     order by a.conversacion_id, a.hasta_momento desc
  )
  select jsonb_build_object(
    'desde', v_desde, 'hasta', v_hasta,
    'conversaciones', count(*),
    'urgentes', count(*) filter (where prioridad = 'urgente'),
    'cotizar', count(*) filter (where intencion in ('cotizar', 'pedido')),
    'envio_pago', count(*) filter (where intencion in ('consulta_envio', 'consulta_pago')),
    'reclamos', count(*) filter (where intencion = 'reclamo'),
    'no_requiere', count(*) filter (where prioridad = 'no_requiere'))
    into v from ult;
  return v;
end $$;

-- ── 6. Seguridad ────────────────────────────────────────────────────────────────────────────
alter table public.wa_analisis enable row level security;
create policy wa_analisis_leer on public.wa_analisis for select to authenticated
  using (public.wa_puede_ver(conversacion_id));
revoke all on public.wa_analisis from anon;
revoke insert, update, delete, truncate on public.wa_analisis from authenticated;
grant select on public.wa_analisis to authenticated;

revoke all on function public.wa_tramos_horario(date, date) from public, anon;
revoke all on function public.wa_en_horario(timestamptz) from public, anon;
revoke all on function public.wa_proxima_apertura() from public, anon;
revoke all on function public.wa_periodo_cerrado() from public, anon;
revoke all on function public.wa_analisis_config() from public, anon, authenticated;
revoke all on function public.wa_analisis_candidatas() from public, anon, authenticated;
revoke all on function public.wa_analisis_hay_pendientes() from public, anon, authenticated;
revoke all on function public.wa_analisis_gasto_mes() from public, anon, authenticated;
revoke all on function public.wa_pedidos_activos(uuid) from public, anon, authenticated;
revoke all on function public.wa_analisis_tomar(integer) from public, anon, authenticated;
revoke all on function public.wa_analisis_motivo_urgente(uuid, text, text) from public, anon, authenticated;
revoke all on function public.wa_analisis_guardar(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.wa_analisis_error(uuid, text, integer, integer) from public, anon, authenticated;
revoke all on function public.wa_analisis_corregir(uuid, text, text, text, text) from public, anon;
revoke all on function public.wa_analisis_estado() from public, anon;
revoke all on function public.wa_analisis_configurar(boolean, numeric) from public, anon;
revoke all on function public.wa_resumen_cerrado() from public, anon;
grant execute on function public.wa_tramos_horario(date, date), public.wa_en_horario(timestamptz), public.wa_proxima_apertura(),
  public.wa_periodo_cerrado(), public.wa_analisis_corregir(uuid, text, text, text, text), public.wa_analisis_estado(),
  public.wa_analisis_configurar(boolean, numeric), public.wa_resumen_cerrado() to authenticated;

do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_analisis_tomar(integer), public.wa_analisis_guardar(uuid, jsonb),
      public.wa_analisis_error(uuid, text, integer, integer), public.wa_analisis_hay_pendientes(),
      public.wa_analisis_gasto_mes(), public.wa_analisis_config() to service_role;
  end if;
end
$roles$;

-- ── 7. Cron: cada minuto, solo si hay algo por analizar ─────────────────────────────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-analizar-1-min';
    perform cron.schedule(
      'wa-analizar-1-min',
      '* * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/wa-analizar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        )
        where public.wa_analisis_hay_pendientes();
      $job$
    );
  end if;
end
$cron$;
