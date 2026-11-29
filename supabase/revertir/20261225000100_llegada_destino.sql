-- Reversión de 20261225000100_llegada_destino.sql: quita la llegada a destino automática.
-- La columna llegada_destino se calcula de las ubicaciones guardadas, que no se tocan: si se
-- vuelve a aplicar la migración, la llegada de los viajes con señal se recalcula. Las llegadas
-- anotadas a mano por logística quedan registradas en el historial de eventos.
set search_path = public, extensions;

drop trigger posiciones_llegada_destino on public.posiciones;
drop function public.trg_llegada_destino();
drop function public.registrar_llegada_destino(uuid, timestamptz);
drop function public.es_ultimo_tramo(uuid);
drop function public.radio_llegada_destino_m();
drop function public.inicio_viaje(uuid);
delete from public.configuracion where clave = 'llegada_destino_radio_m';
alter table public.asignaciones drop column llegada_destino;
