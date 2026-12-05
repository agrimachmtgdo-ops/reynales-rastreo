-- Reversión de 20270227000100_producto_nombre_documentos.sql: los documentos vuelven a usar el nombre corto.
alter table public.productos drop column nombre_documentos;
