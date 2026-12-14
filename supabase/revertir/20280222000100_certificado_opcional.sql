-- Reversión de 20280222000100_certificado_opcional: vuelve a exigir el archivo del certificado del laboratorio.
-- Se detiene si ya hay informes del laboratorio guardados sin archivo.
do $$
begin
  if exists (select 1 from public.analisis_lote where tipo = 'laboratorio' and cardinality(archivos) = 0) then
    raise exception 'Hay informes del laboratorio guardados sin archivo: no se puede volver a exigirlo.';
  end if;
end $$;

alter table public.analisis_lote drop constraint if exists analisis_lote_archivos_check;
alter table public.analisis_lote add constraint analisis_lote_archivos_check
  check (cardinality(archivos) <= 10 and (tipo <> 'laboratorio' or cardinality(archivos) >= 1));

create or replace function public.registrar_analisis(p_lote uuid, p_tipo text, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_plantilla uuid;
  v_etapas boolean;
  v_etapa text := nullif(lower(btrim(coalesce(p_datos ->> 'etapa', ''))), '');
  v_valores jsonb := coalesce(p_datos -> 'valores', '{}'::jsonb);
  v_limpios jsonb := '{}'::jsonb;
  v_archivos text[];
  v_fuera text[] := '{}';
  v_retiene text[] := '{}';
  v_faltan text[] := '{}';
  p record;
  v_texto text;
  v_num numeric;
  v_bool boolean;
  v_id uuid;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador registran análisis.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_tipo is null or p_tipo not in ('planta', 'laboratorio') then raise exception 'Tipo de análisis no válido.'; end if;
  v_plantilla := public.producto_plantilla(l.producto_id);
  select muestreo_tres_etapas into v_etapas from public.productos where id = v_plantilla;
  if p_tipo = 'laboratorio' and coalesce(v_etapas, false) then
    if v_etapa is null or v_etapa not in ('inicio', 'medio', 'final') then
      raise exception 'Elija la etapa de la muestra: inicio, medio o final.';
    end if;
  else
    v_etapa := null;
  end if;
  select coalesce(array_agg(x), '{}') into v_archivos from jsonb_array_elements_text(coalesce(p_datos -> 'archivos', '[]'::jsonb)) x;
  -- La foto del control en planta es OPCIONAL (pedido de Ronald, 2026-12-14).
  -- El certificado del laboratorio sigue siendo obligatorio.
  if p_tipo = 'laboratorio' and cardinality(v_archivos) = 0 then
    raise exception 'Adjunte la foto o el PDF del certificado del laboratorio.';
  end if;
  if cardinality(v_archivos) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if cardinality(v_archivos) > 0 and not public.rutas_calidad_validas(p_lote, v_archivos) then
    raise exception 'Los archivos no corresponden a este lote.';
  end if;

  for p in select * from public.parametros_analisis
            where producto_id = v_plantilla and momento = p_tipo and activo order by orden, nombre loop
    v_texto := nullif(btrim(coalesce(v_valores ->> p.id::text, '')), '');
    if v_texto is null then
      if p.obligatorio then v_faltan := v_faltan || p.nombre; end if;
      continue;
    end if;
    if p.tipo = 'numero' then
      begin
        v_num := replace(v_texto, ',', '.')::numeric;
      exception when others then
        raise exception 'El valor de «%» no es un número.', p.nombre;
      end;
      v_limpios := v_limpios || jsonb_build_object(p.id::text, v_num);
      if (p.minimo is not null and v_num < p.minimo) or (p.maximo is not null and v_num > p.maximo) then
        v_fuera := v_fuera || p.nombre;
        if p.retiene then v_retiene := v_retiene || p.nombre; end if;
      end if;
    else
      v_bool := case lower(v_texto) when 'true' then true when 'si' then true when 'sí' then true
                                     when 'false' then false when 'no' then false end;
      if v_bool is null then raise exception 'Responda Sí o No en «%».', p.nombre; end if;
      v_limpios := v_limpios || jsonb_build_object(p.id::text, v_bool);
      if p.aceptado is not null and v_bool <> p.aceptado then
        v_fuera := v_fuera || p.nombre;
        if p.retiene then v_retiene := v_retiene || p.nombre; end if;
      end if;
    end if;
  end loop;
  if cardinality(v_faltan) > 0 then
    raise exception 'Faltan valores obligatorios: %.', array_to_string(v_faltan, ', ');
  end if;

  insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, fecha_muestra, etapa, valores, fuera_limite, fuera_rechazo, archivos, nota)
  values (p_lote, p_tipo,
          nullif(btrim(coalesce(p_datos ->> 'laboratorio', '')), ''),
          nullif(btrim(coalesce(p_datos ->> 'numero_informe', '')), ''),
          nullif(p_datos ->> 'fecha_muestra', '')::date,
          v_etapa, v_limpios, v_fuera, v_retiene, v_archivos,
          nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''))
  returning id into v_id;

  if cardinality(v_retiene) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Fuera de límite (rechazo): ' || array_to_string(v_retiene, ', '), true);
  elsif l.estado = 'en_produccion' then
    perform public.cambiar_estado_lote(p_lote, 'en_analisis',
      case when p_tipo = 'laboratorio' then 'Informe de laboratorio cargado' else 'Control en planta cargado' end, true);
  end if;
  return v_id;
end $$;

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
