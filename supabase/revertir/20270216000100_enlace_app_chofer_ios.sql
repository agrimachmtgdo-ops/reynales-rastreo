-- Revierte 20270216000100_enlace_app_chofer_ios: quita el enlace de iPhone y sus funciones.
-- No toca el enlace de la APK de Android.
drop function if exists public.fijar_enlace_app_chofer_ios(text);
drop function if exists public.enlace_app_chofer_ios();
delete from public.configuracion where clave = 'enlace_app_chofer_ios';
