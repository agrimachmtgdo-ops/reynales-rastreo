-- =============================================================================
-- Reversión de 20271013000100_mercado_contexto_conversacion.sql (Etapa 1 · PR 2).
-- Borra las funciones del panel «Mercado» de WhatsApp. Los RUC ya guardados en prospectos se conservan.
-- =============================================================================
set search_path = public, extensions;

drop function if exists public.mercado_unir_importador(uuid, text);
drop function if exists public.mercado_contexto_conversacion(uuid);
drop function if exists public.mercado_subpartida_de_texto(text);
drop function if exists public.mercado_nombre_palabras(text);
