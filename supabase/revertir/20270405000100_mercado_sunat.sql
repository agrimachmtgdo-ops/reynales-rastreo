-- Reversión de 20270405000100_mercado_sunat.sql
-- Apaga la lectura de la SUNAT y borra sus tablas. Se pierden los datos de mercado guardados
-- (la SUNAT solo conserva unas 8 semanas: lo más antiguo no se puede volver a leer).
-- No toca precios, cotizaciones ni ninguna otra tabla.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('mercado-sunat', 'mercado-sunat-inicial');
  end if;
end
$cron$;

drop function if exists public.estado_mercado();
drop function if exists public.mercado_terminar_carga_inicial();
drop function if exists public.mercado_registrar_lectura(text, text, text, boolean, integer, integer, integer, text);
drop function if exists public.mercado_guardar_items(text, jsonb);
drop function if exists public.mercado_guardar_importaciones(text, jsonb);
drop function if exists public.mercado_parametros();
drop table if exists public.mercado_lecturas;
drop table if exists public.mercado_items;
drop table if exists public.mercado_importaciones;
drop table if exists public.mercado_subpartidas;
drop function if exists public.puede_ver_mercado();
delete from public.configuracion where clave = 'mercado_aduanas';
