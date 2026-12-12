-- Crudos de la SUNAT · más llamadas el martes y un rezago el miércoles (revisión del PR #373, 12-dic-2026).
--
-- Antes: la lectura semanal de la SUNAT (tarea «mercado-sunat») corría el martes a las 12, 16 y 22 UTC (08:00, 12:00 y
-- 18:00 de La Paz). Para no quedarse sin memoria, la función ahora lee en la práctica un archivo por llamada (ma y
-- luego mb), así que de las tres llamadas solo quedaba una de reserva.
--
-- Ahora:
--   * «mercado-sunat»: el martes cada 2 horas de 12 a 22 UTC (08:00, 10:00, …, 18:00 de La Paz), seis llamadas.
--   * «mercado-sunat-rezago» (nueva): el miércoles a las 12 y 18 UTC (08:00 y 14:00 de La Paz), con el mismo comando,
--     por si la SUNAT publica tarde o alguna llamada del martes falló. pg_cron lleva un solo horario por tarea: por eso
--     es otra fila de la lista. Es del mismo módulo (inteligencia_mercado): cambiar_modulo la prende y apaga con la otra.
--   Una llamada sin nada pendiente solo abre la página de bases de Aduanet: es barata.
--
-- Se puede aplicar más de una vez. La dirección de la base no se escribe (public.url_proyecto(), como en
-- 20271002000100_base_nueva.sql): el rezago copia el comando que ya tiene «mercado-sunat» en la lista.
-- Si «mercado-sunat» está apagada en la lista (encendida = false), el rezago nace apagado también.
--
-- Reversión: supabase/revertir/20271005000100_mercado_sunat_horario.sql

update public.tareas_programadas
   set horario = '0 12-22/2 * * 2',
       descripcion = 'Lee las importaciones publicadas por la SUNAT (martes cada 2 horas, 08:00 a 18:00 La Paz).',
       actualizado_en = now()
 where nombre = 'mercado-sunat'
   and (horario is distinct from '0 12-22/2 * * 2'
        or descripcion is distinct from 'Lee las importaciones publicadas por la SUNAT (martes cada 2 horas, 08:00 a 18:00 La Paz).');

insert into public.tareas_programadas (nombre, modulo, horario, comando, encendida, descripcion)
select 'mercado-sunat-rezago', tp.modulo, '0 12,18 * * 3', tp.comando, tp.encendida,
       'Rezago de la lectura de la SUNAT (miércoles 08:00 y 14:00 La Paz): lo que el martes no alcanzó.'
  from public.tareas_programadas tp
 where tp.nombre = 'mercado-sunat'
on conflict (nombre) do update
   set modulo = excluded.modulo, horario = excluded.horario, comando = excluded.comando,
       descripcion = excluded.descripcion, actualizado_en = now()
 where (tareas_programadas.modulo, tareas_programadas.horario, tareas_programadas.comando, tareas_programadas.descripcion)
       is distinct from (excluded.modulo, excluded.horario, excluded.comando, excluded.descripcion);

-- Deja pg_cron igual a la lista (si el módulo está apagado o falta la dirección de la base, no programa nada).
do $$ begin perform public.programar_tareas(); end $$;
