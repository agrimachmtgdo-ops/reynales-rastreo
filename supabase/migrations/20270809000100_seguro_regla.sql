-- I3 · Seguro coherente con la regla Incoterms (revisión del módulo de cotización del 12-dic-2026).
-- En CIF y CIP el seguro es obligación del vendedor (Incoterms® 2020): en un borrador con esas reglas el seguro
-- queda fijo «Por cuenta del vendedor» aunque el panel envíe otro valor. Las demás reglas no cambian.
-- Solo actúa sobre borradores: las cotizaciones ya emitidas no cambian.
-- Reversión: supabase/revertir/20270809000100_seguro_regla.sql
set search_path = public, extensions;

create or replace function public.cotizacion_seguro_regla()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.estado = 'borrador' and upper(coalesce(new.incoterm, '')) in ('CIF', 'CIP') then
    new.seguro := 'vendedor';
  end if;
  return new;
end $$;

drop trigger if exists cotizacion_seguro_regla on public.cotizaciones;
create trigger cotizacion_seguro_regla before insert or update of seguro, incoterm, estado on public.cotizaciones
  for each row execute function public.cotizacion_seguro_regla();

revoke all on function public.cotizacion_seguro_regla() from public, anon, authenticated;
