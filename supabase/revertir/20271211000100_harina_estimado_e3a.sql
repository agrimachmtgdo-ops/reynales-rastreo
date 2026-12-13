-- Revierte 20271211000100_harina_estimado_e3a (E3a: harina estimada por horas de extrusora). No mueve datos.
drop function if exists public.guardar_estimado_linea(uuid, text, numeric, numeric);
drop function if exists public.estimado_turno(uuid);
alter table public.lineas_planta
  drop column if exists registro_produccion,
  drop column if exists factor_capacidad,
  drop column if exists aditivos_receta_pct;
