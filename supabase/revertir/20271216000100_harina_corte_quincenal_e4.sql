-- Revierte 20271216000100_harina_corte_quincenal_e4.sql.
-- Se detiene si hay cortes aprobados: sus ajustes ya están en los lotes y el factor de la línea pudo cambiar.
-- Los cortes por aprobar se borran (no movieron nada).

do $$
begin
  if exists (select 1 from public.cortes_quincena where estado = 'aprobado') then
    raise exception 'Hay cortes quincenales aprobados: sus ajustes están en los lotes. No se revierte.';
  end if;
end $$;

drop function if exists public.aprobar_corte_quincena(uuid, boolean, text);
drop function if exists public.registrar_corte_quincena(uuid, jsonb);
drop function if exists public.corte_quincena(uuid, date);
drop function if exists public.calcular_corte_quincena(uuid, date, timestamptz);
drop function if exists public.saldo_silo_en(uuid, timestamptz);
drop function if exists public.ultima_quincena(date);
drop function if exists public.quincena_de(date);

drop index if exists public.movimientos_lote_corte_idx;
alter table public.movimientos_lote drop column if exists corte_quincena_id;
drop table if exists public.cortes_quincena;
