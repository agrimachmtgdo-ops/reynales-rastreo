-- Reversión de 20270326000100_balance_planta.sql
-- Solo quita funciones y parámetros del balance; no toca turnos ni eventos.
drop function if exists public.guardar_balance_linea(uuid, numeric, date);
drop function if exists public.semaforo_turnos(uuid[]);
drop function if exists public.balance_dia(date);
drop function if exists public.balance_turno(uuid);
drop function if exists public.calcular_balance_planta(uuid, uuid[]);
alter table public.etapas_planta drop column if exists humedad_salida;
alter table public.lineas_planta
  drop column if exists base_seca,
  drop column if exists observacion_hasta,
  drop column if exists tolerancia_balance_pct;
