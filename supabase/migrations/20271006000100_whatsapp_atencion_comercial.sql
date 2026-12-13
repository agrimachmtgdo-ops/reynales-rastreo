-- WhatsApp comercial · Atención: ninguna consulta se pierde (encargo v3.1 del 12-dic-2026, PR 1: base de datos).
--
-- Ronald aprobó el plan y la «Propuesta 3.0» (atención útil, relevo único al minuto 20, reloj de precio, autor
-- desconocido) y del «Informe Comercial v3.1» el control de apertura del turno, el seguimiento al cotizar y un solo
-- aviso por nivel y destinatario. Este archivo trae todo el PR 1:
--   A0  wa_sumar_minutos_laborales: suma minutos de atención (lo de fuera de horario cuenta desde la apertura).
--   A1  El mensaje automático del celular («Gracias por tu mensaje…») ya no cuenta como respuesta. Corrección única
--       de los últimos 7 días, con respaldo de los tiempos retirados (wa_aut_respaldo_tiempos).
--   A1b Atención útil: un saludo o una frase de espera ya no apaga la alerta (interruptor whatsapp_atencion_util).
--   A2  Solicitud comercial (wa_solicitudes): una por consulta de precio, pedido o información, con su responsable,
--       plazos, historial, tarea «Enviar precio», prospecto y vínculo con la proforma enviada.
--   A3  Escalamiento: aviso a los 15, relevo único a los 20 (whatsapp_relevo_a), Ronald a los 30.
--   A4  Nivel «precio vencido» y avisos de la bandeja al celular, solo a la destinataria.
--   A5  Alarma cuando un número real escribe a una conversación unida al cliente de prueba.
--   A6  Registro de llamadas (llamadas_comerciales) con su tarea «Devolver llamada».
--   A7  Rescate de consultas antiguas (solo lectura) y su resultado.
--   A8  Cifras del tablero de atención y embudo comercial.
--   A9  wa_guardar_reglas_atencion: las reglas nuevas, en Reglas de atención.
--   A10 wa_mi_turno: lo que cada persona tiene que atender, con las conversaciones «por revisar».
--   A11 Control de apertura del turno (titular, relevo y avisos en el celular).
--   A12 Seguimiento al cotizar: fecha por defecto al emitir, con la tarea que ya existe.
--   A13 Un solo aviso por nivel y destinatario (wa_avisos_enviados).
-- No envía mensajes. Las claves nuevas quedan con sus valores por defecto; solo whatsapp_escalar_min pasa de 60 a 30
-- (aprobado por Ronald; la reversión lo devuelve).
-- Reversión: supabase/revertir/20271006000100_whatsapp_atencion_comercial.sql
set search_path = public, extensions;

-- ── Configuración ───────────────────────────────────────────────────────────────────────────
insert into public.configuracion (clave, valor) values
  ('whatsapp_textos_automaticos', '["Gracias por tu mensaje. En este momento no podemos responder", "Gracias por comunicarte con industriasreynalesrl"]'::jsonb),
  ('whatsapp_atencion_util', 'true'::jsonb),
  ('whatsapp_plazo_precio_min', '120'::jsonb),
  ('whatsapp_relevo_min', '20'::jsonb),
  ('whatsapp_relevo_a', '[]'::jsonb),
  ('whatsapp_solicitudes_activo', 'true'::jsonb),
  ('whatsapp_push_bandeja', 'true'::jsonb),
  ('whatsapp_numeros_prueba', '[]'::jsonb),
  ('whatsapp_apertura_control', 'true'::jsonb),
  ('whatsapp_apertura_antes_min', '15'::jsonb),
  ('cotizacion_seguimiento_dias', '2'::jsonb),
  ('whatsapp_aviso_unico', 'true'::jsonb)
on conflict (clave) do nothing;

-- Ronald a los 30: se guarda el valor anterior (60) para la reversión.
update public.configuracion c
   set valor = c.valor || jsonb_build_object('antes_aten', jsonb_build_object(
         'escalar_min', (select valor from public.configuracion where clave = 'whatsapp_escalar_min'))),
       actualizado_en = now()
 where c.clave = 'whatsapp_avisos' and not (c.valor ? 'antes_aten');
insert into public.configuracion (clave, valor, actualizado_en) values ('whatsapp_escalar_min', '30'::jsonb, now())
on conflict (clave) do update set valor = '30'::jsonb, actualizado_en = now();

create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select ('{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15, "reciben": []}'::jsonb
          || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
          || jsonb_build_object('escalar_min',
               coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'whatsapp_escalar_min'), 30)))
         - 'antes_e1' - 'antes_v3' - 'antes_aten'
$$;

-- Lectura de una clave de la configuración (internas).
create or replace function public.wa_conf_bool(p_clave text, p_omision boolean)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select case jsonb_typeof(valor) when 'boolean' then (valor #>> '{}')::boolean
                                                   when 'string' then (valor #>> '{}') in ('true', 'si', 'sí', '1') end
                     from public.configuracion where clave = p_clave), p_omision)
$$;
create or replace function public.wa_conf_int(p_clave text, p_omision integer)
returns integer language sql stable security definer
set search_path = public as $$
  select coalesce((select case when (valor #>> '{}') ~ '^-?[0-9]+$' then (valor #>> '{}')::int end
                     from public.configuracion where clave = p_clave), p_omision)
$$;
-- Lista de usuarios (texto jsonb) en el orden guardado.
create or replace function public.wa_conf_usuarios(p_clave text)
returns uuid[] language sql stable security definer
set search_path = public as $$
  select coalesce(array_agg(x.v::uuid order by x.n), '{}')
    from public.configuracion c
   cross join lateral jsonb_array_elements_text(case when jsonb_typeof(c.valor) = 'array' then c.valor else '[]'::jsonb end)
         with ordinality x(v, n)
   where c.clave = p_clave and x.v ~ '^[0-9a-fA-F-]{36}$'
$$;

-- Clave de una espera en texto (independiente de la zona horaria de la sesión).
create or replace function public.wa_espera_clave(p timestamptz)
returns text language sql immutable as $$
  select to_char(p at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')
$$;

-- ── A0 · Sumar minutos de atención ─────────────────────────────────────────────────────────
-- Devuelve el momento en que se cumplen p_minutos dentro del horario (wa_tramos_horario). Lo que entra fuera de
-- horario empieza a contar al abrir el siguiente tramo. Si no hay horario en los próximos 120 días, cuenta reloj.
create or replace function public.wa_sumar_minutos_laborales(p_desde timestamptz, p_minutos integer)
returns timestamptz language plpgsql stable
set search_path = public as $$
declare
  v_resto numeric := greatest(coalesce(p_minutos, 0), 0);
  v_dia date := (p_desde at time zone 'America/La_Paz')::date;
  t record;
  v_tramo numeric;
begin
  if p_desde is null then return null; end if;
  if v_resto = 0 then return p_desde; end if;
  for t in select x.ini, x.fin from public.wa_tramos_horario(v_dia, v_dia + 120) x where x.fin > p_desde order by x.ini loop
    v_tramo := extract(epoch from (t.fin - greatest(t.ini, p_desde))) / 60;
    if v_tramo >= v_resto then
      return greatest(t.ini, p_desde) + make_interval(secs => v_resto * 60);
    end if;
    v_resto := v_resto - v_tramo;
  end loop;
  return p_desde + make_interval(mins => coalesce(p_minutos, 0));
end $$;

-- ── A1 · ¿Es el mensaje automático del celular? ────────────────────────────────────────────
-- Compara el comienzo del texto con la lista whatsapp_textos_automaticos, sin mayúsculas ni espacios al inicio.
create or replace function public.wa_es_auto_celular(p_texto text)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce(btrim(p_texto), '') <> '' and exists (
    select 1 from jsonb_array_elements_text(
             coalesce((select valor from public.configuracion where clave = 'whatsapp_textos_automaticos'), '[]'::jsonb)) f
     where btrim(f) <> '' and starts_with(lower(ltrim(p_texto)), lower(ltrim(f))))
$$;

-- ¿Es un envío automático (el del celular, el aviso de fuera de horario o uno automático del panel)?
create or replace function public.wa_es_automatico(p_origen text, p_texto text)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.wa_es_auto_celular(p_texto)
      or (p_origen = 'panel' and coalesce(current_setting('wa.automatico', true), '') = 'si')
      or (p_origen = 'panel' and btrim(coalesce(p_texto, '')) <> ''
          and btrim(p_texto) = btrim(coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario'), '')))
$$;

-- ── Tablas y columnas ──────────────────────────────────────────────────────────────────────
-- A1: respaldo de los tiempos que terminaron en un mensaje automático (la reversión los devuelve).
create table public.wa_aut_respaldo_tiempos (like public.wa_tiempos);
comment on table public.wa_aut_respaldo_tiempos is 'Atención (A1): tiempos que «terminaron» en el mensaje automático del celular, retirados (para revertir).';
create table public.wa_aut_respaldo_conversaciones (
  conversacion_id uuid primary key,
  pendiente_antes timestamptz,
  pendiente_puesto timestamptz not null
);
comment on table public.wa_aut_respaldo_conversaciones is 'Atención (A1): conversaciones que volvieron a esperar respuesta (para revertir).';
alter table public.wa_aut_respaldo_tiempos enable row level security;
alter table public.wa_aut_respaldo_conversaciones enable row level security;
revoke all on public.wa_aut_respaldo_tiempos, public.wa_aut_respaldo_conversaciones from anon, authenticated;

-- A3: relevo único por espera; el historial de asignaciones admite el motivo «relevo».
alter table public.wa_conversaciones add column relevo_de timestamptz;
comment on column public.wa_conversaciones.relevo_de is 'Atención (A3): espera (pendiente_desde) que ya tuvo su relevo. Un relevo por espera.';
alter table public.wa_asignaciones drop constraint if exists wa_asignaciones_motivo_check;
alter table public.wa_asignaciones add constraint wa_asignaciones_motivo_check
  check (motivo in ('automatica', 'cliente', 'tomar', 'pasar', 'relevo'));

-- A2: tareas nuevas (enviar precio, devolver llamada, reenviar proforma).
alter table public.tareas_comerciales drop constraint if exists tareas_comerciales_tipo_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_tipo_check
  check (tipo in ('generar_pedido', 'consulta', 'revisar_cancelado', 'enviar_precio', 'devolver_llamada', 'reenviar_proforma'));

-- A6: registro de llamadas (antes que las solicitudes, que pueden nacer de una llamada).
create table public.llamadas_comerciales (
  id              uuid primary key default gen_random_uuid(),
  momento         timestamptz not null default now(),
  tipo            text not null check (tipo in ('recibida', 'perdida', 'devuelta')),
  nombre          text check (nombre is null or length(btrim(nombre)) between 1 and 120),
  numero          text check (numero is null or numero ~ '^[0-9]{6,15}$'),
  cliente_id      uuid references public.clientes (id) on delete set null,
  prospecto_id    uuid references public.prospectos (id) on delete set null,
  conversacion_id uuid references public.wa_conversaciones (id) on delete set null,
  producto        text check (producto is null or length(producto) <= 120),
  nota            text check (nota is null or length(nota) <= 500),
  pidio_precio    boolean not null default false,
  usuario_id      uuid references public.usuarios (id) on delete set null,
  devuelve_a      uuid references public.llamadas_comerciales (id) on delete set null,
  tarea_id        uuid references public.tareas_comerciales (id) on delete set null,
  creado_en       timestamptz not null default now(),
  check (tipo <> 'devuelta' or devuelve_a is not null)
);
create index llamadas_comerciales_momento on public.llamadas_comerciales (momento desc);
create index llamadas_comerciales_devuelve on public.llamadas_comerciales (devuelve_a) where devuelve_a is not null;
comment on table public.llamadas_comerciales is 'Atención (A6): llamadas comerciales recibidas, perdidas y devueltas. Se escriben con llamada_registrar y llamada_devuelta.';

-- A2: solicitud comercial (una por consulta, no por conversación).
create table public.wa_solicitudes (
  id                    uuid primary key default gen_random_uuid(),
  conversacion_id       uuid references public.wa_conversaciones (id) on delete cascade,
  mensaje_id            uuid references public.wa_mensajes (id) on delete set null,
  llamada_id            uuid references public.llamadas_comerciales (id) on delete set null,
  origen                text not null default 'ia' check (origen in ('ia', 'manual', 'llamada')),
  intencion             text not null check (intencion in ('precio', 'pedido', 'informacion')),
  datos                 jsonb not null default '{}'::jsonb,
  pais                  text check (pais is null or length(pais) <= 40),
  estado                text not null default 'abierta'
                        check (estado in ('abierta', 'esperando_dato', 'precio_enviado', 'pedido', 'postergada', 'perdida', 'descartada')),
  responsable_id        uuid references public.usuarios (id) on delete set null,
  abierta_en            timestamptz not null,
  primera_respuesta_en  timestamptz,
  atencion_util_en      timestamptz,
  vence_respuesta       timestamptz not null,
  vence_precio          timestamptz,
  minutos_pausados      numeric(10, 1) not null default 0,
  pausada_desde         timestamptz,
  saldo_precio_min      numeric(10, 1),
  dato_pedido           text check (dato_pedido is null or length(dato_pedido) <= 300),
  precio_enviado_en     timestamptz,
  insistencias          integer not null default 0 check (insistencias >= 0),
  cotizacion_id         uuid references public.cotizaciones (id) on delete set null,
  prospecto_id          uuid references public.prospectos (id) on delete set null,
  tarea_id              uuid references public.tareas_comerciales (id) on delete set null,
  motivo_cierre         text check (motivo_cierre is null or length(motivo_cierre) <= 300),
  nota_cierre           text check (nota_cierre is null or length(nota_cierre) <= 500),
  fecha_postergada      date,
  cerrada_por           uuid references public.usuarios (id) on delete set null,
  cerrada_en            timestamptz,
  version               integer not null default 1,
  creado_en             timestamptz not null default now(),
  check (conversacion_id is not null or llamada_id is not null),
  check ((estado = 'esperando_dato') = (pausada_desde is not null)),
  check (estado <> 'postergada' or fecha_postergada is not null)
);
create unique index wa_solicitudes_abierta on public.wa_solicitudes (conversacion_id, intencion)
  where estado in ('abierta', 'esperando_dato');
create unique index wa_solicitudes_llamada on public.wa_solicitudes (llamada_id) where conversacion_id is null;
create index wa_solicitudes_responsable on public.wa_solicitudes (responsable_id, estado);
create index wa_solicitudes_vivas on public.wa_solicitudes (vence_precio) where estado in ('abierta', 'esperando_dato');
create index wa_solicitudes_abierta_en on public.wa_solicitudes (abierta_en);
comment on table public.wa_solicitudes is 'Atención (A2): una solicitud por consulta de precio, pedido o información. Se escribe con las funciones wa_solicitud_*.';
comment on column public.wa_solicitudes.atencion_util_en is 'Primer saliente útil (wa_es_util) o una acción del panel (pedir dato, precio enviado).';
comment on column public.wa_solicitudes.saldo_precio_min is 'Minutos de atención que quedaban para el precio al pedir un dato (se suman al reanudar).';

create table public.wa_solicitudes_historial (
  id           bigint generated always as identity primary key,
  solicitud_id uuid not null references public.wa_solicitudes (id) on delete cascade,
  momento      timestamptz not null default now(),
  usuario_id   uuid references public.usuarios (id) on delete set null,
  accion       text not null check (length(accion) between 1 and 40),
  de           text,
  a            text,
  detalle      text check (detalle is null or length(detalle) <= 600)
);
create index wa_solicitudes_historial_idx on public.wa_solicitudes_historial (solicitud_id, momento);
comment on table public.wa_solicitudes_historial is 'Atención (A2): quién, cuándo, de quién a quién y qué cambió en cada solicitud.';

alter table public.llamadas_comerciales add column solicitud_id uuid references public.wa_solicitudes (id) on delete set null;

-- A4: niveles nuevos de la bandeja (relevo y precio vencido) y la solicitud de cada alerta de precio.
alter table public.wa_alertas drop constraint if exists wa_alertas_nivel_check;
alter table public.wa_alertas add constraint wa_alertas_nivel_check check (nivel in ('aviso', 'escalada', 'gerencia', 'relevo', 'precio'));
alter table public.wa_alertas add column solicitud_id uuid references public.wa_solicitudes (id) on delete cascade;
alter table public.wa_alertas drop constraint if exists wa_alertas_conversacion_id_pendiente_desde_nivel_key;
create unique index wa_alertas_espera_nivel on public.wa_alertas (conversacion_id, pendiente_desde, nivel) where nivel <> 'precio';
create unique index wa_alertas_precio on public.wa_alertas (solicitud_id) where nivel = 'precio';
comment on column public.wa_alertas.nivel is
  'aviso (a quien atiende, 15 min), relevo (a la persona de respaldo, 20 min), escalada («Después pasa a», 30 min), precio (precio vencido de una solicitud), gerencia (solo registros anteriores).';

-- A7: resultado del rescate de consultas antiguas.
create table public.wa_rescate_resultado (
  id              bigint generated always as identity primary key,
  conversacion_id uuid not null references public.wa_conversaciones (id) on delete cascade,
  fecha_consulta  timestamptz not null,
  resultado       text not null check (resultado in ('recuperada', 'ya_atendida', 'perdida', 'no_corresponde')),
  nota            text check (nota is null or length(nota) <= 500),
  usuario         uuid references public.usuarios (id) on delete set null,
  momento         timestamptz not null default now(),
  unique (conversacion_id, fecha_consulta)
);
comment on table public.wa_rescate_resultado is 'Atención (A7): qué se hizo con cada consulta antigua sin respuesta. No envía nada.';

-- A11: una revisión por día del turno que abre.
create table public.wa_controles_apertura (
  fecha       date primary key,
  titular     uuid references public.usuarios (id) on delete set null,
  respaldo    uuid references public.usuarios (id) on delete set null,
  faltas      text[] not null default '{}',
  revisado_en timestamptz not null default now(),
  alarma_id   uuid references public.alarmas (id) on delete set null
);
comment on table public.wa_controles_apertura is 'Atención (A11): control de apertura del turno de WhatsApp (titular, relevo y avisos en el celular).';

-- A13: un solo aviso por nivel y destinatario en cada espera.
create table public.wa_avisos_enviados (
  conversacion_id uuid not null references public.wa_conversaciones (id) on delete cascade,
  espera          text not null,
  nivel           text not null check (nivel in ('aviso', 'relevo', 'escalada', 'precio')),
  usuario_id      uuid not null references public.usuarios (id) on delete cascade,
  enviado_en      timestamptz not null default now(),
  primary key (conversacion_id, espera, nivel, usuario_id)
);
comment on table public.wa_avisos_enviados is 'Atención (A13): avisos al celular ya mandados (espera = pendiente_desde, o la solicitud en el nivel precio).';

-- ── Permisos de las tablas nuevas ──────────────────────────────────────────────────────────
alter table public.wa_solicitudes enable row level security;
alter table public.wa_solicitudes_historial enable row level security;
alter table public.llamadas_comerciales enable row level security;
alter table public.wa_rescate_resultado enable row level security;
alter table public.wa_controles_apertura enable row level security;
alter table public.wa_avisos_enviados enable row level security;

create or replace function public.wa_solicitud_puede_ver(p_conversacion uuid, p_responsable uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.wa_puede_atender() and case when p_conversacion is not null then public.wa_puede_ver(p_conversacion)
                                            else public.tarea_puede_ver(p_responsable) end
$$;

create policy wa_solicitudes_leer on public.wa_solicitudes for select to authenticated
  using (public.wa_solicitud_puede_ver(conversacion_id, responsable_id));
create policy wa_solicitudes_historial_leer on public.wa_solicitudes_historial for select to authenticated
  using (exists (select 1 from public.wa_solicitudes s where s.id = solicitud_id
                    and public.wa_solicitud_puede_ver(s.conversacion_id, s.responsable_id)));
create policy llamadas_comerciales_leer on public.llamadas_comerciales for select to authenticated
  using (public.wa_puede_atender() and (public.tarea_puede_ver(usuario_id) or usuario_id is null and public.wa_puede_configurar()));
create policy wa_rescate_resultado_leer on public.wa_rescate_resultado for select to authenticated
  using (public.wa_puede_atender() and public.wa_puede_ver(conversacion_id));
create policy wa_controles_apertura_leer on public.wa_controles_apertura for select to authenticated
  using (public.wa_puede_configurar());
create policy wa_avisos_enviados_leer on public.wa_avisos_enviados for select to authenticated
  using (public.wa_puede_configurar());
revoke all on public.wa_solicitudes, public.wa_solicitudes_historial, public.llamadas_comerciales, public.wa_rescate_resultado,
  public.wa_controles_apertura, public.wa_avisos_enviados from anon;
revoke insert, update, delete, truncate on public.wa_solicitudes, public.wa_solicitudes_historial, public.llamadas_comerciales,
  public.wa_rescate_resultado, public.wa_controles_apertura, public.wa_avisos_enviados from authenticated;
grant select on public.wa_solicitudes, public.wa_solicitudes_historial, public.llamadas_comerciales, public.wa_rescate_resultado,
  public.wa_controles_apertura, public.wa_avisos_enviados to authenticated;

-- A4 · A11: tipos de alarma de la bandeja (los maneja WhatsApp: cierre manual; el sincronizador general no los toca).
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, orden) values
  ('whatsapp_aviso_responsable', 'WhatsApp: aviso a quien atiende', 'decidir', 'comercial', '{comercial}', 'manual', 81),
  ('whatsapp_relevo', 'WhatsApp: relevo a la persona de respaldo', 'escalada', 'comercial', '{comercial}', 'manual', 82),
  ('whatsapp_precio_vencido', 'WhatsApp: precio vencido', 'escalada', 'comercial', '{comercial}', 'manual', 83),
  ('whatsapp_apertura', 'WhatsApp: turno incompleto al abrir', 'decidir', 'comercial', '{gerencia,administrador}', 'manual', 84),
  ('whatsapp_numero_real_prueba', 'WhatsApp: número real en el cliente de prueba', 'decidir', 'administracion', '{administrador}', 'manual', 85)
on conflict (tipo) do nothing;

-- ── A1 · Respuesta útil: el automático del celular no cuenta (copia de w2a, una línea nueva) ───
create or replace function public.wa_es_util(p_tipo text, p_texto text)
returns boolean language plpgsql stable
set search_path = public as $$
declare
  v text := ' ' || public.wa_normalizar(p_texto) || ' ';
  v_frase text;
begin
  if p_tipo in ('image', 'document', 'video', 'audio', 'location', 'contacts', 'template', 'interactive') then return true; end if;
  if p_tipo in ('reaction', 'edit', 'revoke', 'sticker') then return false; end if;
  -- Atención (A1): el mensaje automático del celular no es una respuesta.
  if public.wa_es_auto_celular(p_texto) then return false; end if;
  if btrim(v) = '' then return false; end if;
  if btrim(v) = public.wa_normalizar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario')) then
    return false;
  end if;
  for v_frase in
    select public.wa_normalizar(f) from jsonb_array_elements_text(
      coalesce((select valor from public.configuracion where clave = 'whatsapp_frases_espera'), '[]'::jsonb)) f
     order by length(f) desc
  loop
    continue when v_frase = '';
    v := replace(v, ' ' || v_frase || ' ', ' ');
  end loop;
  return length(btrim(v)) >= 12;
end $$;

-- ── A1 · A1b · Guardar mensaje (copia de p1 con la rama saliente nueva) ──────────────────────
-- Orden en la rama saliente: 1) automático del celular: solo se guarda; 2) humano no útil (saludo, frase de espera):
-- se mide la primera respuesta, pero pendiente_desde sigue; 3) humano útil: igual que antes.
create or replace function public.wa_guardar_mensaje(
  p_mensaje jsonb, p_direccion text, p_origen text, p_telefono text, p_nombre text default null, p_bsuid text default null)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_tel text := nullif(public.solo_digitos(p_telefono), '');
  v_bsuid text := nullif(btrim(p_bsuid), '');
  v_tipo text := coalesce(nullif(p_mensaje ->> 'type', ''), 'desconocido');
  v_ts text := p_mensaje ->> 'timestamp';
  v_momento timestamptz;
  v_media jsonb;
  v_texto text;
  v_objetivo text;
  v_cliente uuid;
  v_comercial uuid;
  v_conv uuid;
  v_msg uuid;
  v_pendiente timestamptz;
  v_saliente timestamptz;
  v_cierre boolean := false;
  v_otro uuid;
  v_ed record;
  v_util boolean;
begin
  if v_tel is not null and v_tel !~ '^[0-9]{8,15}$' then v_tel := null; end if;
  if (v_tel is null and v_bsuid is null) or coalesce(p_mensaje ->> 'id', '') = '' then return false; end if;
  -- Segundos desde 1970; si viene otra cosa (avisos de prueba), la hora de llegada.
  v_momento := case when v_ts ~ '^[0-9]{9,11}$' then to_timestamp(v_ts::bigint) else now() end;

  v_media := case when v_tipo in ('image', 'document', 'audio', 'video', 'sticker') then p_mensaje -> v_tipo end;
  v_objetivo := case v_tipo when 'edit' then p_mensaje -> 'edit' ->> 'original_message_id'
                            when 'revoke' then p_mensaje -> 'revoke' ->> 'original_message_id' end;
  v_texto := case v_tipo
    when 'text' then p_mensaje -> 'text' ->> 'body'
    when 'button' then p_mensaje -> 'button' ->> 'text'
    when 'interactive' then coalesce(p_mensaje -> 'interactive' -> 'button_reply' ->> 'title',
                                     p_mensaje -> 'interactive' -> 'list_reply' ->> 'title')
    when 'reaction' then p_mensaje -> 'reaction' ->> 'emoji'
    when 'location' then nullif(concat_ws(', ', p_mensaje -> 'location' ->> 'name', p_mensaje -> 'location' ->> 'address',
                                          p_mensaje -> 'location' ->> 'latitude', p_mensaje -> 'location' ->> 'longitude'), '')
    when 'edit' then coalesce(p_mensaje -> 'edit' -> 'message' -> 'text' ->> 'body',
                              p_mensaje -> 'edit' -> 'message' -> (p_mensaje -> 'edit' -> 'message' ->> 'type') ->> 'caption')
    when 'contacts' then (select string_agg(c -> 'name' ->> 'formatted_name', ', ')
                            from jsonb_array_elements(coalesce(p_mensaje -> 'contacts', '[]'::jsonb)) c)
    else v_media ->> 'caption'
  end;

  -- Conversación: por teléfono; si no llegó teléfono (solo BSUID), por BSUID.
  if v_tel is not null then
    select id into v_conv from public.wa_conversaciones where telefono = v_tel;
    if v_conv is null and v_bsuid is not null then
      -- Antes llegó solo con BSUID: se completa el teléfono.
      select id into v_conv from public.wa_conversaciones where bsuid = v_bsuid and telefono is null for update;
      if v_conv is not null then
        update public.wa_conversaciones set telefono = v_tel where id = v_conv;
      end if;
    end if;
  else
    select id into v_conv from public.wa_conversaciones where bsuid = v_bsuid;
  end if;

  if v_conv is null then
    -- Cliente con ese WhatsApp (número completo, o guardado sin código de país).
    if v_tel is not null then
      select c.id, c.comercial_id into v_cliente, v_comercial
        from public.clientes c
       where length(public.solo_digitos(c.whatsapp)) >= 8
         and (public.solo_digitos(c.whatsapp) = v_tel or v_tel like '%' || public.solo_digitos(c.whatsapp))
       order by (public.solo_digitos(c.whatsapp) = v_tel) desc, c.razon_social
       limit 1;
      insert into public.wa_conversaciones as w (telefono, bsuid, nombre_perfil, cliente_id, asignado_a, archivada)
      values (v_tel, v_bsuid, left(nullif(btrim(p_nombre), ''), 120), v_cliente, v_comercial, p_origen = 'historial')
      on conflict (telefono) do update set nombre_perfil = coalesce(excluded.nombre_perfil, w.nombre_perfil)
      returning id into v_conv;
    else
      insert into public.wa_conversaciones as w (bsuid, nombre_perfil, archivada)
      values (v_bsuid, left(nullif(btrim(p_nombre), ''), 120), p_origen = 'historial')
      on conflict (bsuid) do update set nombre_perfil = coalesce(excluded.nombre_perfil, w.nombre_perfil)
      returning id into v_conv;
    end if;
  else
    update public.wa_conversaciones
       set nombre_perfil = coalesce(left(nullif(btrim(p_nombre), ''), 120), nombre_perfil)
     where id = v_conv and p_nombre is not null;
  end if;

  -- Completa el BSUID si aún no lo tiene (y nadie más lo usa).
  if v_bsuid is not null then
    select id into v_otro from public.wa_conversaciones where bsuid = v_bsuid;
    if v_otro is null then
      update public.wa_conversaciones set bsuid = v_bsuid where id = v_conv and bsuid is null;
    end if;
  end if;

  insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, media_id, media_mime,
                                  nombre_archivo, responde_a, estado, momento, edita_a, media_estado)
  values (v_conv, p_mensaje ->> 'id', p_direccion, p_origen, v_tipo, v_texto, v_media ->> 'id', v_media ->> 'mime_type',
          v_media ->> 'filename', p_mensaje -> 'context' ->> 'id',
          case when p_direccion = 'saliente' then 'enviado' end, v_momento, v_objetivo,
          case when v_media ->> 'id' is not null then 'pendiente' end)
  on conflict (wa_id) do nothing
  returning id into v_msg;
  if v_msg is null then return false; end if;  -- repetido: el proveedor reintentó

  -- Ediciones y borrados: se aplican al original (llegue antes o después que la edición).
  if v_objetivo is not null then
    if v_tipo = 'edit' then
      update public.wa_mensajes
         set texto_original = coalesce(texto_original, texto), texto = v_texto, editado_en = v_momento
       where wa_id = v_objetivo and (editado_en is null or editado_en <= v_momento);
    else
      update public.wa_mensajes set borrado_en = v_momento where wa_id = v_objetivo and borrado_en is null;
    end if;
    return true;  -- no abre espera ni cuenta como respuesta
  end if;
  for v_ed in
    select tipo, texto, momento from public.wa_mensajes
     where edita_a = p_mensaje ->> 'id' order by momento
  loop
    if v_ed.tipo = 'edit' then
      update public.wa_mensajes set texto_original = coalesce(texto_original, texto), texto = v_ed.texto, editado_en = v_ed.momento
       where id = v_msg;
    else
      update public.wa_mensajes set borrado_en = v_ed.momento where id = v_msg;
    end if;
  end loop;

  select pendiente_desde, ultimo_saliente_en into v_pendiente, v_saliente
    from public.wa_conversaciones where id = v_conv for update;

  if p_origen = 'historial' then
    update public.wa_conversaciones
       set ultimo_entrante_en = case when p_direccion = 'entrante' then greatest(ultimo_entrante_en, v_momento) else ultimo_entrante_en end,
           ultimo_saliente_en = case when p_direccion = 'saliente' then greatest(ultimo_saliente_en, v_momento) else ultimo_saliente_en end
     where id = v_conv;
  elsif p_direccion = 'entrante' then
    -- P1 · 1.1: cierre corto dentro de 60 min de nuestra respuesta, sin otra espera abierta: no espera respuesta.
    v_cierre := v_pendiente is null and v_saliente is not null
                and v_saliente >= v_momento - interval '60 minutes'
                and public.wa_es_cierre(v_tipo, v_texto);
    update public.wa_conversaciones
       set ultimo_entrante_en = greatest(ultimo_entrante_en, v_momento),
           -- Una reacción (👍) o un cierre corto no esperan respuesta.
           pendiente_desde = case when v_tipo = 'reaction' or v_cierre then pendiente_desde else coalesce(pendiente_desde, v_momento) end,
           no_leidos = no_leidos + 1,
           archivada = false,
           actualizado_en = now()
     where id = v_conv;
  elsif public.wa_es_auto_celular(v_texto) then
    -- Atención (A1): el mensaje automático del celular se guarda y nada más: no mide tiempos ni cierra la espera.
    null;
  else
    -- Atención (A1b): un saludo o una frase de espera se mide como primera respuesta, pero no apaga la espera.
    v_util := public.wa_es_util(v_tipo, v_texto) or not public.wa_conf_bool('whatsapp_atencion_util', true);
    if v_pendiente is not null and v_momento >= v_pendiente then
      insert into public.wa_tiempos (conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen)
      values (v_conv, v_pendiente, v_momento,
              round(extract(epoch from (v_momento - v_pendiente)) / 60, 1),
              public.minutos_laborales(v_pendiente, v_momento),
              case when p_origen = 'panel' then 'panel' else 'celular' end)
      on conflict (conversacion_id, entrante_en) do nothing;
    end if;
    update public.wa_conversaciones
       set ultimo_saliente_en = greatest(ultimo_saliente_en, v_momento),
           pendiente_desde = case when v_util and pendiente_desde is not null and v_momento >= pendiente_desde then null else pendiente_desde end,
           no_leidos = 0,
           archivada = false,
           actualizado_en = now()
     where id = v_conv;
  end if;
  return true;
end $$;

-- ── Envíos automáticos del panel (copia de p1): quedan marcados como automáticos ────────────────
create or replace function public.wa_registrar_envio(
  p_conversacion uuid, p_wa_id text, p_tipo text, p_texto text, p_usuario uuid,
  p_plantilla text default null, p_automatico boolean default false)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_conv record;
  v_id uuid;
  v_fuera boolean;
begin
  select id, telefono, bsuid into v_conv from public.wa_conversaciones where id = p_conversacion;
  if not found then raise exception 'Conversación no encontrada.'; end if;
  if coalesce(p_wa_id, '') = '' then raise exception 'Falta el identificador del mensaje.'; end if;

  if p_automatico then
    v_fuera := btrim(coalesce(p_texto, '')) = btrim(coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario'), ''));
    -- Atención (A2): las solicitudes no toman este envío como respuesta humana (wa_es_automatico).
    perform set_config('wa.automatico', 'si', true);
    insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, estado, momento, plantilla)
    values (p_conversacion, p_wa_id, 'saliente', 'panel', p_tipo, p_texto, 'enviado', now(), p_plantilla)
    on conflict (wa_id) do nothing
    returning id into v_id;
    perform set_config('wa.automatico', '', true);
    if v_fuera then
      update public.wa_conversaciones set fuera_horario_en = now() where id = p_conversacion;
    else
      update public.wa_conversaciones
         set ultimo_saliente_en = greatest(ultimo_saliente_en, now()),
             pendiente_desde = null,
             actualizado_en = now()
       where id = p_conversacion;
    end if;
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

-- ── A1 · Corrección única ───────────────────────────────────────────────────────────────────
-- a) Tiempos que «terminaron» en el mensaje automático del celular: pasan al respaldo (la reversión los devuelve).
insert into public.wa_aut_respaldo_tiempos
select t.* from public.wa_tiempos t
 where exists (select 1 from public.wa_mensajes m
                where m.conversacion_id = t.conversacion_id and m.direccion = 'saliente'
                  and m.momento = t.respondido_en and public.wa_es_auto_celular(m.texto));
delete from public.wa_tiempos t using public.wa_aut_respaldo_tiempos r where r.id = t.id;

-- b) Conversaciones (no archivadas, de clientes, prospectos o sin clasificar) cuyo último saliente de los últimos
--    7 días fue el automático: vuelven a esperar desde el primer entrante posterior al último saliente humano.
--    Las más antiguas no vuelven a la bandeja: las muestra la página Rescate (A7).
with ult as (
  select w.id, w.pendiente_desde,
         (select m.texto from public.wa_mensajes m
           where m.conversacion_id = w.id and m.direccion = 'saliente' and m.origen in ('celular', 'panel')
             and m.tipo not in ('edit', 'revoke', 'reaction')
           order by m.momento desc limit 1) as texto,
         (select max(m.momento) from public.wa_mensajes m
           where m.conversacion_id = w.id and m.direccion = 'saliente' and m.origen in ('celular', 'panel')
             and m.tipo not in ('edit', 'revoke', 'reaction')) as ultimo,
         (select max(m.momento) from public.wa_mensajes m
           where m.conversacion_id = w.id and m.direccion = 'saliente' and m.origen in ('celular', 'panel')
             and m.tipo not in ('edit', 'revoke', 'reaction') and not public.wa_es_auto_celular(m.texto)) as humano
    from public.wa_conversaciones w
   where not w.archivada and w.pendiente_desde is null and public.wa_cuenta_meta(w.tipo_contacto)
), cand as (
  select u.id, u.pendiente_desde,
         (select min(m.momento) from public.wa_mensajes m
           where m.conversacion_id = u.id and m.direccion = 'entrante' and m.origen = 'cliente'
             and m.tipo not in ('reaction', 'edit', 'revoke')
             and m.momento > coalesce(u.humano, '-infinity')) as desde
    from ult u
   where u.ultimo >= now() - interval '7 days' and public.wa_es_auto_celular(u.texto)
)
insert into public.wa_aut_respaldo_conversaciones (conversacion_id, pendiente_antes, pendiente_puesto)
select id, pendiente_desde, desde from cand where desde is not null
on conflict (conversacion_id) do nothing;
update public.wa_conversaciones w set pendiente_desde = r.pendiente_puesto, actualizado_en = now()
  from public.wa_aut_respaldo_conversaciones r
 where r.conversacion_id = w.id and w.pendiente_desde is null;

do $$
begin
  raise notice 'Atención · A1: % conversaciones vuelven a esperar respuesta y % tiempos pasaron al respaldo.',
    (select count(*) from public.wa_aut_respaldo_conversaciones), (select count(*) from public.wa_aut_respaldo_tiempos);
end $$;

-- ── A2 · Solicitud comercial: ayudas internas ──────────────────────────────────────────────
create or replace function public.wa_solicitud_abierta(p_conversacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.wa_solicitudes s
                  where s.conversacion_id = p_conversacion and s.estado in ('abierta', 'esperando_dato'))
$$;

create or replace function public.wa_solicitud_historia(p_id uuid, p_accion text, p_de text, p_a text, p_detalle text)
returns void language sql security definer
set search_path = public as $$
  insert into public.wa_solicitudes_historial (solicitud_id, usuario_id, accion, de, a, detalle)
  values (p_id, auth.uid(), p_accion, p_de, p_a, left(p_detalle, 600))
$$;

-- Nombre corto del contacto de una conversación (para títulos de tareas y alarmas).
create or replace function public.wa_contacto_nombre(p_conversacion uuid)
returns text language sql stable security definer
set search_path = public as $$
  select coalesce(cl.razon_social || coalesce(' (' || w.nombre_perfil || ')', ''), w.nombre_perfil, '+' || w.telefono, 'Contacto')
    from public.wa_conversaciones w left join public.clientes cl on cl.id = w.cliente_id
   where w.id = p_conversacion
$$;

create or replace function public.wa_solicitud_texto(p_intencion text)
returns text language sql immutable as $$
  select case p_intencion when 'precio' then 'precio' when 'pedido' then 'pedido' else 'información' end
$$;

-- Crea la solicitud (o nada, si ya hay una abierta de esa intención en la conversación) con su responsable, plazos,
-- prospecto y tarea «Enviar precio». Responsable: el de la conversación → quien está de turno → «Después pasa a».
-- Si no hay nadie, queda sin responsable (la ve gerencia) y sin tarea.
create or replace function public.wa_solicitud_crear(
  p_conversacion uuid, p_intencion text, p_abierta timestamptz, p_mensaje uuid, p_datos jsonb, p_pais text,
  p_origen text, p_llamada uuid default null, p_responsable uuid default null, p_nota text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.wa_conversaciones;
  v_resp uuid;
  v_id uuid;
  v_pros uuid;
  v_tarea uuid;
  v_vence_precio timestamptz;
  v_nombre text;
  v_llamada public.llamadas_comerciales;
begin
  if p_intencion not in ('precio', 'pedido', 'informacion') then raise exception 'Tipo de solicitud no válido.'; end if;
  if p_conversacion is not null then
    select * into c from public.wa_conversaciones where id = p_conversacion;
    if c.id is null then raise exception 'Conversación no encontrada.'; end if;
  end if;
  if p_llamada is not null then select * into v_llamada from public.llamadas_comerciales where id = p_llamada; end if;
  v_resp := coalesce(p_responsable, c.asignado_a, public.wa_responsable_actual(now()), public.wa_escalar_final());
  v_vence_precio := case when p_intencion = 'precio'
                         then public.wa_sumar_minutos_laborales(p_abierta, public.wa_conf_int('whatsapp_plazo_precio_min', 120)) end;

  insert into public.wa_solicitudes (conversacion_id, mensaje_id, llamada_id, origen, intencion, datos, pais, responsable_id,
                                     abierta_en, vence_respuesta, vence_precio)
  values (p_conversacion, p_mensaje, p_llamada, p_origen, p_intencion, coalesce(p_datos, '{}'::jsonb), p_pais, v_resp,
          p_abierta, public.wa_sumar_minutos_laborales(p_abierta, public.wa_conf_int('whatsapp_alerta_min', 15)), v_vence_precio)
  on conflict do nothing
  returning id into v_id;
  if v_id is null then return null; end if;
  perform public.wa_solicitud_historia(v_id, 'creada', null, (select nombre from public.usuarios where id = v_resp),
    concat_ws(' · ', case p_origen when 'ia' then 'Desde el análisis' when 'manual' then 'A mano' else 'Desde una llamada' end,
              nullif(btrim(coalesce(p_nota, '')), '')));

  -- Prospecto: el de la conversación; si el contacto no tiene tipo ni prospecto, uno nuevo.
  if p_conversacion is not null then
    select id into v_pros from public.prospectos where conversacion_id = p_conversacion;
    if v_pros is null and c.tipo_contacto is null and c.cliente_id is null then
      insert into public.prospectos (pais, origen, comercial_id, conversacion_id, nota)
      values (nullif(btrim(coalesce(p_pais, '')), ''), 'whatsapp', v_resp, p_conversacion,
              left('Creado por una consulta de ' || public.wa_solicitud_texto(p_intencion) || ' por WhatsApp.', 1000))
      on conflict (conversacion_id) do nothing
      returning id into v_pros;
      if v_pros is null then select id into v_pros from public.prospectos where conversacion_id = p_conversacion; end if;
      if v_pros is not null then
        insert into public.prospectos_historial (prospecto_id, detalle)
        values (v_pros, 'Creado al abrir una solicitud de ' || public.wa_solicitud_texto(p_intencion) || ' por WhatsApp.');
      end if;
    end if;
  end if;
  v_pros := coalesce(v_pros, v_llamada.prospecto_id);

  -- Tarea «Enviar precio» (vence con el plazo de precio). Sin responsable no hay tarea.
  if p_intencion = 'precio' and v_resp is not null then
    v_nombre := coalesce(public.wa_contacto_nombre(p_conversacion), v_llamada.nombre, '+' || v_llamada.numero, 'contacto');
    insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, prospecto_id, cliente_id, conversacion_id,
                                           origen, tipo, creado_por)
    values (left('Enviar precio · ' || v_nombre, 120),
            left(nullif(concat_ws(' · ', p_datos ->> 'producto', p_datos ->> 'volumen', p_datos ->> 'destino', p_datos ->> 'incoterm'), ''), 500),
            v_vence_precio, v_resp, v_pros, coalesce(c.cliente_id, v_llamada.cliente_id), p_conversacion, 'whatsapp', 'enviar_precio', null)
    returning id into v_tarea;
  end if;
  update public.wa_solicitudes set prospecto_id = v_pros, tarea_id = v_tarea where id = v_id;
  return v_id;
end $$;

-- Al pasar a un tipo no comercial, las solicitudes abiertas se descartan con el motivo «no comercial».
create or replace function public.wa_solicitudes_descartar_no_comercial(p_conversacion uuid, p_tipo text)
returns void language plpgsql security definer
set search_path = public as $$
declare v record;
begin
  for v in
    update public.wa_solicitudes
       set estado = 'descartada', motivo_cierre = 'no comercial', nota_cierre = 'Marcado como ' || coalesce(p_tipo, 'otro'),
           pausada_desde = null, cerrada_por = auth.uid(), cerrada_en = now(), version = version + 1
     where conversacion_id = p_conversacion and estado in ('abierta', 'esperando_dato')
    returning id
  loop
    perform public.wa_solicitud_historia(v.id, 'descartada', 'abierta', 'descartada', 'No comercial: marcado como ' || coalesce(p_tipo, 'otro'));
  end loop;
end $$;

-- Al salir de abierta o esperando dato: se cierra sola la tarea «Enviar precio» y se resuelven sus alertas de precio.
create or replace function public.wa_solicitud_despues()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.estado in ('abierta', 'esperando_dato') and new.estado not in ('abierta', 'esperando_dato') then
    update public.tareas_comerciales
       set estado = 'hecha', resultado = left('Solicitud: ' || replace(new.estado, '_', ' '), 300), hecha_en = now(),
           hecha_por = auth.uid(), cerrada_sola = true, actualizado_en = now()
     where id = new.tarea_id and estado = 'pendiente';
    update public.wa_alertas set resuelta_en = now() where solicitud_id = new.id and resuelta_en is null;
  end if;
  return null;
end $$;
create trigger wa_solicitud_despues after update of estado on public.wa_solicitudes
  for each row execute function public.wa_solicitud_despues();

-- ── A2 · Seguimiento con cada mensaje ──────────────────────────────────────────────────────
-- Saliente humano: primera respuesta y, si es útil, atención útil (no cierra la solicitud). Los automáticos (del
-- celular, fuera de horario, del panel) no cuentan. Entrante: reanuda las que esperan un dato y suma una insistencia.
-- A5: un número real que escribe a una conversación unida al cliente de prueba deja una alarma para administración.
create or replace function public.wa_solicitud_seguir()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v record;
  c public.wa_conversaciones;
  v_util boolean;
begin
  if new.origen = 'historial' or new.tipo in ('edit', 'revoke', 'reaction') then return null; end if;

  if new.direccion = 'saliente' then
    if public.wa_es_automatico(new.origen, new.texto) then return null; end if;
    v_util := public.wa_es_util(new.tipo, new.texto);
    update public.wa_solicitudes
       set primera_respuesta_en = coalesce(primera_respuesta_en, new.momento),
           atencion_util_en = case when v_util then coalesce(atencion_util_en, new.momento) else atencion_util_en end
     where conversacion_id = new.conversacion_id and estado in ('abierta', 'esperando_dato') and abierta_en <= new.momento
       and (primera_respuesta_en is null or (v_util and atencion_util_en is null));
    return null;
  end if;

  -- Entrante.
  for v in
    select s.* from public.wa_solicitudes s
     where s.conversacion_id = new.conversacion_id and s.estado in ('abierta', 'esperando_dato') and s.creado_en <= now()
       and (s.mensaje_id is distinct from new.id)
     for update
  loop
    if v.estado = 'esperando_dato' then
      update public.wa_solicitudes
         set estado = 'abierta', pausada_desde = null, saldo_precio_min = null,
             minutos_pausados = minutos_pausados + public.minutos_laborales(v.pausada_desde, greatest(new.momento, v.pausada_desde)),
             vence_precio = case when v.saldo_precio_min is not null
                                 then public.wa_sumar_minutos_laborales(greatest(new.momento, v.pausada_desde), ceil(v.saldo_precio_min)::int)
                                 else vence_precio end,
             version = version + 1
       where id = v.id;
      perform public.wa_solicitud_historia(v.id, 'reanudada', 'esperando_dato', 'abierta',
        'El cliente respondió; quedaban ' || coalesce(round(v.saldo_precio_min)::text, '0') || ' min de plazo de precio.');
    else
      update public.wa_solicitudes set insistencias = insistencias + 1 where id = v.id;
    end if;
  end loop;

  -- A5: número real en una conversación unida al cliente de prueba (una alarma por conversación).
  select * into c from public.wa_conversaciones where id = new.conversacion_id;
  if new.origen = 'cliente' and public.wa_es_prueba(c.cliente_id)
     and coalesce(c.telefono, '') not in (select public.solo_digitos(x) from jsonb_array_elements_text(
             coalesce((select valor from public.configuracion where clave = 'whatsapp_numeros_prueba'), '[]'::jsonb)) x)
     and not exists (select 1 from public.alarmas a where a.tipo = 'whatsapp_numero_real_prueba' and a.ref_id = c.id::text) then
    with nueva as (
      insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, desde, datos)
      values ('whatsapp_numero_real_prueba', c.id::text, 'decidir', 'administracion',
              left('Número real en el cliente de prueba · ' || coalesce('+' || c.telefono, c.nombre_perfil, 'sin número'), 200),
              left('Escribió ' || coalesce(c.nombre_perfil, 'un contacto') || '. La conversación está unida a «'
                   || coalesce((select razon_social from public.clientes where id = c.cliente_id), 'PRUEBA') || '» y no avisa ni escala. '
                   || 'Revise si hay que unirla al cliente real (o agregue el número a los números de prueba).', 400),
              '/comercial/whatsapp?c=' || c.id, new.momento, jsonb_build_object('telefono', c.telefono))
      on conflict do nothing
      returning id)
    insert into public.alarma_eventos (alarma_id, accion) select id, 'creada' from nueva;
  end if;
  return null;
end $$;
create trigger wa_solicitud_seguir after insert on public.wa_mensajes
  for each row execute function public.wa_solicitud_seguir();

-- ── A2 · Proforma enviada por WhatsApp (alta en cotizacion_envios_wa) ──────────────────────
create or replace function public.wa_solicitud_proforma()
returns trigger language plpgsql security definer
set search_path = public as $$
declare v record;
begin
  for v in
    select s.* from public.wa_solicitudes s
     where s.conversacion_id = new.conversacion_id and s.intencion = 'precio' and s.estado in ('abierta', 'esperando_dato')
     for update
  loop
    update public.wa_solicitudes
       set estado = 'precio_enviado', precio_enviado_en = new.enviado_en, cotizacion_id = new.cotizacion_id,
           atencion_util_en = coalesce(atencion_util_en, new.enviado_en),
           primera_respuesta_en = coalesce(primera_respuesta_en, new.enviado_en),
           minutos_pausados = minutos_pausados + case when v.pausada_desde is not null
                                                      then public.minutos_laborales(v.pausada_desde, new.enviado_en) else 0 end,
           pausada_desde = null, saldo_precio_min = null, version = version + 1
     where id = v.id;
    perform public.wa_solicitud_historia(v.id, 'precio_enviado', v.estado, 'precio_enviado',
      'Proforma ' || coalesce((select public.codigo_cotizacion(q) from public.cotizaciones q where q.id = new.cotizacion_id), '')
      || ' enviada por WhatsApp.');
  end loop;
  -- A12: seguimiento por defecto de la cotización enviada.
  perform public.cotizacion_seguimiento_por_defecto(new.cotizacion_id);
  return null;
end $$;
create trigger wa_solicitud_proforma after insert on public.cotizacion_envios_wa
  for each row execute function public.wa_solicitud_proforma();

-- ── A2 · Envío de la proforma que falló después de aceptado ───────────────────────────────
create or replace function public.wa_solicitud_envio_fallido()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  e public.cotizacion_envios_wa;
  q public.cotizaciones;
  v record;
  v_resp uuid;
  v_texto text;
begin
  if new.estado is distinct from 'fallido' or old.estado is not distinct from 'fallido' then return null; end if;
  select * into e from public.cotizacion_envios_wa where wa_id = new.wa_id;
  if e.id is null then return null; end if;
  select * into q from public.cotizaciones where id = e.cotizacion_id;
  v_texto := 'El envío de la proforma falló: ' || coalesce(nullif(btrim(new.error), ''), 'sin detalle del proveedor');

  select s.* into v from public.wa_solicitudes s
   where s.conversacion_id = e.conversacion_id and s.intencion = 'precio' and s.cotizacion_id = e.cotizacion_id
   order by s.creado_en desc limit 1 for update;
  if v.id is not null then
    if v.estado not in ('abierta', 'esperando_dato')
       and not exists (select 1 from public.wa_solicitudes x where x.conversacion_id = v.conversacion_id and x.intencion = 'precio'
                          and x.estado in ('abierta', 'esperando_dato')) then
      update public.wa_solicitudes
         set estado = 'abierta', precio_enviado_en = null, cerrada_en = null, cerrada_por = null, version = version + 1
       where id = v.id;
      perform public.wa_solicitud_historia(v.id, 'reabierta', v.estado, 'abierta', v_texto);
    else
      perform public.wa_solicitud_historia(v.id, 'envio_fallido', v.estado, v.estado, v_texto);
    end if;
  end if;

  -- Tarea «Reenviar la proforma» para la responsable de la solicitud (una sola pendiente por cotización).
  v_resp := coalesce(v.responsable_id, q.comercial_id, (select comercial_id from public.clientes where id = q.cliente_id), e.enviado_por);
  if v_resp is not null and not exists (select 1 from public.tareas_comerciales t
                                         where t.cotizacion_id = q.id and t.tipo = 'reenviar_proforma' and t.estado = 'pendiente') then
    insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, conversacion_id,
                                           origen, tipo, creado_por)
    values (left('Reenviar la proforma ' || coalesce(public.codigo_cotizacion(q), '') || ' (el envío falló)', 120),
            left(v_texto, 500), now(), v_resp, q.cliente_id, q.id, e.conversacion_id, 'whatsapp', 'reenviar_proforma', null);
  end if;
  return null;
end $$;
create trigger wa_solicitud_envio_fallido after update of estado on public.wa_mensajes
  for each row execute function public.wa_solicitud_envio_fallido();

-- ── A2 · Funciones del panel ───────────────────────────────────────────────────────────────
create or replace function public.wa_solicitud_exigir(p_id uuid)
returns public.wa_solicitudes language plpgsql security definer
set search_path = public as $$
declare s public.wa_solicitudes;
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  select * into s from public.wa_solicitudes where id = p_id for update;
  if s.id is null or not public.wa_solicitud_puede_ver(s.conversacion_id, s.responsable_id) then
    raise exception 'No tiene acceso a esta solicitud.' using errcode = '42501';
  end if;
  return s;
end $$;

create or replace function public.wa_solicitud_precio_enviado(p_id uuid, p_cotizacion uuid default null, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare s public.wa_solicitudes;
begin
  s := public.wa_solicitud_exigir(p_id);
  if s.estado not in ('abierta', 'esperando_dato') then raise exception 'Esta solicitud ya no está abierta.'; end if;
  if p_cotizacion is not null and not exists (select 1 from public.cotizaciones where id = p_cotizacion) then
    raise exception 'Cotización no encontrada.';
  end if;
  update public.wa_solicitudes
     set estado = 'precio_enviado', precio_enviado_en = now(), cotizacion_id = coalesce(p_cotizacion, cotizacion_id),
         atencion_util_en = coalesce(atencion_util_en, now()), primera_respuesta_en = coalesce(primera_respuesta_en, now()),
         minutos_pausados = minutos_pausados + case when pausada_desde is not null then public.minutos_laborales(pausada_desde, now()) else 0 end,
         pausada_desde = null, saldo_precio_min = null, version = version + 1
   where id = p_id;
  perform public.wa_solicitud_historia(p_id, 'precio_enviado', s.estado, 'precio_enviado',
    concat_ws(' · ', 'Precio enviado', (select 'cotización ' || public.codigo_cotizacion(q) from public.cotizaciones q where q.id = p_cotizacion),
              nullif(btrim(coalesce(p_nota, '')), '')));
end $$;

-- Pedir un dato al cliente: la única pausa del plazo de precio (se reanuda cuando el cliente vuelve a escribir).
create or replace function public.wa_solicitud_pedir_dato(p_id uuid, p_dato text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.wa_solicitudes;
  v_dato text := nullif(btrim(coalesce(p_dato, '')), '');
begin
  s := public.wa_solicitud_exigir(p_id);
  if s.estado <> 'abierta' then raise exception 'Solo se pide un dato en una solicitud abierta.'; end if;
  if v_dato is null then raise exception 'Escriba qué dato le pidió al cliente.'; end if;
  if length(v_dato) > 300 then raise exception 'El dato puede tener hasta 300 caracteres.'; end if;
  update public.wa_solicitudes
     set estado = 'esperando_dato', pausada_desde = now(), dato_pedido = v_dato,
         saldo_precio_min = case when vence_precio is not null then greatest(public.minutos_laborales(now(), vence_precio), 0) end,
         atencion_util_en = coalesce(atencion_util_en, now()), primera_respuesta_en = coalesce(primera_respuesta_en, now()),
         version = version + 1
   where id = p_id;
  perform public.wa_solicitud_historia(p_id, 'pidio_dato', 'abierta', 'esperando_dato', v_dato);
end $$;

-- Cerrar: ningún cierre pasa sin motivo. Perdida: motivo de la lista (y texto si es «otro»). Postergada: fecha futura y
-- motivo. Descartada: texto. Pedido: el cliente hizo el pedido. Si falta algo, la solicitud queda igual.
create or replace function public.wa_solicitud_cerrar(p_id uuid, p_estado text, p_motivo text default null, p_nota text default null,
                                                      p_fecha_postergada date default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.wa_solicitudes;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  s := public.wa_solicitud_exigir(p_id);
  if p_estado is null or p_estado not in ('perdida', 'postergada', 'descartada', 'pedido') then
    raise exception 'Elija cómo se cierra: perdida, postergada, descartada o pedido.';
  end if;
  if s.estado not in ('abierta', 'esperando_dato', 'precio_enviado', 'postergada') then
    raise exception 'Esta solicitud ya está cerrada.';
  end if;
  if p_estado = 'perdida' then
    if v_motivo is null or v_motivo not in ('precio', 'plazo', 'calidad', 'sin_respuesta', 'otro_proveedor', 'otro') then
      raise exception 'Elija el motivo de la pérdida (precio, plazo, calidad, sin respuesta, otro proveedor u otro).';
    end if;
    if v_motivo = 'otro' and v_nota is null then raise exception 'Escriba el motivo de la pérdida.'; end if;
  elsif p_estado = 'postergada' then
    if p_fecha_postergada is null or p_fecha_postergada <= v_hoy then raise exception 'Elija una fecha futura para retomarla.'; end if;
    if v_motivo is null then raise exception 'Escriba el motivo para postergarla.'; end if;
  elsif p_estado = 'descartada' then
    if coalesce(v_nota, v_motivo) is null then raise exception 'Escriba por qué se descarta.'; end if;
  end if;
  if length(coalesce(v_motivo, '')) > 300 or length(coalesce(v_nota, '')) > 500 then
    raise exception 'El motivo puede tener hasta 300 caracteres y la nota hasta 500.';
  end if;
  update public.wa_solicitudes
     set estado = p_estado, motivo_cierre = coalesce(v_motivo, case when p_estado = 'pedido' then 'pedido' end), nota_cierre = v_nota,
         fecha_postergada = case when p_estado = 'postergada' then p_fecha_postergada end,
         minutos_pausados = minutos_pausados + case when pausada_desde is not null then public.minutos_laborales(pausada_desde, now()) else 0 end,
         pausada_desde = null, saldo_precio_min = null,
         cerrada_por = auth.uid(), cerrada_en = now(), version = version + 1
   where id = p_id;
  perform public.wa_solicitud_historia(p_id, p_estado, s.estado, p_estado,
    concat_ws(' · ', v_motivo, v_nota, case when p_estado = 'postergada' then 'retomar el ' || to_char(p_fecha_postergada, 'DD/MM/YYYY') end));
end $$;

-- Nueva solicitud a mano (por ejemplo, si la IA no funcionó): si la conversación espera, el plazo cuenta desde ahí.
create or replace function public.wa_solicitud_nueva(p_conversacion uuid, p_intencion text, p_nota text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.wa_conversaciones;
  v_id uuid;
begin
  perform public.wa_exigir(p_conversacion);
  if p_intencion is null or p_intencion not in ('precio', 'pedido', 'informacion') then
    raise exception 'Elija si la consulta es de precio, pedido o información.';
  end if;
  select * into c from public.wa_conversaciones where id = p_conversacion;
  if not public.wa_cuenta_meta(c.tipo_contacto) then
    raise exception 'Esta conversación no es comercial (es de %).', c.tipo_contacto;
  end if;
  v_id := public.wa_solicitud_crear(p_conversacion, p_intencion, coalesce(c.pendiente_desde, now()), null, '{}'::jsonb, null,
                                    'manual', null, coalesce(c.asignado_a, auth.uid()), p_nota);
  if v_id is null then raise exception 'Ya hay una solicitud de % abierta en esta conversación.', public.wa_solicitud_texto(p_intencion); end if;
  return v_id;
end $$;

-- Pasar o tomar: rechaza el cambio si otra persona ya la cambió (versión). No reinicia ningún plazo.
create or replace function public.wa_solicitud_pasar(p_id uuid, p_usuario uuid, p_version integer)
returns void language plpgsql security definer
set search_path = public as $$
declare s public.wa_solicitudes;
begin
  s := public.wa_solicitud_exigir(p_id);
  if s.version is distinct from p_version then
    raise exception 'Otra persona cambió esta solicitud hace un momento. Actualice la pantalla y vuelva a intentarlo.'
      using errcode = '40001';
  end if;
  if s.estado not in ('abierta', 'esperando_dato') then raise exception 'Esta solicitud ya no está abierta.'; end if;
  if not exists (select 1 from public.usuarios where id = p_usuario and activo and perfiles && array['comercial', 'gerencia', 'administrador']) then
    raise exception 'Solo se puede pasar a alguien de comercial, gerencia o administración.';
  end if;
  if s.responsable_id is not distinct from p_usuario then return; end if;
  update public.wa_solicitudes set responsable_id = p_usuario, version = version + 1 where id = p_id;
  update public.tareas_comerciales set responsable_id = p_usuario, actualizado_en = now()
   where id = s.tarea_id and estado = 'pendiente';
  perform public.wa_solicitud_historia(p_id, case when p_usuario = auth.uid() then 'tomada' else 'pasada' end,
    (select nombre from public.usuarios where id = s.responsable_id), (select nombre from public.usuarios where id = p_usuario), null);
  -- Una sola persona activa: la conversación pasa con la solicitud.
  if s.conversacion_id is not null then
    perform set_config('wa.motivo', case when p_usuario = auth.uid() then 'tomar' else 'pasar' end, true);
    update public.wa_conversaciones set asignado_a = p_usuario, actualizado_en = now()
     where id = s.conversacion_id and asignado_a is distinct from p_usuario;
    perform set_config('wa.motivo', '', true);
  end if;
end $$;

-- ── A2 · Guardar el análisis (copia de limpieza): crea la solicitud ───────────────────────────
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
  v_inicio record;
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
  -- Atención (A2): una solicitud por consulta de precio, pedido o información (sin duplicados), solo para clientes,
  -- prospectos y sin clasificar, nunca en el chat de prueba. Empieza con el primer mensaje de la ráfaga.
  if v_intencion in ('cotizar', 'pedido', 'informacion') and public.wa_conf_bool('whatsapp_solicitudes_activo', true)
     and public.wa_cuenta_meta(c.tipo_contacto) and not public.wa_es_prueba(c.cliente_id) then
    select m.id, m.momento into v_inicio from public.wa_mensajes m
     where m.conversacion_id = c.id and m.direccion = 'entrante' and m.origen = 'cliente'
       and m.momento >= a.desde_momento - interval '1 second' and m.momento <= a.hasta_momento + interval '1 second'
     order by m.momento limit 1;
    perform public.wa_solicitud_crear(c.id, case v_intencion when 'cotizar' then 'precio' else v_intencion end,
                                      coalesce(v_inicio.momento, a.desde_momento), coalesce(v_inicio.id, a.hasta_mensaje),
                                      v_datos, left(nullif(btrim(coalesce(p ->> 'pais', '')), ''), 40), 'ia');
  end if;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
end $$;

-- ── A2 · Archivo: no se archiva una conversación con una solicitud abierta (copias de w3b) ────
create or replace function public.wa_archivar(p_conversacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if exists (select 1 from public.wa_conversaciones where id = p_conversacion and pendiente_desde is not null) then
    raise exception 'Tiene un mensaje sin responder: respóndalo antes de archivar.';
  end if;
  if public.wa_solicitud_abierta(p_conversacion) then
    raise exception 'Tiene una solicitud abierta: ciérrela (precio enviado, pedido, postergada, perdida o descartada) antes de archivar.';
  end if;
  update public.wa_conversaciones set archivada = true, no_leidos = 0, actualizado_en = now() where id = p_conversacion;
end $$;
create or replace function public.wa_inactivas()
returns setof uuid language sql stable security definer
set search_path = public as $$
  select w.id from public.wa_conversaciones w
   where public.wa_puede_configurar() and not w.archivada and w.pendiente_desde is null
     and not public.wa_solicitud_abierta(w.id)
     and coalesce((select max(m.momento) from public.wa_mensajes m where m.conversacion_id = w.id),
                  greatest(w.ultimo_entrante_en, w.ultimo_saliente_en), w.creado_en) < now() - interval '6 months'
$$;
create or replace function public.wa_archivar_inactivas()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_n integer;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia archivan en bloque.' using errcode = '42501'; end if;
  update public.wa_conversaciones set archivada = true, no_leidos = 0, actualizado_en = now()
   where id in (select public.wa_inactivas()) and not public.wa_solicitud_abierta(id);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── A2 · Cambio de tipo (copia de limpieza) ──────────────────────────────────────────────────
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
  -- Atención (A2): al pasar a interno, proveedor u otro tipo no comercial, sus solicitudes abiertas se descartan.
  if tg_op = 'UPDATE' and new.tipo_contacto is distinct from old.tipo_contacto and not public.wa_cuenta_meta(new.tipo_contacto) then
    perform public.wa_solicitudes_descartar_no_comercial(new.id, new.tipo_contacto);
  end if;
  return new;
end $$;

-- ── A3 · Relevo único al minuto 20 ─────────────────────────────────────────────────────────
-- Candidata: la primera de whatsapp_relevo_a que no sea la dueña, esté activa, no esté ausente y tenga avisos en el
-- celular (una suscripción activa). La usan el relevo y el control de apertura (A11).
create or replace function public.wa_relevo_candidata(p_duena uuid, p_momento timestamptz default now())
returns uuid language sql stable security definer
set search_path = public as $$
  select x.id from unnest(public.wa_conf_usuarios('whatsapp_relevo_a')) with ordinality x(id, n)
    join public.usuarios u on u.id = x.id and u.activo
   where x.id is distinct from p_duena
     and not public.wa_ausente(x.id, p_momento)
     and exists (select 1 from public.alarma_suscripciones s where s.usuario_id = x.id and s.activa)
   order by x.n limit 1
$$;

-- Hace el relevo de una conversación (una vez por espera). Devuelve cuántas alertas creó.
create or replace function public.wa_hacer_relevo(p_conversacion uuid, p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  c public.wa_conversaciones;
  v_duena uuid;
  v_cand uuid;
  v_fin uuid := public.wa_escalar_final();
  v record;
  v_n integer := 0;
  v_filas integer;
begin
  -- Se vuelve a leer: si alguien acaba de dar una atención útil (o ya hubo relevo en esta espera), no hay relevo.
  select * into c from public.wa_conversaciones where id = p_conversacion for update;
  if c.id is null or c.pendiente_desde is null or c.archivada or c.relevo_de is not distinct from c.pendiente_desde then return 0; end if;
  if public.minutos_laborales(c.pendiente_desde, p_ahora) < public.wa_conf_int('whatsapp_relevo_min', 20) then return 0; end if;

  v_duena := coalesce(c.asignado_a, public.wa_responsable_actual(p_ahora));
  v_cand := public.wa_relevo_candidata(v_duena, p_ahora);
  update public.wa_conversaciones set relevo_de = c.pendiente_desde where id = c.id;

  if v_cand is null then
    -- Sin nadie disponible: la escalada va a «Después pasa a» ahora (al minuto 20).
    if v_fin is not null and v_fin is distinct from v_duena then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (c.id, 'escalada', c.pendiente_desde, v_fin) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;
    return v_n;
  end if;

  perform set_config('wa.motivo', 'relevo', true);
  update public.wa_conversaciones set asignado_a = v_cand, actualizado_en = now() where id = c.id;
  perform set_config('wa.motivo', '', true);
  for v in
    update public.wa_solicitudes set responsable_id = v_cand, version = version + 1
     where conversacion_id = c.id and estado in ('abierta', 'esperando_dato') and responsable_id is distinct from v_cand
    returning id, tarea_id
  loop
    perform public.wa_solicitud_historia(v.id, 'relevo', (select nombre from public.usuarios where id = v_duena),
      (select nombre from public.usuarios where id = v_cand), 'Relevo a los ' || public.wa_conf_int('whatsapp_relevo_min', 20) || ' min sin atención útil.');
    update public.tareas_comerciales set responsable_id = v_cand, actualizado_en = now() where id = v.tarea_id and estado = 'pendiente';
  end loop;
  -- El aviso de la dueña anterior se resuelve; la nueva recibe la alerta de relevo. El plazo conserva la hora inicial.
  update public.wa_alertas set resuelta_en = p_ahora
   where conversacion_id = c.id and pendiente_desde = c.pendiente_desde and nivel = 'aviso' and resuelta_en is null;
  insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
  values (c.id, 'relevo', c.pendiente_desde, v_cand) on conflict do nothing;
  get diagnostics v_filas = row_count;
  return v_n + v_filas;
end $$;

-- ── A3 · Escalada: a los 30 min a «Después pasa a» (copia de bandeja_v3) ─────────────────────
create or replace function public.wa_escalada_destinos(p_atiende uuid, p_min numeric, p_momento timestamptz default now())
returns table (destinatario uuid, nivel text) language plpgsql stable security definer
set search_path = public as $$
declare
  v_esc numeric := coalesce((public.wa_avisos_config() ->> 'escalar_min')::numeric, 60);
  v_fin uuid := public.wa_escalar_final();
begin
  if p_min < v_esc then return; end if;
  -- Atención (A3): la encargada de turno ya recibió el relevo a los 20 min; la escalada va a «Después pasa a»
  -- (Ronald). Nunca a quien ya atiende.
  if v_fin is not null and v_fin is distinct from p_atiende then
    destinatario := v_fin; nivel := 'escalada'; return next;
  end if;
end $$;

-- ── A3 · A4 · A11 · Alertas de la bandeja (cada minuto) ───────────────────────────────────
-- Igual que bandeja_v3, con: control de apertura (A11), contactos sin clasificar con una solicitud abierta (reciben el
-- relevo y la escalada), relevo único al minuto 20 y alerta de precio vencido (una por solicitud).
create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
  v_relevo numeric := public.wa_conf_int('whatsapp_relevo_min', 20);
  v_turno uuid := public.wa_responsable_actual(p_ahora);
  v_fin uuid := public.wa_escalar_final();
  v_c record;
  v_s record;
  v_min numeric;
  v_dest uuid;
  v_sol boolean;
  v_n integer := 0;
  v_filas integer;
begin
  -- A11: control de apertura del turno (una falla no frena los avisos).
  begin
    perform public.wa_control_apertura(p_ahora);
  exception when others then
    raise warning 'Control de apertura de WhatsApp: %', sqlerrm;
  end;

  -- P1 · 1.6: lo que espera sin responsable pasa a quien está de turno.
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada and not public.wa_es_prueba(cliente_id);
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada (o relevo) de un contacto sin clasificar sin
  -- solicitud abierta, también. Las de precio se resuelven cuando su solicitud sale de abierta.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null and a.nivel <> 'precio'
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto) and not public.wa_es_prueba(w.cliente_id)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null or public.wa_solicitud_abierta(w.id)));
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null and a.nivel = 'precio'
     and not exists (select 1 from public.wa_solicitudes s where s.id = a.solicitud_id and s.estado in ('abierta', 'esperando_dato'));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto, relevo_de from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
       and not public.wa_es_prueba(cliente_id)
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

    -- P1 · 1.3: sin clasificar avisa, pero no escala… salvo que tenga una solicitud abierta (A3).
    v_sol := public.wa_solicitud_abierta(v_c.id);
    continue when v_c.tipo_contacto is null and not v_sol;

    -- A3: relevo único a los N min (0 = apagado).
    if v_relevo > 0 and v_min >= v_relevo and v_c.relevo_de is distinct from v_c.pendiente_desde then
      v_n := v_n + public.wa_hacer_relevo(v_c.id, p_ahora);
      select asignado_a into v_c.asignado_a from public.wa_conversaciones where id = v_c.id;
    end if;

    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
    select v_c.id, d.nivel, v_c.pendiente_desde, d.destinatario
      from public.wa_escalada_destinos(coalesce(v_c.asignado_a, v_turno), v_min, p_ahora) d
    on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;

  -- A4: precio vencido. Una sola alerta por solicitud abierta (no en «esperando dato»), a su responsable.
  for v_s in
    select s.id, s.conversacion_id, s.abierta_en, s.responsable_id from public.wa_solicitudes s
      join public.wa_conversaciones w on w.id = s.conversacion_id
     where s.estado = 'abierta' and s.vence_precio is not null and s.vence_precio <= p_ahora
       and not public.wa_es_prueba(w.cliente_id)
       and not exists (select 1 from public.wa_alertas a where a.solicitud_id = s.id and a.nivel = 'precio')
  loop
    -- Se vuelve a comprobar el estado justo antes (pudo cerrarse en este momento).
    continue when not exists (select 1 from public.wa_solicitudes where id = v_s.id and estado = 'abierta');
    v_dest := coalesce(v_s.responsable_id, v_fin);
    continue when v_dest is null;
    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario, solicitud_id)
    values (v_s.conversacion_id, 'precio', v_s.abierta_en, v_dest, v_s.id) on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;
  return v_n;
end $$;

-- ── A3 · A13 · Fuentes del centro de alarmas (copia de recepcion_configurable; solo cambia WhatsApp) ─
CREATE OR REPLACE FUNCTION public.alarmas_fuentes_base(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
  select 'emergencia_chofer', a.id::text,
         'Emergencia marcada por el chofer · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social, coalesce(a.emergencia_motivo, 'sin motivo')),
         null::text, '/misiones/' || m.id, a.emergencia_en,
         jsonb_build_object('motivo', a.emergencia_motivo)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.emergencia_en is not null and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión en viaje sin contacto del teléfono (mismo umbral que la alerta roja del tablero).
  select 'sin_contacto', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' ||
           case when x.min >= 120 then floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min'
                else x.min::int || ' min' end,
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto,
         jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Recepción rechazada en las últimas 24 h (se marca vista a mano).
  select 'recepcion_rechazada', r.id::text,
         'Recepción rechazada · ' || coalesce(r.placa, 'entrega en sacos'),
         concat_ws(' · ', pv.nombre, nullif(r.decision_motivo, '')),
         (select 'Autorizó ' || u.nombre from public.usuarios u where u.id = r.decision_autoriza),
         '/produccion/recepciones/' || r.id, coalesce(r.salida_en, r.entrada_en), '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
   where r.estado = 'rechazada' and r.anulada_en is null
     and coalesce(r.salida_en, r.entrada_en) > now() - interval '24 hours'
  union all
  -- Cotización que espera autorización por precio bajo el piso.
  select 'cotizacion_bajo_piso', q.id::text,
         'Cotización bajo el precio piso · ' || cl.razon_social,
         concat_ws(' · ',
           (select string_agg(distinct p.nombre, ', ') from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id where l.cotizacion_id = q.id),
           q.incoterm || ' ' || coalesce(u.nombre, ''),
           replace(to_char(q.toneladas, 'FM999,990.##'), ',', '.') || ' t'),
         (select 'Pidió ' || us.nombre from public.usuarios us where us.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, q.actualizado_en, '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.ubicaciones u on u.id = q.lugar_id
   where q.estado = 'pendiente_aprobacion'
  union all
  -- Precio de lista o piso propuesto por el comercial.
  select 'precio_propuesta', pp.id::text,
         'Propuesta de precio · ' || p.nombre,
         concat_ws(' · ', pp.incoterm || ' ' || coalesce(u.nombre, ''),
           case when pp.precio_lista is not null then 'lista ' || pp.precio_lista end,
           case when pp.precio_piso is not null then 'piso ' || pp.precio_piso end,
           'desde ' || to_char(pp.vigente_desde, 'DD/MM/YYYY')),
         (select 'Propuso ' || us.nombre from public.usuarios us where us.id = pp.propuesto_por),
         '/precios', pp.propuesto_en, '{}'::jsonb
    from public.precios_propuestas pp
    join public.productos p on p.id = pp.producto_id
    left join public.ubicaciones u on u.id = pp.lugar_id
   where pp.estado = 'pendiente'
  union all
  -- Semana de estiba cerrada que nadie aprobó (una alarma por semana).
  select 'estiba_por_aprobar', le.semana::text,
         'Liquidación de estiba · semana del ' || to_char(le.semana, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' cuadrilla · ' else ' cuadrillas · ' end
           || sum(le.camiones) || ' camiones · Bs ' || replace(to_char(sum(le.total_bs), 'FM999,999,990'), ',', '.'),
         'Quien cerró no puede aprobarla',
         '/almacen/estiba', min(le.cerrada_en), '{}'::jsonb
    from public.liquidaciones_estiba le
   where le.estado = 'cerrada'
   group by le.semana
  union all
  -- Camión de materia prima en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción fuera de norma · ' || coalesce(r.placa, 'entrega en sacos'),
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v) x)
               || case when jsonb_array_length(g.v) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.sobre_maximo_recepcion(r) as v) g
   where r.tipo = 'materia_prima' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(g.v) > 0
          or r.insectos_vivos or coalesce(r.olor, 'normal') <> 'normal')
  union all
  -- WhatsApp sin respuesta. Atención (A13): con whatsapp_aviso_unico sale solo cuando la bandeja ya escaló (fila
  -- «escalada» sin resolver); sin él, con el reloj de alarma_tipos.plazo_min (30) como antes. Atención (A3): los niveles
  -- nuevos (relevo, precio) no salen aquí, y un contacto sin clasificar sale si tiene una solicitud abierta.
  select 'whatsapp_escalada', w.conversacion_id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) conversacion_id, pendiente_desde from public.wa_alertas
           where resuelta_en is null and nivel in ('aviso', 'escalada', 'gerencia')
             and (nivel = 'escalada' or not public.wa_conf_bool('whatsapp_aviso_unico', true))
           order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
   where (cv.tipo_contacto is not null or public.wa_solicitud_abierta(cv.id))  -- P1 · 1.3: sin clasificar no escala
     and (public.wa_conf_bool('whatsapp_aviso_unico', true)
          or public.minutos_laborales(w.pendiente_desde, now())
             >= coalesce((select t.plazo_min from public.alarma_tipos t where t.tipo = 'whatsapp_escalada'), 30))
  union all
  -- ── Resumen (E2), rápidas ──
  -- Camión sin contacto entre el aviso ámbar (2 h) y la alerta roja (4 h, que es urgente).
  select 'sin_contacto_aviso', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' || floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto, jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto <  now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120))
     and x.contacto >= now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Camión fuera del corredor de su ruta aprobada.
  select 'desvio_ruta', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' fuera de su ruta',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, a.desvio_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.desvio_desde is not null and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Aviso de despacho que el chofer no marcó «Entendido» en 15 minutos (últimas 24 h).
  select 'aviso_sin_entendido', ac.id::text,
         'Aviso sin «Entendido» · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, '«' || left(ac.texto, 80) || '»'),
         case when ac.recibido_en is null then 'No llegó al teléfono' else 'Llegó, sin confirmar' end,
         '/misiones/' || m.id, ac.creado_en, '{}'::jsonb
    from public.avisos_chofer ac
    join public.asignaciones a on a.id = ac.asignacion_id
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
   where ac.entendido_en is null
     and ac.creado_en < now() - interval '15 minutes' and ac.creado_en > now() - interval '24 hours'
     and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión que salió por excepción, sin inspección aprobada o sin carga cerrada (últimas 24 h).
  select 'liberado_sin_inspeccion', a.id::text,
         'Camión liberado a mano · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', m.codigo, a.liberado_motivo),
         (select 'Liberó ' || u.nombre from public.usuarios u where u.id = a.liberado_por),
         '/misiones/' || m.id, a.liberado_en, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.liberado_en > now() - interval '24 hours'
  union all
  -- ── Resumen (E2), lentas: cada 5 minutos ──
  -- Tarifa respondida en los últimos 7 días que supera el tarifario en más del % fijado.
  select 'tarifa_sobre_tarifario', s.id::text,
         'Tarifa sobre el tarifario · ' || t.razon_social,
         'Bs ' || replace(to_char(s.tarifa, 'FM999,999,990'), ',', '.') || ' por ' || replace(s.tarifa_tipo, '_', ' ')
           || ' · tarifario Bs ' || replace(to_char(r.tarifa, 'FM999,999,990'), ',', '.')
           || ' (+' || round((s.tarifa / r.tarifa - 1) * 100) || ' %)',
         null, '/programa/' || s.envio_id, coalesce(s.respondido_en, s.creado_en), '{}'::jsonb
    from public.solicitudes_camiones s
    join public.programa_envios e on e.id = s.envio_id
    join public.pedidos p on p.id = e.pedido_id
    join public.transportistas t on t.id = s.transportista_id
    cross join lateral (
      select r.tarifa from public.tarifas_ruta r
       where r.hasta_id = coalesce(s.hasta_id, p.destino_id) and r.tarifa_tipo = s.tarifa_tipo and r.moneda = s.moneda
         and (r.transportista_id = s.transportista_id or r.transportista_id is null)
         and r.vigente_desde <= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date
         and (r.vigente_hasta is null or r.vigente_hasta >= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date)
       order by (r.transportista_id is null), r.vigente_desde desc limit 1) r
   where p_todas and s.tarifa is not null and s.estado in ('pedido', 'confirmado')
     and coalesce(s.respondido_en, s.creado_en) > now() - interval '7 days'
     and s.tarifa > r.tarifa * (1 + public.config_entero('tarifa_alerta_pct', 10) / 100.0)
  union all
  -- Pedido con envíos atrasados o reprogramados después de la fecha comprometida.
  select 'pedido_en_riesgo', p.id::text,
         'Pedido en riesgo · ' || cl.razon_social,
         concat_ws(' · ', p.codigo, p.producto,
           case when count(*) filter (where e.entrega_vigente < x.hoy) > 0
                then count(*) filter (where e.entrega_vigente < x.hoy)
                     || case when count(*) filter (where e.entrega_vigente < x.hoy) = 1 then ' envío atrasado' else ' envíos atrasados' end end,
           case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) > 0
                then count(*) filter (where e.entrega_vigente > e.entrega_comprometida)
                     || case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) = 1 then ' envío' else ' envíos' end
                     || ' después de la fecha comprometida' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = p.comercial_id),
         '/pedidos/' || p.id,
         (min(least(e.entrega_vigente, coalesce(e.entrega_comprometida, e.entrega_vigente))) + time '00:00') at time zone 'America/La_Paz',
         '{}'::jsonb
    from public.pedidos p
    cross join (select (now() at time zone 'America/La_Paz')::date as hoy) x
    join public.clientes cl on cl.id = p.cliente_id
    join public.programa_envios e on e.pedido_id = p.id
   where p_todas and p.estado in ('confirmado', 'en_ejecucion') and e.estado in ('pendiente', 'en_curso')
     and (e.entrega_vigente < x.hoy or e.entrega_vigente > e.entrega_comprometida)
   group by p.id, p.codigo, p.producto, p.comercial_id, cl.razon_social
  union all
  -- Cotización aprobada a la que le falta el contrato firmado o el anticipo exigido.
  select 'requisito_pedido', q.id::text,
         'Falta ' || case when not d.contrato and d.falta_anticipo then 'contrato y anticipo'
                          when not d.contrato then 'contrato firmado' else 'anticipo' end || ' · ' || cl.razon_social,
         concat_ws(' · ', 'Proforma ' || public.codigo_cotizacion(q.anio, q.numero),
           case when q.pedido_id is null then 'pedido sin generar' else 'pedido ya generado' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, coalesce(q.aprobada_registrada_en, q.actualizado_en), '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (select
      exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'contrato')
        or exists (select 1 from public.contratos k where k.cotizacion_id = q.id and k.estado = 'firmado') as contrato,
      q.terminos_pago in ('anticipado', 'anticipo_y_saldo')
        and not exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'anticipo') as falta_anticipo) d
   where p_todas and q.estado = 'aprobada' and (p.id is null or p.estado not in ('cumplido', 'cancelado'))
     and (not d.contrato or d.falta_anticipo)
  union all
  -- Copia final del contrato que no se pudo enviar por WhatsApp.
  select 'contrato_copia_fallida', e.id::text,
         'Copia del contrato no enviada · ' || cl.razon_social,
         concat_ws(' · ', 'Contrato ' || k.numero, e.contacto_nombre, left(e.copia_error, 120)),
         null, '/pedidos/cotizaciones/' || k.cotizacion_id, coalesce(e.copia_intento_en, e.firmado_en), '{}'::jsonb
    from public.contrato_enlaces e
    join public.contratos k on k.id = e.contrato_id
    join public.cotizaciones q on q.id = k.cotizacion_id
    join public.clientes cl on cl.id = q.cliente_id
   where p_todas and e.copia_estado = 'fallida' and e.anulado_en is null
  union all
  -- Análisis semanal del mercado que nadie revisó (últimas 2 semanas).
  select 'mercado_por_revisar', ma.id::text,
         'Análisis de mercado por revisar · semana al ' || to_char(ma.semana_hasta, 'DD/MM'),
         left(ma.resumen, 160), null, '/precios/mercado', ma.creado_en, '{}'::jsonb
    from public.mercado_analisis ma
   where p_todas and ma.estado = 'borrador' and ma.creado_en > now() - interval '14 days'
  union all
  -- Valor del BCB con variación fuera de lo normal que espera confirmación.
  select 'tipo_cambio_revision', tr.fecha::text,
         'Tipo de cambio por confirmar · ' || to_char(tr.fecha, 'DD/MM'),
         concat_ws(' · ', 'BCB Bs ' || replace(tr.bs_por_usd::text, '.', ','),
           case when tr.variacion_pct is not null then 'variación ' || replace(tr.variacion_pct::text, '.', ',') || ' %' end),
         null, '/tipo-cambio', tr.detectado_en, '{}'::jsonb
    from public.tipos_cambio_revision tr
   where p_todas
  union all
  -- Conteo de silo fuera de tolerancia que espera la aprobación del ajuste.
  select 'ajuste_silo', cs.id::text,
         'Ajuste de silo por aprobar · ' || coalesce(si.nombre, si.codigo),
         'Diferencia ' || replace(to_char(cs.diferencia_kg, 'FM999,999,990'), ',', '.') || ' kg'
           || coalesce(' (' || replace(cs.diferencia_pct::text, '.', ',') || ' %)', ''),
         null, '/produccion/silos', cs.contado_en, '{}'::jsonb
    from public.conteos_silo cs
    join public.silos si on si.id = cs.silo_id
   where p_todas and cs.estado = 'por_aprobar'
  union all
  -- Día con turnos cerrados que producción no aprobó (últimas 2 semanas).
  select 'parte_sin_aprobar', t.fecha::text,
         'Parte diario sin aprobar · ' || to_char(t.fecha, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' turno cerrado sin aprobar' else ' turnos cerrados sin aprobar' end,
         null, '/produccion/parte?fecha=' || t.fecha, ((t.fecha + 1) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.turnos_planta t
   where p_todas and t.estado = 'cerrado'
     and t.fecha < (now() at time zone 'America/La_Paz')::date
     and t.fecha >= (now() at time zone 'America/La_Paz')::date - 14
   group by t.fecha
  union all
  -- Lote terminado en análisis o retenido por más de 24 h (últimos 30 días).
  select 'lote_sin_liberar', l.id::text,
         'Lote ' || l.codigo || case when l.estado = 'retenido' then ' retenido' else ' sin liberar' end,
         pr.nombre, null, '/lotes/' || l.id, l.creado_en, '{}'::jsonb
    from public.lotes_producidos l
    join public.productos pr on pr.id = l.producto_id
   where p_todas and l.clase = 'terminado' and l.estado in ('en_analisis', 'retenido')
     and l.creado_en < now() - interval '24 hours' and l.creado_en > now() - interval '30 days'
  union all
  -- Mantenimiento preventivo vencido (por horas de marcha o por días).
  select 'mantenimiento_vencido', ta.id::text,
         'Mantenimiento vencido · ' || eq.nombre,
         ta.nombre || ' · ' || (x.e ->> 'pct') || ' % del plazo',
         null, '/produccion/mantenimiento', (x.e ->> 'desde')::timestamptz, '{}'::jsonb
    from public.tareas_mantenimiento ta
    join public.equipos_planta eq on eq.id = ta.equipo_id
    cross join lateral (select public.estado_tarea_mantenimiento(ta.id) as e) x
   where p_todas and ta.activo and x.e ->> 'estado' = 'vencida'
  union all
  -- Camiones de una semana de estiba ya cerrada que cambiaron después (posible diferencia).
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión por revisar' else ' camiones por revisar' end,
         null, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- L1 · Lotes: ajuste o corrección sobre el límite del lote, esperando a gerencia o al administrador.
  select 'ajuste_lote_por_aprobar', s.id::text,
         case s.clase when 'ajuste' then 'Ajuste de lote por aprobar · ' else 'Corrección de lote por aprobar · ' end || lp.codigo,
         concat_ws(' · ', pr.nombre,
           case when s.kg > 0 then '+' else '-' end || replace(to_char(abs(s.kg), 'FM999,999,990'), ',', '.') || ' kg',
           left(s.motivo, 120)),
         u.nombre, '/lotes/ajustes', s.solicitado_en, jsonb_build_object('lote', lp.codigo, 'kg', s.kg)
    from public.ajustes_lote_solicitudes s
    join public.lotes_producidos lp on lp.id = s.lote_id
    left join public.productos pr on pr.id = lp.producto_id
    left join public.usuarios u on u.id = s.solicitado_por
   where s.estado = 'pendiente'
$function$

;

-- ── A4 · Avisos de la bandeja al celular ───────────────────────────────────────────────────
-- Pone una alarma en los celulares de una sola persona (sus suscripciones activas).
create or replace function public.wa_push_usuario(p_alarma uuid, p_usuario uuid, p_nivel text)
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer;
begin
  if p_alarma is null or p_usuario is null then return 0; end if;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select p_alarma, s.id, p_nivel from public.alarma_suscripciones s
    join public.usuarios u on u.id = s.usuario_id and u.activo
   where s.activa and s.usuario_id = p_usuario
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- Alarmas de la bandeja: una por alerta viva de aviso o relevo (ref_id = alerta) y una por solicitud con precio vencido
-- (ref_id = solicitud). Se cierran solas cuando la alerta se resuelve. Con whatsapp_push_bandeja, el aviso va solo al
-- celular de la destinataria (el precio vencido, también a «Después pasa a»), y la escalada solo a «Después pasa a».
-- Con whatsapp_aviso_unico, cada nivel suena una sola vez por espera y destinataria (wa_avisos_enviados).
create or replace function public.wa_bandeja_alarmas()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_push boolean := public.wa_conf_bool('whatsapp_push_bandeja', true);
  v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
  v_fin uuid := public.wa_escalar_final();
  r record;
  v_id uuid;
  v_tipo text;
  v_ref text;
  v_n integer := 0;
  k integer;
begin
  for r in
    select a.*, public.wa_contacto_nombre(a.conversacion_id) as contacto, u.nombre as quien,
           s.datos ->> 'producto' as producto
      from public.wa_alertas a
      left join public.usuarios u on u.id = a.destinatario
      left join public.wa_solicitudes s on s.id = a.solicitud_id
     where a.resuelta_en is null and a.nivel in ('aviso', 'relevo', 'precio') and a.creado_en > now() - interval '24 hours'
  loop
    v_tipo := case r.nivel when 'aviso' then 'whatsapp_aviso_responsable' when 'relevo' then 'whatsapp_relevo' else 'whatsapp_precio_vencido' end;
    v_ref := case when r.nivel = 'precio' then r.solicitud_id::text else r.id::text end;
    continue when exists (select 1 from public.alarmas x where x.tipo = v_tipo and x.ref_id = v_ref);
    v_id := null;
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, quien, enlace, desde, datos)
    values (v_tipo, v_ref, case when r.nivel = 'aviso' then 'decidir' else 'escalada' end, 'comercial',
            left(case r.nivel when 'aviso' then 'WhatsApp sin respuesta · '
                              when 'relevo' then 'Te llegó por relevo · '
                              else 'Precio vencido · ' end || coalesce(r.contacto, 'contacto'), 200),
            left(case r.nivel
                   when 'precio' then concat_ws(' · ', 'Consulta de precio desde las ' || to_char(r.pendiente_desde at time zone 'America/La_Paz', 'DD/MM HH24:MI'), r.producto)
                   else 'Espera desde las ' || to_char(r.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI') end, 400),
            left('Atiende ' || r.quien, 200), '/comercial/whatsapp?c=' || r.conversacion_id, r.pendiente_desde,
            jsonb_build_object('alerta_id', r.id, 'conversacion_id', r.conversacion_id, 'solicitud_id', r.solicitud_id))
    on conflict do nothing
    returning id into v_id;
    if v_id is not null then
      insert into public.alarma_eventos (alarma_id, accion) values (v_id, 'creada');
    end if;
  end loop;

  with cerradas as (
    update public.alarmas x
       set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
     where x.tipo in ('whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido') and x.estado <> 'resuelta'
       and not exists (select 1 from public.wa_alertas a
                        where a.resuelta_en is null
                          and case when x.tipo = 'whatsapp_precio_vencido' then a.nivel = 'precio' and a.solicitud_id::text = x.ref_id
                                   else a.id::text = x.ref_id end)
    returning x.id)
  insert into public.alarma_eventos (alarma_id, accion, nota) select id, 'resuelta', 'Respondida o resuelta en la bandeja' from cerradas;

  if not v_push then return v_n; end if;

  with cand as (
    select x.id as alarma_id, x.nivel as push_nivel, a.conversacion_id, a.nivel as nivel_bandeja, d.usuario,
           case when a.nivel = 'precio' then a.solicitud_id::text else public.wa_espera_clave(a.pendiente_desde) end as espera
      from public.wa_alertas a
      join public.alarmas x on x.estado <> 'resuelta'
       and ((a.nivel = 'aviso' and x.tipo = 'whatsapp_aviso_responsable' and x.ref_id = a.id::text)
         or (a.nivel = 'relevo' and x.tipo = 'whatsapp_relevo' and x.ref_id = a.id::text)
         or (a.nivel = 'precio' and x.tipo = 'whatsapp_precio_vencido' and x.ref_id = a.solicitud_id::text)
         or (a.nivel = 'escalada' and v_unico and x.tipo = 'whatsapp_escalada' and x.ref_id = a.conversacion_id::text))
      cross join lateral (select a.destinatario as usuario
                          union select v_fin where a.nivel = 'precio' and v_fin is not null) d
     where a.resuelta_en is null and a.nivel in ('aviso', 'relevo', 'precio', 'escalada')
       and a.creado_en > now() - interval '30 minutes'
  ), reg as (
    insert into public.wa_avisos_enviados (conversacion_id, espera, nivel, usuario_id)
    select distinct conversacion_id, espera, nivel_bandeja, usuario from cand where v_unico
    on conflict do nothing
    returning conversacion_id, espera, nivel, usuario_id
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select c.alarma_id, s.id, c.push_nivel from cand c
    join public.alarma_suscripciones s on s.activa and s.usuario_id = c.usuario
    join public.usuarios u on u.id = s.usuario_id and u.activo
   where not v_unico
      or exists (select 1 from reg g where g.conversacion_id = c.conversacion_id and g.espera = c.espera
                    and g.nivel = c.nivel_bandeja and g.usuario_id = c.usuario)
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics k = row_count;
  return v_n + k;
end $$;

-- ── A11 · Control de apertura del turno ────────────────────────────────────────────────────
-- Una vez por día, desde N min antes del primer tramo hasta su fin: titular de turno (no nulo ni ausente), al menos una
-- persona disponible para el relevo y avisos en el celular de la titular. Si falta algo, una alarma a «Después pasa a»
-- (solo a su celular). Mientras la alarma está abierta se vuelve a revisar cada 5 min y se resuelve sola.
create or replace function public.wa_apertura_faltas(p_fecha date, p_momento timestamptz)
returns table (titular uuid, respaldo uuid, faltas text[]) language plpgsql stable security definer
set search_path = public as $$
declare
  v_tit uuid;
  v_nombre text;
  v_f text[] := '{}';
begin
  select t.responsable into v_tit from public.wa_turno_de(p_fecha) t;
  select nombre into v_nombre from public.usuarios where id = v_tit;
  if v_tit is null then
    v_f := v_f || 'No hay titular de turno para hoy'::text;
  elsif public.wa_ausente(v_tit, p_momento) then
    v_f := v_f || ('No hay titular: ' || coalesce(v_nombre, 'la titular') || ' está ausente');
  end if;
  respaldo := public.wa_relevo_candidata(v_tit, p_momento);
  if respaldo is null then v_f := v_f || 'Nadie disponible para el relevo'::text; end if;
  if v_tit is not null and not exists (select 1 from public.alarma_suscripciones s where s.usuario_id = v_tit and s.activa) then
    v_f := v_f || (coalesce(v_nombre, 'La titular') || ' no tiene avisos en el celular');
  end if;
  titular := v_tit; faltas := v_f;
  return next;
end $$;

create or replace function public.wa_control_apertura(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (p_ahora at time zone 'America/La_Paz')::date;
  v_ini timestamptz;
  v_fin timestamptz;
  v_antes integer := greatest(public.wa_conf_int('whatsapp_apertura_antes_min', 15), 0);
  v_ctrl public.wa_controles_apertura;
  v_res record;
  v_alarma uuid;
  v_dest uuid := public.wa_escalar_final();
begin
  if not public.wa_conf_bool('whatsapp_apertura_control', true) then return 0; end if;
  select t.ini, t.fin into v_ini, v_fin from public.wa_tramos_horario(v_hoy, v_hoy) t order by t.ini limit 1;
  if v_ini is null then return 0; end if;  -- domingo o feriado: no revisa
  if p_ahora < v_ini - make_interval(mins => v_antes) or p_ahora > v_fin then return 0; end if;

  select * into v_ctrl from public.wa_controles_apertura where fecha = v_hoy;
  if v_ctrl.fecha is not null then
    -- Ya revisado hoy: solo se vuelve a mirar si quedó una alarma abierta, cada 5 min.
    if v_ctrl.alarma_id is null or v_ctrl.revisado_en > p_ahora - interval '5 minutes'
       or not exists (select 1 from public.alarmas where id = v_ctrl.alarma_id and estado <> 'resuelta') then
      return 0;
    end if;
  end if;

  select * into v_res from public.wa_apertura_faltas(v_hoy, p_ahora);
  if v_ctrl.fecha is null then
    insert into public.wa_controles_apertura (fecha, titular, respaldo, faltas, revisado_en)
    values (v_hoy, v_res.titular, v_res.respaldo, v_res.faltas, p_ahora)
    on conflict (fecha) do nothing;
    if not found then return 0; end if;  -- otra vuelta ya la hizo
    if cardinality(v_res.faltas) = 0 then return 0; end if;
    insert into public.alarmas (tipo, ref_id, nivel, area, titulo, detalle, enlace, desde, datos)
    values ('whatsapp_apertura', v_hoy::text, 'decidir', 'comercial', 'WhatsApp: el turno de hoy está incompleto',
            left(array_to_string(v_res.faltas, ' · ') || '.', 400), '/comercial/whatsapp/reglas', p_ahora,
            jsonb_build_object('faltas', to_jsonb(v_res.faltas)))
    on conflict do nothing
    returning id into v_alarma;
    if v_alarma is null then return 0; end if;
    insert into public.alarma_eventos (alarma_id, accion) values (v_alarma, 'creada');
    update public.wa_controles_apertura set alarma_id = v_alarma where fecha = v_hoy;
    return public.wa_push_usuario(v_alarma, v_dest, 'decidir');
  end if;

  -- Nueva revisión con la alarma abierta.
  update public.wa_controles_apertura
     set titular = v_res.titular, respaldo = v_res.respaldo, faltas = v_res.faltas, revisado_en = p_ahora
   where fecha = v_hoy;
  if cardinality(v_res.faltas) = 0 then
    update public.alarmas set estado = 'resuelta', pospuesta_hasta = null, resuelta_en = now(), resuelta_como = 'origen'
     where id = v_ctrl.alarma_id and estado <> 'resuelta';
    insert into public.alarma_eventos (alarma_id, accion, nota) values (v_ctrl.alarma_id, 'resuelta', 'Turno completo');
  else
    update public.alarmas set detalle = left(array_to_string(v_res.faltas, ' · ') || '.', 400),
                              datos = jsonb_build_object('faltas', to_jsonb(v_res.faltas))
     where id = v_ctrl.alarma_id and estado <> 'resuelta';
  end if;
  return 0;
end $$;

-- ── A13 · Avisos de los urgentes (copia de avisos_confiables con el registro de avisos enviados) ─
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
  v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
  v_n integer;
begin
  with destinos as (
    -- 1.er aviso: en horario a quien atiende (o al turno); fuera de horario a la lista «quién recibe».
    select a.id as alarma_id, a.creada_en, s.id as suscripcion_id, 'urgente'::text as nivel, c.id as conversacion_id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)) as espera, u.id as usuario_id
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
    select a.id, a.creada_en, s.id, 'escalada', c.id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)), u.id
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      cross join lateral public.wa_escalada_destinos(coalesce(c.asignado_a, v_turno),
                                                     public.minutos_laborales(a.creada_en, now())) d
      join public.alarma_suscripciones s on s.activa and s.usuario_id = d.destinatario
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
    union all
    -- Fuera de horario: se repite una vez a la lista si sigue abierta N min después del primero.
    select a.id, a.creada_en, s.id, 'escalada', c.id,
           public.wa_espera_clave(coalesce((a.datos ->> 'pendiente_desde')::timestamptz, c.pendiente_desde)), u.id
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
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
  ), reg as (
    -- Atención (A13): un solo aviso por nivel y destinatario en cada espera. El primero de un urgente cuenta como
    -- «aviso» y su escalada como «escalada», igual que los de la bandeja: el segundo que llegue ya no suena.
    insert into public.wa_avisos_enviados (conversacion_id, espera, nivel, usuario_id)
    select distinct l.conversacion_id, l.espera, case when l.nivel = 'urgente' then 'aviso' else 'escalada' end, l.usuario_id
      from libres l where v_unico
    on conflict do nothing
    returning conversacion_id, espera, nivel, usuario_id
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select l.alarma_id, l.suscripcion_id, l.nivel from libres l
   where not v_unico
      or exists (select 1 from reg r where r.conversacion_id = l.conversacion_id and r.espera = l.espera and r.usuario_id = l.usuario_id
                    and r.nivel = case when l.nivel = 'urgente' then 'aviso' else 'escalada' end)
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── A4 · A11 · A13 · Encolado general (copia de avisos_confiables) ───────────────────────────
create or replace function public.alarmas_encolar_push()
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer; v_w integer := 0; v_unico boolean := public.wa_conf_bool('whatsapp_aviso_unico', true);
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
  -- Atención (A4): avisos de la bandeja (aviso, relevo, precio vencido y escalada), solo a la destinataria.
  begin
    v_w := v_w + public.wa_bandeja_alarmas();
  exception when others then
    raise warning 'WhatsApp bandeja: %', sqlerrm;
  end;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.tipo not in ('whatsapp_urgente', 'aviso_prueba', 'whatsapp_resumen',
                        'whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos',
                        -- Atención (A4, A11): van solo a su destinataria por wa_bandeja_alarmas y wa_control_apertura.
                        'whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido', 'whatsapp_apertura')
     -- Atención (A13): la escalada de WhatsApp la manda la bandeja, solo a «Después pasa a».
     and not (a.tipo = 'whatsapp_escalada' and v_unico)
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n + v_w;
end $$;

-- ── A12 · Seguimiento al cotizar ───────────────────────────────────────────────────────────
-- Si la cotización emitida no tiene fecha de seguimiento, se pone el inicio del primer tramo del día hábil número N
-- (cotizacion_seguimiento_dias, 2; 0 lo apaga) contado desde mañana. El disparador de tareas que ya existe crea la tarea.
create or replace function public.cotizacion_seguimiento_por_defecto(p_cotizacion uuid)
returns timestamptz language plpgsql security definer
set search_path = public as $$
declare
  v_dias integer := public.wa_conf_int('cotizacion_seguimiento_dias', 2);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha timestamptz;
begin
  if p_cotizacion is null or v_dias <= 0 then return null; end if;
  select d.ini into v_fecha
    from (select (t.ini at time zone 'America/La_Paz')::date as dia, min(t.ini) as ini
            from public.wa_tramos_horario(v_hoy + 1, v_hoy + 60) t group by 1) d
   order by d.dia offset v_dias - 1 limit 1;
  if v_fecha is null then return null; end if;
  update public.cotizaciones set proximo_seguimiento = v_fecha
   where id = p_cotizacion and proximo_seguimiento is null and emitida_en is not null
     and estado in ('borrador', 'pendiente_aprobacion', 'enviada');
  if not found then return null; end if;
  return v_fecha;
end $$;

create or replace function public.cotizacion_seguimiento_al_emitir()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if pg_trigger_depth() = 1 and new.emitida_en is not null
     and (tg_op = 'INSERT' or old.emitida_en is null) and new.proximo_seguimiento is null then
    perform public.cotizacion_seguimiento_por_defecto(new.id);
  end if;
  return null;
end $$;
-- El nombre la hace correr después de tareas_desde_cotizacion y tareas_seguimiento_responsable (orden alfabético): si
-- corriera antes, esas verían la fila sin fecha y cancelarían la tarea recién creada.
create trigger tareas_z_seguimiento_al_emitir after insert or update of emitida_en on public.cotizaciones
  for each row execute function public.cotizacion_seguimiento_al_emitir();

-- ── A6 · Registro de llamadas ──────────────────────────────────────────────────────────────
-- Vencimiento de «Devolver llamada»: al final del turno de hoy o a las 9:00 del siguiente día hábil.
create or replace function public.llamada_vence(p_momento timestamptz)
returns timestamptz language sql stable security definer
set search_path = public as $$
  select coalesce(
    (select max(t.fin) from public.wa_tramos_horario((p_momento at time zone 'America/La_Paz')::date,
                                                     (p_momento at time zone 'America/La_Paz')::date) t
      having max(t.fin) > p_momento),
    (select ((min(t.ini) at time zone 'America/La_Paz')::date + time '09:00') at time zone 'America/La_Paz'
       from public.wa_tramos_horario((p_momento at time zone 'America/La_Paz')::date + 1,
                                     (p_momento at time zone 'America/La_Paz')::date + 30) t),
    p_momento + interval '1 day')
$$;

create or replace function public.llamada_registrar(
  p_tipo text, p_nombre text default null, p_numero text default null, p_cliente uuid default null, p_prospecto uuid default null,
  p_conversacion uuid default null, p_producto text default null, p_nota text default null, p_pidio_precio boolean default false,
  p_momento timestamptz default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_numero text := nullif(public.solo_digitos(p_numero), '');
  v_nombre text := nullif(btrim(coalesce(p_nombre, '')), '');
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
  v_conv uuid := p_conversacion;
  v_cliente uuid := p_cliente;
  v_resp uuid;
  v_id uuid;
  v_tarea uuid;
  v_sol uuid;
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  if p_tipo is null or p_tipo not in ('recibida', 'perdida') then raise exception 'Elija si la llamada fue atendida o perdida.'; end if;
  if v_numero is null and v_nombre is null and v_cliente is null and p_prospecto is null and v_conv is null then
    raise exception 'Escriba el nombre o el número de quien llamó.';
  end if;
  if v_numero is not null and v_numero !~ '^[0-9]{6,15}$' then raise exception 'El número debe tener entre 6 y 15 dígitos.'; end if;
  if v_momento < now() - interval '7 days' then raise exception 'Solo se registran llamadas de los últimos 7 días.'; end if;
  if v_conv is not null then perform public.wa_exigir(v_conv); end if;
  -- Conversación del mismo número (o la del cliente), si existe y se puede ver.
  if v_conv is null and v_numero is not null then
    select w.id into v_conv from public.wa_conversaciones w
     where length(v_numero) >= 8 and (w.telefono = v_numero or w.telefono like '%' || v_numero) and public.wa_puede_ver(w.id)
     order by (w.telefono = v_numero) desc limit 1;
  end if;
  if v_conv is null and v_cliente is not null then
    select w.id into v_conv from public.wa_conversaciones w
     where w.cliente_id = v_cliente and public.wa_puede_ver(w.id) order by w.ultimo_entrante_en desc nulls last limit 1;
  end if;
  if v_cliente is null and v_conv is not null then select cliente_id into v_cliente from public.wa_conversaciones where id = v_conv; end if;
  v_resp := coalesce(auth.uid(), public.wa_responsable_actual(now()));

  insert into public.llamadas_comerciales (momento, tipo, nombre, numero, cliente_id, prospecto_id, conversacion_id, producto, nota,
                                           pidio_precio, usuario_id)
  values (v_momento, p_tipo, left(v_nombre, 120), v_numero, v_cliente, p_prospecto, v_conv,
          left(nullif(btrim(coalesce(p_producto, '')), ''), 120), left(nullif(btrim(coalesce(p_nota, '')), ''), 500),
          coalesce(p_pidio_precio, false), auth.uid())
  returning id into v_id;

  if p_tipo = 'perdida' and v_resp is not null then
    insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, prospecto_id, cliente_id, conversacion_id,
                                           origen, tipo, creado_por)
    values (left('Devolver llamada · ' || coalesce(v_nombre, (select razon_social from public.clientes where id = v_cliente),
                                                   '+' || v_numero, 'contacto'), 120),
            left(nullif(concat_ws(' · ', 'Llamó a las ' || to_char(v_momento at time zone 'America/La_Paz', 'HH24:MI'),
                                  '+' || v_numero, nullif(btrim(coalesce(p_producto, '')), '')), ''), 500),
            public.llamada_vence(v_momento), v_resp, p_prospecto, v_cliente, v_conv, 'sistema', 'devolver_llamada', auth.uid())
    returning id into v_tarea;
    update public.llamadas_comerciales set tarea_id = v_tarea where id = v_id;
  end if;

  if coalesce(p_pidio_precio, false) then
    v_sol := public.wa_solicitud_crear(v_conv, 'precio', v_momento, null,
                                       case when nullif(btrim(coalesce(p_producto, '')), '') is not null
                                            then jsonb_build_object('producto', left(btrim(p_producto), 120)) else '{}'::jsonb end,
                                       null, 'llamada', case when v_conv is null then v_id end, auth.uid(), 'Pidió precio por teléfono');
    if v_sol is null and v_conv is not null then
      -- Ya había una solicitud de precio abierta en la conversación: la llamada cuenta como insistencia.
      update public.wa_solicitudes set insistencias = insistencias + 1
       where conversacion_id = v_conv and intencion = 'precio' and estado in ('abierta', 'esperando_dato')
      returning id into v_sol;
      if v_sol is not null then perform public.wa_solicitud_historia(v_sol, 'llamada', null, null, 'Volvió a pedir precio por teléfono.'); end if;
    end if;
    update public.llamadas_comerciales set solicitud_id = v_sol where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function public.llamada_devuelta(p_id uuid, p_nota text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  l public.llamadas_comerciales;
  v_id uuid;
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  select * into l from public.llamadas_comerciales where id = p_id for update;
  if l.id is null or not (public.tarea_puede_ver(l.usuario_id) or public.wa_puede_configurar()) then
    raise exception 'No tiene acceso a esta llamada.' using errcode = '42501';
  end if;
  if l.tipo <> 'perdida' then raise exception 'Solo se devuelve una llamada perdida.'; end if;
  if exists (select 1 from public.llamadas_comerciales where devuelve_a = p_id) then raise exception 'Esta llamada ya se devolvió.'; end if;
  insert into public.llamadas_comerciales (tipo, nombre, numero, cliente_id, prospecto_id, conversacion_id, producto, nota, usuario_id, devuelve_a)
  values ('devuelta', l.nombre, l.numero, l.cliente_id, l.prospecto_id, l.conversacion_id, l.producto,
          left(nullif(btrim(coalesce(p_nota, '')), ''), 500), auth.uid(), p_id)
  returning id into v_id;
  update public.tareas_comerciales
     set estado = 'hecha', resultado = left(coalesce('Llamada devuelta: ' || nullif(btrim(coalesce(p_nota, '')), ''), 'Llamada devuelta'), 300),
         hecha_en = now(), hecha_por = auth.uid(), actualizado_en = now()
   where id = l.tarea_id and estado = 'pendiente';
  return v_id;
end $$;

-- ── A7 · Rescate de consultas antiguas (solo lectura) ─────────────────────────────────────
-- Consultas de precio o producto (expresión regular) sin respuesta humana, o respondidas después de 24 h de atención,
-- en conversaciones archivadas, del historial o que no volvieron a la bandeja. Un episodio por conversación cada 3 días.
create or replace function public.wa_rescate_consultas(p_desde date default null)
returns table (conversacion_id uuid, contacto text, telefono text, archivada boolean, fecha_consulta timestamptz, texto text,
               respondida_en timestamptz, minutos_laborales numeric, situacion text, producto text,
               resultado text, nota text, registrado_por text, registrado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  with consultas as (
    select m.conversacion_id, m.momento, left(coalesce(nullif(btrim(m.texto), ''), m.transcripcion), 300) as texto,
           public.wa_normalizar(concat_ws(' ', m.texto, m.transcripcion)) as norma
      from public.wa_mensajes m
      join public.wa_conversaciones w on w.id = m.conversacion_id
     where public.wa_puede_atender()
       and m.direccion = 'entrante' and m.origen in ('cliente', 'historial') and m.tipo not in ('reaction', 'edit', 'revoke')
       and m.momento >= coalesce(p_desde, (now() at time zone 'America/La_Paz')::date - 180)::timestamp at time zone 'America/La_Paz'
       and public.wa_cuenta_meta(w.tipo_contacto) and not public.wa_es_prueba(w.cliente_id)
       and w.pendiente_desde is null
       and public.wa_puede_ver(w.id)
       and public.wa_normalizar(concat_ws(' ', m.texto, m.transcripcion))
           ~ '(precio|cotiza|proforma|harina|integral|disponib|ficha tecnica)'
  ), marcadas as (
    select c.*, case when lag(c.momento) over (partition by c.conversacion_id order by c.momento) > c.momento - interval '3 days'
                     then 0 else 1 end as nuevo
      from consultas c
  ), episodios as (
    select x.*, sum(x.nuevo) over (partition by x.conversacion_id order by x.momento) as ep from marcadas x
  ), inicio as (
    select distinct on (e.conversacion_id, e.ep) e.conversacion_id, e.momento, e.texto, e.norma
      from episodios e order by e.conversacion_id, e.ep, e.momento
  ), respuesta as (
    select i.*, (select min(s.momento) from public.wa_mensajes s
                  where s.conversacion_id = i.conversacion_id and s.direccion = 'saliente' and s.momento >= i.momento
                    and s.tipo not in ('reaction', 'edit', 'revoke')
                    and not public.wa_es_auto_celular(s.texto)
                    and not (s.origen = 'panel' and s.enviado_por is null)) as resp
      from inicio i
  )
  select r.conversacion_id, public.wa_contacto_nombre(r.conversacion_id), w.telefono, w.archivada, r.momento, r.texto, r.resp,
         case when r.resp is not null then public.minutos_laborales(r.momento, r.resp) end,
         case when r.resp is null then 'sin_respuesta' else 'tardia' end,
         case when r.norma ~ 'integral' then 'Harina integral' when r.norma ~ 'harina' then 'Harina'
              when r.norma ~ 'soya' then 'Soya' end,
         rr.resultado, rr.nota, u.nombre, rr.momento
    from respuesta r
    join public.wa_conversaciones w on w.id = r.conversacion_id
    left join public.wa_rescate_resultado rr on rr.conversacion_id = r.conversacion_id and rr.fecha_consulta = r.momento
    left join public.usuarios u on u.id = rr.usuario
   where r.resp is null or public.minutos_laborales(r.momento, r.resp) > 1440
   order by r.momento desc
$$;

create or replace function public.wa_rescate_registrar(p_conversacion uuid, p_fecha timestamptz, p_resultado text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_resultado is null or p_resultado not in ('recuperada', 'ya_atendida', 'perdida', 'no_corresponde') then
    raise exception 'Elija el resultado: recuperada, ya atendida, perdida o no corresponde.';
  end if;
  if p_fecha is null then raise exception 'Falta la fecha de la consulta.'; end if;
  insert into public.wa_rescate_resultado (conversacion_id, fecha_consulta, resultado, nota, usuario)
  values (p_conversacion, p_fecha, p_resultado, left(nullif(btrim(coalesce(p_nota, '')), ''), 500), auth.uid())
  on conflict (conversacion_id, fecha_consulta) do update
     set resultado = excluded.resultado, nota = excluded.nota, usuario = excluded.usuario, momento = now();
end $$;

-- ── A8 · Cifras del tablero ────────────────────────────────────────────────────────────────
-- Por responsable y semana (lunes). Gerencia y administración ven todo; comercial solo lo suyo. Las salidas desde el
-- celular no tienen autor: van en la fila «Autor desconocido» (responsable nulo) y no suman a ninguna persona.
create or replace function public.wa_tablero_atencion(p_desde date, p_hasta date)
returns table (semana date, responsable_id uuid, responsable text,
               solicitudes integer, abiertas integer, en_plazo integer, vencidas integer,
               primera_mediana numeric, primera_p90 numeric, precio_mediana numeric, precio_p90 numeric,
               primera_15 integer, primera_total integer, precio_2h integer, precio_total integer,
               avisos_enviados integer, avisos_vistos integer, salidas_panel integer, salidas_sin_autor integer,
               llamadas_perdidas integer, llamadas_devueltas_dia integer, perdidas_con_motivo integer, perdidas_sin_motivo integer)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_todo boolean := public.wa_puede_configurar();
  v_yo uuid := auth.uid();
  v_ini timestamptz := (coalesce(p_desde, current_date - 28))::timestamp at time zone 'America/La_Paz';
  v_fin timestamptz := (coalesce(p_hasta, current_date) + 1)::timestamp at time zone 'America/La_Paz';
  v_aviso integer := public.wa_conf_int('whatsapp_alerta_min', 15);
  v_plazo integer := public.wa_conf_int('whatsapp_plazo_precio_min', 120);
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  return query
  with sol as (
    select date_trunc('week', s.abierta_en at time zone 'America/La_Paz')::date as sem, s.responsable_id as resp, s.*,
           case when s.primera_respuesta_en is not null then public.minutos_laborales(s.abierta_en, s.primera_respuesta_en) end as m_primera,
           case when s.precio_enviado_en is not null
                then greatest(public.minutos_laborales(s.abierta_en, s.precio_enviado_en) - s.minutos_pausados, 0) end as m_precio
      from public.wa_solicitudes s
     where s.abierta_en >= v_ini and s.abierta_en < v_fin and (v_todo or s.responsable_id = v_yo)
  ), a_sol as (
    select sem, resp, count(*)::int as n,
           count(*) filter (where estado in ('abierta', 'esperando_dato'))::int as abiertas,
           count(*) filter (where estado in ('abierta', 'esperando_dato') and coalesce(vence_precio, vence_respuesta) > now())::int as en_plazo,
           count(*) filter (where estado in ('abierta', 'esperando_dato') and coalesce(vence_precio, vence_respuesta) <= now())::int as vencidas,
           percentile_cont(0.5) within group (order by m_primera) as p_med, percentile_cont(0.9) within group (order by m_primera) as p_90,
           percentile_cont(0.5) within group (order by m_precio) filter (where intencion = 'precio') as q_med,
           percentile_cont(0.9) within group (order by m_precio) filter (where intencion = 'precio') as q_90,
           count(*) filter (where m_primera <= v_aviso)::int as p15,
           count(*) filter (where m_primera is not null or vence_respuesta <= now())::int as ptot,
           count(*) filter (where intencion = 'precio' and m_precio <= v_plazo)::int as q2h,
           count(*) filter (where intencion = 'precio' and (m_precio is not null or vence_precio <= now()))::int as qtot,
           count(*) filter (where estado = 'perdida' and motivo_cierre is not null)::int as pcm,
           count(*) filter (where estado = 'perdida' and motivo_cierre is null)::int as psm
      from sol group by sem, resp
  ), a_av as (
    select date_trunc('week', a.creado_en at time zone 'America/La_Paz')::date as sem, a.destinatario as resp,
           count(*)::int as env, count(*) filter (where a.visto_en is not null)::int as vis
      from public.wa_alertas a
     where a.creado_en >= v_ini and a.creado_en < v_fin and (v_todo or a.destinatario = v_yo)
     group by 1, 2
  ), a_sal as (
    select date_trunc('week', m.momento at time zone 'America/La_Paz')::date as sem,
           case when m.origen = 'panel' then m.enviado_por end as resp,
           count(*) filter (where m.origen = 'panel' and m.enviado_por is not null)::int as panel,
           count(*) filter (where m.origen = 'celular')::int as sin_autor
      from public.wa_mensajes m
     where m.direccion = 'saliente' and m.origen in ('panel', 'celular') and m.momento >= v_ini and m.momento < v_fin
       and m.tipo not in ('reaction', 'edit', 'revoke') and not public.wa_es_auto_celular(m.texto)
       and (m.origen = 'panel' and m.enviado_por is not null or m.origen = 'celular')
       and (v_todo or (m.origen = 'panel' and m.enviado_por = v_yo))
     group by 1, 2
  ), a_ll as (
    select date_trunc('week', l.momento at time zone 'America/La_Paz')::date as sem, l.usuario_id as resp,
           count(*)::int as perdidas,
           count(*) filter (where exists (select 1 from public.llamadas_comerciales d where d.devuelve_a = l.id
                              and (d.momento at time zone 'America/La_Paz')::date = (l.momento at time zone 'America/La_Paz')::date))::int as dev
      from public.llamadas_comerciales l
     where l.tipo = 'perdida' and l.momento >= v_ini and l.momento < v_fin and (v_todo or l.usuario_id = v_yo)
     group by 1, 2
  ), claves as (
    select sem, resp from a_sol union select sem, resp from a_av union select sem, resp from a_sal union select sem, resp from a_ll
  )
  select k.sem, k.resp, coalesce(u.nombre, case when k.resp is null then 'Autor desconocido / sin responsable' end),
         coalesce(s.n, 0), coalesce(s.abiertas, 0), coalesce(s.en_plazo, 0), coalesce(s.vencidas, 0),
         round(s.p_med::numeric, 1), round(s.p_90::numeric, 1), round(s.q_med::numeric, 1), round(s.q_90::numeric, 1),
         coalesce(s.p15, 0), coalesce(s.ptot, 0), coalesce(s.q2h, 0), coalesce(s.qtot, 0),
         coalesce(av.env, 0), coalesce(av.vis, 0), coalesce(sa.panel, 0), coalesce(sa.sin_autor, 0),
         coalesce(ll.perdidas, 0), coalesce(ll.dev, 0), coalesce(s.pcm, 0), coalesce(s.psm, 0)
    from claves k
    left join public.usuarios u on u.id = k.resp
    left join a_sol s on s.sem = k.sem and s.resp is not distinct from k.resp
    left join a_av av on av.sem = k.sem and av.resp is not distinct from k.resp
    left join a_sal sa on sa.sem = k.sem and sa.resp is not distinct from k.resp
    left join a_ll ll on ll.sem = k.sem and ll.resp is not distinct from k.resp
   order by k.sem desc, (k.resp is null), u.nombre;
end $$;

-- Los casos detrás de cada cifra (solicitudes del período, filtradas por persona y por cifra).
create or replace function public.wa_tablero_casos(p_desde date, p_hasta date, p_responsable uuid default null, p_cifra text default 'todas')
returns table (id uuid, conversacion_id uuid, contacto text, intencion text, estado text, producto text, responsable text,
               abierta_en timestamptz, primera_respuesta_en timestamptz, precio_enviado_en timestamptz,
               minutos_primera numeric, minutos_precio numeric, motivo_cierre text, vencida boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_todo boolean := public.wa_puede_configurar();
  v_ini timestamptz := (coalesce(p_desde, current_date - 28))::timestamp at time zone 'America/La_Paz';
  v_fin timestamptz := (coalesce(p_hasta, current_date) + 1)::timestamp at time zone 'America/La_Paz';
  v_aviso integer := public.wa_conf_int('whatsapp_alerta_min', 15);
  v_plazo integer := public.wa_conf_int('whatsapp_plazo_precio_min', 120);
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  return query
  select x.id, x.conversacion_id, coalesce(public.wa_contacto_nombre(x.conversacion_id), l.nombre, '+' || l.numero),
         x.intencion, x.estado, x.datos ->> 'producto', u.nombre, x.abierta_en, x.primera_respuesta_en, x.precio_enviado_en,
         x.mp, x.mq, x.motivo_cierre, x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) <= now()
    from (select s.*,
                 case when s.primera_respuesta_en is not null then public.minutos_laborales(s.abierta_en, s.primera_respuesta_en) end as mp,
                 case when s.precio_enviado_en is not null
                      then greatest(public.minutos_laborales(s.abierta_en, s.precio_enviado_en) - s.minutos_pausados, 0) end as mq
            from public.wa_solicitudes s
           where s.abierta_en >= v_ini and s.abierta_en < v_fin
             and (v_todo or s.responsable_id = auth.uid())
             and (p_responsable is null or s.responsable_id = p_responsable)) x
    left join public.usuarios u on u.id = x.responsable_id
    left join public.llamadas_comerciales l on l.id = x.llamada_id
   where case coalesce(p_cifra, 'todas')
           when 'abiertas' then x.estado in ('abierta', 'esperando_dato')
           when 'en_plazo' then x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) > now()
           when 'vencidas' then x.estado in ('abierta', 'esperando_dato') and coalesce(x.vence_precio, x.vence_respuesta) <= now()
           when 'primera_fuera' then coalesce(x.mp > v_aviso, x.vence_respuesta <= now())
           when 'precio_fuera' then x.intencion = 'precio' and coalesce(x.mq > v_plazo, x.vence_precio <= now())
           when 'perdidas' then x.estado = 'perdida'
           when 'postergadas' then x.estado = 'postergada'
           when 'precio_enviado' then x.estado = 'precio_enviado'
           when 'pedido' then x.estado = 'pedido'
           else true end
   order by x.abierta_en desc;
end $$;

-- Embudo: solicitud → prospecto → cotización enviada → pedido / perdida (por motivo) / postergada, por producto y país.
create or replace function public.wa_embudo_comercial(p_desde date, p_hasta date)
returns table (producto text, pais text, solicitudes integer, con_prospecto integer, cotizacion_enviada integer,
               pedido integer, perdida integer, postergada integer, abiertas integer, perdidas_por_motivo jsonb)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_todo boolean := public.wa_puede_configurar();
  v_ini timestamptz := (coalesce(p_desde, current_date - 28))::timestamp at time zone 'America/La_Paz';
  v_fin timestamptz := (coalesce(p_hasta, current_date) + 1)::timestamp at time zone 'America/La_Paz';
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  return query
  with s as (
    select coalesce(nullif(btrim(x.datos ->> 'producto'), ''), 'Sin producto') as prod, coalesce(nullif(btrim(x.pais), ''), 'Sin país') as pa, x.*
      from public.wa_solicitudes x
     where x.abierta_en >= v_ini and x.abierta_en < v_fin and (v_todo or x.responsable_id = auth.uid())
  )
  select s.prod, s.pa, count(*)::int, count(*) filter (where s.prospecto_id is not null)::int,
         count(*) filter (where s.precio_enviado_en is not null or s.cotizacion_id is not null)::int,
         count(*) filter (where s.estado = 'pedido')::int, count(*) filter (where s.estado = 'perdida')::int,
         count(*) filter (where s.estado = 'postergada')::int, count(*) filter (where s.estado in ('abierta', 'esperando_dato'))::int,
         coalesce((select jsonb_object_agg(m.motivo, m.n) from (
                     select coalesce(y.motivo_cierre, 'sin_motivo') as motivo, count(*) as n from s y
                      where y.prod = s.prod and y.pa = s.pa and y.estado = 'perdida' group by 1) m), '{}'::jsonb)
    from s group by s.prod, s.pa
   order by count(*) desc, s.prod, s.pa;
end $$;

-- ── A9 · Guardar las reglas nuevas ─────────────────────────────────────────────────────────
-- Solo administración y gerencia. Cada clave es opcional: lo que no viene queda igual.
create or replace function public.wa_guardar_reglas_atencion(p jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_int integer;
  v_lista jsonb;
  v_x text;
  v_aviso integer := public.wa_conf_int('whatsapp_alerta_min', 15);
  v_escalar integer := public.wa_conf_int('whatsapp_escalar_min', 30);
  v_usuarios uuid[];
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p is null or jsonb_typeof(p) <> 'object' then raise exception 'Reglas no válidas.'; end if;

  if p ? 'plazo_precio_min' then
    v_int := (p ->> 'plazo_precio_min')::int;
    if v_int is null or v_int not between 15 and 1440 then raise exception 'El plazo de precio va de 15 a 1.440 minutos.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_plazo_precio_min', to_jsonb(v_int))
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
  if p ? 'relevo_min' then
    v_int := (p ->> 'relevo_min')::int;
    if v_int is null or (v_int <> 0 and (v_int <= v_aviso or v_int >= v_escalar)) then
      raise exception 'El relevo va después del aviso (% min) y antes de la escalada (% min), o 0 para apagarlo.', v_aviso, v_escalar;
    end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_relevo_min', to_jsonb(v_int))
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
  if p ? 'relevo_a' then
    if jsonb_typeof(p -> 'relevo_a') <> 'array' then raise exception 'La lista de relevo no es válida.'; end if;
    select coalesce(array_agg(x.v::uuid order by x.n), '{}') into v_usuarios
      from jsonb_array_elements_text(p -> 'relevo_a') with ordinality x(v, n) where x.v ~ '^[0-9a-fA-F-]{36}$';
    if cardinality(v_usuarios) <> jsonb_array_length(p -> 'relevo_a') or cardinality(v_usuarios) > 5 then
      raise exception 'La lista de relevo admite hasta 5 personas.';
    end if;
    if exists (select 1 from unnest(v_usuarios) x(id)
                where not exists (select 1 from public.usuarios u where u.id = x.id and u.activo and u.perfiles && array['comercial', 'gerencia'])) then
      raise exception 'El relevo solo puede ir a personas activas de comercial o gerencia.';
    end if;
    if (select count(distinct x) from unnest(v_usuarios) x) <> cardinality(v_usuarios) then raise exception 'Hay una persona repetida en el relevo.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_relevo_a', to_jsonb(v_usuarios::text[]))
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
  foreach v_x in array array['textos_automaticos', 'numeros_prueba'] loop
    if p ? v_x then
      v_lista := p -> v_x;
      if jsonb_typeof(v_lista) <> 'array' or jsonb_array_length(v_lista) > 20 then raise exception 'La lista % no es válida (hasta 20).', replace(v_x, '_', ' '); end if;
      if v_x = 'textos_automaticos' then
        select coalesce(jsonb_agg(distinct left(btrim(t), 200)), '[]'::jsonb) into v_lista
          from jsonb_array_elements_text(v_lista) t where length(btrim(t)) >= 15;
        if jsonb_array_length(v_lista) <> jsonb_array_length(p -> v_x) then
          raise exception 'Cada texto automático debe tener al menos 15 letras (para no confundirlo con una respuesta).';
        end if;
      else
        select coalesce(jsonb_agg(distinct public.solo_digitos(t)), '[]'::jsonb) into v_lista
          from jsonb_array_elements_text(v_lista) t where public.solo_digitos(t) ~ '^[0-9]{8,15}$';
        if jsonb_array_length(v_lista) <> jsonb_array_length(p -> v_x) then
          raise exception 'Cada número de prueba debe tener entre 8 y 15 dígitos, con el código del país.';
        end if;
      end if;
      insert into public.configuracion (clave, valor) values ('whatsapp_' || v_x, v_lista)
      on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
    end if;
  end loop;
  foreach v_x in array array['push_bandeja', 'atencion_util', 'solicitudes_activo', 'apertura_control', 'aviso_unico'] loop
    if p ? v_x then
      if jsonb_typeof(p -> v_x) <> 'boolean' then raise exception 'Valor no válido para %.', replace(v_x, '_', ' '); end if;
      insert into public.configuracion (clave, valor) values ('whatsapp_' || v_x, p -> v_x)
      on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
    end if;
  end loop;
  if p ? 'apertura_antes_min' then
    v_int := (p ->> 'apertura_antes_min')::int;
    if v_int is null or v_int not between 0 and 120 then raise exception 'La revisión de apertura va de 0 a 120 minutos antes.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_apertura_antes_min', to_jsonb(v_int))
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
  if p ? 'seguimiento_dias' then
    v_int := (p ->> 'seguimiento_dias')::int;
    if v_int is null or v_int not between 0 and 30 then raise exception 'El seguimiento va de 0 (apagado) a 30 días hábiles.'; end if;
    insert into public.configuracion (clave, valor) values ('cotizacion_seguimiento_dias', to_jsonb(v_int))
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
  end if;
end $$;

-- Las reglas de atención para la pantalla (y el control de apertura de hoy).
create or replace function public.wa_reglas_atencion()
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when public.wa_puede_atender() then jsonb_build_object(
    'plazo_precio_min', public.wa_conf_int('whatsapp_plazo_precio_min', 120),
    'textos_automaticos', coalesce((select valor from public.configuracion where clave = 'whatsapp_textos_automaticos'), '[]'::jsonb),
    'push_bandeja', public.wa_conf_bool('whatsapp_push_bandeja', true),
    'numeros_prueba', coalesce((select valor from public.configuracion where clave = 'whatsapp_numeros_prueba'), '[]'::jsonb),
    'atencion_util', public.wa_conf_bool('whatsapp_atencion_util', true),
    'relevo_min', public.wa_conf_int('whatsapp_relevo_min', 20),
    'relevo_a', to_jsonb(public.wa_conf_usuarios('whatsapp_relevo_a')::text[]),
    'solicitudes_activo', public.wa_conf_bool('whatsapp_solicitudes_activo', true),
    'apertura_control', public.wa_conf_bool('whatsapp_apertura_control', true),
    'apertura_antes_min', public.wa_conf_int('whatsapp_apertura_antes_min', 15),
    'seguimiento_dias', public.wa_conf_int('cotizacion_seguimiento_dias', 2),
    'aviso_unico', public.wa_conf_bool('whatsapp_aviso_unico', true),
    'alerta_min', public.wa_conf_int('whatsapp_alerta_min', 15),
    'escalar_min', public.wa_conf_int('whatsapp_escalar_min', 30),
    'turno_hoy', (select jsonb_build_object('titular', t.responsable, 'respaldo', t.respaldo)
                    from public.wa_turno_de((now() at time zone 'America/La_Paz')::date) t),
    'apertura_hoy', (select jsonb_build_object('fecha', c.fecha, 'faltas', to_jsonb(c.faltas), 'revisado_en', c.revisado_en,
                                               'alarma_abierta', exists (select 1 from public.alarmas a where a.id = c.alarma_id and a.estado <> 'resuelta'))
                       from public.wa_controles_apertura c where c.fecha = (now() at time zone 'America/La_Paz')::date),
    'apertura_ahora', (select jsonb_build_object('faltas', to_jsonb(f.faltas))
                         from public.wa_apertura_faltas((now() at time zone 'America/La_Paz')::date, now()) f)) end
$$;

-- ── A10 · «Mi turno» ──────────────────────────────────────────────────────────────────────
-- Las solicitudes abiertas (y las que esperan un dato) de la usuaria, por vencimiento, insistencias y antigüedad; y las
-- conversaciones que esperan respuesta sin solicitud («por revisar»: la IA falló o todavía no clasificó). Gerencia y
-- administración ven todas (o las de una persona); también las que no tienen responsable.
create or replace function public.wa_mi_turno(p_usuario uuid default null)
returns table (tipo text, solicitud_id uuid, conversacion_id uuid, contacto text, telefono text, intencion text, estado text,
               producto text, datos jsonb, responsable_id uuid, responsable text, abierta_en timestamptz, vence timestamptz,
               minutos_restantes numeric, minutos_calendario numeric, insistencias integer, por_relevo boolean,
               proxima_accion text, dato_pedido text, version integer, atencion_util boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_todo boolean := public.wa_puede_configurar();
  v_quien uuid := case when public.wa_puede_configurar() then p_usuario else auth.uid() end;
  v_ahora timestamptz := now();
begin
  if not public.wa_puede_atender() then raise exception 'Solo comercial, gerencia y administración.' using errcode = '42501'; end if;
  return query
  with filas as (
    select 'solicitud'::text as t, s.id as sid, s.conversacion_id as cid,
           coalesce(public.wa_contacto_nombre(s.conversacion_id), l.nombre, '+' || l.numero, 'Contacto') as cont,
           coalesce(w.telefono, l.numero) as tel, s.intencion as inten, s.estado as est, s.datos ->> 'producto' as prod, s.datos as dat,
           s.responsable_id as rid, u.nombre as rnom, s.abierta_en as ab,
           case when s.estado = 'esperando_dato' then null
                when s.atencion_util_en is null then s.vence_respuesta
                else coalesce(s.vence_precio, s.vence_respuesta) end as ven,
           s.insistencias as ins,
           exists (select 1 from public.wa_alertas a where a.conversacion_id = s.conversacion_id and a.nivel = 'relevo'
                     and a.destinatario = s.responsable_id and a.resuelta_en is null) as rel,
           case when s.estado = 'esperando_dato' then 'Esperando el dato del cliente'
                when s.atencion_util_en is null then 'Responder al cliente'
                when s.intencion = 'precio' then 'Enviar el precio'
                when s.intencion = 'pedido' then 'Registrar el pedido'
                else 'Enviar la información' end as acc,
           s.dato_pedido as dp, s.version as ver, s.atencion_util_en is not null as util
      from public.wa_solicitudes s
      left join public.wa_conversaciones w on w.id = s.conversacion_id
      left join public.llamadas_comerciales l on l.id = s.llamada_id
      left join public.usuarios u on u.id = s.responsable_id
     where s.estado in ('abierta', 'esperando_dato')
       and (case when v_todo then v_quien is null or s.responsable_id = v_quien else s.responsable_id = v_quien end)
       and public.wa_solicitud_puede_ver(s.conversacion_id, s.responsable_id)
    union all
    select 'por_revisar', null, w.id, public.wa_contacto_nombre(w.id), w.telefono, null, 'por_revisar', null, '{}'::jsonb,
           w.asignado_a, u.nombre, w.pendiente_desde,
           public.wa_sumar_minutos_laborales(w.pendiente_desde, public.wa_conf_int('whatsapp_alerta_min', 15)),
           0,
           exists (select 1 from public.wa_alertas a where a.conversacion_id = w.id and a.nivel = 'relevo'
                     and a.pendiente_desde = w.pendiente_desde and a.resuelta_en is null),
           'Por revisar: leer y clasificar la consulta', null, null, false
      from public.wa_conversaciones w
      left join public.usuarios u on u.id = w.asignado_a
     where w.pendiente_desde is not null and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto)
       and not public.wa_es_prueba(w.cliente_id) and not public.wa_solicitud_abierta(w.id)
       and (case when v_todo then v_quien is null or w.asignado_a = v_quien else w.asignado_a = v_quien end)
       and public.wa_puede_ver(w.id)
  )
  select f.t, f.sid, f.cid, f.cont, f.tel, f.inten, f.est, f.prod, f.dat, f.rid, f.rnom, f.ab, f.ven,
         case when f.ven is null then null when f.ven >= v_ahora then public.minutos_laborales(v_ahora, f.ven)
              else -public.minutos_laborales(f.ven, v_ahora) end,
         round((extract(epoch from (v_ahora - f.ab)) / 60)::numeric, 0),
         f.ins, f.rel, f.acc, f.dp, f.ver, f.util
    from filas f
   order by f.ven nulls last, f.ins desc, f.ab;
end $$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
-- Internas: sin acceso desde el panel ni sin sesión.
revoke all on function public.wa_avisos_config(), public.wa_conf_bool(text, boolean), public.wa_conf_int(text, integer),
  public.wa_conf_usuarios(text), public.wa_es_auto_celular(text), public.wa_es_automatico(text, text),
  public.wa_solicitud_abierta(uuid), public.wa_solicitud_historia(uuid, text, text, text, text), public.wa_contacto_nombre(uuid),
  public.wa_solicitud_crear(uuid, text, timestamptz, uuid, jsonb, text, text, uuid, uuid, text),
  public.wa_solicitudes_descartar_no_comercial(uuid, text), public.wa_solicitud_despues(), public.wa_solicitud_seguir(),
  public.wa_solicitud_proforma(), public.wa_solicitud_envio_fallido(), public.wa_relevo_candidata(uuid, timestamptz),
  public.wa_hacer_relevo(uuid, timestamptz), public.wa_revisar_alertas(timestamptz), public.wa_escalada_destinos(uuid, numeric, timestamptz),
  public.wa_push_usuario(uuid, uuid, text), public.wa_bandeja_alarmas(), public.wa_apertura_faltas(date, timestamptz),
  public.wa_control_apertura(timestamptz), public.wa_urgentes_encolar(), public.alarmas_encolar_push(),
  public.alarmas_fuentes_base(boolean), public.cotizacion_seguimiento_por_defecto(uuid), public.cotizacion_seguimiento_al_emitir(),
  public.llamada_vence(timestamptz), public.wa_analisis_guardar(uuid, jsonb), public.wa_conversacion_no_comercial(),
  public.wa_guardar_mensaje(jsonb, text, text, text, text, text),
  public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean)
  from public, anon, authenticated;
-- Sin sesión no; las ayudas de lectura que usan las políticas, sí con sesión.
revoke all on function public.wa_sumar_minutos_laborales(timestamptz, integer), public.wa_espera_clave(timestamptz),
  public.wa_solicitud_texto(text), public.wa_es_util(text, text), public.wa_solicitud_puede_ver(uuid, uuid)
  from public, anon;
grant execute on function public.wa_sumar_minutos_laborales(timestamptz, integer), public.wa_espera_clave(timestamptz),
  public.wa_solicitud_texto(text), public.wa_es_util(text, text), public.wa_solicitud_puede_ver(uuid, uuid) to authenticated;

-- Las que llama el panel: solo con sesión (cada una controla el perfil adentro, errcode 42501).
revoke all on function public.wa_solicitud_exigir(uuid), public.wa_solicitud_precio_enviado(uuid, uuid, text),
  public.wa_solicitud_pedir_dato(uuid, text), public.wa_solicitud_cerrar(uuid, text, text, text, date),
  public.wa_solicitud_nueva(uuid, text, text), public.wa_solicitud_pasar(uuid, uuid, integer),
  public.llamada_registrar(text, text, text, uuid, uuid, uuid, text, text, boolean, timestamptz), public.llamada_devuelta(uuid, text),
  public.wa_rescate_consultas(date), public.wa_rescate_registrar(uuid, timestamptz, text, text),
  public.wa_tablero_atencion(date, date), public.wa_tablero_casos(date, date, uuid, text), public.wa_embudo_comercial(date, date),
  public.wa_guardar_reglas_atencion(jsonb), public.wa_reglas_atencion(), public.wa_mi_turno(uuid),
  public.wa_archivar(uuid), public.wa_inactivas(), public.wa_archivar_inactivas()
  from public, anon;
grant execute on function public.wa_solicitud_exigir(uuid), public.wa_solicitud_precio_enviado(uuid, uuid, text),
  public.wa_solicitud_pedir_dato(uuid, text), public.wa_solicitud_cerrar(uuid, text, text, text, date),
  public.wa_solicitud_nueva(uuid, text, text), public.wa_solicitud_pasar(uuid, uuid, integer),
  public.llamada_registrar(text, text, text, uuid, uuid, uuid, text, text, boolean, timestamptz), public.llamada_devuelta(uuid, text),
  public.wa_rescate_consultas(date), public.wa_rescate_registrar(uuid, timestamptz, text, text),
  public.wa_tablero_atencion(date, date), public.wa_tablero_casos(date, date, uuid, text), public.wa_embudo_comercial(date, date),
  public.wa_guardar_reglas_atencion(jsonb), public.wa_reglas_atencion(), public.wa_mi_turno(uuid),
  public.wa_archivar(uuid), public.wa_inactivas(), public.wa_archivar_inactivas()
  to authenticated;

do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_guardar_mensaje(jsonb, text, text, text, text, text),
      public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean), public.wa_analisis_guardar(uuid, jsonb),
      public.wa_revisar_alertas(timestamptz) to service_role;
  end if;
end
$roles$;
