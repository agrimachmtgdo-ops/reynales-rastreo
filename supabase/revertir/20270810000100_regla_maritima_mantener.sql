-- Reversión de I4 · quita la decisión «Mantener» de la regla marítima (función, herencia y columnas).
-- Se pierden las decisiones guardadas (solo eran registro: no bloqueaban nada).
drop trigger if exists cotizacion_regla_heredar on public.cotizaciones;
drop function if exists public.cotizacion_regla_heredar();
drop function if exists public.cotizacion_regla_mantener(uuid, boolean);
alter table public.cotizaciones
  drop column if exists regla_mantenida_en,
  drop column if exists regla_mantenida_por,
  drop column if exists regla_mantenida_para;
