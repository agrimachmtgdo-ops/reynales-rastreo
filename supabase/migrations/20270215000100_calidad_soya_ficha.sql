-- =============================================================================
-- Ficha técnica de la soya · Fase 1: calidad de lotes según la ficha IR-FT-001 v2
-- (diseño «Plantilla de análisis - v3» y «Ficha del lote - v3», aprobados por Ronald el 2026-12-03)
--
--  * Una sola plantilla por familia: las variantes (Soya en grano C-1, C-2, C-3 y mezclas)
--    se analizan con la plantilla de su producto base («Soya en grano»). producto_plantilla().
--  * Plantilla de la soya con los límites de la ficha: 12 parámetros en planta y 6 en laboratorio.
--    «Rechazo» (retiene) deja el lote retenido y no deja liberarlo; «Evaluación» solo avisa
--    y pide el motivo al liberar. Los parámetros anteriores quedan inactivos (los análisis
--    ya guardados los siguen mostrando).
--  * Aflatoxinas con muestreo en 3 etapas (inicio, medio, final): productos.muestreo_tres_etapas
--    y analisis_lote.etapa. Liberar exige las 3 muestras.
--  * analisis_lote.fuera_rechazo: parámetros de rechazo fuera de límite (aparte de los de evaluación).
--
-- No borra datos. Reversión: supabase/revertir/20270215000100_calidad_soya_ficha.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.productos add column muestreo_tres_etapas boolean not null default false;
comment on column public.productos.muestreo_tres_etapas is
  'El laboratorio analiza 3 muestras por lote (inicio, medio y final); liberar exige las 3.';

alter table public.analisis_lote
  add column etapa text check (etapa is null or etapa in ('inicio', 'medio', 'final')),
  add column fuera_rechazo text[] not null default '{}';
comment on column public.analisis_lote.etapa is 'Etapa de la muestra del laboratorio: inicio, medio o final del lote.';
comment on column public.analisis_lote.fuera_rechazo is 'Parámetros de rechazo (retienen) fuera de límite; el resto de fuera_limite es de evaluación.';

-- ---------------------------------------------------------------------------
-- Plantilla del producto: la del producto base si es una variante
-- ---------------------------------------------------------------------------
create or replace function public.producto_plantilla(p_producto uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select coalesce(producto_base_id, id) from public.productos where id = p_producto
$$;
revoke execute on function public.producto_plantilla(uuid) from public, anon;
grant execute on function public.producto_plantilla(uuid) to authenticated;

-- Análisis ya guardados: separar los de rechazo.
update public.analisis_lote a set fuera_rechazo = coalesce((
  select array_agg(x) from unnest(a.fuera_limite) x
   where exists (select 1 from public.parametros_analisis pa join public.lotes_producidos l on l.id = a.lote_id
                  where pa.producto_id = public.producto_plantilla(l.producto_id) and pa.nombre = x and pa.retiene)), '{}')
 where cardinality(a.fuera_limite) > 0;

-- ---------------------------------------------------------------------------
-- Control en planta o informe de laboratorio
-- p_datos: {laboratorio?, numero_informe?, fecha_muestra?, etapa?, valores: {id: valor}, archivos: [...], nota?}
-- ---------------------------------------------------------------------------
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
  if cardinality(v_archivos) = 0 then
    raise exception '%', case when p_tipo = 'laboratorio' then 'Adjunte la foto o el PDF del certificado del laboratorio.'
                              else 'Saque la foto de la muestra.' end;
  end if;
  if cardinality(v_archivos) > 10 then raise exception 'Máximo 10 archivos.'; end if;
  if not public.rutas_calidad_validas(p_lote, v_archivos) then raise exception 'Los archivos no corresponden a este lote.'; end if;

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

-- ---------------------------------------------------------------------------
-- Requisitos para liberar. Vale el último control en planta y el último informe del
-- laboratorio (por etapa si el producto lleva 3 muestras).
--  * Rechazo fuera de límite: no se puede liberar (hay que repetir el análisis).
--  * Evaluación fuera de límite: se libera escribiendo el motivo.
-- ---------------------------------------------------------------------------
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
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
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
end $$;

-- ---------------------------------------------------------------------------
-- Plantilla de la soya en grano según la ficha IR-FT-001 v2
-- ---------------------------------------------------------------------------
do $$
declare
  v_soya uuid;
begin
  select id into v_soya from public.productos
   where producto_base_id is null and lower(btrim(nombre)) in ('soya en grano', 'soja en grano') limit 1;
  if v_soya is null then
    raise notice 'No hay producto base «Soya en grano»: no se cambia la plantilla.';
    return;
  end if;

  update public.productos set muestreo_tres_etapas = true where id = v_soya;

  -- Parámetros propios de las variantes (C-1, C-2, C-3): ya no se usan.
  update public.parametros_analisis pa set activo = false
    from public.productos p
   where p.id = pa.producto_id and p.producto_base_id = v_soya and pa.activo;

  insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, aceptado, referencia, obligatorio, retiene, orden, activo)
  select v_soya, x.momento, x.nombre, x.unidad, x.tipo, x.minimo, x.maximo, x.aceptado, 'Ficha IR-FT-001', x.obligatorio, x.retiene, x.orden, true
    from (values
      ('planta', 'Humedad', '%', 'numero', 9::numeric, 13::numeric, null::boolean, true, true, 10),
      ('planta', 'Impurezas', '%', 'numero', null, 1, null, true, true, 20),
      ('planta', 'Granos dañados', '%', 'numero', null, 2, null, true, true, 30),
      ('planta', 'Granos partidos', '%', 'numero', null, 10, null, true, true, 40),
      ('planta', 'Granos inmaduros', '%', 'numero', null, 3, null, true, true, 50),
      ('planta', 'Granos bicolor', '%', 'numero', null, 2, null, true, true, 60),
      ('planta', 'Chamico', 'sem./100 g', 'numero', null, 2, null, true, true, 70),
      ('planta', 'Insectos vivos de almacén', null, 'si_no', null, null, false, true, true, 80),
      ('planta', 'Plagas de campo (Anticarsia, chinches)', null, 'si_no', null, null, false, true, true, 90),
      ('planta', 'Rastros de roedores', null, 'si_no', null, null, false, true, true, 100),
      ('planta', 'Color, olor y aspecto normales', null, 'si_no', null, null, true, true, true, 110),
      ('planta', 'Piedras o metales', null, 'si_no', null, null, false, true, true, 120),
      ('laboratorio', 'Proteína (base húmeda)', '%', 'numero', 36, null, null, false, true, 10),
      ('laboratorio', 'Grasa', '%', 'numero', 16, null, null, false, false, 20),
      ('laboratorio', 'Cenizas', '%', 'numero', null, 7, null, false, false, 30),
      ('laboratorio', 'Aflatoxina B1', 'ppb', 'numero', null, 8, null, true, true, 40),
      ('laboratorio', 'Aflatoxinas totales', 'ppb', 'numero', null, 15, null, true, true, 50),
      ('laboratorio', 'Plaguicidas, metales y contaminantes dentro de Codex (anual)', null, 'si_no', null, null, true, false, false, 60)
    ) as x(momento, nombre, unidad, tipo, minimo, maximo, aceptado, obligatorio, retiene, orden)
  on conflict (producto_id, momento, lower(btrim(nombre))) do update set
    unidad = excluded.unidad, tipo = excluded.tipo, minimo = excluded.minimo, maximo = excluded.maximo,
    aceptado = excluded.aceptado, referencia = excluded.referencia, obligatorio = excluded.obligatorio,
    retiene = excluded.retiene, orden = excluded.orden, activo = true;

  -- Lo que la ficha no pide queda inactivo (dañados por calor, semillas tóxicas por kg, OGM, etc.).
  update public.parametros_analisis set activo = false
   where producto_id = v_soya and activo
     and (momento, lower(btrim(nombre))) not in (
       ('planta', 'humedad'), ('planta', 'impurezas'), ('planta', 'granos dañados'), ('planta', 'granos partidos'),
       ('planta', 'granos inmaduros'), ('planta', 'granos bicolor'), ('planta', 'chamico'),
       ('planta', 'insectos vivos de almacén'), ('planta', 'plagas de campo (anticarsia, chinches)'),
       ('planta', 'rastros de roedores'), ('planta', 'color, olor y aspecto normales'), ('planta', 'piedras o metales'),
       ('laboratorio', 'proteína (base húmeda)'), ('laboratorio', 'grasa'), ('laboratorio', 'cenizas'),
       ('laboratorio', 'aflatoxina b1'), ('laboratorio', 'aflatoxinas totales'),
       ('laboratorio', 'plaguicidas, metales y contaminantes dentro de codex (anual)'));
end $$;
