-- Reversión de F1 · «¿Cuándo paga el saldo?». Devuelve guardar_cotizacion y guardar_condiciones_pedido
-- a su texto anterior y quita disparadores, funciones y columnas nuevas.
-- Se niega si alguna cotización o pedido ya guardó «cuándo paga el saldo» (se perdería): revíselos antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where saldo_vence is not null or saldo_fecha is not null)
     or exists (select 1 from public.condiciones_pedido where saldo_vence is not null or saldo_desde is not null or saldo_fecha is not null) then
    raise exception 'Hay cotizaciones o pedidos con «cuándo paga el saldo» anotado: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text;
  f text;
  v_de0 text := E'  if v_terminos = ''anticipado'' then';
  v_a0  text := E'  v_saldo := public.pago_saldo_dias(v_terminos, v_saldo, p_datos);   -- F1: «¿Cuándo lo paga?»\n' || v_de0;
  v_de1 text := E'    if v_saldo is null then raise exception ''Anote en cuántos días se paga el saldo (0 = antes de cada embarque).''; end if;';
  v_a1  text := E'    if v_saldo is null and coalesce(p_datos ->> ''saldo_vence'', '''') not in (''contra_documentos'', ''fecha'') then raise exception ''Anote en cuántos días se paga el saldo (0 = antes de cada embarque).''; end if;   -- F1';
  v_de2 text := E'    if v_saldo is null or v_saldo <= 0 then raise exception ''Con crédito, anote el plazo en días.''; end if;';
  v_a2  text := E'    if (v_saldo is null or v_saldo <= 0) and coalesce(p_datos ->> ''saldo_vence'', '''') <> ''fecha'' then raise exception ''Con crédito, anote el plazo en días.''; end if;   -- F1';
  v_de3 text;
  v_a3  text;
begin
  foreach f in array array['public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)', 'public.guardar_condiciones_pedido(uuid,jsonb)'] loop
    v_src := replace(pg_get_functiondef(f::regprocedure), E'\r\n', E'\n');
    if position('F1' in v_src) = 0 then continue; end if;
    if f like 'public.guardar_cotizacion%' then
      v_de3 := E'  where id = v_id;\n\n  delete from public.cotizacion_descuentos';
      v_a3  := E'  where id = v_id;\n'
        || E'  if p_datos ? ''saldo_vence'' then   -- F1\n'
        || E'    update public.cotizaciones set (saldo_vence, saldo_desde, saldo_fecha) =\n'
        || E'      (select x.vence, x.desde, x.fecha from public.pago_saldo_campos(v_terminos, p_datos) x) where id = v_id;\n'
        || E'  end if;\n\n  delete from public.cotizacion_descuentos';
    else
      v_de3 := E'         nota = excluded.nota, actualizado_en = now(), actualizado_por = auth.uid();\n';
      v_a3  := v_de3
        || E'  if p_datos ? ''saldo_vence'' then   -- F1\n'
        || E'    update public.condiciones_pedido set (saldo_vence, saldo_desde, saldo_fecha) =\n'
        || E'      (select x.vence, x.desde, x.fecha from public.pago_saldo_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
        || E'  end if;\n';
    end if;
    if position(v_a0 in v_src) = 0 or position(v_a1 in v_src) = 0 or position(v_a2 in v_src) = 0 or position(v_a3 in v_src) = 0 then
      raise exception '% cambió después de F1: revise la reversión.', f;
    end if;
    execute replace(replace(replace(replace(v_src, v_a3, v_de3), v_a2, v_de2), v_a1, v_de1), v_a0, v_de0);
  end loop;
end $$;

drop trigger if exists condiciones_saldo_de_cotizacion on public.condiciones_pedido;
drop trigger if exists cotizacion_saldo_vence_heredar on public.cotizaciones;
drop function if exists public.condiciones_saldo_de_cotizacion();
drop function if exists public.cotizacion_saldo_vence_heredar();
drop function if exists public.pago_saldo_campos(text, jsonb);
drop function if exists public.pago_saldo_dias(text, integer, jsonb);
alter table public.cotizaciones drop column if exists saldo_vence, drop column if exists saldo_fecha;
alter table public.condiciones_pedido drop column if exists saldo_vence, drop column if exists saldo_desde, drop column if exists saldo_fecha;
