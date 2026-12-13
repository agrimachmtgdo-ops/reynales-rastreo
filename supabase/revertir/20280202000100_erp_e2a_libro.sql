-- Revierte 20280202000100_erp_e2a_libro (ERP · E2a): quita el libro de tesorería (hechos, líneas, aprobaciones),
-- los límites, las reglas del almacenamiento «tesoreria» y la clave de los conceptos del sistema.
-- Se detiene si ya hay hechos en el libro, comprobantes subidos o cambios de límites, para no perder información.
do $$
begin
  if exists (select 1 from public.tesoreria_operaciones)
     or exists (select 1 from storage.objects where bucket_id = 'tesoreria')
     or exists (select 1 from public.tesoreria_bitacora where entidad in ('operacion', 'limites')) then
    raise exception 'El libro de tesorería ya tiene datos (movimientos, comprobantes o límites cambiados). Revise antes de revertir.';
  end if;
end $$;

drop trigger if exists cuenta_moneda_libro on public.cuentas_bancarias;

drop function if exists public.tesoreria_transito();
drop function if exists public.tesoreria_pendientes();
drop function if exists public.libro_cuenta(uuid, date, date);
drop function if exists public.tesoreria_saldos();
drop function if exists public.anular_operacion_tesoreria(uuid, text, date, boolean);
drop function if exists public.marcar_llegada_tesoreria(uuid, date);
drop function if exists public.rechazar_operacion_tesoreria(uuid, text);
drop function if exists public.aprobar_operacion_tesoreria(uuid);
drop function if exists public.revisar_operacion_tesoreria(uuid);
drop function if exists public.registrar_transferencia_tesoreria(jsonb);
drop function if exists public.registrar_movimiento_tesoreria(jsonb);
drop function if exists public.tesoreria_validar_fecha(date);
drop function if exists public.tesoreria_cuenta_activa(uuid);
drop function if exists public.tesoreria_niveles(numeric);
drop function if exists public.tesoreria_revisar_cajas(uuid);
drop function if exists public.tesoreria_saldo_cuenta(uuid, date);
drop function if exists public.tesoreria_nuevo_numero(text);
drop function if exists public.trg_cuenta_moneda_libro();
drop function if exists public.guardar_limites_tesoreria(jsonb);
drop function if exists public.tesoreria_equivalente_bs(numeric, text, date);
drop function if exists public.es_propietario_tesoreria();
drop function if exists public.tesoreria_limites();
drop function if exists public.tesoreria_hoy();
drop function if exists public.concepto_sistema(text);

drop table if exists public.tesoreria_aprobaciones;
drop table if exists public.tesoreria_movimientos;
drop table if exists public.tesoreria_operaciones;
drop sequence if exists public.tesoreria_operaciones_numero_seq;

drop policy if exists tesoreria_archivo_leer on storage.objects;
drop policy if exists tesoreria_archivo_subir on storage.objects;
-- El almacenamiento «tesoreria» (vacío) se deja: Supabase no permite borrarlo por SQL. Se puede borrar desde Storage.

delete from public.configuracion where clave in ('tesoreria_limites', 'tesoreria_propietarios');
alter table public.conceptos_financieros drop column if exists clave_sistema;

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo'));
