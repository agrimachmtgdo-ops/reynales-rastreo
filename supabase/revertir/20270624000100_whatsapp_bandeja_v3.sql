-- Reversión de 20270624000100_whatsapp_bandeja_v3.sql: vuelve la escalada de la entrega 1 (30 min → suplente del
-- día, 60 min → «Después pasa a») y quita la regla de chats de prueba.
set search_path = public, extensions;

update public.configuracion set valor = coalesce((select valor -> 'antes_v3' -> 'escalar_min' from public.configuracion where clave = 'whatsapp_avisos'), '30'::jsonb),
       actualizado_en = now()
 where clave = 'whatsapp_escalar_min';
update public.configuracion set valor = valor - 'antes_v3', actualizado_en = now() where clave = 'whatsapp_avisos';

create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select ('{"escalar_min": 30, "repetir_min": 30, "separacion_min": 15, "reciben": []}'::jsonb
          || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
          || jsonb_build_object('escalar_min',
               coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'whatsapp_escalar_min'), 30)))
         - 'antes_e1'
$$;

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

drop function if exists public.wa_es_prueba(uuid);
comment on column public.wa_alertas.nivel is 'aviso (a quien atiende), escalada (suplente del día, N min), gerencia («después pasa a», 2·N min).';
revoke all on function public.wa_avisos_config(), public.wa_escalada_destinos(uuid, numeric, timestamptz),
  public.wa_revisar_alertas(timestamptz) from public, anon, authenticated;
