-- Reversión de 20270321000100_tipo_cambio_bcb.sql
-- Apaga la lectura automática del BCB y vuelve a la carga manual de PR #149.
-- Los valores ya guardados en tipos_cambio (manuales y del BCB) se CONSERVAN: son datos que
-- otras pantallas ya usan. Se pierden la bitácora, el registro de lecturas y los valores en revisión.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'tipo-cambio-bcb';
  end if;
end
$cron$;

drop function if exists public.estado_tipo_cambio();
drop function if exists public.registrar_tipo_cambio_bcb(jsonb, date, date, numeric);
drop function if exists public.registrar_lectura_tc_fallida(text);
drop function if exists public.confirmar_tipo_cambio_revision(date);
drop function if exists public.fijar_tipo_cambio_dia(date, numeric, text);

-- fijar_tipo_cambio_dia(fecha, valor) como en 20270207000100.
create or replace function public.fijar_tipo_cambio_dia(p_fecha date, p_valor numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el tipo de cambio.' using errcode = '42501';
  end if;
  if p_fecha is null or p_fecha > (now() at time zone 'America/La_Paz')::date + 1 or p_fecha < date '2020-01-01' then
    raise exception 'Elija una fecha válida (hasta mañana).' using errcode = '23514';
  end if;
  if p_valor is null or p_valor < 1 or p_valor > 50 then
    raise exception 'El tipo de cambio debe estar entre 1 y 50 bolivianos por dólar.' using errcode = '23514';
  end if;
  insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en, actualizado_por)
  values (p_fecha, round(p_valor, 4), now(), auth.uid())
  on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd, actualizado_en = now(), actualizado_por = auth.uid();
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('tipo_cambio_usd', to_jsonb(public.tipo_cambio_del_dia(null)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

drop trigger if exists tipos_cambio_anotar on public.tipos_cambio;
drop function if exists public.tipos_cambio_anotar();
drop table if exists public.tipos_cambio_lecturas;
drop table if exists public.tipos_cambio_bitacora;
drop table if exists public.tipos_cambio_revision;
delete from public.configuracion where clave = 'tipo_cambio_variacion_max_pct';

alter table public.tipos_cambio
  drop column if exists fuente,
  drop column if exists fecha_corte,
  drop column if exists valor_bcb,
  drop column if exists motivo;

drop policy if exists tipos_cambio_leer on public.tipos_cambio;
create policy tipos_cambio_leer on public.tipos_cambio for select to authenticated using (public.puede_ver_costos());
