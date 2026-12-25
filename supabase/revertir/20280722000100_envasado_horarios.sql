-- Deshace el envasado con horario. Los envasados y cierres quedan; se pierden solo la hora de inicio, la comprobación
-- física del vacío y los borradores. Si hay alguno, primero queda copiado en el esquema respaldos.
do $$
begin
  if exists (select 1 from public.envasados_silo where iniciado_en is not null) or exists (select 1 from public.cierres_lote_silo where comprobacion is not null) or exists (select 1 from public.envasados_abiertos) then
    create schema if not exists respaldos;
    revoke all on schema respaldos from public, anon, authenticated;
    create table respaldos.envasado_horarios_20280722 as
      select 'envasado' as clase, id, jsonb_build_object('iniciado_en', iniciado_en) as datos from public.envasados_silo where iniciado_en is not null
      union all select 'cierre', id, comprobacion from public.cierres_lote_silo where comprobacion is not null
      union all select 'abierto', id, to_jsonb(e) from public.envasados_abiertos e;
    revoke all on respaldos.envasado_horarios_20280722 from public, anon, authenticated;
  end if;
end $$;
drop function public.confirmar_envasado_silo(jsonb);
drop function public.avanzar_envasado_silo(uuid, jsonb);
drop function public.iniciar_envasado_silo(jsonb);
drop table public.envasados_abiertos;
alter table public.cierres_lote_silo drop column comprobacion;
alter table public.envasados_silo drop constraint envasados_silo_horario, drop column iniciado_en;
