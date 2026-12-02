-- Plan de producción P0: producto base (variantes).
-- Una variante (ej. «Soya en grano C-1») cuenta para los pedidos de su producto base («Soya en grano»):
-- en la cobertura del Programa, en el plan de producción y al cargar lotes en Almacén.
-- Reversión: supabase/revertir/20270131000100_producto_base.sql

alter table public.productos
  add column if not exists producto_base_id uuid references public.productos(id) on delete set null;

alter table public.productos drop constraint if exists productos_base_distinto_ck;
alter table public.productos
  add constraint productos_base_distinto_ck check (producto_base_id is null or producto_base_id <> id);

create index if not exists productos_producto_base_idx on public.productos(producto_base_id) where producto_base_id is not null;

comment on column public.productos.producto_base_id is
  'Producto base del que es variante (ej. Soya en grano C-1 → Soya en grano). Un solo nivel: la base no tiene base.';

-- Un solo nivel: la base no puede ser a su vez variante, y un producto con variantes no puede pasar a ser variante.
create or replace function public.productos_validar_base()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.producto_base_id is null then
    return new;
  end if;
  if exists (select 1 from public.productos b where b.id = new.producto_base_id and b.producto_base_id is not null) then
    raise exception 'El producto base elegido ya es variante de otro producto. Elija el producto principal.';
  end if;
  if exists (select 1 from public.productos v where v.producto_base_id = new.id) then
    raise exception 'Este producto tiene variantes: no puede ser variante de otro.';
  end if;
  return new;
end;
$$;

drop trigger if exists productos_validar_base on public.productos;
create trigger productos_validar_base
  before insert or update of producto_base_id on public.productos
  for each row execute function public.productos_validar_base();

-- Datos de hoy (aprobado por Ronald 2026-12-02): «Soya en grano C-1/C-2/C-3» son variantes de «Soya en grano».
update public.productos v
   set producto_base_id = b.id
  from public.productos b
 where b.nombre = 'Soya en grano'
   and b.producto_base_id is null
   and v.nombre ~ '^Soya en grano C-[0-9]+$'
   and v.producto_base_id is null;
