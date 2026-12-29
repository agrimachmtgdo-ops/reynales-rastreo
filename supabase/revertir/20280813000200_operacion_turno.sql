-- Revierte 20280813000200_operacion_turno.sql. Guarda en «respaldos» todo lo registrado. No mueve existencias.
-- Apague antes los controles «op_impide_aprobacion», «op_impide_cierre» y «operacion_turno_v2». Las fotografías ya subidas quedan en el almacén de archivos, sin acceso.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280813000200 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$
declare x text;
begin
  if to_regprocedure('public.turno_cancelado_operacion()') is not null then raise exception 'Revierta antes 20280813000300: cancelar un turno lee estas tablas.'; end if;
  if public.control_activo('operacion_turno_v2') or public.control_activo('op_impide_cierre') or public.control_activo('op_impide_aprobacion') then raise exception 'La operación de turno está encendida: apáguela antes de revertir.'; end if;
  if exists (select 1 from public.turno_por_regularizar where decision is null) then raise exception 'Hay registros anteriores a un corte sin regularizar: decídalos antes de revertir.'; end if;
  foreach x in array array['turno_marcha', 'turno_en_proceso', 'controles_tecnicos', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_colas', 'turno_origen_registros', 'turno_recuperaciones', 'turno_por_regularizar'] loop
    perform pg_temp.respaldar(x);
  end loop;
  -- También quién encendió y apagó los controles que se retiran.
  perform pg_temp.respaldar('controles_produccion', 'clave in (''operacion_turno_v2'', ''op_impide_cierre'', ''op_impide_aprobacion'')');
  perform pg_temp.respaldar('controles_produccion_historial', 'clave in (''operacion_turno_v2'', ''op_impide_cierre'', ''op_impide_aprobacion'')');
end $$;
drop trigger turnos_planta_op_niveles on public.turnos_planta;
drop policy evidencia_turno_subir on storage.objects;
drop policy evidencia_turno_leer on storage.objects;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'op\_turno%' or p.proname like 'op\_relevo%' or p.proname like 'op\_evidencia%' or p.proname like 'op\_control%' or p.proname like 'op\_corte%' or p.proname in ('op_lineas_ahora', 'op_ingrediente_registrar')) loop
    execute format('drop function %s', f);
  end loop;
end $$;
drop table public.turno_por_regularizar, public.turno_recuperaciones, public.turno_origen_registros, public.turno_colas, public.turno_justificaciones, public.turno_relevos, public.turno_evidencias, public.turno_lista_apertura, public.turno_controles, public.controles_tecnicos, public.turno_en_proceso, public.turno_marcha;
delete from public.controles_produccion_historial where clave in ('operacion_turno_v2', 'op_impide_cierre', 'op_impide_aprobacion');
delete from public.controles_produccion where clave in ('operacion_turno_v2', 'op_impide_cierre', 'op_impide_aprobacion');
commit;
