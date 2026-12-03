-- Revierte 20270215000100_calidad_soya_ficha.sql: vuelve a las funciones de 20270122000100_calidad_lotes.sql.
-- Los parámetros de la ficha quedan activos (se pueden quitar en Lotes → Plantillas) y se
-- reactivan los anteriores de la soya. Se pierde la etapa de los informes y la marca de rechazo.
set search_path = public, extensions;
begin;
drop function if exists public.producto_plantilla(uuid);
alter table public.analisis_lote drop column if exists etapa, drop column if exists fuera_rechazo;
alter table public.productos drop column if exists muestreo_tres_etapas;
create or replace function public.registrar_analisis(p_lote uuid, p_tipo text, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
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
  select coalesce(array_agg(x), '{}') into v_archivos from jsonb_array_elements_text(coalesce(p_datos -> 'archivos', '[]'::jsonb)) x;
  if cardinality(v_archivos) = 0 then
    raise exception '%', case when p_tipo = 'laboratorio' then 'Adjunte la foto o el PDF del certificado del laboratorio.'
                              else 'Saque la foto de la muestra.' end;
  end if;
  if cardinality(v_archivos) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if not public.rutas_calidad_validas(p_lote, v_archivos) then raise exception 'Los archivos no corresponden a este lote.'; end if;

  for p in select * from public.parametros_analisis
            where producto_id = l.producto_id and momento = p_tipo and activo order by orden, nombre loop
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

  insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, fecha_muestra, valores, fuera_limite, archivos, nota)
  values (p_lote, p_tipo,
          nullif(btrim(coalesce(p_datos ->> 'laboratorio', '')), ''),
          nullif(btrim(coalesce(p_datos ->> 'numero_informe', '')), ''),
          nullif(p_datos ->> 'fecha_muestra', '')::date,
          v_limpios, v_fuera, v_archivos,
          nullif(btrim(coalesce(p_datos ->> 'nota', '')), ''))
  returning id into v_id;

  if cardinality(v_retiene) > 0 then
    perform public.cambiar_estado_lote(p_lote, 'retenido', 'Fuera de límite: ' || array_to_string(v_retiene, ', '), true);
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
  v_lab public.analisis_lote;
  v_planta public.analisis_lote;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  select * into pr from public.productos where id = l.producto_id;
  select * into v_lab from public.analisis_lote where lote_id = p_lote and tipo = 'laboratorio' order by creado_en desc limit 1;
  select * into v_planta from public.analisis_lote where lote_id = p_lote and tipo = 'planta' order by creado_en desc limit 1;

  requisito := 'Certificado del laboratorio (foto o PDF)'; cumple := v_lab.id is not null; exige_motivo := false; return next;
  if pr.control_rojo_fenol then
    requisito := 'Al menos una prueba de rojo fenol';
    cumple := exists (select 1 from public.pruebas_rojo_fenol where lote_id = p_lote); exige_motivo := false; return next;
    requisito := 'Ninguna prueba «Crudo» sin resolver'; cumple := not public.rojo_fenol_pendiente(p_lote); exige_motivo := false; return next;
  end if;
  if pr.control_fisico then
    requisito := 'Control físico en planta, con foto'; cumple := v_planta.id is not null; exige_motivo := false; return next;
  end if;
  requisito := 'Valores dentro de límite';
  cumple := coalesce(cardinality(v_lab.fuera_limite), 0) = 0 and coalesce(cardinality(v_planta.fuera_limite), 0) = 0;
  exige_motivo := true;
  return next;
end $$;

update public.parametros_analisis pa set activo = true
  from public.productos p where p.id = pa.producto_id and p.producto_base_id is null and lower(btrim(p.nombre)) = 'soya en grano'
   and pa.referencia is distinct from 'Ficha IR-FT-001';
commit;
