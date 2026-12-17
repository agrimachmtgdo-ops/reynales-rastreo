-- Reversión de 20280323000100_personal_equipos_turno (J1 jefe de turno): quita las funciones y las tablas de
-- personal, equipos de turno y costo por hora. Borra lo que se haya cargado en ellas (copie antes si hace falta).
drop function if exists public.guardar_trabajador(uuid, text, text, text, text, uuid, text, text, text, date, boolean, uuid, uuid, text);
drop function if exists public.guardar_equipo_turno(uuid, uuid, text, uuid, uuid[], boolean);
drop function if exists public.guardar_costo_hora(text, date, numeric, numeric, text);
drop function if exists public.costo_hora_vigente(text, date);
drop table if exists public.costos_hora_categoria;
drop table if exists public.equipos_turno_integrantes;
drop table if exists public.equipos_turno;
drop table if exists public.trabajadores;
