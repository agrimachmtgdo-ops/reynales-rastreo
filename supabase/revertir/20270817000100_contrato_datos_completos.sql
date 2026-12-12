-- Reversión de E5 (20270817000100_contrato_datos_completos): emitir_contrato vuelve a generar el contrato
-- con datos incompletos (y deja la tarea «Completar datos del cliente»).
set search_path = public, extensions;

do $$
declare
  v_src text;
  v_bloque text := E'  -- E5 · Con datos del cliente incompletos no se genera: el mensaje dice qué falta.\n'
    || E'  v_falta := public.cliente_faltantes_contrato(c.cliente_id);\n'
    || E'  if coalesce(array_length(v_falta, 1), 0) > 0 then\n'
    || E'    raise exception ''No se puede generar el contrato: a % le falta %. Complételo en Catálogos → Clientes.'',\n'
    || E'      (select razon_social from public.clientes where id = c.cliente_id), array_to_string(v_falta, '', '');\n'
    || E'  end if;\n'
    || E'  v_falta := null;\n\n';
begin
  v_src := replace(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure), E'\r\n', E'\n');
  if position(v_bloque in v_src) > 0 then execute replace(v_src, v_bloque, ''); end if;
end $$;

drop function if exists public.cliente_faltantes_contrato(uuid);
