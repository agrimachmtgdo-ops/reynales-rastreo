-- Lotes · análisis de calidad: fotos OPCIONALES (pedido de Ronald, 2026-12-14).
--
-- Antes:
--   * registrar_rojo_fenol exigía al menos 1 foto de la placa («Saque la foto de la placa.»).
--   * registrar_analisis (control en planta) exigía al menos 1 foto de la muestra.
-- Ahora ambas fotos son opcionales: se puede guardar la prueba o el control sin foto.
-- Si se suben fotos, se siguen validando (máximo y carpeta del lote).
-- El certificado del LABORATORIO (foto o PDF) sigue siendo obligatorio y sigue siendo requisito para liberar.
-- El resto de ambas funciones queda igual que en 20270122000100_calidad_lotes y 20270215000100_calidad_soya_ficha.
-- Reversión: supabase/revertir/20280221000100_analisis_fotos_opcionales.sql

-- Restricciones de las tablas: permitir 0 fotos (rojo fenol y control en planta).
alter table public.pruebas_rojo_fenol drop constraint if exists pruebas_rojo_fenol_fotos_check;
alter table public.pruebas_rojo_fenol add constraint pruebas_rojo_fenol_fotos_check
  check (cardinality(fotos) <= 4);
alter table public.analisis_lote drop constraint if exists analisis_lote_archivos_check;
alter table public.analisis_lote add constraint analisis_lote_archivos_check
  check (cardinality(archivos) <= 10 and (tipo <> 'laboratorio' or cardinality(archivos) >= 1));

create or replace function public.registrar_rojo_fenol(p_lote uuid, p_resultado text, p_fotos text[], p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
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
end $$;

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
