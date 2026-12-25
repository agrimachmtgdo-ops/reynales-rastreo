-- Vuelve atrás la migración 20280720000100. No borra información: la consulta no guarda nada.
drop function public.existencias_silos_harina();
drop function public.existencias_silo__movimientos(uuid);
drop function public.ve_existencias_silos();
