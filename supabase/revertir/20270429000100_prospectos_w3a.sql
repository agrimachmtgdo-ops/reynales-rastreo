-- Reversión de 20270429000100_prospectos_w3a.sql.
-- Se detiene si ya hay prospectos cargados (no borra datos de nadie): primero hay que decidir qué hacer con ellos.
-- Devuelve wa_guardar_prospecto a su versión de W2d (escribe en wa_prospectos). Los clientes creados con
-- «Cotizar» y las conversaciones unidas a ellos se quedan.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.prospectos
              where conversacion_id is null
                 or conversacion_id not in (select conversacion_id from public.wa_prospectos)) then
    raise exception 'Hay prospectos registrados después de W3a; la reversión se detiene para no perderlos.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'prospectos-revisar-diario';
  end if;
end
$cron$;

create or replace function public.wa_guardar_prospecto(
  p_conversacion uuid, p_empresa text, p_pais text, p_camiones_mes numeric, p_producto uuid,
  p_temperatura text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_temperatura not in ('caliente', 'calificado', 'por_aclarar') then raise exception 'Estado del prospecto no válido.'; end if;
  insert into public.wa_prospectos (conversacion_id, empresa, pais, camiones_mes, producto_id, temperatura, nota, creado_por)
  values (p_conversacion, nullif(btrim(p_empresa), ''), nullif(btrim(p_pais), ''), p_camiones_mes, p_producto, p_temperatura,
          nullif(btrim(p_nota), ''), auth.uid())
  on conflict (conversacion_id) do update
    set empresa = excluded.empresa, pais = excluded.pais, camiones_mes = excluded.camiones_mes, producto_id = excluded.producto_id,
        temperatura = excluded.temperatura, nota = excluded.nota, actualizado_en = now();
  update public.wa_conversaciones set tipo_contacto = 'prospecto', actualizado_en = now()
   where id = p_conversacion and cliente_id is null and tipo_contacto is distinct from 'prospecto';
end $$;
revoke all on function public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text) from public, anon;
grant execute on function public.wa_guardar_prospecto(uuid, text, text, numeric, uuid, text, text) to authenticated;

drop function if exists public.prospectos_revisar();
drop function if exists public.prospecto_cotizar(uuid);
drop function if exists public.prospecto_duplicados(uuid, text, text, text);
drop function if exists public.prospecto_contacto_quitar(uuid);
drop function if exists public.prospecto_contacto_guardar(uuid, uuid, text, text, text, text, boolean);
drop function if exists public.prospecto_asignar(uuid, uuid);
drop function if exists public.prospecto_tomar(uuid);
drop function if exists public.prospecto_estado(uuid, text, text, text);
drop function if exists public.prospecto_guardar(uuid, jsonb);
drop function if exists public.prospecto_texto(jsonb, text);
drop function if exists public.prospecto_anotar(uuid, text);
drop function if exists public.prospecto_exigir(uuid);
drop table if exists public.prospectos_historial;
drop table if exists public.prospectos_contactos;
drop table if exists public.prospectos;
drop function if exists public.prospecto_puede_ver(uuid);
