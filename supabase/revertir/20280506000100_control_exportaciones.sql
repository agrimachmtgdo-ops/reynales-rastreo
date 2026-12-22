-- Reversión del control de exportaciones. Solo había funciones de lectura: no se pierde ningún dato.
drop function if exists public.erp_excepciones_historial(date, date);
drop function if exists public.camion_exportacion(uuid);
drop function if exists public.erp_exportaciones_control(integer);
drop function if exists public.exportacion__ve(uuid);
drop function if exists public.exportacion__camion(uuid);
