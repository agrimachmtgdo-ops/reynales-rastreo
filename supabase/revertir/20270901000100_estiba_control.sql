-- Revierte 20270901000100_estiba_control.sql (Estiba · control y pagos, PR 1).
-- Vuelve a dejar las funciones como estaban (desde estiba_control_respaldo), los permisos de lectura con
-- puede_ver_costos(), los disparadores de «por revisar» sin filtro y quita las alarmas nuevas.
-- Se detiene si alguna cuadrilla ya cambió de tipo después de la migración: sin el historial, esos camiones
-- cambiarían de monto. En ese caso, decida primero qué hacer con esos cambios.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cuadrillas_tipo_historial where anterior is not null) then
    raise exception 'Hay cuadrillas que cambiaron de tipo después de la migración: revise cuadrillas_tipo_historial antes de revertir.';
  end if;
end $$;

-- Alarmas nuevas.
delete from public.alarma_eventos where alarma_id in (select id from public.alarmas where tipo in ('estiba_semana_sin_cerrar', 'estiba_sin_cuadrilla', 'estiba_sin_tarifa'));
delete from public.alarmas where tipo in ('estiba_semana_sin_cerrar', 'estiba_sin_cuadrilla', 'estiba_sin_tarifa');

-- Funciones como estaban (incluye alarmas_fuentes, calcular_estiba, cerrar_estiba, guardar_cuadrilla, monto_vivo_estiba
-- y trg_estiba_revisar). calcular_estiba vuelve a tener un solo parámetro.
drop function if exists public.calcular_estiba(date, boolean);
do $$
declare r record;
begin
  for r in select definicion from public.estiba_control_respaldo loop
    execute r.definicion;
  end loop;
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
revoke all on function public.calcular_estiba(date) from public, anon, authenticated;
delete from public.alarma_tipos where tipo in ('estiba_semana_sin_cerrar', 'estiba_sin_cuadrilla', 'estiba_sin_tarifa');

-- Disparadores de «por revisar» como estaban.
drop trigger if exists asignaciones_estiba_revisar on public.asignaciones;
create trigger asignaciones_estiba_revisar
  after update of sacos_contados, etapa, fin_carga, tramo, cuadrilla_id, cuadrilla_relevo_id, sacos_antes_relevo on public.asignaciones
  for each row execute function public.trg_estiba_revisar();
drop trigger if exists cargas_lote_estiba_revisar_cambio on public.cargas_lote;
drop trigger if exists cargas_lote_estiba_revisar on public.cargas_lote;
create trigger cargas_lote_estiba_revisar
  after insert or delete or update on public.cargas_lote
  for each row execute function public.trg_estiba_revisar();

-- Lectura con puede_ver_costos(), como antes.
drop policy if exists tarifas_estiba_leer on public.tarifas_estiba;
create policy tarifas_estiba_leer on public.tarifas_estiba for select using (public.puede_ver_costos());
drop policy if exists tarifas_estiba_vigencia_leer on public.tarifas_estiba_vigencia;
create policy tarifas_estiba_vigencia_leer on public.tarifas_estiba_vigencia for select using (public.puede_ver_costos());
drop policy if exists ajustes_estiba_leer on public.ajustes_estiba;
create policy ajustes_estiba_leer on public.ajustes_estiba for select using (public.puede_ver_costos());
drop policy if exists pagos_estiba_leer on public.pagos_estiba;
create policy pagos_estiba_leer on public.pagos_estiba for select using (public.puede_ver_costos());
drop policy if exists liquidaciones_estiba_leer on public.liquidaciones_estiba;
create policy liquidaciones_estiba_leer on public.liquidaciones_estiba for select using (public.puede_ver_costos());
drop policy if exists lineas_estiba_leer on public.lineas_estiba;
create policy lineas_estiba_leer on public.lineas_estiba for select using (public.puede_ver_costos());
drop policy if exists diferencias_estiba_leer on public.diferencias_estiba;
create policy diferencias_estiba_leer on public.diferencias_estiba for select using (public.puede_ver_costos());
drop policy if exists historial_liquidacion_estiba_leer on public.historial_liquidacion_estiba;
create policy historial_liquidacion_estiba_leer on public.historial_liquidacion_estiba for select using (public.puede_ver_costos());
drop policy if exists anticipos_estiba_leer on public.anticipos_estiba;
create policy anticipos_estiba_leer on public.anticipos_estiba for select using (public.puede_ver_costos());
drop policy if exists estiba_archivo_leer on storage.objects;
create policy estiba_archivo_leer on storage.objects for select
  using (bucket_id = 'estiba' and public.puede_ver_costos());
drop policy if exists estiba_archivo_subir on storage.objects;
create policy estiba_archivo_subir on storage.objects for insert
  with check (bucket_id = 'estiba' and public.puede_ver_costos()
              and split_part(name, '/', 1) ~ '^\d{4}-\d{2}-\d{2}$'
              and exists (select 1 from public.cuadrillas c where c.id::text = split_part(name, '/', 2)));

drop function if exists public.cerrar_carga_estiba(uuid, jsonb, uuid, boolean, jsonb, jsonb, jsonb, text, text[], text[]);
drop function if exists public.tipo_cuadrilla_en(uuid, date);
drop table if exists public.cuadrillas_tipo_historial;
drop function if exists public.puede_dinero_estiba();
drop table if exists public.estiba_control_respaldo;
