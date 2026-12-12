-- Reversión de 20270902000100_estiba_pagos_firma (Estiba · PR 2).
-- Se detiene sin cambiar nada si hay anticipos sin comprobante o por aprobar: antes de esta migración el
-- comprobante era obligatorio y todo anticipo se descontaba. Suba sus fotos o resuélvalos (apruebe, rechace o
-- anule) antes de revertir. Los pagos sin comprobante no impiden revertir (la columna ya aceptaba vacío).
set search_path = public, extensions;

do $$
declare
  n integer;
begin
  select count(*) into n from public.anticipos_estiba
   where anulado_en is null and (comprobante is null or (por_aprobar and aprobado_en is null));
  if n > 0 then
    raise exception 'No se revierte: % anticipo(s) sin comprobante o por aprobar. Súbalos o resuélvalos primero.', n;
  end if;
  if exists (select 1 from public.anticipos_estiba where comprobante is null) then
    raise exception 'No se revierte: hay anticipos anulados sin comprobante (antes era obligatorio).';
  end if;
end $$;

drop trigger if exists liquidaciones_estiba_anticipo_pendiente on public.liquidaciones_estiba;
drop trigger if exists anticipos_estiba_copia_cuadrilla on public.anticipos_estiba;
drop trigger if exists pagos_estiba_copia_cuadrilla on public.pagos_estiba;
drop function if exists public.trg_estiba_anticipo_pendiente();
drop function if exists public.trg_estiba_copia_cuadrilla();
drop function if exists public.cuenta_cuadrilla_estiba(uuid, integer);
drop function if exists public.pendientes_estiba();
drop function if exists public.reparto_camion_estiba(uuid);
drop function if exists public.subir_comprobante_estiba(text, uuid, text);
drop function if exists public.rechazar_anticipo_estiba(uuid, text);
drop function if exists public.aprobar_anticipo_estiba(uuid);
drop function if exists public.disponible_anticipo_estiba(date, uuid);

-- Las funciones reescritas vuelven a su definición anterior (guardada al aplicar).
do $$
declare
  r record;
begin
  for r in select firma, definicion from public.estiba_firma_respaldo loop
    execute r.definicion;
  end loop;
end $$;
drop function if exists public.acumulado_estiba(date, uuid);
drop function if exists public.fijar_anticipo_aprobar_desde(numeric);
drop function if exists public.anticipo_aprobar_desde_estiba();

revoke all on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean) from public, anon;
grant execute on function public.registrar_anticipo_estiba(uuid, date, numeric, text, text, text, text, text, text, boolean) to authenticated;
revoke all on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text) from public, anon;
grant execute on function public.registrar_pago_estiba(date, uuid, date, text, text, text, text, text, text) to authenticated;
revoke all on function public.anticipos_semana_estiba(date, uuid) from public, anon, authenticated;
revoke all on function public.anticipos_json_estiba(date, uuid) from public, anon, authenticated;
revoke all on function public.pago_estiba_json(date, uuid) from public, anon, authenticated;
revoke all on function public.diferencias_pendientes_estiba(uuid, date) from public, anon, authenticated;

delete from public.configuracion where clave = 'estiba_anticipo_aprobar_desde';

alter table public.pagos_estiba
  drop column if exists comprobante_subido_en,
  drop column if exists comprobante_subido_por,
  drop column if exists cuadrilla_nombre,
  drop column if exists cuadrilla_jefe;
alter table public.anticipos_estiba
  drop column if exists por_aprobar,
  drop column if exists aprobado_por,
  drop column if exists aprobado_en,
  drop column if exists comprobante_subido_en,
  drop column if exists comprobante_subido_por,
  drop column if exists cuadrilla_nombre,
  drop column if exists cuadrilla_jefe;
alter table public.anticipos_estiba alter column comprobante set not null;

drop table if exists public.estiba_firma_respaldo;
