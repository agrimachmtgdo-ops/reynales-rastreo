-- Reversión de 20270313000100_eventos_turno.sql
-- Se detiene si hay eventos registrados: los consumos ya movieron saldos de lotes.
do $$
begin
  if exists (select 1 from public.eventos_turno) then
    raise exception 'Hay eventos de turno registrados: no se revierte para no perder consumos de lotes.';
  end if;
end $$;

drop function if exists public.datos_plan_planta();
drop function if exists public.silos_para_consumo();
drop function if exists public.anular_evento_turno(uuid, text);
drop function if exists public.registrar_evento_turno(uuid, jsonb);
drop function if exists public.turno_admite_eventos(public.turnos_planta);

drop index if exists public.movimientos_lote_evento_idx;
alter table public.movimientos_lote drop column evento_turno_id;
alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion'));

drop table public.eventos_turno;

drop policy etapas_planta_leer on public.etapas_planta;
drop policy motivos_planta_leer on public.motivos_planta;
drop policy silos_leer on public.silos;
create policy etapas_planta_leer  on public.etapas_planta  for select to authenticated using (public.es_personal());
create policy motivos_planta_leer on public.motivos_planta for select to authenticated using (public.es_personal());
create policy silos_leer          on public.silos          for select to authenticated using (public.es_personal());

alter table public.lineas_planta drop column producto_id;
