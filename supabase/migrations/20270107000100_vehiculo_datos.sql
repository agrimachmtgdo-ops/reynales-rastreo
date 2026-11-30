-- Datos del camión: tipo (camión, tractocamión con semirremolque o remolque), color y modelo.
-- Columnas nuevas y opcionales: los vehículos ya registrados quedan sin estos datos.
-- Reversión: supabase/revertir/20270107000100_vehiculo_datos.sql
set search_path = public, extensions;

alter table public.vehiculos
  add column if not exists tipo text,
  add column if not exists color text,
  add column if not exists modelo text;

alter table public.vehiculos drop constraint if exists vehiculos_tipo_valido;
alter table public.vehiculos add constraint vehiculos_tipo_valido check (tipo is null or tipo in ('camion', 'trailer', 'remolque'));
alter table public.vehiculos drop constraint if exists vehiculos_color_largo;
alter table public.vehiculos add constraint vehiculos_color_largo check (color is null or char_length(color) <= 40);
alter table public.vehiculos drop constraint if exists vehiculos_modelo_largo;
alter table public.vehiculos add constraint vehiculos_modelo_largo check (modelo is null or char_length(modelo) <= 40);

comment on column public.vehiculos.tipo is 'camion (rígido), trailer (tractocamión con semirremolque) o remolque.';
comment on column public.vehiculos.color is 'Color de la cabina, como figura en el RUAT o a simple vista.';
comment on column public.vehiculos.modelo is 'Modelo del camión: año (2018) o nombre (FH 440), como figura en el RUAT.';
