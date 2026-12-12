-- Reversión de F3 · Anticipo con plazo, punto de partida y medio propio. Quita el bloque F3 de
-- guardar_cotizacion y guardar_condiciones_pedido, los disparadores, la función y las columnas.
-- Se niega si alguna cotización o pedido ya tiene el dato (se perdería): revíselos antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where anticipo_vence is not null or anticipo_medio is not null or saldo_medio is not null)
     or exists (select 1 from public.condiciones_pedido where anticipo_vence is not null or anticipo_medio is not null or saldo_medio is not null) then
    raise exception 'Hay cotizaciones o pedidos con el plazo o el medio del anticipo anotado: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text;
  f text;
  v_bloque text;
begin
  foreach f in array array['public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)', 'public.guardar_condiciones_pedido(uuid,jsonb)'] loop
    v_src := replace(pg_get_functiondef(f::regprocedure), E'\r\n', E'\n');
    if position('F3' in v_src) = 0 then continue; end if;
    if f like 'public.guardar_cotizacion%' then
      v_bloque := E'  if p_datos ? ''anticipo_vence'' then   -- F3\n'
           || E'    update public.cotizaciones set (anticipo_vence, anticipo_plazo_dias, anticipo_desde, anticipo_fecha, anticipo_medio, saldo_medio) =\n'
           || E'      (select x.vence, x.plazo, x.desde, x.fecha, x.medio_anticipo, x.medio_saldo from public.pago_anticipo_campos(v_terminos, p_datos) x) where id = v_id;\n'
           || E'  end if;\n';
    else
      v_bloque := E'\n  if p_datos ? ''anticipo_vence'' then   -- F3\n'
           || E'    update public.condiciones_pedido set (anticipo_vence, anticipo_plazo_dias, anticipo_desde, anticipo_fecha, anticipo_medio, saldo_medio) =\n'
           || E'      (select x.vence, x.plazo, x.desde, x.fecha, x.medio_anticipo, x.medio_saldo from public.pago_anticipo_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
           || E'  end if;';
    end if;
    if position(v_bloque in v_src) = 0 then raise exception '% cambió después de F3: revise la reversión.', f; end if;
    execute replace(v_src, v_bloque, '');
  end loop;
end $$;

drop trigger if exists condiciones_anticipo_de_cotizacion on public.condiciones_pedido;
drop trigger if exists cotizacion_anticipo_heredar on public.cotizaciones;
drop function if exists public.condiciones_anticipo_de_cotizacion();
drop function if exists public.cotizacion_anticipo_heredar();
drop function if exists public.pago_anticipo_campos(text, jsonb);
alter table public.cotizaciones drop column if exists anticipo_vence, drop column if exists anticipo_plazo_dias, drop column if exists anticipo_desde,
  drop column if exists anticipo_fecha, drop column if exists anticipo_medio, drop column if exists saldo_medio;
alter table public.condiciones_pedido drop column if exists anticipo_vence, drop column if exists anticipo_plazo_dias, drop column if exists anticipo_desde,
  drop column if exists anticipo_fecha, drop column if exists anticipo_medio, drop column if exists saldo_medio;
