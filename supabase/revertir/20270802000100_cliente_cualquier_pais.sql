-- Reversión de 20270802000100_cliente_cualquier_pais.sql
-- Vuelve a limitar el país del cliente a Bolivia, Perú y Chile.
-- Se detiene sin cambiar nada si ya hay clientes de otros países: primero hay que
-- cambiarles el país (o dejarlos como están y no revertir).
set search_path = public, extensions;

do $$
declare v_lista text;
begin
  select string_agg(razon_social || ' (' || pais || ')', ', ' order by razon_social) into v_lista
    from public.clientes where pais not in ('BO', 'PE', 'CL');
  if v_lista is not null then
    raise exception 'No se puede revertir: hay clientes de otros países: %', v_lista;
  end if;
end $$;

alter table public.clientes drop constraint clientes_pais_check;
alter table public.clientes add constraint clientes_pais_check check (pais in ('BO', 'PE', 'CL'));
comment on column public.clientes.pais is null;
