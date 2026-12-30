-- Reversión de 20280830000100_calidad_operativa.sql. Copia a «respaldos» lo registrado con el módulo antes de quitarlo.
-- Los lotes, sus estados, las pruebas y los análisis quedan; se pierde del sistema (no de la copia) la hora real, la extrusora, las desviaciones, las correcciones y las versiones del certificado.
-- Las pruebas que nunca llegaron a tener lote salen de la tabla y quedan solo en la copia. Un avance parcial pasa a leerse como un análisis cualquiera: revise antes si queda alguno.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280830000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('calidad_seguimientos');
  perform pg_temp.respaldar('calidad_desviaciones');
  perform pg_temp.respaldar('calidad_seleccion');
  perform pg_temp.respaldar('calidad_recepciones');
  perform pg_temp.respaldar('coa_versiones');
  perform pg_temp.respaldar('coa_consultas');
  perform pg_temp.respaldar('pruebas_rojo_fenol');
  perform pg_temp.respaldar('analisis_lote');
  perform pg_temp.respaldar('controles_produccion', $f$clave = 'calidad_operativa'$f$);
  perform pg_temp.respaldar('controles_produccion_historial', $f$clave = 'calidad_operativa'$f$);
end $$;
do $parche$
declare r record; v text;
begin
  for r in select * from (values
    (1, 'public.registrar_rojo_fenol(uuid, text, text[], text)',
$a$elsif p_resultado = 'adecuado' and l.estado = 'retenido' and not public.control_activo('calidad_operativa') then$a$,
$a$elsif p_resultado = 'adecuado' and l.estado = 'retenido' then$a$),
    (2, 'public.rojo_fenol_pendiente(uuid)',
$a$     where c.lote_id = p_lote and c.resultado = 'crudo' and not exists (select 1 from public.pruebas_rojo_fenol n where n.corrige_id = c.id)
       and not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and coalesce(a.tomada_en, a.creado_en) > coalesce(c.tomada_en, c.creado_en)
                          and (a.equipo_id = c.equipo_id or a.equipo_id is null or c.equipo_id is null)
                          and not exists (select 1 from public.pruebas_rojo_fenol n where n.corrige_id = a.id)))$a$,
$a$     where c.lote_id = p_lote and c.resultado = 'crudo'
       and not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en))$a$),
    (3, 'public.calidad__requisitos(uuid)',
$a$    return query select * from public.calidad__requisitos_base(p_lote);
    if exists (select 1 from public.analisis_lote a where a.lote_id = p_lote and a.parcial and not exists (select 1 from public.analisis_lote c where c.corrige_id = a.id)) then
      requisito := 'Evaluación completa: hay un avance parcial sin terminar'; cumple := false; exige_motivo := false; return next;
    end if;
    if public.control_activo('calidad_operativa') then return query select * from public.calidad__requisitos_operativa(p_lote); end if;
$a$,
$a$    return query select * from public.calidad__requisitos_base(p_lote);
$a$),
    (4, 'public.calidad__requisitos_base(uuid)',
$a$  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio') or (public.control_activo('calidad_operativa') and not public.calidad__exige_externo(p_lote));$a$,
$a$  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');$a$),
    (5, 'public.lote_controles_por_repetir(uuid)',
$a$  if (not public.control_activo('calidad_operativa') or public.calidad__exige_externo(p_lote)) and (select count(distinct coalesce(a.etapa, ''))$a$,
$a$  if (select count(distinct coalesce(a.etapa, ''))$a$),
    (6, 'public.decidir_lote(uuid, text, text, text)',
$a$    if l.clase = 'terminado' and public.control_activo('calidad_operativa') and not public.autoriza_calidad() then raise exception 'La liberación la da una persona autorizada para Calidad. Retener sí puede.' using errcode = '42501'; end if;
    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$,
$a$    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$),
    (7, 'public.sacos_sin_reparos(uuid)',
$a$     and not public.rojo_fenol_pendiente(p_lote)
     and not (public.control_activo('calidad_operativa') and public.calidad__desviaciones_abiertas(p_lote) > 0)$a$,
$a$     and not public.rojo_fenol_pendiente(p_lote)$a$),
    (8, 'public.seguimiento_documentos_publico(text, text)',
$a$from public.analisis_lote al where al.lote_id = lp.id and not al.parcial and not exists (select 1 from public.analisis_lote co where co.corrige_id = al.id)), '[]'::jsonb),$a$,
$a$from public.analisis_lote al where al.lote_id = lp.id), '[]'::jsonb),$a$)
  ) x (n, funcion, antes, despues) order by n desc loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión detenida: no se encontró una sola vez el texto % por cambiar en %.', r.n, r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop trigger pruebas_rojo_fenol_desviacion on public.pruebas_rojo_fenol;
drop trigger cambios_estado_lote_coa_version on public.cambios_estado_lote;
drop function public.coa_registrar_consulta(uuid, text), public.calidad_evaluar_recepcion(uuid, jsonb), public.calidad_lote_ficha(uuid), public.calidad_dictaminar(uuid, text, text, text), public.calidad_evaluar_lote(uuid, jsonb),
  public.calidad_proceso_estado(), public.calidad_cerrar_desviacion(uuid, text, text), public.calidad_seguir_desviacion(uuid, jsonb), public.calidad_vincular_muestras(uuid, uuid[]), public.calidad_registrar_proceso(jsonb);
drop table public.calidad_seguimientos, public.calidad_desviaciones, public.calidad_seleccion, public.calidad_recepciones, public.coa_versiones, public.coa_consultas;
drop function public.calidad_responsables();
drop function public.calidad__coa_version(), public.calidad__abrir_desviacion(), public.calidad__requisitos_operativa(uuid), public.calidad__desviaciones_abiertas(uuid), public.calidad__exige_externo(uuid),
  public.calidad__evaluacion(uuid), public.calidad__version_lote(uuid), public.calidad__turnos_lote(uuid), public.calidad__horario_turno(uuid), public.calidad__tardio(timestamptz, text);
alter table public.pruebas_rojo_fenol drop constraint pruebas_rojo_fenol_vinculo, drop constraint pruebas_rojo_fenol_correccion;
update public.pruebas_rojo_fenol set corrige_id = null, correccion_motivo = null where corrige_id is not null;
delete from public.pruebas_rojo_fenol where lote_id is null;
alter table public.pruebas_rojo_fenol alter column lote_id set not null,
  drop column uid, drop column turno_id, drop column equipo_id, drop column tomada_en, drop column tardio_motivo, drop column temperatura_c, drop column humedad_pct, drop column aspecto, drop column corrige_id, drop column correccion_motivo;
alter table public.analisis_lote drop constraint analisis_lote_correccion,
  drop column uid, drop column tomada_en, drop column tardio_motivo, drop column parcial, drop column cubre_lote, drop column cobertura_nota, drop column version_lote, drop column kg_cubiertos, drop column limites,
  drop column corrige_id, drop column correccion_motivo;
delete from public.controles_produccion_historial where clave = 'calidad_operativa';
delete from public.controles_produccion where clave = 'calidad_operativa';
notify pgrst, 'reload schema';
commit;
