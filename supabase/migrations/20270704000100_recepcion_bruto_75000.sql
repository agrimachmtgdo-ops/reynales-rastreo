-- =============================================================================
-- Recepción en planta: peso bruto máximo de 70.000 kg a 75.000 kg (pedido de Ronald, 2026-12-09).
--
-- Cambia, de forma coherente:
--   1. El CHECK de la tabla recepciones_planta (bruto_kg entre 100 y 75.000).
--   2. registrar_entrada_recepcion (entrada con dos pesadas) y registrar_recepcion
--      (registro en un paso): límite y mensaje «entre … y 75.000 kg».
-- Las funciones se toman tal como están en la base y solo se reemplaza el límite,
-- para no pisar otros cambios (p. ej. castigos de Santa Cruz). Si el texto esperado
-- no aparece, la migración se detiene sin cambiar nada.
--
-- No cambia: balanza de camiones en misiones (sin tope fijo; usa el peso máximo del
-- vehículo), tickets de balanza de lotes, conteo en transbordo ni prueba de entrega.
-- Reversión: supabase/revertir/20270704000100_recepcion_bruto_75000.sql
-- =============================================================================

alter table public.recepciones_planta drop constraint recepciones_planta_bruto_kg_check;
alter table public.recepciones_planta add constraint recepciones_planta_bruto_kg_check check (bruto_kg between 100 and 75000);

do $$
declare
  f text;
  d text;
begin
  foreach f in array array['public.registrar_entrada_recepcion(jsonb)', 'public.registrar_recepcion(jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if position('v_bruto > 70000' in d) = 0 or position('y 70.000 kg' in d) = 0 then
      raise exception 'La función % no tiene el límite de 70.000 kg esperado: revise antes de aplicar.', f;
    end if;
    d := replace(replace(d, 'v_bruto > 70000', 'v_bruto > 75000'), 'y 70.000 kg', 'y 75.000 kg');
    execute d;  -- create or replace: conserva dueño y permisos.
  end loop;
end $$;
