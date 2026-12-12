-- Reversión de I3 · quita la regla que fija el seguro del vendedor en CIF y CIP. No cambia datos.
drop trigger if exists cotizacion_seguro_regla on public.cotizaciones;
drop function if exists public.cotizacion_seguro_regla();
