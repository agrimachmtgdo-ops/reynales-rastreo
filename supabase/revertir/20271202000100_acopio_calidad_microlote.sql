-- Reversión de 20271202000100_acopio_calidad_microlote.sql (Fase 1 · B · calidad, microlotes y aflatoxina del acopio).
-- Se detiene sin cambiar nada si ya hay análisis de calidad o microlotes (se perderían datos de trazabilidad).
-- Quita los análisis, los microlotes con sus resultados de laboratorio y su historia, los destinos con sus límites de
-- aflatoxina (configuración que vuelve a cargar el administrador si se aplica otra vez: antes de borrarlos avisa cuántos
-- son), la historia de los cambios de la configuración de la calidad y las dos opciones nuevas de la configuración.
-- anular_boleta_acopio vuelve a ser la de 20271201000100. Las boletas de la Parte A no se tocan.
-- Para revertir también la Parte A, primero esta y después supabase/revertir/20271201000100_acopio_productores_boleta.sql.
begin;

-- Nadie registra un análisis ni arma un microlote mientras se cuenta y se borra.
lock table public.analisis_calidad_acopio, public.microlotes_acopio, public.resultados_aflatoxina_acopio,
  public.acopio_destinos in access exclusive mode;

do $revertir$
declare
  n integer;
begin
  select count(*) into n from public.analisis_calidad_acopio;
  if n > 0 then
    raise exception 'Hay % análisis de calidad del acopio: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.microlotes_acopio;
  if n > 0 then
    raise exception 'Hay % microlote(s) de acopio: la reversión se detiene para no perder la trazabilidad.', n;
  end if;
  select count(*) into n from public.resultados_aflatoxina_acopio;
  if n > 0 then
    raise exception 'Hay % resultado(s) de aflatoxina: la reversión se detiene para no perderlos.', n;
  end if;
  -- Los destinos y sus límites se pierden: el administrador los vuelve a cargar si se aplica otra vez.
  select count(*) into n from public.acopio_destinos;
  raise notice 'Se quitan % destino(s) con su límite de aflatoxina (anótelos si se va a volver a aplicar la migración).', n;
end
$revertir$;

drop function if exists public.anular_microlote_acopio(uuid, text);
drop function if exists public.decidir_microlote_acopio(uuid, text, text, uuid);
drop function if exists public.retener_microlote_acopio(uuid, text, text);
drop function if exists public.registrar_aflatoxina_acopio(jsonb);
drop function if exists public.acopio_peor_resultado(uuid, smallint, numeric, numeric);
drop function if exists public.crear_microlotes_acopio(jsonb);
drop function if exists public.registrar_calidad_acopio(jsonb);
drop function if exists public.guardar_destino_aflatoxina(uuid, jsonb);
drop function if exists public.guardar_configuracion_calidad_acopio(jsonb);
drop table if exists public.calibres_calidad_acopio;
drop table if exists public.valores_calidad_acopio;
drop table if exists public.analisis_calidad_acopio;
drop table if exists public.microlotes_acopio_eventos;
alter table if exists public.microlotes_acopio drop constraint if exists microlotes_acopio_resultado_fk;
drop table if exists public.resultados_aflatoxina_acopio;
drop table if exists public.microlotes_acopio;
drop table if exists public.acopio_destinos;
drop table if exists public.acopio_calidad_cambios;
drop function if exists public.acopio_dictamen(numeric, numeric, numeric, numeric);
drop function if exists public.acopio_texto_numero(numeric);
drop function if exists public.acopio_clases(uuid);
drop function if exists public.acopio_rubros(uuid);
drop function if exists public.acopio_motivo(text, text);
drop function if exists public.acopio_es_admin();
drop function if exists public.acopio_decide();

alter table public.acopio_configuracion
  drop column if exists aflatoxina_obligatoria,
  drop column if exists calibres_tolerancia_pct;

-- anular_boleta_acopio como en 20271201000100_acopio_productores_boleta.sql
create or replace function public.anular_boleta_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia'),
    'Solo gerencia o el administrador anulan una boleta de acopio.');
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  update public.boletas_acopio
     set anulada_en = now(), anulada_por = auth.uid(), anulada_motivo = v_motivo
   where id = p_id and anulada_en is null;
  if not found then
    if exists (select 1 from public.boletas_acopio where id = p_id) then
      raise exception 'La boleta ya está anulada.';
    end if;
    raise exception 'La boleta no existe.';
  end if;
end $$;
revoke all on function public.anular_boleta_acopio(uuid, text) from public, anon;
grant execute on function public.anular_boleta_acopio(uuid, text) to authenticated;

commit;
