-- Revierte la Corrección 3 (aviso de lugar).
drop function if exists public.cotizacion_lugar(uuid, text, boolean);
drop trigger if exists cotizacion_lugar_heredar on public.cotizaciones;
drop function if exists public.cotizacion_lugar_heredar();
alter table public.cotizaciones
  drop column if exists lugar_pedido,
  drop column if exists lugar_mantenido_para,
  drop column if exists lugar_mantenido_por,
  drop column if exists lugar_mantenido_en;
