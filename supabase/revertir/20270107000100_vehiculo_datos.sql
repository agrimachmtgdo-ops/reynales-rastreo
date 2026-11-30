-- Reversión de 20270107000100_vehiculo_datos.sql (tipo, color y modelo del camión).
-- Se pierden los tipos, colores y modelos ya anotados; placa, marca y capacidad no cambian.
set search_path = public, extensions;

alter table public.vehiculos
  drop constraint if exists vehiculos_tipo_valido,
  drop constraint if exists vehiculos_color_largo,
  drop constraint if exists vehiculos_modelo_largo,
  drop column if exists tipo,
  drop column if exists color,
  drop column if exists modelo;
