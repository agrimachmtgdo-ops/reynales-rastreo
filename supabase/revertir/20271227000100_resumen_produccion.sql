-- Reversión de 20271227000100_resumen_produccion: solo lectura, se quitan las dos funciones.
drop function if exists public.resumen_produccion(date, date, uuid);
drop function if exists public.resumen_produccion_linea(uuid, date, date);
