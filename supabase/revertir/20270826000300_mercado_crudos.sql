-- Reversión de 20270826000300_mercado_crudos.sql (C0 parte A): deja de guardar los archivos crudos.
-- Borra la tarea temporal del barrido, las alarmas, las funciones, la tabla de fallos y los ajustes
-- «mercado_crudo_*», y deja estado_mercado() y alarmas_fuentes() como antes.
--
-- Lo que NO borra, para no perder lo único que no se puede recuperar:
--   * El almacenamiento «mercado-crudo» (ni sus archivos). En Supabase no se puede borrar por SQL:
--     storage.buckets y storage.objects tienen un disparador (protect_delete) que rechaza cualquier
--     DELETE directo. Si de verdad se quiere borrar, se vacía y se borra desde el panel de Supabase
--     (Storage → mercado-crudo → Delete bucket).
--   * La tabla mercado_crudos si tiene filas: es el índice de lo guardado (archivo, semana, SHA-256 y
--     ruta de cada crudo). Queda con un aviso; si se vuelve a aplicar la migración, la usa tal como está.
--     Para borrarla de verdad: drop table public.mercado_crudos;
-- Antes de revertir, vuelva a publicar la versión anterior de la función mercado-sunat.
set search_path = public, extensions;
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-crudos';
  end if;
end
$cron$;

-- Centro de alarmas: la fuente vuelve a la de M3c.
delete from public.alarma_eventos where alarma_id in (select id from public.alarmas where tipo in ('mercado_crudo_atrasado', 'mercado_crudo_fallido'));
delete from public.alarmas where tipo in ('mercado_crudo_atrasado', 'mercado_crudo_fallido');
delete from public.alarma_tipos where tipo in ('mercado_crudo_atrasado', 'mercado_crudo_fallido');
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado.
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

-- Estado del mercado como en M1.
create or replace function public.estado_mercado()
returns jsonb language sql stable security definer
set search_path = public as $$
  with u as (select * from public.mercado_lecturas order by leido_en desc limit 1),
       ok as (select max(leido_en) as en from public.mercado_lecturas where ok),
       hoy as (select (now() at time zone 'America/La_Paz') as ahora)
  select jsonb_build_object(
    'ultima_lectura', (select jsonb_build_object('leido_en', u.leido_en, 'ok', u.ok, 'archivo', u.archivo, 'mensaje', u.mensaje) from u),
    'ultima_lectura_ok', (select en from ok),
    'ultima_semana', (select max(semana) filter (where ok) from public.mercado_lecturas),
    'declaraciones', (select count(*) from public.mercado_importaciones),
    'desde', (select min(fecha_numeracion) from public.mercado_importaciones),
    'hasta', (select max(fecha_numeracion) from public.mercado_importaciones),
    'alerta', coalesce((select not u.ok from u), false)
              or ((select en from ok) is not null
                  and (select extract(isodow from ahora) >= 3 from hoy)
                  and (select en from ok) < now() - interval '9 days')
  )
  where public.puede_ver_mercado()
$$;
revoke all on function public.estado_mercado() from public, anon;
grant execute on function public.estado_mercado() to authenticated;

drop function if exists public.mercado_crudo_atraso();
drop function if exists public.mercado_crudo_terminar_barrido();
drop function if exists public.mercado_crudo_procesado(bigint, boolean, text);
drop function if exists public.mercado_crudo_registrar(text, text, text, bigint, text, text, text);
drop function if exists public.mercado_crudo_fallo(text, text, text, text);
drop function if exists public.mercado_crudo_barrido_estado(text);
drop function if exists public.mercado_crudo_reintentar(text, text);
drop function if exists public.mercado_semana_orden(text);
drop table if exists public.mercado_crudo_fallos;
delete from public.configuracion where clave in ('mercado_crudo_desde', 'mercado_crudo_max_fallos', 'mercado_crudo_barrido_hasta');

-- La tabla mercado_crudos solo se borra si está vacía.
do $$
declare n bigint;
begin
  if to_regclass('public.mercado_crudos') is null then return; end if;
  select count(*) into n from public.mercado_crudos;
  if n = 0 then
    drop table public.mercado_crudos;
  else
    raise notice 'mercado_crudos tiene % filas (el índice de los crudos guardados): NO se borra. Para borrarla: drop table public.mercado_crudos;', n;
  end if;
end $$;
-- (El almacenamiento «mercado-crudo» no se toca: ver arriba.)
