-- Reversión de 20270218000100_coa_lote.sql: quita el número de los COA.
-- Los análisis y los lotes no cambian; el COA se puede volver a numerar aplicando la migración otra vez.
begin;
drop trigger if exists cambios_estado_lote_coa on public.cambios_estado_lote;
drop function if exists public.coa_al_liberar();
drop function if exists public.asignar_coa(uuid, timestamptz, uuid);
drop table if exists public.coa_lotes;
commit;
