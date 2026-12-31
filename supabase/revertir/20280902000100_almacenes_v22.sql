-- Reversión de 20280902000100_almacenes_v22: quita preparaciones, revisiones, salidas especiales y jornadas, y repone las funciones anteriores.
-- Los saldos no cambian: todo movimiento registrado queda en el libro con tipos que ya existían. Lo registrado en las tablas nuevas se copia antes a «respaldos».
-- Los reenvasados y salidas especiales pasan a los tipos anteriores y se marcan para que nadie los anule desde la pantalla vieja; la fila original queda en la copia.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280902000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  if exists (select 1 from public.alm_preparaciones where estado = 'abierta') then raise exception 'Hay cargas en preparación: ciérrelas o libérelas antes de revertir. No se cambió nada.'; end if;
  if exists (select 1 from public.alm_jornadas where estado in ('en_conteo', 'en_conciliacion')) then raise exception 'Hay una jornada de inventario sin terminar: ciérrela o archívela antes de revertir. No se cambió nada.'; end if;
  perform pg_temp.respaldar('alm_v22_previas');
  perform pg_temp.respaldar('alm_preparaciones');
  perform pg_temp.respaldar('alm_apartados');
  perform pg_temp.respaldar('alm_estibaje');
  perform pg_temp.respaldar('alm_revisiones');
  perform pg_temp.respaldar('alm_salidas');
  perform pg_temp.respaldar('alm_jornadas');
  perform pg_temp.respaldar('alm_jornada_filas');
  perform pg_temp.respaldar('alm_lecturas');
  perform pg_temp.respaldar('alm_ajustes');
  perform pg_temp.respaldar('alm_jornada_bitacora');
  perform pg_temp.respaldar('alm_criterios_reconteo');
  perform pg_temp.respaldar('alm_casos_silo');
  perform pg_temp.respaldar('alm_operaciones', 'tipo in (''reenvasado'', ''salida'') or detalle ? ''conteo''');
end $$;
update public.alm_operaciones set estado = 'anulada', anulada_en = now(), motivo_anulacion = 'Se revirtió Almacenes V2.2: los movimientos siguen vigentes en el libro.',
  documento_tipo = case tipo when 'salida' then 'movimiento' else 'traslado' end, tipo = case tipo when 'salida' then 'origen' else 'transferencia' end
 where (tipo in ('reenvasado', 'salida') or detalle ? 'conteo') and estado <> 'anulada';
alter table public.alm_operaciones drop constraint alm_operaciones_tipo_check;
alter table public.alm_operaciones add constraint alm_operaciones_tipo_check check (tipo in ('ingreso', 'transferencia', 'embodegamiento', 'origen'));
alter table public.alm_operaciones drop constraint alm_operaciones_documento_tipo_check;
alter table public.alm_operaciones add constraint alm_operaciones_documento_tipo_check check (documento_tipo in ('envasado', 'evento', 'movimiento', 'traslado'));
drop trigger movimientos_lote_a_proteger on public.movimientos_lote;
drop trigger conteos_silo_z_caso on public.conteos_silo;
drop trigger ajustes_lote_a_salida on public.ajustes_lote_solicitudes;
drop policy movimientos_lote_ciego on public.movimientos_lote;
drop policy lotes_producidos_ciego on public.lotes_producidos;
drop policy alm_operaciones_ciego on public.alm_operaciones;
drop policy alm_ubicaciones_ciego on public.alm_ubicaciones;
drop policy alm_parciales_ciego on public.alm_parciales;
do $$ declare f record; begin
  for f in select definicion from public.alm_v22_previas loop execute f.definicion; end loop;
  for f in select p.oid::regprocedure as firma from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in (
    'alm__en_conteo', 'alm__exigir_libre', 'alm_ve_lote', 'alm__apartado_neto', 'alm__trg_proteger', 'alm__parciales_declarados', 'alm__parte', 'alm__trg_salida_especial', 'alm_panorama',
    'alm_revisar_entrega', 'alm_corregir_entrega', 'alm_reenvasar', 'alm_salida_pedir', 'alm_salida_autorizar', 'alm_salida_entregar', 'alm_operaciones_ver', 'alm__carga_doc', 'alm__libres',
    'alm__prep_puede', 'alm__prep_nota', 'alm_carga_lista', 'alm__peso', 'alm_preparacion_ver', 'alm_preparar', 'alm__momento', 'alm__participaciones', 'alm_preparacion_paso', 'alm_preparacion_liberar',
    'alm_peso_autorizar', 'alm_preparacion_cerrar', 'alm_descargar', 'alm_salida_fisica', 'alm_cargas', 'alm__hora_mov', 'alm__jornada_nota', 'alm__lugares', 'alm__en_curso', 'alm_jornada_abrir',
    'alm__posteriores', 'alm_lectura', 'alm_hallazgo', 'alm__comparar', 'alm__criterio', 'alm_criterios_ver', 'alm_criterio_autorizar', 'alm_criterio_retirar', 'alm__caso_silo', 'alm__trg_caso_silo', 'alm_casos_silo_ver', 'alm_caso_silo_contar', 'alm__fuera_alcance', 'alm_jornada_cerrar_conteo', 'alm_jornada_terminar', 'alm_tardios_reconocer', 'alm__asentar_fila', 'alm__fila_impide',
    'alm_ajuste_pedir', 'alm_ajuste_resolver', 'alm_traslado_verificado', 'alm_inventario', 'alm_jornada_ver', 'alm_kardex'
  ) order by p.proname = 'alm__comparar' desc loop execute format('drop function %s', f.firma); end loop;
end $$;
drop table public.alm_casos_silo, public.alm_criterios_reconteo, public.alm_jornada_bitacora, public.alm_ajustes, public.alm_lecturas, public.alm_jornada_filas, public.alm_jornadas, public.alm_salidas, public.alm_revisiones, public.alm_estibaje, public.alm_apartados, public.alm_preparaciones, public.alm_v22_previas;
drop sequence public.alm_jornadas_numero;
commit;
