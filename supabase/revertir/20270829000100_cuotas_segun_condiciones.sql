-- Reversión de F6 · Cuotas de cobro según las condiciones. cxc_crear_cuotas_pedido vuelve a armar las cuotas
-- solo como antes. Las cuotas ya creadas con F6 se conservan tal como están (se pueden corregir en Cobranzas).
set search_path = public, extensions;
do $$
declare
  v_src text := replace(pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure), E'\r\n', E'\n');
  v_bloque text := E'  perform public.cxc_cuotas_segun_condiciones(p_pedido);   -- F6\n';
begin
  if position('F6' in v_src) = 0 then return; end if;
  if position(v_bloque in v_src) = 0 then raise exception 'cxc_crear_cuotas_pedido cambió después de F6: revise la reversión.'; end if;
  execute replace(v_src, v_bloque, '');
end $$;
drop function if exists public.cxc_cuotas_segun_condiciones(uuid);
