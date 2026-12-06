-- Reversión de 20270530000100_whatsapp_a1 (análisis 24/7 y horario con tramos).
-- Vuelve al horario de un tramo por día (8–18 y sábado 8–12) y a las funciones de P1/W2d. Los análisis se borran.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-analizar-1-min';
  end if;
end
$cron$;
drop function if exists public.wa_resumen_cerrado();
drop function if exists public.wa_analisis_configurar(boolean, numeric);
drop function if exists public.wa_analisis_estado();
drop function if exists public.wa_analisis_corregir(uuid, text, text, text, text);
drop function if exists public.wa_analisis_error(uuid, text, integer, integer);
drop function if exists public.wa_analisis_guardar(uuid, jsonb);
drop function if exists public.wa_analisis_motivo_urgente(uuid, text, text);
drop function if exists public.wa_analisis_tomar(integer);
drop function if exists public.wa_pedidos_activos(uuid);
drop function if exists public.wa_analisis_gasto_mes();
drop function if exists public.wa_analisis_hay_pendientes();
drop function if exists public.wa_analisis_candidatas();
drop table if exists public.wa_analisis;
drop function if exists public.wa_analisis_config();
delete from public.configuracion where clave = 'whatsapp_analisis';
delete from public.wa_sin_respuesta where motivo = 'analisis';
alter table public.wa_sin_respuesta drop constraint if exists wa_sin_respuesta_motivo_check;
alter table public.wa_sin_respuesta add constraint wa_sin_respuesta_motivo_check
  check (motivo in ('cerro', 'llamada', 'otro_numero', 'otro', 'automatico'));

update public.configuracion set valor = '{"1": ["08:00","18:00"], "2": ["08:00","18:00"], "3": ["08:00","18:00"],
  "4": ["08:00","18:00"], "5": ["08:00","18:00"], "6": ["08:00","12:00"]}'::jsonb where clave = 'whatsapp_horario';

create or replace function public.minutos_laborales(p_desde timestamptz, p_hasta timestamptz)
returns numeric language plpgsql stable
set search_path = public as $$
declare
  v_horario jsonb := coalesce((select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_dia date;
  v_tramo jsonb;
  v_ini timestamptz;
  v_fin timestamptz;
  v_total numeric := 0;
begin
  if p_desde is null or p_hasta is null or p_hasta <= p_desde then return 0; end if;
  for v_dia in
    select generate_series((p_desde at time zone 'America/La_Paz')::date,
                           least((p_hasta at time zone 'America/La_Paz')::date, (p_desde at time zone 'America/La_Paz')::date + 120),
                           interval '1 day')::date
  loop
    continue when exists (select 1 from public.feriados f where f.fecha = v_dia);
    v_tramo := v_horario -> extract(isodow from v_dia)::int::text;
    continue when v_tramo is null or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) < 2;
    v_ini := (v_dia + (v_tramo ->> 0)::time) at time zone 'America/La_Paz';
    v_fin := (v_dia + (v_tramo ->> 1)::time) at time zone 'America/La_Paz';
    v_total := v_total + greatest(0, extract(epoch from (least(v_fin, p_hasta) - greatest(v_ini, p_desde)))) / 60;
  end loop;
  return round(v_total, 1);
end $$;

drop function if exists public.wa_proxima_apertura();
create or replace function public.wa_proxima_apertura()
returns timestamptz language plpgsql stable
set search_path = public as $$
declare
  v_horario jsonb := coalesce((select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_dia date;
  v_tramo jsonb;
  v_ini timestamptz;
  v_fin timestamptz;
begin
  for i in 0..14 loop
    v_dia := v_hoy + i;
    continue when exists (select 1 from public.feriados f where f.fecha = v_dia);
    v_tramo := v_horario -> extract(isodow from v_dia)::int::text;
    continue when v_tramo is null or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) < 2;
    v_ini := (v_dia + (v_tramo ->> 0)::time) at time zone 'America/La_Paz';
    v_fin := (v_dia + (v_tramo ->> 1)::time) at time zone 'America/La_Paz';
    if now() >= v_ini and now() < v_fin then return null; end if;
    if v_ini > now() then return v_ini; end if;
  end loop;
  return null;
end $$;

revoke all on function public.wa_proxima_apertura() from public, anon;
grant execute on function public.wa_proxima_apertura() to authenticated;

create or replace function public.wa_guardar_reglas(
  p_horario jsonb, p_aviso_min integer, p_escalar_min integer, p_escalar_a uuid,
  p_fuera_texto text, p_fuera_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_dia text;
  v_tramo jsonb;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p_horario is not null then
    if jsonb_typeof(p_horario) <> 'object' then raise exception 'Horario no válido.'; end if;
    for v_dia, v_tramo in select * from jsonb_each(p_horario) loop
      if v_dia !~ '^[1-7]$' or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) <> 2
         or (v_tramo ->> 0) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or (v_tramo ->> 1) !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
         or (v_tramo ->> 0)::time >= (v_tramo ->> 1)::time then
        raise exception 'Horario no válido para el día %: la hora de cierre debe ser después de la de apertura.', v_dia;
      end if;
    end loop;
    insert into public.configuracion (clave, valor) values ('whatsapp_horario', p_horario)
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_aviso_min is not null or p_escalar_min is not null then
    if coalesce(p_aviso_min, 15) not between 5 and 120 or coalesce(p_escalar_min, 45) not between 10 and 240
       or coalesce(p_escalar_min, 45) <= coalesce(p_aviso_min, 15) then
      raise exception 'Los minutos de escalada deben ser más que los de aviso (aviso 5–120, escalada 10–240).';
    end if;
    insert into public.configuracion (clave, valor) values
      ('whatsapp_alerta_min', to_jsonb(coalesce(p_aviso_min, 15))), ('whatsapp_escalar_min', to_jsonb(coalesce(p_escalar_min, 45)))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_escalar_a is not null then
    if not exists (select 1 from public.usuarios where id = p_escalar_a and activo
                     and perfiles && array['comercial', 'gerencia', 'administrador']) then
      raise exception 'La escalada debe ir a alguien de comercial, gerencia o administración.';
    end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_escalar_a', to_jsonb(p_escalar_a::text))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_fuera_texto is not null then
    if length(btrim(p_fuera_texto)) not between 20 and 1000 then raise exception 'El mensaje fuera de horario debe tener entre 20 y 1000 caracteres.'; end if;
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario', to_jsonb(btrim(p_fuera_texto)))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
  if p_fuera_activo is not null then
    insert into public.configuracion (clave, valor) values ('whatsapp_fuera_horario_activo', to_jsonb(p_fuera_activo))
    on conflict (clave) do update set valor = excluded.valor;
  end if;
end $$;

drop function if exists public.wa_periodo_cerrado();
drop function if exists public.wa_en_horario(timestamptz);
drop function if exists public.wa_tramos_horario(date, date);
