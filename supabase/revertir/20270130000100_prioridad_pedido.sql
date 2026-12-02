-- Reversión de 20270130000100_prioridad_pedido.sql (prioridad de despacho del pedido).
-- Quita la prioridad de los pedidos y su historial. Ojo: se pierden las prioridades anotadas.
set search_path = public, extensions;
drop function if exists public.cambiar_prioridad_pedido(uuid, text, text);
drop table if exists public.cambios_prioridad;
drop index if exists public.pedidos_prioridad_idx;
alter table public.pedidos
  drop column if exists prioridad_cambiada_por,
  drop column if exists prioridad_cambiada_en,
  drop column if exists prioridad_motivo,
  drop column if exists prioridad;
