-- Deshace los ensayos de capacidad. Las capacidades configuradas no se tocan. Si hay ensayos, antes quedan en respaldos.
do $$
begin
  if exists (select 1 from public.silos_ensayos) or exists (select 1 from public.silos_capacidades where desde is not null) then
    create schema if not exists respaldos;
    revoke all on schema respaldos from public, anon, authenticated;
    create table respaldos.silos_capacidad_20280723 as
      select 'ensayo' as clase, id, to_jsonb(e) as datos from public.silos_ensayos e union all select 'capacidad', id, to_jsonb(c) from public.silos_capacidades c;
    revoke all on respaldos.silos_capacidad_20280723 from public, anon, authenticated;
  end if;
end $$;
drop trigger silos_capacidad_historial on public.silos;
drop function public.anular_ensayo_silo(uuid, text);
drop function public.registrar_ensayo_silo(jsonb);
drop function public.silos_capacidad_historial();
drop table public.silos_capacidades;
drop table public.silos_ensayos;
drop function public.volumen_silo_m3(text, numeric, numeric, numeric, numeric, numeric);
