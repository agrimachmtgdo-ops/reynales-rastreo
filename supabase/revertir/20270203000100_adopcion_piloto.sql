-- Reversión de 20270203000100_adopcion_piloto.sql: quita las tres funciones del tablero de
-- adopción y las cinco metas del piloto. No toca ningún otro dato.
set search_path = public, extensions;

drop function if exists public.adopcion_piloto(date, date);
drop function if exists public.fijar_metas_adopcion(numeric, numeric, numeric, numeric, numeric);
drop function if exists public.metas_adopcion();
delete from public.configuracion where clave in (
  'meta_adopcion_viajes_pct', 'meta_adopcion_gps_pct', 'meta_adopcion_ticket_pct',
  'meta_adopcion_prueba_pct', 'meta_adopcion_documentos_pct');
