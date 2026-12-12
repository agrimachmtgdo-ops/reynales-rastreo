-- Reversión de I6 · Lugar de carga por cotización. Vuelve a cotizacion_entrega de I1 (solo puerto) y a
-- generar_pedido_cotizacion sin lugar de carga, y quita las columnas.
-- Se niega si alguna cotización o pedido ya tiene lugar de carga (se perdería): revíselos antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where lugar_carga_id is not null)
     or exists (select 1 from public.pedidos where lugar_carga_id is not null) then
    raise exception 'Hay cotizaciones o pedidos con lugar de carga: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text := pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure);
  v_de text := 'presentacion = public.presentacion_codigo(r.presentacion), lugar_carga_id = c.lugar_carga_id where id = v_pedido;';
  v_a text := 'presentacion = public.presentacion_codigo(r.presentacion) where id = v_pedido;';
begin
  if position(v_de in v_src) > 0 then execute replace(v_src, v_de, v_a); end if;
end $$;

drop trigger if exists cotizacion_exige_lugar_carga on public.cotizaciones;
drop trigger if exists cotizacion_carga_heredar on public.cotizaciones;
drop function if exists public.cotizacion_exige_lugar_carga();
drop function if exists public.cotizacion_carga_heredar();

-- cotizacion_entrega como la dejó I1 (solo el puerto de embarque).
create or replace function public.cotizacion_entrega(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_puerto uuid := nullif(p_datos ->> 'puerto_embarque_id', '')::uuid;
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
  update public.cotizaciones set puerto_embarque_id = v_puerto where id = p_id;
end $$;

alter table public.cotizaciones drop column if exists lugar_carga_id;
alter table public.pedidos drop column if exists lugar_carga_id;
