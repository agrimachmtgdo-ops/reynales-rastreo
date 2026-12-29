-- Revierte 20280813000200_operacion_turno.sql. Guarda en «respaldos» todo lo registrado. No mueve existencias.
-- Apague antes los controles «op_impide_aprobacion», «op_impide_cierre» y «operacion_turno_v2». Las fotografías ya subidas quedan en el almacén de archivos, sin acceso.
do $$
declare x text;
begin
  if to_regprocedure('public.turno_cancelado_operacion()') is not null then raise exception 'Revierta antes 20280813000300: cancelar un turno lee estas tablas.'; end if;
  if public.control_activo('operacion_turno_v2') or public.control_activo('op_impide_cierre') or public.control_activo('op_impide_aprobacion') then raise exception 'La operación de turno está encendida: apáguela antes de revertir.'; end if;
  if exists (select 1 from public.turno_por_regularizar where decision is null) then raise exception 'Hay registros anteriores a un corte sin regularizar: decídalos antes de revertir.'; end if;
  create schema if not exists respaldos;
  foreach x in array array['turno_marcha', 'turno_en_proceso', 'controles_tecnicos', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_colas', 'turno_origen_registros', 'turno_recuperaciones', 'turno_por_regularizar'] loop
    execute format('create table if not exists respaldos.operacion_turno_%s as select *, now() as respaldado_en from public.%I with no data', x, x);
    execute format('insert into respaldos.operacion_turno_%s select *, now() from public.%I', x, x);
    execute format('alter table respaldos.operacion_turno_%s enable row level security', x);
  end loop;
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
