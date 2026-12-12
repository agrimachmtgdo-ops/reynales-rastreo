-- Reversión de 20271008000100_acopio_precios_liquidacion.sql (Fase 1 · C · precios de compra y liquidación a productores).
-- Se detiene sin cambiar nada si ya hay liquidaciones (aunque estén anuladas), precios de compra, precios pactados de
-- boletas o historia de cambios de precios y reglas: son registros de dinero con su historia (quien de verdad quiera
-- revertir los borra antes a mano, sabiendo lo que pierde).
-- Quita las liquidaciones (vacías) con sus avisos, los precios (vacíos), los precios pactados (vacíos), los límites de
-- calibre y los descuentos por calidad (configuración que vuelve a cargar gerencia si se aplica otra vez: antes de
-- borrarlos avisa qué se pierde), la historia de cambios (vacía), el disparador que avisa a las liquidaciones cuando
-- cambia un microlote y las opciones nuevas de la configuración del acopio.
-- anular_microlote_acopio vuelve a ser la de 20271007000100. Las boletas, microlotes y análisis de las Partes A y B no
-- se tocan. Para revertir también la Parte B, primero esta y después supabase/revertir/20271007000100_acopio_calidad_microlote.sql.
begin;

-- Nadie prepara una liquidación ni carga un precio mientras se cuenta y se borra.
lock table public.liquidaciones_acopio, public.lineas_liquidacion_acopio, public.liquidaciones_acopio_alertas,
  public.acopio_precios, public.acopio_precios_pactados, public.acopio_descuentos, public.acopio_calibres_liquidacion,
  public.acopio_liquidacion_cambios in access exclusive mode;

do $revertir$
declare
  n integer;
  v_texto text;
begin
  select count(*) into n from public.liquidaciones_acopio;
  if n > 0 then
    raise exception 'Hay % liquidación(es) de acopio: la reversión se detiene para no perderlas.', n;
  end if;
  select count(*) into n from public.acopio_precios;
  if n > 0 then
    raise exception 'Hay % precio(s) de compra del acopio: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.acopio_precios_pactados;
  if n > 0 then
    raise exception 'Hay % precio(s) pactado(s) de boletas: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.acopio_liquidacion_cambios;
  if n > 0 then
    raise exception 'Hay % cambio(s) de precios y reglas en la historia: la reversión se detiene para no perderlos.', n;
  end if;
  -- Los límites de calibre y los descuentos se pierden: gerencia los vuelve a cargar si se aplica otra vez.
  select count(*) into n from public.acopio_calibres_liquidacion;
  select string_agg(nombre || ' ' || case when activo then format('> %s → %s %s/kg', public.acopio_texto_numero(umbral), public.acopio_texto_numero(monto_kg), moneda) else 'apagado' end, '; ' order by orden)
    into v_texto from public.acopio_descuentos;
  raise notice 'Se quitan % límite(s) de calibre y los descuentos por calidad (%): anótelos si se va a volver a aplicar la migración.', n, v_texto;
end
$revertir$;

drop trigger if exists acopio_alerta_liquidacion on public.microlotes_acopio_eventos;
drop function if exists public.acopio_alerta_liquidacion();
drop function if exists public.resolver_alerta_liquidacion_acopio(bigint, text);
drop function if exists public.guardar_precio_pactado_acopio(uuid, jsonb);
drop function if exists public.guardar_calibre_liquidacion_acopio(uuid, jsonb);
drop function if exists public.guardar_descuento_acopio(text, jsonb);
drop function if exists public.guardar_reglas_liquidacion_acopio(jsonb);
drop function if exists public.cerrar_precio_acopio(uuid, date, text);
drop function if exists public.guardar_precio_acopio(jsonb);
drop function if exists public.acopio_precio_usado_hasta(uuid);
drop function if exists public.anular_liquidacion_acopio(uuid, text);
drop function if exists public.aprobar_liquidacion_acopio(uuid);
drop function if exists public.devolver_liquidacion_acopio(uuid, text);
drop function if exists public.enviar_liquidacion_acopio(uuid);
drop function if exists public.preparar_liquidacion_acopio(jsonb);
drop function if exists public.acopio_resolver_alertas(uuid, text, text);
drop function if exists public.acopio_texto_alertas(uuid);
drop function if exists public.acopio_bloquear_para_calcular(uuid);
drop function if exists public.acopio_liquidacion_cambio(uuid);
drop function if exists public.acopio_texto_bloqueos(jsonb);
drop function if exists public.previsualizar_liquidacion_acopio(jsonb);
drop function if exists public.acopio_datos_liquidacion(jsonb, boolean);
drop function if exists public.acopio_calculo_liquidacion(uuid, uuid[], text, numeric, uuid);
drop function if exists public.acopio_linea_liquidacion(uuid, text, numeric);
drop function if exists public.acopio_reglas_actuales();
drop function if exists public.acopio_calidad_de_microlote(uuid);
drop function if exists public.acopio_equivalente(numeric, text, numeric);
drop function if exists public.acopio_redondeo_linea(numeric, numeric, text, numeric);
drop table if exists public.liquidaciones_acopio_alertas;
drop table if exists public.liquidaciones_acopio_eventos;
drop table if exists public.lineas_liquidacion_acopio;
drop table if exists public.liquidaciones_acopio;
drop function if exists public.acopio_precio_vigente(uuid, uuid, date);
drop table if exists public.acopio_precios;
drop function if exists public.acopio_precios_sin_solape();
drop table if exists public.acopio_precios_pactados;
drop table if exists public.acopio_calibres_liquidacion;
drop table if exists public.acopio_descuentos;
drop table if exists public.acopio_liquidacion_cambios;
drop function if exists public.acopio_prepara_liquidacion();
drop function if exists public.acopio_ve_liquidacion();

alter table public.acopio_configuracion
  drop column if exists reclasificacion_metodo,
  drop column if exists reclasificacion_tolerancia_pct,
  drop column if exists conteo_rubro,
  drop column if exists pendiente_bloquea,
  drop column if exists liquidacion_moneda,
  drop column if exists siguiente_liquidacion,
  drop column if exists tipo_cambio_max_dias;

-- anular_microlote_acopio como en 20271007000100_acopio_calidad_microlote.sql
create or replace function public.anular_microlote_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Solo gerencia o el administrador anulan un microlote.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado = 'anulado' then raise exception 'El microlote ya está anulado.'; end if;
  if m.estado not in ('pendiente_laboratorio', 'liberado') then
    raise exception 'Un microlote % no se anula: queda en la historia.', m.estado;
  end if;
  if exists (select 1 from public.resultados_aflatoxina_acopio r where r.microlote_id = p_id) then
    raise exception 'El microlote tiene resultados de laboratorio: no se anula (gerencia lo rechaza o decide).';
  end if;
  update public.microlotes_acopio
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = v_motivo
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'anulado', 'anulado', v_motivo, jsonb_build_object('estado_antes', m.estado), auth.uid());
end $$;
revoke all on function public.anular_microlote_acopio(uuid, text) from public, anon;
grant execute on function public.anular_microlote_acopio(uuid, text) to authenticated;

commit;
