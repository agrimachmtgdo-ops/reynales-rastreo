-- Reversión de W2d. Se detiene si ya hay prospectos guardados (borrarlos sería perder datos del equipo).
-- La configuración que se cambió desde «Reglas de atención» queda como está.
do $$
begin
  if exists (select 1 from public.wa_prospectos) then
    raise exception 'Hay prospectos guardados desde WhatsApp: la reversión los borraría. Revise antes de revertir.';
  end if;
end $$;
drop function if exists public.wa_guardar_reglas(jsonb, integer, integer, uuid, text, boolean);
drop function if exists public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text);
drop function if exists public.wa_guardar_respuesta(uuid, text, text, integer, boolean);
drop table if exists public.wa_prospectos;
drop table if exists public.wa_respuestas_rapidas;
