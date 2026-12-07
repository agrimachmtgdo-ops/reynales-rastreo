-- Reversión de 20270501000100_conteo_silos_t3a.sql. Se pierden los conteos de silo; los ajustes ya
-- aprobados quedan en los lotes como movimientos «ajuste» (motivo conteo), así el saldo no cambia.
drop function if exists public.pedir_recontar_silo(uuid, text);
drop function if exists public.aprobar_ajuste_silo(uuid, text);
drop function if exists public.registrar_conteo_silo(uuid, jsonb);
drop function if exists public.conteo_silos(date);
drop function if exists public.saldo_silo(uuid);
drop function if exists public.lunes_de(date);
drop function if exists public.tolerancia_conteo_silo();
drop index if exists public.movimientos_lote_conteo_idx;
alter table public.movimientos_lote drop column if exists conteo_silo_id;
drop table if exists public.conteos_silo;
