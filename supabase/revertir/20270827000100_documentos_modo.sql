-- Reversión de F2 · Cómo recibe el cliente los documentos. Devuelve guardar_cotizacion y guardar_condiciones_pedido
-- a su texto anterior y quita disparadores, función y columnas.
-- Se niega si alguna cotización o pedido ya tiene el dato (se perdería): revíselos antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where documentos_modo is not null)
     or exists (select 1 from public.condiciones_pedido where documentos_modo is not null) then
    raise exception 'Hay cotizaciones o pedidos con «cómo recibe los documentos» anotado: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text;
  f text;
  v_de text;
  v_a  text;
begin
  foreach f in array array['public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)', 'public.guardar_condiciones_pedido(uuid,jsonb)'] loop
    v_src := replace(pg_get_functiondef(f::regprocedure), E'\r\n', E'\n');
    if position('F2' in v_src) = 0 then continue; end if;
    if f like 'public.guardar_cotizacion%' then
      v_de := E'  perform public.espejar_lineas_cotizacion(v_id);\n';
      v_a  := E'  if p_datos ? ''documentos_modo'' then   -- F2\n'
           || E'    update public.cotizaciones set documentos_modo = public.pago_documentos_modo(v_terminos, p_datos) where id = v_id;\n'
           || E'  end if;\n' || v_de;
    else
      v_de := E'\nend $function$';
      v_a  := E'\n  if p_datos ? ''documentos_modo'' then   -- F2\n'
           || E'    update public.condiciones_pedido set documentos_modo = public.pago_documentos_modo(v_terminos, p_datos) where pedido_id = p_pedido;\n'
           || E'  end if;' || v_de;
    end if;
    -- Se quita solo el bloque F2 (otros bloques insertados después en el mismo lugar se conservan).
    v_a := replace(v_a, v_de, '');
    if position(v_a in v_src) = 0 then raise exception '% cambió después de F2: revise la reversión.', f; end if;
    execute replace(v_src, v_a, '');
  end loop;
end $$;

drop trigger if exists condiciones_documentos_de_cotizacion on public.condiciones_pedido;
drop trigger if exists cotizacion_documentos_heredar on public.cotizaciones;
drop function if exists public.condiciones_documentos_de_cotizacion();
drop function if exists public.cotizacion_documentos_heredar();
drop function if exists public.pago_documentos_modo(text, jsonb);
alter table public.cotizaciones drop column if exists documentos_modo;
alter table public.condiciones_pedido drop column if exists documentos_modo;
