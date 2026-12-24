-- Un lote a granel liberado que recibe producción de otro turno vuelve a análisis.
-- Antes: el segundo turno del día sumaba al mismo lote y silo, y lo nuevo figuraba «liberado» sin análisis.
-- No cambia cantidades, movimientos ni lotes existentes: actúa desde la próxima producción que se asiente.
-- Reversión: supabase/revertir/20280525000100_lote_vuelve_a_analisis.sql

-- Kilos que entraron al lote después de su última liberación hecha por una persona, y desde cuándo.
-- Recalcular un turno que ya estaba cerrado al liberar es una corrección, no producto nuevo: no cuenta.
create function public.lote_agregado_tras_liberar(p_lote uuid, out kg numeric, out desde timestamptz)
language sql stable security definer set search_path to 'public' as $$
  with liberacion as (
    select max(c.creado_en) as en
      from public.cambios_estado_lote c join public.lotes_producidos l on l.id = c.lote_id
     where c.lote_id = p_lote and c.estado_nuevo = 'liberado' and not c.automatico and coalesce(c.tipo, 'estado') = 'estado'
       and l.clase = 'terminado' and l.presentacion = 'granel'
  ), por_turno as (
    select e.turno_id,
           coalesce(sum(e.kg) filter (where e.anulado_en is null), 0) as ahora,
           coalesce(sum(e.kg) filter (where e.registrado_en <= b.en and (e.anulado_en is null or e.anulado_en > b.en)), 0) as al_liberar,
           coalesce(bool_or(coalesce((e.detalle -> 0 ->> 'parcial')::boolean, false))
             filter (where e.registrado_en <= b.en and (e.anulado_en is null or e.anulado_en > b.en)), false) as parcial,
           min(e.registrado_en) filter (where e.registrado_en > b.en) as desde
      from public.eventos_turno e cross join liberacion b
     where e.lote_id = p_lote and e.tipo = 'llenado' and b.en is not null
     group by e.turno_id
  )
  select coalesce(sum(t.ahora - t.al_liberar), 0), max(t.desde)
    from por_turno t
   where t.desde is not null and t.ahora - t.al_liberar > 0.5 and (t.al_liberar = 0 or t.parcial)
$$;

-- Al confirmar la operación (el asiento de un turno entra primero y retira después el anterior).
create function public.trg_lote_vuelve_a_analisis() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_kg numeric;
begin
  if not exists (select 1 from public.lotes_producidos where id = new.lote_id and estado = 'liberado') then return null; end if;
  select a.kg into v_kg from public.lote_agregado_tras_liberar(new.lote_id) a;
  if v_kg > 0 then
    perform public.cambiar_estado_lote(new.lote_id, 'en_analisis',
      format('Recibió %s kg de producción después de liberado', replace(to_char(v_kg, 'FM999G999G990'), ',', '.')), true);
  end if;
  return null;
end $$;
create constraint trigger eventos_turno_vuelve_a_analisis after insert on public.eventos_turno
  deferrable initially deferred for each row when (new.tipo = 'llenado' and new.lote_id is not null)
  execute function public.trg_lote_vuelve_a_analisis();

-- Para liberar de nuevo hace falta un análisis posterior a lo agregado.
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
  v_agregado record;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
    return query select * from public.requisitos_liberar_base(p_lote);
    -- Producción agregada después de la última liberación: el análisis anterior no la cubre.
    select * into v_agregado from public.lote_agregado_tras_liberar(p_lote);
    if v_agregado.kg > 0 then
      requisito := 'Análisis posterior a la producción agregada';
      cumple := exists (select 1 from public.analisis_lote a where a.lote_id = p_lote and a.creado_en > v_agregado.desde);
      exige_motivo := false; return next;
    end if;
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

-- Resolver un «Crudo» no devuelve a «liberado» un lote que recibió producción mientras estaba retenido.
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
      perform public.cambiar_estado_lote(p_lote,
        case when v_ultimo.estado_anterior = 'liberado' and (select kg > 0 from public.lote_agregado_tras_liberar(p_lote)) then 'en_analisis'
             else v_ultimo.estado_anterior end, 'Rojo fenol «Adecuado» resuelve el «Crudo»', true);
    end if;
  end if;
  return v_id;
end $function$;

revoke all on function public.lote_agregado_tras_liberar(uuid), public.trg_lote_vuelve_a_analisis() from public, anon, authenticated;
