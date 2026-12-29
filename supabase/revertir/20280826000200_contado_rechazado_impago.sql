-- Reversión de 20280826000200_contado_rechazado_impago.sql. Copia a «respaldos» las autorizaciones, sus usos y desde cuándo regía.
-- Las cargas y salidas hechas quedan como están; vuelve a cargarse una venta al contado aunque su cobro se haya rechazado.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280826000200 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('contado_autorizacion_usos');
  perform pg_temp.respaldar('contado_autorizaciones');
  perform pg_temp.respaldar('configuracion', $f$clave = 'contado_rechazo_desde'$f$);
end $$;
drop trigger vl_notas_contado_impago on public.vl_notas;
drop trigger cargas_lote_contado_impago on public.cargas_lote;
drop trigger asignaciones_contado_impago on public.asignaciones;
drop function public.contado_rechazados(), public.contado_autorizar(text, uuid, text, text), public.contado__trg_nota(), public.contado__trg_camion(),
  public.contado__exigir(uuid, uuid, text, uuid), public.contado__impago(uuid, uuid), public.contado__repuesto(uuid), public.contado__venta(uuid), public.contado__autoriza();
drop table public.contado_autorizacion_usos, public.contado_autorizaciones;
delete from public.configuracion where clave = 'contado_rechazo_desde';
notify pgrst, 'reload schema';
commit;
