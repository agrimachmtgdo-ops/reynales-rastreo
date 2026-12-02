-- Revierte 20270120000100_almacen_patio: la llegada vuelve a ser solo de logística o el administrador.
-- Quita los umbrales del semáforo (el panel usa 2 h y 4 h por defecto). No toca las llegadas registradas.

drop function if exists public.fijar_espera_almacen(integer, integer);
delete from public.configuracion where clave in ('almacen_espera_amarilla_min', 'almacen_espera_roja_min');

create or replace function public.registrar_llegada(p_asignacion uuid, p_momento timestamptz default now())
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran llegadas.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if a.tramo <> 1 then raise exception 'La llegada a fábrica es solo para camiones del primer tramo.'; end if;
  update public.asignaciones set llegada_fabrica = least(coalesce(p_momento, now()), now()) where id = a.id;
end $$;

revoke execute on function public.registrar_llegada(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada(uuid, timestamptz) to authenticated;
