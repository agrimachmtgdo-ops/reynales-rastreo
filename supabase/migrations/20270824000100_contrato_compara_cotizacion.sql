-- E12 · emitir_contrato compara el contenido con la cotización antes de congelarlo (revisión del 12-dic-2026).
-- El panel agrega al contenido del contrato un bloque «datos» con lo que usó para redactarlo: moneda, Incoterm,
-- lugar, toneladas y total, y por cada línea sus toneladas y su precio neto. Antes de guardar (y de calcular la
-- huella), emitir_contrato lo compara con la cotización tal como está en la base:
--   * Incoterm y lugar,
--   * toneladas y precio neto de cada línea (las mismas líneas, ni más ni menos),
--   * toneladas totales y valor total (±0,01),
--   * moneda.
-- Si algo no coincide (por ejemplo, la cotización cambió mientras la página estaba abierta), no se genera:
-- «El contrato no coincide con la cotización (…). Recargue la página y vuelva a generarlo.»
-- Un contenido sin el bloque «datos» (panel anterior) tampoco se acepta: publicar el panel ANTES de esta migración.
-- Los contratos ya generados no cambian.
-- Reversión: supabase/revertir/20270824000100_contrato_compara_cotizacion.sql
set search_path = public, extensions;

create or replace function public.contrato_diferencias_cotizacion(p_cotizacion uuid, p_contenido jsonb)
returns text[] language plpgsql stable security definer
set search_path = public as $$
declare
  c      public.cotizaciones;
  v_d    jsonb := p_contenido -> 'datos';
  v_dif  text[] := '{}';
  v_x    jsonb;
  l      record;
  v_ton  numeric := 0;
  v_tot  numeric := 0;
  v_n    int := 0;
  v_num  numeric;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  if c.id is null then return array['cotización']; end if;
  if v_d is null or jsonb_typeof(v_d) <> 'object' then return array['faltan los datos de la cotización']; end if;
  if upper(coalesce(v_d ->> 'incoterm', '')) <> upper(c.incoterm) then v_dif := v_dif || 'Incoterm'::text; end if;
  if (v_d ->> 'lugar_id') is distinct from c.lugar_id::text then v_dif := v_dif || 'lugar'::text; end if;
  if (v_d ->> 'moneda') is distinct from c.moneda then v_dif := v_dif || 'moneda'::text; end if;
  if jsonb_typeof(v_d -> 'lineas') <> 'array' then return v_dif || 'productos'::text; end if;

  for l in select cl.id, cl.orden, cl.toneladas, public.precio_neto_linea(cl.id) as neto
             from public.cotizacion_lineas cl where cl.cotizacion_id = c.id order by cl.orden loop
    v_n := v_n + 1;
    v_ton := v_ton + l.toneladas;
    v_tot := v_tot + coalesce(l.neto, 0) * l.toneladas;
    select x into v_x from jsonb_array_elements(v_d -> 'lineas') x where x ->> 'id' = l.id::text limit 1;
    if v_x is null then
      v_dif := v_dif || ('producto ' || l.orden);
      continue;
    end if;
    if jsonb_typeof(v_x -> 'toneladas') <> 'number' or abs((v_x ->> 'toneladas')::numeric - l.toneladas) > 0.0005 then
      v_dif := v_dif || ('toneladas del producto ' || l.orden);
    end if;
    if l.neto is null or jsonb_typeof(v_x -> 'precio') <> 'number' or abs((v_x ->> 'precio')::numeric - l.neto) > 0.005 then
      v_dif := v_dif || ('precio del producto ' || l.orden);
    end if;
  end loop;
  if jsonb_array_length(v_d -> 'lineas') <> v_n then v_dif := v_dif || 'cantidad de productos'::text; end if;

  v_num := case when jsonb_typeof(v_d -> 'toneladas') = 'number' then (v_d ->> 'toneladas')::numeric end;
  if v_num is null or abs(v_num - v_ton) > 0.0005 then v_dif := v_dif || 'toneladas totales'::text; end if;
  v_num := case when jsonb_typeof(v_d -> 'total') = 'number' then (v_d ->> 'total')::numeric end;
  if v_num is null or abs(round(v_num, 2) - round(v_tot, 2)) > 0.01 then v_dif := v_dif || 'valor total'::text; end if;
  return v_dif;
end $$;
comment on function public.contrato_diferencias_cotizacion(uuid, jsonb) is
  'E12: lo que no coincide entre el bloque «datos» del contenido del contrato y la cotización (vacío = coincide).';
revoke all on function public.contrato_diferencias_cotizacion(uuid, jsonb) from public, anon, authenticated;

do $$
declare
  v_src text;
  v_de1 text := E'  v_resp uuid;\n';
  v_a1  text := E'  v_resp uuid;\n  v_dif  text[];\n';
  v_de2 text := E'    raise exception ''El contrato llegó vacío. Vuelva a intentarlo.'';\n  end if;\n';
  v_a2  text := v_de2
    || E'  -- E12: el contenido debe coincidir con la cotización antes de congelarlo.\n'
    || E'  v_dif := public.contrato_diferencias_cotizacion(p_cotizacion, p_contenido);\n'
    || E'  if array_length(v_dif, 1) > 0 then\n'
    || E'    raise exception ''El contrato no coincide con la cotización (%). Recargue la página y vuelva a generarlo.'', array_to_string(v_dif, '', '');\n'
    || E'  end if;\n';
begin
  v_src := replace(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'emitir_contrato cambió: revise la migración E12.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
end $$;
