-- Revierte 20271004000100_cliente_ciudad: vuelve la regla E5 (ciudad solo en la dirección) y quita la columna.
-- OJO: se pierden las ciudades anotadas en el campo nuevo.
set search_path = public, extensions;

create or replace function public.cliente_faltantes_contrato(p_cliente uuid)
returns text[] language sql stable security definer
set search_path = public as $$
  select array_remove(array[
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is null then 'dirección (con ciudad)' end,
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is not null
          and (select count(*) from unnest(string_to_array(cli.direccion, ',')) x where btrim(x) <> '') < 2
         then 'la ciudad en la dirección (después de una coma)' end,
    case when nullif(btrim(coalesce(cli.nit_ruc, '')), '') is null then 'NIT/RUC' end,
    case when not exists (select 1 from public.clientes_contactos k where k.cliente_id = cli.id and k.puede_firmar)
         then 'un contacto marcado «Puede firmar»' end], null)
  from public.clientes cli where cli.id = p_cliente
$$;
comment on function public.cliente_faltantes_contrato(uuid) is 'E5: datos del cliente que faltan para generar el contrato (vacío = completo).';
revoke all on function public.cliente_faltantes_contrato(uuid) from public, anon;
grant execute on function public.cliente_faltantes_contrato(uuid) to authenticated;

alter table public.clientes drop column if exists ciudad;
