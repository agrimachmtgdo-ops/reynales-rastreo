-- Reversión de 20280207000100_erp_e5a_cxp.sql (ERP · E5a: cuentas por pagar generales).
-- Se detiene si ya hay documentos por pagar o anotaciones de retenciones en la bitácora.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cxp_documentos)
     or exists (select 1 from public.tesoreria_bitacora where entidad in ('cxp', 'cxp_retencion')) then
    raise exception 'Ya hay documentos por pagar registrados: no se revierte E5a automáticamente.';
  end if;
end $$;

drop function if exists public.cxp_por_aprobar();
drop function if exists public.cxp_antiguedad(date, uuid);
drop function if exists public.cxp_cuotas_saldo(date, uuid);
drop function if exists public.guardar_retencion_cxp(jsonb);
drop function if exists public.disputa_documento_cxp(uuid, boolean, text);
drop function if exists public.prioridad_cuota_cxp(uuid, text);
drop function if exists public.reprogramar_cuota_cxp(uuid, date, text);
drop function if exists public.anular_documento_cxp(uuid, text);
drop function if exists public.observar_documento_cxp(uuid, text);
drop function if exists public.aprobar_documento_cxp(uuid);
drop function if exists public.corregir_documento_cxp(uuid, jsonb);
drop function if exists public.registrar_documento_cxp(jsonb);
drop function if exists public.cxp_aplicar(uuid, jsonb);
drop function if exists public.cxp_validar(jsonb, uuid);
drop function if exists public.cxp_umbral_bancarizacion();
drop function if exists public.cxp_pagado_cuota(uuid);

drop table if exists public.cxp_aprobaciones;
drop table if exists public.cxp_cuotas;
drop table if exists public.cxp_documentos;
drop sequence if exists public.cxp_documentos_numero_seq;

delete from public.configuracion where clave in ('cxp_retenciones', 'cxp_bancarizacion');

drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) in ('mov', 'arq', 'conc') and public.gestiona_tesoreria());

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control'));
