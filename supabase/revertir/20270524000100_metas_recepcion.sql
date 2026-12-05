-- Reversión de 20270524000100_metas_recepcion: quita las dos funciones y las cuatro claves de metas.
-- No toca recepciones ni otras metas.
set search_path = public, extensions;
drop function if exists public.fijar_metas_recepcion(numeric, numeric, numeric, numeric);
drop function if exists public.metas_recepcion();
delete from public.configuracion
 where clave in ('meta_recepcion_grado', 'meta_recepcion_rechazos_pct', 'meta_recepcion_condicion_pct', 'meta_recepcion_planta_min');
