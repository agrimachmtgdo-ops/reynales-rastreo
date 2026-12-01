-- Revierte 20270117000100_enlace_app_chofer. La página /instalar vuelve a usar solo
-- NEXT_PUBLIC_ENLACE_APP_CHOFER (o avisa que pida el enlace a despacho).
drop function if exists public.fijar_enlace_app_chofer(text);
drop function if exists public.enlace_app_chofer();
delete from public.configuracion where clave = 'enlace_app_chofer';
