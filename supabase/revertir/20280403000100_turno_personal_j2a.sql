-- Revierte 20280403000100_turno_personal_j2a (borra la asistencia anotada en los turnos).
drop function if exists public.horas_hombre_turno(uuid);
drop function if exists public.personal_turno(uuid);
drop function if exists public.fijar_personal_turno(uuid, uuid, jsonb);
drop function if exists public.personal_turno_opciones(uuid);
drop function if exists public.horas_entre(time, time);
drop function if exists public.duracion_turno_h(time, time);
drop table if exists public.turno_personal;
alter table public.turnos_planta drop column if exists equipo_id;
