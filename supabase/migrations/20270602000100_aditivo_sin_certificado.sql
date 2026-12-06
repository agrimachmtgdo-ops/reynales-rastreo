-- =============================================================================
-- Aditivos sin certificado (decisión de Ronald, 2026-12-05)
-- Los aditivos (expeller de maní, poroto mungo, poroto rojo, sésamo) entran en cuarentena
-- al recibirlos y se liberan con un clic, sin certificado del laboratorio ni parámetros.
-- Solo cambia requisitos_liberar para lotes de clase «aditivo»; no toca datos.
-- Reversión: supabase/revertir/20270602000100_aditivo_sin_certificado.sql
-- =============================================================================

create or replace function public.requisitos_liberar(p_lote uuid)
returns table (requisito text, cumple boolean, exige_motivo boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  pr public.productos;
  v_plantilla uuid;
  v_etapas integer;
  v_rechazo integer;
  v_evaluacion integer;
  v_hay_rechazo boolean;
  v_clase text;
  c record;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  -- Aditivos (expeller de maní, porotos, sésamo): se liberan sin certificado ni parámetros (decisión 2026-12-05).
  if l.clase = 'aditivo' then
    requisito := 'Aditivo: se libera sin certificado'; cumple := true; exige_motivo := false; return next;
    return;
  end if;
  v_plantilla := public.producto_plantilla(l.producto_id);
  select * into pr from public.productos where id = v_plantilla;

  requisito := 'Certificado del laboratorio (foto o PDF)';
  cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio');
  exige_motivo := false; return next;
  if pr.muestreo_tres_etapas then
    select count(distinct etapa) into v_etapas from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio' and etapa is not null;
    requisito := format('Aflatoxinas: muestras inicio, medio y final (%s de 3)', v_etapas);
    cumple := v_etapas = 3; exige_motivo := false; return next;
  end if;
  if pr.control_rojo_fenol then
    requisito := 'Al menos una prueba de rojo fenol';
    cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;
    requisito := 'Ninguna prueba «Crudo» sin resolver'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
  end if;
  if pr.control_fisico then
    requisito := 'Control físico en planta, con foto';
    cumple := exists (select 1 from public.analisis_lote where lote_id = p_lote and tipo = 'planta'); exige_motivo := false; return next;
  end if;

  -- Análisis que cuentan: el último de planta y el último del laboratorio (por etapa si corresponde).
  select coalesce(sum(cardinality(v.fuera_rechazo)), 0),
         coalesce(sum(cardinality(v.fuera_limite) - cardinality(v.fuera_rechazo)), 0)
    into v_rechazo, v_evaluacion
    from (select distinct on (a.tipo, coalesce(a.etapa, '')) a.tipo, a.etapa, a.fuera_limite, a.fuera_rechazo
            from public.analisis_lote a
           where a.lote_id = p_lote
           order by a.tipo, coalesce(a.etapa, ''), a.creado_en desc) v
   where v.tipo = 'planta' or not pr.muestreo_tres_etapas or v.etapa is not null;
  v_hay_rechazo := exists (select 1 from public.parametros_analisis where producto_id = v_plantilla and activo and retiene);
  if v_hay_rechazo then
    requisito := 'Ningún valor de rechazo fuera de límite'; cumple := v_rechazo = 0; exige_motivo := false; return next;
    requisito := 'Valores de evaluación dentro de límite';
  else
    requisito := 'Valores dentro de límite';
  end if;
  cumple := v_evaluacion = 0;
  exige_motivo := true;
  return next;

  -- Fase 2b: la composición por tamaño corresponde a la clase del lote.
  select clase_tamano into v_clase from public.productos where id = l.producto_id;
  if v_clase is not null then
    select * into c from public.composicion_lote(p_lote);
    if c.c1 is not null then
      requisito := format('Composición por tamaño corresponde a %s', v_clase);
      cumple := v_clase = any (public.clases_tamano(c.c1, c.c2, c.c3));
      exige_motivo := true;
      return next;
    end if;
  end if;
end $$;

notify pgrst, 'reload schema';
