-- Reversión de 20280827000200_pedido_nuevo_desde_cancelado.sql.
-- Los pedidos creados se quedan. Sus vínculos (motivo, fecha y responsable) se copian enteros a «respaldos» antes de quitar la tabla.
begin;
do $$
declare v_tabla text := 'pedidos_vinculos_' || to_char(clock_timestamp() at time zone 'America/La_Paz', 'YYYYMMDD_HH24MISS');
begin
  create schema if not exists respaldos;
  execute format('create table respaldos.%I as select v.*, a.codigo as pedido_anterior, n.codigo as pedido_nuevo, now() as respaldado_en from public.pedidos_vinculos v join public.pedidos a on a.id = v.pedido_anterior_id join public.pedidos n on n.id = v.pedido_nuevo_id', v_tabla);
  execute format('alter table respaldos.%I enable row level security', v_tabla);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_tabla);
end $$;
drop trigger pedidos_cancelado_fijo on public.pedidos;
drop function public.crear_pedido_vinculado(uuid, jsonb, text, text), public.pedido_vinculos(uuid), public.pedido__reemplazo(uuid), public.trg_pedido_cancelado_fijo();
drop table public.pedidos_vinculos;
commit;
