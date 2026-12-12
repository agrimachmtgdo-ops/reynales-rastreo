-- Ficha del cliente con ciudad (pedido de Ronald, 12-dic-2026): la ciudad pasa a ser un campo propio del cliente.
-- La proforma y el contrato la ponen junto a la dirección del comprador. Antes la ciudad se buscaba en la dirección,
-- después de una coma (regla D1/E5); esa regla se conserva para los clientes que ya la escribieron así.
-- No cambia datos: la columna nueva queda vacía en todos los clientes.
-- Reversión: supabase/revertir/20271004000100_cliente_ciudad.sql
set search_path = public, extensions;

alter table public.clientes add column if not exists ciudad text;
comment on column public.clientes.ciudad is 'Ciudad del comprador (y región si hace falta); sale en la proforma y el contrato junto a la dirección.';

-- E5 · Datos que faltan para el contrato: la ciudad cuenta si está en su campo o, como antes, en la dirección tras una coma.
create or replace function public.cliente_faltantes_contrato(p_cliente uuid)
returns text[] language sql stable security definer
set search_path = public as $$
  select array_remove(array[
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is null then 'dirección' end,
    case when nullif(btrim(coalesce(cli.ciudad, '')), '') is null
          and (select count(*) from unnest(string_to_array(coalesce(cli.direccion, ''), ',')) x where btrim(x) <> '') < 2
         then 'la ciudad' end,
    case when nullif(btrim(coalesce(cli.nit_ruc, '')), '') is null then 'NIT/RUC' end,
    case when not exists (select 1 from public.clientes_contactos k where k.cliente_id = cli.id and k.puede_firmar)
         then 'un contacto marcado «Puede firmar»' end], null)
  from public.clientes cli where cli.id = p_cliente
$$;
comment on function public.cliente_faltantes_contrato(uuid) is 'E5 + ciudad: datos del cliente que faltan para generar el contrato (vacío = completo).';
revoke all on function public.cliente_faltantes_contrato(uuid) from public, anon;
grant execute on function public.cliente_faltantes_contrato(uuid) to authenticated;
