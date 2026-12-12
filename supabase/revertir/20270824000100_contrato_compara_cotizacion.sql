-- Revierte E12: emitir_contrato vuelve a congelar el contenido sin compararlo con la cotización.
-- (El bloque «datos» que envía el panel se sigue guardando dentro del contenido; no molesta.)
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_de1 text := E'  v_resp uuid;\n  v_dif  text[];\n';
  v_a1  text := E'  v_resp uuid;\n';
  v_de2 text := E'  -- E12: el contenido debe coincidir con la cotización antes de congelarlo.\n'
    || E'  v_dif := public.contrato_diferencias_cotizacion(p_cotizacion, p_contenido);\n'
    || E'  if array_length(v_dif, 1) > 0 then\n'
    || E'    raise exception ''El contrato no coincide con la cotización (%). Recargue la página y vuelva a generarlo.'', array_to_string(v_dif, '', '');\n'
    || E'  end if;\n';
begin
  v_src := replace(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure), E'\r\n', E'\n');
  if position(v_de1 in v_src) = 0 or position(v_de2 in v_src) = 0 then
    raise exception 'emitir_contrato no tiene el cambio de E12.';
  end if;
  execute replace(replace(v_src, v_de1, v_a1), v_de2, '');
end $$;

drop function if exists public.contrato_diferencias_cotizacion(uuid, jsonb);
