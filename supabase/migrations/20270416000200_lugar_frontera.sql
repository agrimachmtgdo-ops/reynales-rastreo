-- Corrección M4b (2026-12-04): en producción «Paso fronterizo Desaguadero» está cargado con país PE, así que
-- lugar_precio_habitual('FOB') no lo encontraba (buscaba frontera con país BO) y la comparación FOB y el flete
-- del FCA quedaban sin punto. Ahora toma la frontera de Desaguadero, prefiriendo la del lado boliviano.
-- Reversión: supabase/revertir/20270416000200_lugar_frontera.sql
create or replace function public.lugar_precio_habitual(p_incoterm text)
returns uuid language sql stable security definer
set search_path = public as $$
  select case
    when upper(btrim(coalesce(p_incoterm, ''))) in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP') then
      (select id from public.ubicaciones where pais = 'PE' and nombre ilike 'desaguadero%' order by creado_en limit 1)
    when upper(btrim(coalesce(p_incoterm, ''))) in ('FCA', 'EXW') then
      coalesce((select id from public.ubicaciones where tipo = 'fabrica' and nombre ilike '%yacuiba%' order by creado_en limit 1),
               (select id from public.ubicaciones where tipo = 'fabrica' order by creado_en limit 1))
    else
      (select id from public.ubicaciones where tipo = 'frontera' and nombre ilike '%desaguadero%'
        order by (pais = 'BO') desc, creado_en limit 1)
  end
$$;
