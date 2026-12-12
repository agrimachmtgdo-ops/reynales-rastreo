-- Reversión de 20271002000100_base_nueva.sql (Fase 0 · parte C).
-- Vuelve a escribir la dirección de la base dentro de cada tarea de pg_cron (la toma del secreto url_proyecto, no
-- está escrita aquí), vuelve a programar las tareas que un módulo apagado había quitado y borra las tablas
-- configuracion_modulos y tareas_programadas y sus funciones.
-- El secreto url_proyecto de Vault se deja: no molesta y no se puede saber si lo guardó esta migración o una persona.
-- Si falta el secreto, las tareas que llaman funciones del servidor quedan sin programar (se avisa).

do $revertir$
declare
  v_url text := public.url_proyecto();
  t record;
  v_comando text;
  v_sin_url text[] := '{}';
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    for t in select nombre, horario, comando from public.tareas_programadas where encendida order by nombre loop
      if position('public.url_proyecto()' in t.comando) > 0 then
        if v_url is null then
          v_sin_url := v_sin_url || t.nombre;
          perform cron.unschedule(jobid) from cron.job where jobname = t.nombre;
          continue;
        end if;
        v_comando := regexp_replace(t.comando, 'public\.url_proyecto\(\) \|\| ''', '''' || v_url, 'g');
      else
        v_comando := t.comando;
      end if;
      if exists (select 1 from cron.job where jobname = t.nombre and not active) then
        -- Pausada a mano: se le devuelve el comando de antes y sigue pausada.
        perform cron.alter_job(jobid, schedule := t.horario, command := v_comando) from cron.job where jobname = t.nombre;
      else
        perform cron.schedule(t.nombre, t.horario, v_comando);
      end if;
    end loop;
    -- Cualquier otra tarea que use url_proyecto() (por ejemplo, creada a mano) recupera la dirección escrita.
    for t in select jobid, jobname, schedule, command from cron.job where position('public.url_proyecto()' in command) > 0 loop
      if v_url is null then
        v_sin_url := v_sin_url || t.jobname;
        perform cron.unschedule(t.jobid);
      else
        -- alter_job conserva si la tarea está activa o pausada.
        perform cron.alter_job(t.jobid,
          command := regexp_replace(t.command, 'public\.url_proyecto\(\) \|\| ''', '''' || v_url, 'g'));
      end if;
    end loop;
    if cardinality(v_sin_url) > 0 then
      raise warning 'Sin el secreto url_proyecto no se pudieron reprogramar: %.', array_to_string(v_sin_url, ', ');
    end if;
  end if;
end
$revertir$;

-- La versión anterior (20270705000100_compradores_f1a.sql).
create or replace function public.mercado_terminar_carga_inicial()
returns void language plpgsql security definer
set search_path = public as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
  perform public.mercado_detectar_oportunidades();
end $$;
revoke all on function public.mercado_terminar_carga_inicial() from public, anon, authenticated;
grant execute on function public.mercado_terminar_carga_inicial() to service_role;

-- La versión anterior (20270826000300_mercado_crudos.sql).
create or replace function public.mercado_crudo_terminar_barrido()
returns void language plpgsql security definer
set search_path = public as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-crudos';
  end if;
end $$;
revoke all on function public.mercado_crudo_terminar_barrido() from public, anon, authenticated;
grant execute on function public.mercado_crudo_terminar_barrido() to service_role;

drop function if exists public.cambiar_modulo(text, boolean);
drop function if exists public.guardar_url_proyecto(text);
drop function if exists public.programar_tareas();
drop function if exists public.tarea_sin_direccion(text);
drop function if exists public.modulo_activo(text);
drop function if exists public.base_con_datos_de_trabajo();
drop table if exists public.tareas_programadas;
drop table if exists public.configuracion_modulos;
drop function if exists public.url_proyecto();
