-- Reversión de 20270623000100_pedidos_desde_cotizacion (Nuevo pedido · paso 2).
-- Deja generar_pedido_cotizacion(uuid) como antes y quita la presentación del pedido.
-- Los vínculos ya hechos (pedidos.cotizacion_id, condiciones copiadas, eventos) se conservan.
set search_path = public, extensions;

do $$
declare
  v_src text := pg_get_functiondef('public.generar_pedido_cotizacion(uuid, date)'::regprocedure);
  v_cambios text[][] := array[
    array['generar_pedido_cotizacion(p_id uuid, p_entrega_hasta date DEFAULT NULL::date)',
          'generar_pedido_cotizacion(p_id uuid)'],
    array['''entrega_hasta'', coalesce(p_entrega_hasta, c.despacho_hasta)',
          '''entrega_hasta'', c.despacho_hasta'],
    array['update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id, presentacion = public.presentacion_codigo(r.presentacion) where id = v_pedido;',
          'update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id where id = v_pedido;'],
    array['  if p_entrega_hasta is not null and c.despacho_desde is not null and p_entrega_hasta < c.despacho_desde then
    raise exception ''La fecha límite de entrega (%) no puede ser anterior al inicio del despacho (%).'',
      to_char(p_entrega_hasta, ''DD/MM/YYYY''), to_char(c.despacho_desde, ''DD/MM/YYYY'');
  end if;
', '']
  ];
  i int;
begin
  for i in 1 .. array_length(v_cambios, 1) loop
    if position(v_cambios[i][1] in v_src) = 0 then
      raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la reversión.', v_cambios[i][1];
    end if;
    v_src := replace(v_src, v_cambios[i][1], v_cambios[i][2]);
  end loop;
  drop function public.generar_pedido_cotizacion(uuid, date);
  execute v_src;
end $$;
revoke execute on function public.generar_pedido_cotizacion(uuid) from public, anon;
grant execute on function public.generar_pedido_cotizacion(uuid) to authenticated;

drop function if exists public.cotizaciones_para_vincular(uuid);
drop function if exists public.vincular_pedido_cotizacion(uuid, uuid, text);
drop function if exists public.fijar_presentacion_pedido(uuid, text);
drop function if exists public.presentacion_codigo(text);
alter table public.pedidos drop column if exists presentacion;
