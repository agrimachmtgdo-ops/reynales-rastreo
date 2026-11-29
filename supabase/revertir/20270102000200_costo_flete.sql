-- Reversión de 20270102000200_costo_flete.sql (Reportes R6: costo del flete).
-- Quita los ajustes de costo por camión (se pierden los montos anotados), el tipo de cambio
-- y las funciones. La tarifa de las solicitudes de camiones no se toca.
set search_path = public, extensions;

drop function if exists public.reporte_costos(date, date);
drop function if exists public.fijar_ajuste_costo(uuid, numeric, text, text);
drop function if exists public.fijar_tipo_cambio_usd(numeric);
drop function if exists public.tipo_cambio_usd();
drop table if exists public.costos_ajuste;
drop function if exists public.puede_ver_costos();
delete from public.configuracion where clave = 'tipo_cambio_usd';
