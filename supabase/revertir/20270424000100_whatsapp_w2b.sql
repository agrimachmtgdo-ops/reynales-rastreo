-- Reversión de W2b: quita las cuatro funciones de lectura de la bandeja. No toca datos.
drop function if exists public.wa_ultimos_mensajes(uuid[]);
drop function if exists public.wa_esperas();
drop function if exists public.wa_estado_bandeja();
drop function if exists public.wa_equipo();
