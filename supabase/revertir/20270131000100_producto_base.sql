-- Revierte 20270131000100_producto_base.sql (no borra productos ni lotes).
drop trigger if exists productos_validar_base on public.productos;
drop function if exists public.productos_validar_base();
drop index if exists public.productos_producto_base_idx;
alter table public.productos drop constraint if exists productos_base_distinto_ck;
alter table public.productos drop column if exists producto_base_id;
