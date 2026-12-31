-- Reversión de 20280903000100_analisis_an08.sql. Copia a «respaldos» lo registrado con el módulo antes de quitarlo.
-- Los lotes, sus estados, los análisis validados, las desviaciones y las versiones del certificado quedan como están: son las tablas de siempre.
-- Los límites aprobados con una ficha nueva siguen rigiendo en la plantilla. Se pierde del sistema (no de la copia): muestras, envíos, informes sin validar, fracciones, notas, emisión del certificado y versiones de ficha.
-- Un lote restringido queda retenido, con su motivo en el historial de estados.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280903000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('ana_fichas');
  perform pg_temp.respaldar('ana_fichas_eventos');
  perform pg_temp.respaldar('ana_fracciones');
  perform pg_temp.respaldar('ana_muestras');
  perform pg_temp.respaldar('ana_envios');
  perform pg_temp.respaldar('ana_informes');
  perform pg_temp.respaldar('ana_resultados');
  perform pg_temp.respaldar('ana_mediciones');
  perform pg_temp.respaldar('ana_dictamenes');
  perform pg_temp.respaldar('ana_certificados');
  perform pg_temp.respaldar('ana_recepciones');
  perform pg_temp.respaldar('ana_notas');
  perform pg_temp.respaldar('ana_instalacion');
  perform pg_temp.respaldar('analisis_lote', 'ana_ficha_id is not null', 'id, ana_ficha_id');
  perform pg_temp.respaldar('pruebas_rojo_fenol', 'ana_ficha_id is not null', 'id, ana_ficha_id');
  perform pg_temp.respaldar('calidad_seleccion', 'ana_ficha_id is not null', 'id, ana_ficha_id');
end $$;

-- Las funciones que se habían ampliado vuelven a su texto anterior.
do $parche$
declare r record; d text;
begin
  for r in select * from (values
    ('calidad__requisitos(uuid)', 'return query select * from public.calidad__requisitos_integridad(p_lote);', 'return query select * from public.calidad__requisitos_integridad(p_lote); return query select * from public.ana__requisitos(p_lote);'),
    ('calidad__requisitos(uuid)', 'requisito := ''Análisis del aditivo (laboratorio o planta)'';', 'return query select * from public.ana__requisitos(p_lote); requisito := ''Análisis del aditivo (laboratorio o planta)'';'),
    ('decidir_lote(uuid, text, text, text)', 'if l.estado = ''liberado'' then raise exception ''El lote ya está liberado.''; end if;', 'if l.estado = ''liberado'' then raise exception ''El lote ya está liberado.''; end if; if l.clase = ''terminado'' and l.estado = ''retenido'' then if not public.autoriza_calidad() then raise exception ''La retención la levanta una persona autorizada para Calidad.'' using errcode = ''42501''; end if; if v_motivo is null or length(v_motivo) < 5 then raise exception ''El lote está retenido: un resultado favorable no lo levanta solo. Escriba el fundamento.''; end if; end if;'),
    ('seguimiento_documentos_publico(text, text)', 'where lp.estado = ''liberado''', 'where lp.estado = ''liberado'' and public.ana__coa_entregable(lp.id)')
  ) x (f, antes, despues) loop
    d := pg_get_functiondef(('public.' || r.f)::regprocedure);
    if position(r.despues in d) = 0 then raise exception 'AN-08: la función % cambió después de esta migración: revise antes de revertir.', r.f; end if;
    execute replace(d, r.despues, r.antes);
  end loop;
end $parche$;
CREATE OR REPLACE FUNCTION public.calidad__evaluacion(p_lote uuid)
 RETURNS TABLE(parametro_id uuid, nombre text, momento text, etapa text, unidad text, minimo numeric, maximo numeric, aceptado boolean, referencia text, obligatorio boolean, retiene boolean, valor jsonb, dictamen text, analisis_id uuid, tomada_en timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with l as (
    select x.id, public.producto_plantilla(x.producto_id) as plantilla from public.lotes_producidos x where x.id = p_lote
  ), a as (
    select a.* from public.analisis_lote a where a.lote_id = p_lote and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)
  ), p as (
    select p.*, e.etapa from l join public.parametros_analisis p on p.producto_id = l.plantilla and p.activo
      join public.productos pr on pr.id = l.plantilla
      cross join lateral unnest(case when pr.muestreo_tres_etapas and p.momento = 'laboratorio' and p.nombre ~* 'aflatoxina' then array['inicio', 'medio', 'final'] else array[null::text] end) e (etapa)
  )
  select p.id, p.nombre, p.momento, p.etapa, p.unidad, p.minimo, p.maximo, p.aceptado, p.referencia, p.obligatorio, p.retiene, v.valor,
         case when v.valor is null then 'sin_dato'
              when (p.tipo = 'numero' and p.minimo is null and p.maximo is null) or (p.tipo = 'si_no' and p.aceptado is null) then case when p.obligatorio and p.clase_tamano is null then 'sin_limite' else 'informativo' end
              when (p.tipo = 'numero' and (v.valor #>> '{}')::numeric between coalesce(p.minimo, '-infinity') and coalesce(p.maximo, 'infinity'))
                or (p.tipo = 'si_no' and (v.valor #>> '{}')::boolean = p.aceptado) then 'conforme'
              when p.retiene then 'rechazo' else 'evaluacion' end,
         v.id, v.en
    from p left join lateral (
      select a.id, coalesce(a.valores -> p.id::text, a.valores -> p.nombre) as valor, coalesce(a.tomada_en, a.fecha_muestra::timestamp at time zone 'America/La_Paz', a.creado_en) as en
        from a where (a.tipo = p.momento or a.valores ? p.id::text) and (p.etapa is null or a.etapa = p.etapa) and coalesce(a.valores -> p.id::text, a.valores -> p.nombre) is not null
       order by a.creado_en desc limit 1) v on true
   order by p.momento desc, p.orden, p.nombre, p.etapa
$function$;

drop trigger ana_parametro_versionado on public.parametros_analisis;
drop trigger ana_parametro_por_ficha on public.parametros_analisis;
drop trigger ana_intervalo_versionado on public.productos;
drop trigger ana_produccion_nueva on public.movimientos_lote;
drop trigger ana_ficha_aplicada on public.analisis_lote;
drop trigger ana_ficha_aplicada on public.pruebas_rojo_fenol;
drop trigger ana_ficha_aplicada on public.calidad_seleccion;
alter table public.analisis_lote drop column ana_ficha_id;
alter table public.pruebas_rojo_fenol drop column ana_ficha_id;
alter table public.calidad_seleccion drop column ana_ficha_id;
do $quitar$
declare r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'ana\_%' loop execute format('drop function %s', r.f); end loop;
end $quitar$;
drop table public.ana_fichas, public.ana_fichas_eventos, public.ana_fracciones, public.ana_muestras, public.ana_envios, public.ana_informes, public.ana_resultados, public.ana_mediciones, public.ana_dictamenes, public.ana_certificados, public.ana_recepciones, public.ana_notas, public.ana_instalacion;
notify pgrst, 'reload schema';
commit;
