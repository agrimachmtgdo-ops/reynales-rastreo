-- Reversión de 20271228000100_reportes_paradas: quita las funciones de reportes, el control de equipo en fallas y
-- las columnas de categoría y tipo de los motivos (los eventos registrados no se tocan).
drop trigger if exists eventos_turno_equipo_falla on public.eventos_turno;
drop function if exists public.exigir_equipo_falla();
drop function if exists public.turnos_produccion(date, date, uuid);
drop function if exists public.paradas_produccion(date, date, uuid);
alter table public.motivos_planta drop constraint if exists motivos_planta_categoria_solo_parada;
alter table public.motivos_planta drop constraint if exists motivos_planta_parada_tipo_check;
alter table public.motivos_planta drop constraint if exists motivos_planta_categoria_check;
alter table public.motivos_planta drop column if exists parada_tipo, drop column if exists categoria;
