-- Reversión de 20270504000100_arreglos_t3c.sql. Vuelve etapas_planta.tolerancia_pct con sus valores guardados.
-- Los sacos retenidos ya descontados por anulaciones quedan como están.
drop function if exists public.pin_desbloqueado_turno(uuid);
drop trigger if exists eventos_turno_retenido_al_anular on public.eventos_turno;
drop function if exists public.trg_retenido_al_anular();
alter table public.etapas_planta add column if not exists tolerancia_pct numeric(5, 2)
  check (tolerancia_pct is null or tolerancia_pct between 0 and 20);
update public.etapas_planta e set tolerancia_pct = r.tolerancia_pct
  from public.respaldo_tolerancia_etapas r where r.etapa_id = e.id;
comment on column public.etapas_planta.tolerancia_pct is 'Sin uso desde T1a (la tolerancia es por línea); se quita en una migración posterior.';
drop table if exists public.respaldo_tolerancia_etapas;
