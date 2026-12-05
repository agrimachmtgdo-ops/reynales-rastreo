-- Reversión de W5a (contratos con huella y firma de Reynales).
-- Se detiene si ya hay contratos emitidos: borrarlos es una decisión aparte (quedarían sin respaldo).
do $$
begin
  if exists (select 1 from public.contratos) then
    raise exception 'Hay contratos emitidos: no se revierte W5a sin decidir qué hacer con ellos.';
  end if;
end $$;
drop function if exists public.verificar_contrato(text);
drop function if exists public.fijar_reglas_contrato(boolean, integer, boolean);
drop function if exists public.quitar_pin_firmante(uuid);
drop function if exists public.fijar_pin_firmante(text, text);
drop function if exists public.ver_firma_firmante(uuid);
drop function if exists public.fijar_firma_firmante(uuid, text);
drop function if exists public.guardar_firmante(text, uuid, text, text, boolean);
drop function if exists public.anular_contrato(uuid, text);
drop function if exists public.imagen_firma_contrato(uuid);
drop function if exists public.registrar_pdf_contrato(uuid, text, text, integer);
drop function if exists public.firmar_contrato_reynales(uuid, text);
drop function if exists public.emitir_contrato(uuid, jsonb);
drop function if exists public.contrato_firmar_reynales(uuid, uuid, text);
drop function if exists public.contrato_evento(uuid, text, jsonb);
drop function if exists public.contrato_a_precio_lista(uuid);
drop function if exists public.contrato_es_admin();
drop table if exists public.contrato_eventos;
drop table if exists public.contratos;
drop table if exists public.contrato_reglas;
drop table if exists public.firmantes_secretos;
drop table if exists public.firmantes_empresa;
