-- Revierte 20270127000100_almacen_indicadores: quita la función y los dos ajustes.
drop function if exists public.fijar_ajustes_almacen(numeric, numeric, numeric, integer, integer, text, text);
delete from public.configuracion where clave in ('almacen_metas', 'almacen_turnos');
