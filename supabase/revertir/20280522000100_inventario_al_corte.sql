-- Vuelve atrás la migración 20280522000100. Era solo lectura: no hay datos que conservar.
drop function public.inventario_al_corte(timestamptz);
