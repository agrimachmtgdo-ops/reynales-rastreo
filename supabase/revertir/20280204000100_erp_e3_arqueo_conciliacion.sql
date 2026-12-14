-- Reversión de 20280204000100_erp_e3_arqueo_conciliacion.sql (ERP · E3: arqueo, conciliación y control).
-- Se detiene si ya hay arqueos, conciliaciones o partidas del banco, o si algún ajuste o partida llegó al libro.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.tesoreria_arqueos) or exists (select 1 from public.tesoreria_conciliaciones)
     or exists (select 1 from public.tesoreria_partidas_banco)
     or exists (select 1 from public.tesoreria_bitacora where entidad in ('arqueo', 'conciliacion', 'partida'))
     or exists (select 1 from public.tesoreria_operaciones where origen = 'manual' and (origen_ref like 'arqueo:%' or origen_ref like 'partida:%'))
     or exists (select 1 from public.tesoreria_movimientos m join public.conceptos_financieros k on k.id = m.concepto_id
                 where k.clave_sistema in ('faltante_caja', 'sobrante_caja')) then
    raise exception 'Ya hay arqueos, conciliaciones o partidas registradas: no se revierte E3 automáticamente.';
  end if;
end $$;

drop trigger if exists ajuste_arqueo on public.tesoreria_operaciones;

drop function if exists public.tesoreria_control();
drop function if exists public.tesoreria_conciliaciones_lista(uuid, integer);
drop function if exists public.anular_conciliacion(uuid, text);
drop function if exists public.revisar_conciliacion(uuid);
drop function if exists public.guardar_conciliacion(jsonb);
drop function if exists public.tesoreria_conciliacion_previa(uuid, date);
drop function if exists public.cerrar_partida_banco(uuid, text);
drop function if exists public.registrar_partida_libro(uuid, uuid, uuid);
drop function if exists public.agregar_partida_banco(jsonb);
drop function if exists public.tesoreria_arqueos_lista(uuid, integer);
drop function if exists public.trg_ajuste_arqueo();
drop function if exists public.resolver_arqueo(uuid, text, text);
drop function if exists public.registrar_arqueo(jsonb);
drop function if exists public.tesoreria_arqueo_previo(uuid, date);
drop function if exists public.tesoreria_lineas_sin_conciliar(uuid, date);
drop function if exists public.tesoreria_signo(text, numeric);
drop function if exists public.tesoreria_cuenta_clase(uuid, text);
drop function if exists public.guardar_plazos_tesoreria(integer, integer);
drop function if exists public.tesoreria_plazos();

drop index if exists public.tesoreria_movimientos_conciliacion_idx;
alter table public.tesoreria_movimientos drop column if exists conciliacion_id;
drop table if exists public.tesoreria_partidas_banco;
drop table if exists public.tesoreria_conciliaciones;
drop table if exists public.tesoreria_arqueos;

delete from public.configuracion where clave = 'tesoreria_control';
delete from public.tesoreria_bitacora where entidad = 'control';
delete from public.conceptos_financieros f
 where f.clave_sistema in ('faltante_caja', 'sobrante_caja')
   and not exists (select 1 from public.tesoreria_movimientos m where m.concepto_id = f.id);

drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) = 'mov' and public.gestiona_tesoreria());

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites', 'pago_modulo'));
