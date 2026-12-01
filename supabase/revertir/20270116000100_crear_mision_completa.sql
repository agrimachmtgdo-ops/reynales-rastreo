-- Revierte 20270116000100_crear_mision_completa. El panel vuelve solo al camino anterior
-- (tres pasos) cuando la función no existe.
drop function if exists public.crear_mision_completa(jsonb, jsonb, jsonb);
