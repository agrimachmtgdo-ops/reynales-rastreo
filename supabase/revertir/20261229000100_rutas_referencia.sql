-- Reversión de 20261229000100_rutas_referencia.sql: quita las rutas de referencia.
-- ATENCIÓN: borra las rutas guardadas (se pueden volver a calcular). Nada más depende de ellas.
set search_path = public, extensions;

drop function if exists public.rutas_para_mapa(numeric);
drop function if exists public.borrar_ruta(uuid);
drop function if exists public.activar_ruta(uuid, boolean);
drop function if exists public.aprobar_ruta(uuid);
drop function if exists public.guardar_ruta(text, uuid, uuid, uuid[], jsonb, numeric, numeric, text);
drop table if exists public.rutas;
