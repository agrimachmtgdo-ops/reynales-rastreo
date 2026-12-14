-- Reversión de Finanzas · F4 (20280224000100): propuesta de pagos semanal y cuentas bancarias de terceros.
-- Se detiene si ya hay propuestas o cuentas de terceros registradas (no se borran datos). Los pagos hechos desde una
-- propuesta son pagos de Por pagar y quedan como están.
do $$
begin
  if exists (select 1 from public.propuestas_pago) or exists (select 1 from public.terceros_cuentas) then
    raise exception 'Ya hay propuestas de pago o cuentas de terceros registradas: no se revierte F4 para no perder datos.';
  end if;
end $$;

drop function if exists public.fin_pagos_semana(date);
drop function if exists public.fin_propuesta_firmas(uuid);
drop function if exists public.fin_propuesta_lineas(uuid);
drop function if exists public.fin_propuestas(text);
drop function if exists public.fin_propuesta_anular(uuid, text);
drop function if exists public.fin_propuesta_pagar(uuid, jsonb);
drop function if exists public.fin_propuesta_firmar(uuid);
drop function if exists public.fin_propuesta_crear(jsonb);
drop function if exists public.fin_pagables(date);
drop function if exists public.fin_tercero_cuentas(uuid);
drop function if exists public.fin_tercero_cuenta_guardar(uuid, jsonb);
drop function if exists public.fin_propuesta_anular_firmas(uuid, text);
drop function if exists public.fin_cuota_en_propuesta(uuid, uuid);
drop function if exists public.fin_cuenta_texto(uuid);
drop function if exists public.fin_cuenta_vigente(uuid);
drop table if exists public.propuesta_firmas;
drop table if exists public.propuesta_lineas;
drop table if exists public.propuestas_pago;
drop table if exists public.terceros_cuentas;
drop sequence if exists public.propuestas_pago_numero_seq;
