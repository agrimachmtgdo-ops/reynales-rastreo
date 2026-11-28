-- Reversión de 20261221000100_metas_reportes.sql: quita las funciones y las tres metas
-- nuevas. La meta de OTIF (otif_meta_pct) es anterior y se conserva con su valor actual.
set search_path = public, extensions;

drop function public.fijar_metas_reportes(numeric, numeric, numeric, numeric);
drop function public.metas_reportes();
delete from public.configuracion where clave in ('meta_puntualidad_pct', 'meta_expedientes_pct', 'meta_senal_pct');
