-- Reversión de 20270214000100_fichas_especificacion.sql (ficha técnica propia, dirección del cliente).
-- Borra las fichas cargadas y la dirección de los clientes: se detiene si alguna proforma emitida ya tiene ficha.
do $$ begin
  if exists (select 1 from public.cotizaciones where ficha_id is not null) then
    raise exception 'Hay proformas emitidas con ficha técnica: la reversión borraría ese vínculo.';
  end if;
end $$;

-- Asigna número, fija tipo de cambio, exportador y vencimiento, y la deja «enviada».
create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    vence_el = public.sumar_dias_habiles(v_hoy, c.validez_dias),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador')
  where id = p_id;
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;

alter table public.cotizaciones drop column ficha_id;
drop function if exists public.guardar_ficha_especificacion(uuid, jsonb);
drop table public.fichas_especificacion;
alter table public.clientes drop column direccion;
