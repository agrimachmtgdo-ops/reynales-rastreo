-- Cotizaciones · Cada cotización cerrada cuenta en su propio mes, sin mirar la última modificación.
-- La vencida cuenta por su validez (vence_el), que ya se guarda: eso lo resuelve el panel y no necesita nada de la base.
-- La perdida no guardaba cuándo se marcó: el panel usaba actualizado_en, que cambia, por ejemplo, al quitar de la ficha del cliente
--    al contacto de la cotización, y la perdida pasaba a otro mes.
-- Ahora: perdida_en guarda ese momento y ya no cambia. La migración no toca ninguna fila: en las perdidas anteriores queda vacío (el
--    panel usa la fecha de modificación, la única que tienen) y se fija con esa misma fecha si después se les cambia algo.
-- Reversión: supabase/revertir/20280823000100_cotizaciones_vencidas.sql

alter table public.cotizaciones add column perdida_en timestamptz;
comment on column public.cotizaciones.perdida_en is 'Cuándo se marcó perdida o se anuló (vacío en las anteriores a esta columna que no se tocaron). actualizado_en es solo auditoría.';

create function public.cotizacion_perdida_en() returns trigger language plpgsql set search_path = public, pg_temp as $$
begin
  new.perdida_en := case when new.estado <> 'perdida' then null
                         when tg_op = 'UPDATE' and old.estado = 'perdida' then coalesce(old.perdida_en, old.actualizado_en)
                         else now() end;
  return new;
end $$;
revoke all on function public.cotizacion_perdida_en() from public, anon, authenticated;

create trigger cotizacion_perdida_en before insert or update on public.cotizaciones
  for each row execute function public.cotizacion_perdida_en();
