-- Reversión de 20270416000200_lugar_frontera.sql: vuelve a buscar solo la frontera con país BO.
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
      (select id from public.ubicaciones where pais = 'BO' and tipo = 'frontera' and nombre ilike '%desaguadero%' order by creado_en limit 1)
  end
$$;
