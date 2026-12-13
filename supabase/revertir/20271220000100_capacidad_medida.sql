-- Revierte 20271220000100_capacidad_medida: quita la función de lectura (no hay datos que deshacer).
drop function if exists public.capacidad_medida_lineas();
