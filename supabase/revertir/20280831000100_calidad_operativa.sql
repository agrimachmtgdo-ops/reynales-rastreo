-- Reversión de 20280831000100_calidad_operativa.sql. Copia a «respaldos» lo registrado con el módulo antes de quitarlo.
-- Los lotes, sus estados, las pruebas y los análisis quedan; se pierde del sistema (no de la copia) la hora real, la extrusora, las desviaciones, las correcciones y las versiones del certificado.
-- Un camión que esperaba la evaluación de Calidad pasa a decidirse al pesar la salida, como los que entraron sin decisión: revise antes si queda alguno en planta.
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
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280831000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('calidad_seguimientos');
  perform pg_temp.respaldar('calidad_desviaciones');
  perform pg_temp.respaldar('calidad_seleccion');
  perform pg_temp.respaldar('calidad_faltantes');
  perform pg_temp.respaldar('turno_extrusoras');
  perform pg_temp.respaldar('calidad_rojo_fenol_autorizados');
  perform pg_temp.respaldar('calidad_recepciones');
  perform pg_temp.respaldar('recepciones_planta', 'evalua_calidad', 'id, evalua_calidad, decision');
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
    (1, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  end if;$a$,
        $a$    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  elsif p_resultado = 'adecuado' and l.estado = 'retenido' then
    -- Solo deshace una retención automática por rojo fenol, y si no queda otro «Crudo».
    select * into v_ultimo from public.cambios_estado_lote
     where lote_id = p_lote and estado_nuevo = 'retenido' order by creado_en desc limit 1;
    if v_ultimo.automatico and v_ultimo.motivo = 'Rojo fenol «Crudo»' and not public.rojo_fenol_pendiente(p_lote) then
      perform public.cambiar_estado_lote(p_lote,
        case when v_ultimo.estado_anterior = 'liberado' and ((select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) or public.calidad__impedido(p_lote, auth.uid()) is not null) then 'en_analisis'
             else v_ultimo.estado_anterior end, 'Rojo fenol «Adecuado» resuelve el «Crudo»', true);
    end if;
  end if;$a$),
    (2, 'public.registrar_rojo_fenol(uuid, text, text[], text)', $a$  v_id uuid;$a$,
        $a$  v_id uuid;
  v_ultimo record;$a$),
    (3, 'public.rojo_fenol_pendiente(uuid)', $a$     where c.lote_id = p_lote and c.resultado = 'crudo'
       and case when exists (select 1 from public.calidad_desviaciones d where d.prueba_id = c.id)
                then exists (select 1 from public.calidad_desviaciones d where d.prueba_id = c.id and d.cerrada_en is null) or public.calidad__retencion_confirmada(p_lote)
                else not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en) end)$a$,
        $a$     where c.lote_id = p_lote and c.resultado = 'crudo'
       and not exists (select 1 from public.pruebas_rojo_fenol a
                        where a.lote_id = p_lote and a.resultado = 'adecuado' and a.creado_en > c.creado_en))$a$),
    (4, 'public.calidad__requisitos(uuid)', $a$    -- «Informe del laboratorio» queda dentro de «Informe externo con resultados y respaldo», que pide más.
    return query select * from public.calidad__requisitos_base(p_lote) b where b.requisito <> 'Informe del laboratorio';
    return query select * from public.calidad__requisitos_integridad(p_lote);
    if public.control_activo('calidad_operativa') then return query select * from public.calidad__requisitos_operativa(p_lote); end if;
$a$,
        $a$    return query select * from public.calidad__requisitos_base(p_lote);
$a$),
    (5, 'public.calidad__requisitos_base(uuid)', $a$  requisito := case when public.calidad__exige_externo(p_lote) then 'Informe del laboratorio' else 'Informe externo: la plantilla autorizada no lo exige' end;
  cumple := not public.calidad__exige_externo(p_lote) or exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');$a$,
        $a$  requisito := 'Informe del laboratorio';
  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');$a$),
    (6, 'public.lote_controles_por_repetir(uuid)', $a$  if public.calidad__exige_externo(p_lote) and (select count(distinct coalesce(a.etapa, ''))$a$,
        $a$  if (select count(distinct coalesce(a.etapa, ''))$a$),
    (7, 'public.decidir_lote(uuid, text, text, text)', $a$    if l.clase = 'terminado' and not public.autoriza_calidad() and (public.control_activo('calidad_operativa') or (l.estado = 'retenido' and exists (
         select 1 from public.calidad_desviaciones d left join public.pruebas_rojo_fenol p on p.id = d.prueba_id left join public.calidad_seleccion s on s.id = d.seleccion_id where coalesce(p.lote_id, s.lote_id) = l.id))) then
      raise exception 'La liberación la da una persona autorizada para Calidad. Retener sí puede.' using errcode = '42501';
    end if;
    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$,
        $a$    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad()$a$),
    (8, 'public.decidir_lote(uuid, text, text, text)', $a$
      v_nave := nullif(btrim(coalesce(l.nave, '')), '');
      if v_nave is null then raise exception 'Falta la nave del lote: la registra Almacenes. El lote sigue sin liberar.'; end if;$a$,
        $a$
      v_nave := coalesce(v_nave, nullif(btrim(coalesce(l.nave, '')), ''));
      if v_nave is null then
        raise exception 'Indique en qué nave queda el lote: sin nave no se puede liberar.';
      end if;
      if length(v_nave) > 40 then raise exception 'El nombre de la nave admite hasta 40 caracteres.'; end if;
      if v_nave is distinct from l.nave then
        update public.lotes_producidos set nave = v_nave where id = p_lote;
      end if;$a$),
    (9, 'public.sacos_sin_reparos(uuid)', $a$     and not public.rojo_fenol_pendiente(p_lote)
     and not exists (select 1 from public.calidad__requisitos(p_lote) where not cumple)$a$,
        $a$     and not public.rojo_fenol_pendiente(p_lote)$a$),
    (10, 'public.cambiar_estado_lote(uuid, text, text, boolean)', $a$  if p_nuevo = 'liberado' and exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'terminado')
     and exists (select 1 from public.calidad__requisitos(p_lote) where not cumple and not exige_motivo) then
    raise exception 'El lote no se libera: falta %.', (select string_agg(requisito, '; ') from public.calidad__requisitos(p_lote) where not cumple and not exige_motivo);
  end if;
  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)$a$,
        $a$  insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico)$a$),
    (11, 'public.registrar_analisis(uuid, text, jsonb)', $a$    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;
  if l.clase = 'terminado' and v_limpios = '{}' then raise exception 'No hay resultados que guardar: escriba al menos uno.'; end if;$a$,
        $a$    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;$a$),
    (12, 'public.registrar_analisis(uuid, text, jsonb)', $a$  elsif l.estado = 'liberado' and cardinality(v_fuera) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis', left('Su evaluación cambió, fuera de límite: ' || array_to_string(v_fuera, ', '), 300), true);
  elsif l.estado = 'en_produccion' then$a$,
        $a$  elsif l.estado = 'en_produccion' then$a$),
    (13, 'public.seguimiento_documentos_publico(text, text)', $a$from public.analisis_lote al where al.lote_id = lp.id and not al.parcial and not exists (select 1 from public.analisis_lote co where co.corrige_id = al.id)), '[]'::jsonb),$a$,
        $a$from public.analisis_lote al where al.lote_id = lp.id), '[]'::jsonb),$a$),
    (14, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  v_problemas jsonb;
  v_pendiente boolean := coalesce(nullif(p_datos ->> 'evalua_calidad', '')::boolean, false);
begin$a$,
        $a$  v_problemas jsonb;
begin$a$),
    (15, 'public.registrar_entrada_recepcion_base(jsonb)', $a$    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
    if v_pendiente then raise exception 'Un aditivo no espera la evaluación de Calidad en la entrada: entra en cuarentena.'; end if;
  elsif v_pendiente then
    if v_pesaje <> 'camion' then raise exception 'En báscula de plataforma la muestra y la decisión se registran en la misma entrega.'; end if;
    v_decision := null; v_olor := null; v_insectos := null;
  elsif v_decision is null then$a$,
        $a$    v_decision := null;  -- un aditivo se rechaza desde su lote en cuarentena, después de analizarlo
  elsif v_decision is null then$a$),
    (16, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  v_muestra := case when v_pendiente then '{"calidad": {}}'::jsonb else public.muestra_recepcion(v_producto, p_datos) end;$a$,
        $a$  v_muestra := public.muestra_recepcion(v_producto, p_datos);$a$),
    (17, 'public.registrar_entrada_recepcion_base(jsonb)', $a$            where cr.producto_id = v_producto and cr.obligatorio and cr.rubro not in ('humedad', 'impurezas') and not v_pendiente loop$a$,
        $a$            where cr.producto_id = v_producto and cr.obligatorio and cr.rubro not in ('humedad', 'impurezas') loop$a$),
    (18, 'public.registrar_entrada_recepcion_base(jsonb)', $a$  returning id into v_id;
  if v_pendiente then update public.recepciones_planta set evalua_calidad = true where id = v_id; end if;
  if v_decision is not null then$a$,
        $a$  returning id into v_id;
  if v_decision is not null then$a$),
    (19, 'public.registrar_salida_recepcion_base(uuid, jsonb)', $a$  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;
  if r.evalua_calidad and r.decision is null then raise exception 'Falta la evaluación de Calidad: este camión todavía no puede descargar ni salir.'; end if;$a$,
        $a$  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;$a$)
  ) x (n, funcion, antes, despues) order by n desc loop
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), ''); r.antes := replace(r.antes, chr(13), ''); r.despues := replace(r.despues, chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'Reversión detenida: no se encontró una sola vez el texto % por cambiar en %.', r.n, r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;
drop trigger pruebas_rojo_fenol_desviacion on public.pruebas_rojo_fenol;
drop trigger cambios_estado_lote_coa_version on public.cambios_estado_lote;
drop trigger turnos_planta_faltantes on public.turnos_planta;
drop function public.coa_registrar_consulta(uuid, text), public.calidad_evaluar_recepcion(uuid, jsonb), public.calidad_lote_ficha(uuid), public.calidad_dictaminar(uuid, text, text, text), public.calidad_evaluar_lote(uuid, jsonb),
  public.calidad_revisar_faltantes(uuid, text), public.calidad_proceso_estado(), public.calidad_cerrar_desviacion(uuid, text, text), public.calidad_seguir_desviacion(uuid, jsonb), public.calidad_vincular_muestras(uuid, uuid[]), public.calidad_registrar_proceso(jsonb);
drop function public.turno_extrusoras_ver(uuid), public.turno_extrusora_registrar(uuid, jsonb), public.calidad_rojo_fenol_autorizados_lista(), public.calidad_autorizar_rojo_fenol(uuid, boolean, text);
drop table public.turno_extrusoras, public.calidad_rojo_fenol_autorizados, public.calidad_faltantes, public.calidad_seguimientos, public.calidad_desviaciones, public.calidad_seleccion, public.calidad_recepciones, public.coa_versiones, public.coa_consultas;
drop function public.calidad_responsables();
drop function public.calidad__coa_version(), public.calidad__abrir_desviacion(), public.calidad__requisitos_operativa(uuid), public.calidad__requisitos_integridad(uuid), public.calidad__falta_contramuestra(uuid), public.calidad__turno_cerrado(),
  public.calidad__faltantes_lote(uuid), public.calidad__anotar_faltantes(uuid, boolean), public.calidad__faltantes_turno(uuid), public.calidad__minutos_marcha(tstzmultirange, timestamptz, timestamptz), public.calidad__marcha(uuid, uuid),
  public.calidad__intervalo(), public.calidad__rojo_en_turno(uuid), public.turno__extrusora(uuid, uuid), public.calidad__extrusoras(uuid), public.calidad__retencion_confirmada(uuid), public.calidad__desviaciones_abiertas(uuid), public.calidad__exige_externo(uuid), public.calidad__exige_planta(uuid),
  public.calidad__evaluacion(uuid), public.calidad__version_lote(uuid), public.calidad__turnos_lote(uuid), public.calidad__horario_turno(uuid), public.calidad__tardio(timestamptz, text);
alter table public.recepciones_planta drop column evalua_calidad;
-- La humedad vuelve a «laboratorio» solo en los parámetros que movió la migración y que nadie cambió después.
update public.parametros_analisis p set momento = 'laboratorio' from respaldos.calidad_humedad_en_planta m
 where m.parametro_id = p.id and p.momento = 'planta' and not exists (select 1 from public.parametros_analisis o where o.producto_id = p.producto_id and o.momento = 'laboratorio' and lower(btrim(o.nombre)) = lower(btrim(p.nombre)));
delete from respaldos.calidad_humedad_en_planta;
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
