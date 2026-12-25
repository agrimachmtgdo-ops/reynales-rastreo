-- Deshace la simulación del llenado por rebalse: solo quita dos funciones de consulta. No hay datos que devolver.
drop function public.simular_silos_harina(timestamptz, timestamptz, jsonb, uuid);
drop function public.simular_rebalse(jsonb);
