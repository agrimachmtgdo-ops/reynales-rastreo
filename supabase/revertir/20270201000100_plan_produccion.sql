-- Reversión de 20270201000100_plan_produccion.sql (Plan de producción P1).
drop table if exists public.paradas_planta;
alter table public.productos
  drop column if exists stock_seguridad_kg,
  drop column if exists dias_liberacion,
  drop column if exists capacidad_kg_dia,
  drop column if exists se_planifica;
