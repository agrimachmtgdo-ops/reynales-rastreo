-- Proforma v3 · nombre completo del producto para proforma, contrato y ficha técnica (por ejemplo
-- «Harina integral de soya (Glycine max)»). Si está vacío, los documentos usan el nombre corto.
-- Reversible: supabase/revertir/20270227000100_producto_nombre_documentos.sql
alter table public.productos
  add column nombre_documentos text check (nombre_documentos is null or length(btrim(nombre_documentos)) between 3 and 120);
comment on column public.productos.nombre_documentos is 'Nombre completo en proforma, contrato y ficha técnica; vacío = nombre corto.';

-- Harina Integral: el nombre aprobado en el diseño «Proforma PDF - v3 correcciones».
update public.productos set nombre_documentos = 'Harina integral de soya (Glycine max)'
 where nombre_documentos is null and nombre ~* '^harina integral$';
