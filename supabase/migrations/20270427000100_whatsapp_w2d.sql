-- W2d WhatsApp: reglas de atención, respuestas rápidas y prospecto rápido.
--   1. wa_respuestas_rapidas: textos que el equipo inserta con un clic ({nombre} = nombre del contacto).
--      Las lee quien atiende; las cambian administración y gerencia.
--   2. wa_prospectos: prospecto rápido de una conversación (empresa, país, camiones al mes, producto,
--      temperatura). Al guardarlo, la conversación pasa a «prospecto» (si no es de un cliente).
--   3. wa_guardar_reglas(): horario por día, minutos de aviso y escalada, a quién se escala, texto y
--      encendido del mensaje fuera de horario. Solo administración y gerencia.
-- Reversión: supabase/revertir/20270427000100_whatsapp_w2d.sql.

create table public.wa_respuestas_rapidas (
  id             uuid primary key default gen_random_uuid(),
  titulo         text not null check (length(btrim(titulo)) between 1 and 60),
  texto          text not null check (length(btrim(texto)) between 1 and 1000),
  orden          integer not null default 100,
  activo         boolean not null default true,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.usuarios(id) on delete set null
);
comment on table public.wa_respuestas_rapidas is 'Respuestas rápidas de la bandeja de WhatsApp (W2d). {nombre} se reemplaza por el nombre del contacto.';
insert into public.wa_respuestas_rapidas (titulo, texto, orden) values
  ('Saludo y datos que faltan', 'Buen día, le saluda {yo} de Industrias Reynales. Para cotizarle, ¿qué producto, cuántas toneladas y a qué destino lo necesita?', 10),
  ('Exportamos a Perú (CPT/FCA)', 'Sí exportamos a Perú. Entregamos CPT Desaguadero o FCA El Alto, con factura y DEX. ¿Cuál le conviene?', 20),
  ('Ofrecer llamada', '¿Le parece si lo llamo hoy para afinar los detalles? Indíqueme un horario.', 30);

create table public.wa_prospectos (
  conversacion_id uuid primary key references public.wa_conversaciones(id) on delete cascade,
  empresa         text check (empresa is null or length(btrim(empresa)) between 1 and 120),
  pais            text check (pais is null or length(btrim(pais)) between 1 and 40),
  camiones_mes    numeric(6, 1) check (camiones_mes is null or camiones_mes >= 0),
  producto_id     uuid references public.productos(id) on delete set null,
  temperatura     text not null default 'por_aclarar' check (temperatura in ('caliente', 'calificado', 'por_aclarar')),
  nota            text check (nota is null or length(nota) <= 500),
  creado_por      uuid references public.usuarios(id) on delete set null,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
comment on table public.wa_prospectos is 'Prospecto rápido desde la bandeja de WhatsApp (W2d); el módulo de prospectos (W3) lo amplía.';

-- ── Funciones ───────────────────────────────────────────────────────────────────────────────
create or replace function public.wa_guardar_respuesta(
  p_id uuid, p_titulo text, p_texto text, p_orden integer default 100, p_activo boolean default true)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p_id is null then
    insert into public.wa_respuestas_rapidas (titulo, texto, orden, activo, actualizado_por)
    values (btrim(p_titulo), btrim(p_texto), coalesce(p_orden, 100), coalesce(p_activo, true), auth.uid())
    returning id into v_id;
  else
    update public.wa_respuestas_rapidas
       set titulo = btrim(p_titulo), texto = btrim(p_texto), orden = coalesce(p_orden, orden),
           activo = coalesce(p_activo, activo), actualizado_en = now(), actualizado_por = auth.uid()
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'Respuesta rápida no encontrada.'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.wa_guardar_prospecto(
  p_conversacion uuid, p_empresa text, p_pais text, p_camiones_mes numeric, p_producto uuid,
  p_temperatura text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_temperatura not in ('caliente', 'calificado', 'por_aclarar') then raise exception 'Estado del prospecto no válido.'; end if;
  insert into public.wa_prospectos (conversacion_id, empresa, pais, camiones_mes, producto_id, temperatura, nota, creado_por)
  values (p_conversacion, nullif(btrim(p_empresa), ''), nullif(btrim(p_pais), ''), p_camiones_mes, p_producto, p_temperatura,
          nullif(btrim(p_nota), ''), auth.uid())
  on conflict (conversacion_id) do update
    set empresa = excluded.empresa, pais = excluded.pais, camiones_mes = excluded.camiones_mes, producto_id = excluded.producto_id,
        temperatura = excluded.temperatura, nota = excluded.nota, actualizado_en = now();
  update public.wa_conversaciones set tipo_contacto = 'prospecto', actualizado_en = now()
   where id = p_conversacion and cliente_id is null and tipo_contacto is distinct from 'prospecto';
end $$;

create or replace function public.wa_guardar_reglas(
  p_horario jsonb, p_aviso_min integer, p_escalar_min integer, p_escalar_a uuid,
  p_fuera_texto text, p_fuera_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_dia text;
  v_tramo jsonb;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p_horario is not null then
    if jsonb_typeof(p_horario) <> 'object' then raise exception 'Horario no válido.'; end if;
    for v_dia, v_tramo in select * from jsonb_each(p_horario) loop
      if v_dia !~ '^[1-7]$' or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) <> 2
         or (v_tramo ->> 0) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or (v_tramo ->> 1) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
         or (v_tramo ->> 0)::time >= (v_tramo ->> 1)::time then
        raise exception 'Horario no válido para el día %: la hora de cierre debe ser después de la de apertura.', v_dia;
      end if;
    end loop;
    insert into public.configuracion (clave, valor) values ('whatsapp_horario', p_horario)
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

-- ── Seguridad ───────────────────────────────────────────────────────────────────────────────
alter table public.wa_respuestas_rapidas enable row level security;
alter table public.wa_prospectos enable row level security;
create policy wa_respuestas_leer on public.wa_respuestas_rapidas for select to authenticated using (public.wa_puede_atender());
create policy wa_prospectos_leer on public.wa_prospectos for select to authenticated using (public.wa_puede_ver(conversacion_id));
revoke all on public.wa_respuestas_rapidas, public.wa_prospectos from anon;
revoke insert, update, delete, truncate on public.wa_respuestas_rapidas, public.wa_prospectos from authenticated;
grant select on public.wa_respuestas_rapidas, public.wa_prospectos to authenticated;

revoke all on function public.wa_guardar_respuesta(uuid, text, text, integer, boolean) from public, anon;
revoke all on function public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text) from public, anon;
revoke all on function public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) from public, anon;
grant execute on function public.wa_guardar_respuesta(uuid, text, text, integer, boolean),
  public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text),
  public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean) to authenticated;
