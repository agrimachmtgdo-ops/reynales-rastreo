-- Reversión de 20270105000100_salud_telefono.sql (app de choferes A1: salud del teléfono).
-- Los teléfonos con la app 0.2.0 vuelven solos a la función anterior (registrar_posiciones).
-- Se pierde el último estado guardado de cada teléfono (versión, batería, GPS, permiso).
set search_path = public, extensions;

drop function if exists public.registrar_posiciones_v2(uuid, jsonb, jsonb);
delete from public.configuracion where clave in ('app_chofer_version_minima', 'app_chofer_actualizacion_critica');
alter table public.asignaciones
  drop column if exists tel_version,
  drop column if exists tel_bateria,
  drop column if exists tel_cargando,
  drop column if exists tel_gps,
  drop column if exists tel_permiso,
  drop column if exists tel_estado_en;
