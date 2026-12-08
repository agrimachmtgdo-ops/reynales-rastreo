-- WhatsApp · Bandeja v3 (diseño «Bandeja v3 - pantalla principal limpia» y documento «Reglas del negocio y de
-- pantallas», sección WhatsApp – Bandeja; decisión de Ronald 2026-12-08: «Como el documento (1 h)»).
--  1. Una sola regla de espera: a los 15 min aviso al dueño (ámbar); a la hora (minutos laborales) la conversación queda
--     «Sin dueño» y se avisa a la encargada de turno; si la dueña es ella, a «Después pasa a» (Ronald). Cualquiera puede
--     tomarla. Se quita el paso de los 30 min a la suplente del día (entrega 1). La misma regla usan bandeja y celular.
--  2. Chats de prueba (cliente cuyo nombre empieza con «PRUEBA»): no se asignan solos, no avisan ni escalan.
-- No cambia tablas ni datos de conversaciones. Reversión: supabase/revertir/20270624000100_whatsapp_bandeja_v3.sql
set search_path = public, extensions;

-- ── 1. Configuración: escalada a la hora (lo anterior queda guardado para la reversión) ─────
update public.configuracion c
   set valor = c.valor || jsonb_build_object('antes_v3', jsonb_build_object(
         'escalar_min', (select valor from public.configuracion where clave = 'whatsapp_escalar_min'))),
       actualizado_en = now()
 where c.clave = 'whatsapp_avisos' and not (c.valor ? 'antes_v3');
insert into public.configuracion (clave, valor, actualizado_en) values ('whatsapp_escalar_min', '60'::jsonb, now())
on conflict (clave) do update set valor = '60'::jsonb, actualizado_en = now();

create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select ('{"escalar_min": 60, "repetir_min": 30, "separacion_min": 15, "reciben": []}'::jsonb
          || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
          || jsonb_build_object('escalar_min',
               coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'whatsapp_escalar_min'), 60)))
         - 'antes_e1' - 'antes_v3'
$$;

-- ── 2. Chat de prueba ───────────────────────────────────────────────────────────────────────
create or replace function public.wa_es_prueba(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select p_cliente is not null
     and exists (select 1 from public.clientes k where k.id = p_cliente and k.razon_social ~* '^\s*prueba\M')
$$;
comment on function public.wa_es_prueba(uuid) is
  'Bandeja v3: chat de prueba = unido a un cliente cuyo nombre empieza con «PRUEBA». No suma, no se reparte, no avisa.';

-- ── 3. Sin dueño a la hora: aviso a la encargada de turno ──────────────────────────────────
create or replace function public.wa_escalada_destinos(p_atiende uuid, p_min numeric, p_momento timestamptz default now())
returns table (destinatario uuid, nivel text) language plpgsql stable security definer
set search_path = public as $$
declare
  v_esc numeric := coalesce((public.wa_avisos_config() ->> 'escalar_min')::numeric, 60);
  v_enc uuid := public.wa_responsable_actual(p_momento);
  v_fin uuid := public.wa_escalar_final();
begin
  if p_min < v_esc then return; end if;
  -- La encargada de turno; si la dueña es ella (o está ausente), «Después pasa a». Nunca a quien ya atiende.
  if v_enc is not null and v_enc is distinct from p_atiende and not public.wa_ausente(v_enc, p_momento) then
    destinatario := v_enc; nivel := 'escalada'; return next;
  elsif v_fin is not null and v_fin is distinct from p_atiende then
    destinatario := v_fin; nivel := 'escalada'; return next;
  end if;
end $$;

comment on column public.wa_alertas.nivel is
  'aviso (al dueño, 15 min), escalada (sin dueño: a la encargada de turno, 1 h), gerencia (solo registros anteriores a la bandeja v3).';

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
     where pendiente_desde is not null and asignado_a is null and not archivada and not public.wa_es_prueba(cliente_id);
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada de un contacto sin clasificar, también.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto) and not public.wa_es_prueba(w.cliente_id)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto from public.wa_conversaciones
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

revoke all on function public.wa_es_prueba(uuid), public.wa_avisos_config(),
  public.wa_escalada_destinos(uuid, numeric, timestamptz), public.wa_revisar_alertas(timestamptz) from public, anon, authenticated;
