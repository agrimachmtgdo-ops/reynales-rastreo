-- =============================================================================
-- Reportes · Entrega R1: metas editables del Centro de reportes
-- (plan «Módulo de reportes», aprobado por Ronald el 2026-11-28)
--
--  * Tres metas nuevas en configuracion (la de OTIF ya existe: otif_meta_pct):
--      meta_puntualidad_pct  90  · entregas a tiempo sobre las que tienen fecha comprometida
--      meta_expedientes_pct 100  · misiones entregadas con todos sus documentos
--      meta_senal_pct        80  · % del recorrido con señal GPS por viaje
--  * metas_reportes(): las cuatro metas, para cualquier persona del personal.
--  * fijar_metas_reportes(...): solo el administrador las cambia.
--
-- No borra ni modifica datos existentes. No agrega valores a ningún enum.
-- Reversión: supabase/revertir/20261221000100_metas_reportes.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('meta_puntualidad_pct', '90'),
  ('meta_expedientes_pct', '100'),
  ('meta_senal_pct', '80')
on conflict (clave) do nothing;

create or replace function public.metas_reportes()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then
    raise exception 'Solo el personal ve las metas.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'otif_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'otif_meta_pct'), 95),
    'puntualidad_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'meta_puntualidad_pct'), 90),
    'expedientes_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'meta_expedientes_pct'), 100),
    'senal_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'meta_senal_pct'), 80));
end $$;

create or replace function public.fijar_metas_reportes(
  p_otif numeric, p_puntualidad numeric, p_expedientes numeric, p_senal numeric
) returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia las metas de los reportes.' using errcode = '42501';
  end if;
  if p_otif is null or p_otif < 50 or p_otif > 100 then
    raise exception 'La meta de OTIF debe estar entre 50 y 100 %%.';
  end if;
  if p_puntualidad is null or p_puntualidad < 50 or p_puntualidad > 100 then
    raise exception 'La meta de puntualidad debe estar entre 50 y 100 %%.';
  end if;
  if p_expedientes is null or p_expedientes < 50 or p_expedientes > 100 then
    raise exception 'La meta de expedientes completos debe estar entre 50 y 100 %%.';
  end if;
  if p_senal is null or p_senal < 50 or p_senal > 100 then
    raise exception 'La meta de señal GPS debe estar entre 50 y 100 %%.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('otif_meta_pct', to_jsonb(p_otif), now()),
    ('meta_puntualidad_pct', to_jsonb(p_puntualidad), now()),
    ('meta_expedientes_pct', to_jsonb(p_expedientes), now()),
    ('meta_senal_pct', to_jsonb(p_senal), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

revoke execute on function public.metas_reportes(), public.fijar_metas_reportes(numeric, numeric, numeric, numeric)
  from public, anon;
grant execute on function public.metas_reportes(), public.fijar_metas_reportes(numeric, numeric, numeric, numeric)
  to authenticated;
