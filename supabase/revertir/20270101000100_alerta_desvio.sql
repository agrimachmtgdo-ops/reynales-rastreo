-- Reversión de 20270101000100_alerta_desvio.sql: quita la alerta de desvío y de detención larga.
-- Las alertas ya registradas quedan en el historial de eventos (no se borran).
set search_path = public, extensions;

drop trigger posiciones_alerta_desvio on public.posiciones;
drop trigger asignaciones_cerrar_desvio on public.asignaciones;
drop function public.trg_alerta_desvio();
drop function public.trg_cerrar_desvio();
drop function public.fuera_de_corredor(uuid, extensions.geography);
drop function public.ruta_referencia_camion(uuid);
drop function public.config_entero(text, integer);
delete from public.configuracion where clave in ('desvio_corredor_m', 'desvio_viajes_minimos', 'detencion_larga_min');
alter table public.asignaciones drop column desvio_desde;
