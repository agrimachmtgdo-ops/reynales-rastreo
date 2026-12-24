-- Un lote a granel liberado que recibe producción de otro turno vuelve a análisis.
-- Antes: el segundo turno del día sumaba al mismo lote y silo, y lo nuevo figuraba «liberado» sin análisis.
-- No cambia cantidades, movimientos ni lotes existentes: actúa desde la próxima producción que se asiente.
-- Reversión: supabase/revertir/20280525000100_lote_vuelve_a_analisis.sql

-- Producción que entró al lote después de su última liberación hecha por una persona (o, si nunca se liberó, después
-- de su primer informe de laboratorio): kilos vigentes, y hora y día de la ÚLTIMA incorporación efectiva.
-- Incorporación efectiva: un turno que no tenía producto en el lote, o un turno con llenado parcial (abierto) que suma más.
-- Recalcular un turno ya cerrado reemplaza su asiento: es una corrección administrativa y no cuenta.
create function public.lote_agregado_tras_liberar(p_lote uuid, out kg numeric, out desde timestamptz, out dia date)
language sql stable security definer set search_path to 'public' as $$
  with base as (
    select coalesce(
             (select max(c.creado_en) from public.cambios_estado_lote c
               where c.lote_id = l.id and c.estado_nuevo = 'liberado' and not c.automatico and coalesce(c.tipo, 'estado') = 'estado'),
             (select min(a.creado_en) from public.analisis_lote a where a.lote_id = l.id and a.tipo = 'laboratorio'),
             case when l.estado = 'liberado' then l.creado_en end) as en
      from public.lotes_producidos l
     where l.id = p_lote and l.clase = 'terminado' and l.presentacion = 'granel'
  ), eventos as (
    select e.turno_id, e.kg, e.registrado_en, e.anulado_en, coalesce((e.detalle -> 0 ->> 'parcial')::boolean, false) as parcial
      from public.eventos_turno e where e.lote_id = p_lote and e.tipo = 'llenado'
  ), momentos as (
    select m.turno_id, m.registrado_en,
           coalesce(sum(x.kg) filter (where x.registrado_en < m.registrado_en and (x.anulado_en is null or x.anulado_en >= m.registrado_en)), 0) as antes,
           coalesce(bool_or(x.parcial) filter (where x.registrado_en < m.registrado_en and (x.anulado_en is null or x.anulado_en >= m.registrado_en)), false) as parcial_antes,
           coalesce(sum(x.kg) filter (where x.registrado_en <= m.registrado_en and (x.anulado_en is null or x.anulado_en > m.registrado_en)), 0) as despues
      from (select distinct e.turno_id, e.registrado_en from eventos e, base b where e.registrado_en > b.en) m
      join eventos x on x.turno_id = m.turno_id
     group by m.turno_id, m.registrado_en
  ), ultima as (
    select turno_id, max(registrado_en) as en from momentos
     where despues - antes > 0.5 and (antes = 0 or parcial_antes) group by turno_id
  ), por_turno as (
    select u.turno_id, u.en,
           (select coalesce(sum(e.kg), 0) from eventos e where e.turno_id = u.turno_id and e.anulado_en is null) as ahora,
           (select coalesce(sum(e.kg), 0) from eventos e, base b
             where e.turno_id = u.turno_id and e.registrado_en <= b.en and (e.anulado_en is null or e.anulado_en > b.en)) as al_liberar
      from ultima u
  )
  select coalesce(sum(greatest(p.ahora - p.al_liberar, 0)), 0), max(p.en),
         -- Día en que terminó de entrar: el fin del turno si se registró tarde; si no, el día del registro.
         max(least((p.en at time zone 'America/La_Paz')::date,
                   t.fecha + case when t.hora_fin <= t.hora_inicio then 1 else 0 end))
    from por_turno p join public.turnos_planta t on t.id = p.turno_id
   where p.ahora - p.al_liberar > 0.5
$$;

-- Controles que el producto exige y que faltan repetir después de la última incorporación (null: nada pendiente).
create function public.lote_controles_por_repetir(p_lote uuid) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare
  g record;
  pr public.productos;
  v_falta text[] := '{}';
begin
  select * into g from public.lote_agregado_tras_liberar(p_lote);
  if coalesce(g.kg, 0) <= 0 then return null; end if;
  select p.* into pr from public.productos p
   where p.id = public.producto_plantilla((select producto_id from public.lotes_producidos where id = p_lote));
  -- La muestra debe tener fecha y no ser anterior al día en que terminó de entrar lo agregado.
  if (select count(distinct coalesce(a.etapa, '')) from public.analisis_lote a
       where a.lote_id = p_lote and a.tipo = 'laboratorio' and a.creado_en > g.desde and a.fecha_muestra >= g.dia
         and (a.etapa is not null or not pr.muestreo_tres_etapas)) < (case when pr.muestreo_tres_etapas then 3 else 1 end) then
    v_falta := v_falta || (case when pr.muestreo_tres_etapas then 'informes de laboratorio de inicio, medio y final' else 'informe de laboratorio' end
                           || format(' con muestra desde el %s', to_char(g.dia, 'DD/MM/YYYY')));
  end if;
  if pr.control_rojo_fenol and not exists (select 1 from public.pruebas_rojo_fenol f where f.lote_id = p_lote and f.creado_en > g.desde) then
    v_falta := v_falta || 'rojo fenol'::text;
  end if;
  if pr.control_fisico and not exists (select 1 from public.analisis_lote a where a.lote_id = p_lote and a.tipo = 'planta' and a.creado_en > g.desde) then
    v_falta := v_falta || 'control físico en planta'::text;
  end if;
  return nullif(array_to_string(v_falta, ', '), '');
end $$;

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

-- Para liberar hacen falta los controles del producto posteriores a la última producción agregada, con cualquier interruptor de Calidad.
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
  v_repetir text;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if not exists (select 1 from public.lotes_producidos where id = p_lote and clase = 'aditivo' and origen = 'recepcion') then
    return query select * from public.requisitos_liberar_base(p_lote);
    -- Los controles anteriores no cubren la producción que entró después.
    select * into v_agregado from public.lote_agregado_tras_liberar(p_lote);
    if v_agregado.kg > 0 then
      v_repetir := public.lote_controles_por_repetir(p_lote);
      requisito := format('Controles posteriores a la última producción agregada (%s)%s',
                          to_char(v_agregado.desde at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'), coalesce(': falta ' || v_repetir, ''));
      cumple := v_repetir is null; exige_motivo := false; return next;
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

revoke all on function public.lote_agregado_tras_liberar(uuid), public.lote_controles_por_repetir(uuid), public.trg_lote_vuelve_a_analisis() from public, anon, authenticated;
