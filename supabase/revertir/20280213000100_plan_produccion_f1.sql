-- Revierte 20280213000100_plan_produccion_f1 (Plan de producción · Fase 1). Solo quita la función de lectura:
-- la aplicación anterior sigue con datos_plan_planta(), que la fase 1 no tocó.
drop function if exists public.datos_plan_produccion();
