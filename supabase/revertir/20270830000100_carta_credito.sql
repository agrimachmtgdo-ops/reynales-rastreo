-- Reversión de F4 · Carta de crédito como forma de pago. Quita los bloques F4, disparadores, funciones y columnas
-- y devuelve el CHECK de términos de pago a sus 4 valores.
-- Se niega si alguna cotización o pedido ya usa la carta de crédito como forma de pago (se perdería).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where terminos_pago = 'carta_credito' or lc_plazo is not null)
     or exists (select 1 from public.condiciones_pedido where terminos_pago = 'carta_credito' or lc_plazo is not null) then
    raise exception 'Hay cotizaciones o pedidos con carta de crédito como forma de pago: la reversión borraría ese dato. Revíselos antes de revertir.';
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
    if position('F4' in v_src) = 0 then continue; end if;
    if f like 'public.guardar_cotizacion%' then
      v_bloque := E'  if p_datos ? ''lc_plazo'' or v_terminos = ''carta_credito'' then   -- F4\n'
           || E'    update public.cotizaciones set (lc_plazo, lc_dias, lc_banco_emisor, lc_banco_confirmador, lc_apertura_hasta) =\n'
           || E'      (select x.plazo, x.dias, x.emisor, x.confirmador, x.apertura from public.pago_lc_campos(v_terminos, p_datos) x) where id = v_id;\n'
           || E'  end if;\n';
    else
      v_bloque := E'\n  if p_datos ? ''lc_plazo'' or v_terminos = ''carta_credito'' then   -- F4\n'
           || E'    update public.condiciones_pedido set (lc_plazo, lc_dias, lc_banco_emisor, lc_banco_confirmador, lc_apertura_hasta) =\n'
           || E'      (select x.plazo, x.dias, x.emisor, x.confirmador, x.apertura from public.pago_lc_campos(v_terminos, p_datos) x) where pedido_id = p_pedido;\n'
           || E'  end if;';
    end if;
    if position(v_bloque in v_src) = 0 then raise exception '% cambió después de F4: revise la reversión.', f; end if;
    execute replace(v_src, v_bloque, '');
  end loop;
  v_src := replace(pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure), E'\r\n', E'\n');
  v_bloque := E'  perform public.cxc_cuotas_carta_credito(p_pedido);   -- F4\n';
  if position('F4' in v_src) > 0 then
    if position(v_bloque in v_src) = 0 then raise exception 'cxc_crear_cuotas_pedido cambió después de F4: revise la reversión.'; end if;
    execute replace(v_src, v_bloque, '');
  end if;
end $$;

drop trigger if exists condiciones_lc_de_cotizacion on public.condiciones_pedido;
drop trigger if exists cotizacion_lc_heredar on public.cotizaciones;
drop function if exists public.condiciones_lc_de_cotizacion();
drop function if exists public.cotizacion_lc_heredar();
drop function if exists public.cxc_cuotas_carta_credito(uuid);
drop function if exists public.pago_lc_campos(text, jsonb);
alter table public.cotizaciones drop column if exists lc_plazo, drop column if exists lc_dias, drop column if exists lc_banco_emisor,
  drop column if exists lc_banco_confirmador, drop column if exists lc_apertura_hasta;
alter table public.condiciones_pedido drop column if exists lc_plazo, drop column if exists lc_dias, drop column if exists lc_banco_emisor,
  drop column if exists lc_banco_confirmador, drop column if exists lc_apertura_hasta;
alter table public.cotizaciones drop constraint if exists cotizaciones_terminos_pago_check;
alter table public.cotizaciones add constraint cotizaciones_terminos_pago_check
  check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos'));
alter table public.condiciones_pedido drop constraint if exists condiciones_pedido_terminos_pago_check;
alter table public.condiciones_pedido add constraint condiciones_pedido_terminos_pago_check
  check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos'));
