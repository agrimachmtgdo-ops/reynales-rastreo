-- Vuelve atrás la migración 20280525000100. Los estados e historial de los lotes se conservan.
CREATE OR REPLACE FUNCTION public.requisitos_liberar(p_lote uuid)
 RETURNS TABLE(requisito text, cumple boolean, exige_motivo boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_rechazo integer;
  v_evaluacion integer;
  v_analisis integer;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
    return query select * from public.requisitos_liberar_base(p_lote);
    return;
  end if;
  -- Vale un análisis con algo escrito o adjunto: valores, archivo, número de informe o nota.
  select count(*), coalesce(sum(cardinality(v.fuera_rechazo)), 0), coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_analisis, v_rechazo, v_evaluacion
    from (select distinct on (a.tipo) a.fuera_limite, a.fuera_rechazo from public.analisis_lote a
           where a.lote_id = p_lote
             and (a.valores <> '{}'::jsonb or cardinality(a.archivos) > 0 or a.numero_informe is not null or length(btrim(coalesce(a.nota, ''))) >= 5)
           order by a.tipo, a.creado_en desc) v;
  requisito := 'Análisis del aditivo (laboratorio o planta)'; cumple := v_analisis > 0; exige_motivo := false; return next;
  if v_analisis > 0 then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores dentro de límite'; cumple := v_evaluacion = 0; exige_motivo := true; return next;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.registrar_rojo_fenol(p_lote uuid, p_resultado text, p_fotos text[], p_nota text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lotes_producidos;
  v_control boolean;
  v_id uuid;
  v_ultimo record;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador registran pruebas.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select control_rojo_fenol into v_control from public.productos where id = l.producto_id;
  if not v_control then
    raise exception 'Este producto no lleva rojo fenol. Actívelo en Catálogos → Productos si corresponde.';
  end if;
  if p_resultado is null or p_resultado not in ('adecuado', 'revisar', 'crudo') then
    raise exception 'Elija el resultado: Adecuado, Revisar o Crudo.';
  end if;
  -- La foto de la placa es OPCIONAL (pedido de Ronald, 2026-12-14). Si se suben, se validan.
  p_fotos := coalesce(p_fotos, '{}');
  if cardinality(p_fotos) > 4 then raise exception 'Máximo 4 fotos por prueba.'; end if;
  if cardinality(p_fotos) > 0 and not public.rutas_calidad_validas(p_lote, p_fotos) then
    raise exception 'Las fotos no corresponden a este lote.';
  end if;

  insert into public.pruebas_rojo_fenol (lote_id, resultado, fotos, nota)
  values (p_lote, p_resultado, p_fotos, nullif(btrim(coalesce(p_nota, '')), ''))
  returning id into v_id;

  if p_resultado = 'crudo' then
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Rojo fenol «Crudo»', true);
  elsif p_resultado = 'adecuado' and l.estado = 'retenido' then
    -- Solo deshace una retención automática por rojo fenol, y si no queda otro «Crudo».
    select * into v_ultimo from public.cambios_estado_lote
     where lote_id = p_lote and estado_nuevo = 'retenido' order by creado_en desc limit 1;
    if v_ultimo.automatico and v_ultimo.motivo = 'Rojo fenol «Crudo»' and not public.rojo_fenol_pendiente(p_lote) then
      perform public.cambiar_estado_lote(p_lote, v_ultimo.estado_anterior, 'Rojo fenol «Adecuado» resuelve el «Crudo»', true);
    end if;
  end if;
  return v_id;
end $function$;

drop trigger eventos_turno_vuelve_a_analisis on public.eventos_turno;
drop function public.trg_lote_vuelve_a_analisis();
drop function public.lote_controles_por_repetir(uuid);
drop function public.lote_agregado_tras_liberar(uuid);
