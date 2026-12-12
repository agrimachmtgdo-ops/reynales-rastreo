-- Reversión de I7 · Embarques parciales. Vuelve cotizacion_entrega a la de I6 y quita las columnas.
-- Se niega si alguna cotización emitida ya tiene dato de embarques parciales (se perdería): revíselas antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where emitida_en is not null and (embarques_parciales is not null or embarques_parciales_detalle is not null)) then
    raise exception 'Hay cotizaciones con embarques parciales anotados: la reversión borraría ese dato. Revíselas antes de revertir.';
  end if;
end $$;

drop trigger if exists cotizacion_parciales_heredar on public.cotizaciones;
drop function if exists public.cotizacion_parciales_heredar();

-- cotizacion_entrega como la dejó I6 (puerto de embarque y lugar de carga).
create or replace function public.cotizacion_entrega(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_puerto uuid := nullif(p_datos ->> 'puerto_embarque_id', '')::uuid;
  v_carga uuid := nullif(p_datos ->> 'lugar_carga_id', '')::uuid;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
  if not public.es_regla_maritima(c.incoterm) then
    v_puerto := null;
  elsif v_puerto is not null and not exists (select 1 from public.ubicaciones where id = v_puerto) then
    raise exception 'El puerto de embarque elegido no existe.';
  end if;
  if p_datos ? 'lugar_carga_id' then
    if v_carga is null then raise exception 'Elija el lugar de carga.'; end if;
    if not exists (select 1 from public.ubicaciones where id = v_carga) then raise exception 'El lugar de carga elegido no existe.'; end if;
    if not exists (select 1 from public.ubicaciones where id = v_carga and pais = 'BO') then
      raise exception 'El lugar de carga debe estar en Bolivia (una planta u otro lugar de origen).';
    end if;
  else
    v_carga := c.lugar_carga_id;
  end if;
  update public.cotizaciones set puerto_embarque_id = v_puerto, lugar_carga_id = v_carga where id = p_id;
end $$;

alter table public.cotizaciones drop column if exists embarques_parciales_detalle;
alter table public.cotizaciones drop column if exists embarques_parciales;
