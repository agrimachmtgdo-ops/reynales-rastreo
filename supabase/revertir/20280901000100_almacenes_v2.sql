-- Reversión de 20280901000100_almacenes_v2: quita sectores, recepciones, traslados y el conteo por sector.
-- Los saldos no cambian: un traslado son dos movimientos del mismo lote que suman cero, y la ubicación no lleva kilos propios.
-- Antes de quitar algo se copia a «respaldos» lo registrado, incluidos los traslados. La nave de cada lote queda con su último valor.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280901000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  if exists (select 1 from public.movimientos_lote where tipo = 'traslado' group by lote_id having sum(kg) <> 0 or coalesce(sum(unidades), 0) <> 0) then
    raise exception 'Hay un traslado que no suma cero: no se cambió nada. Revíselo antes de revertir.';
  end if;
  perform pg_temp.respaldar('alm_sectores');
  perform pg_temp.respaldar('alm_operaciones');
  perform pg_temp.respaldar('alm_ubicaciones');
  perform pg_temp.respaldar('alm_parciales');
  perform pg_temp.respaldar('alm_conteo_detalle');
  perform pg_temp.respaldar('movimientos_lote', 'tipo = ''traslado''');
end $$;
drop trigger if exists movimientos_lote_z_ubicar on public.movimientos_lote;
drop table if exists public.alm_conteo_detalle, public.alm_parciales, public.alm_ubicaciones, public.alm_operaciones, public.alm_sectores;
delete from public.movimientos_lote where tipo = 'traslado';
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check check (tipo = any (array['produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion',
  'anulacion', 'consumo', 'anulacion_consumo', 'anulacion_envasado', 'rechazo', 'correccion', 'separacion']));
drop function if exists public.alm_firmas(), public.alm_ve_saldos(), public.alm__exigir(boolean), public.alm__inicio(), public.alm__en_sector(uuid, uuid), public.alm__sin_ubicar(uuid), public.alm__pendientes(uuid), public.alm__origenes_por_confirmar(uuid),
  public.alm__documento(text, uuid), public.alm_existencias(timestamptz), public.alm_pendientes(), public.alm__hora(jsonb), public.alm_calcular(jsonb, numeric), public.alm__sector_destino(text, text), public.alm__refrescar_nave(uuid),
  public.alm_recibir(jsonb), public.alm_transferir(jsonb), public.alm_confirmar_origen(jsonb), public.alm_anular(uuid, text), public.alm__trg_ubicar(), public.alm_guardar_sector(uuid, text, text, boolean),
  public.alm_pendientes_corte(), public.alm_conteo_anotar(uuid, jsonb), public.alm_conteo_ver(uuid);
commit;
