-- Reversión de 20270611000100_pedidos_e1.sql (Pedidos · Entrega 1).
-- Se detiene si ya hay pedidos cerrados con lo entregado o ajustes registrados (no se pierde historial).
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cambios_pedido) or exists (select 1 from public.pedidos where cerrado_en is not null) then
    raise exception 'Hay ajustes o cierres de pedidos registrados: respáldelos antes de revertir.';
  end if;
end $$;

-- generar_pedido_cotizacion vuelve a rechazar una cotización que ya generó pedidos (aunque estén cancelados).
do $$
declare
  v_src text;
  v_nuevo text := 'if exists (select 1 from public.cotizacion_pedidos_activos(p_id)) then';
  v_viejo text := 'if c.pedido_id is not null or exists (select 1 from public.cotizacion_lineas where cotizacion_id = p_id and pedido_id is not null) then';
begin
  select pg_get_functiondef('public.generar_pedido_cotizacion(uuid)'::regprocedure) into v_src;
  if position(v_nuevo in v_src) > 0 then execute replace(v_src, v_nuevo, v_viejo); end if;
end $$;

drop function if exists public.ajustar_pedido(uuid, jsonb);
drop function if exists public.cerrar_pedido_entregado(uuid, text, text);
drop function if exists public.reprogramar_envio(uuid, date, numeric, text, text, boolean);

create or replace function public.reprogramar_envio(
  p_envio uuid, p_fecha date, p_toneladas numeric, p_causa text, p_nota text default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  v_ton numeric := coalesce(p_toneladas, 0);
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística reprograman envíos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado not in ('pendiente', 'en_curso') then
    raise exception 'Solo se reprograman envíos confirmados y pendientes. Un envío planificado se cambia en el programa.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa del cambio.';
  end if;
  if p_causa = 'otra' and coalesce(trim(p_nota), '') = '' then
    raise exception 'Con la causa «Otra», escriba una nota que explique el cambio.';
  end if;
  if p_fecha is null then raise exception 'Elija la nueva fecha de entrega.'; end if;
  if v_ton <= 0 then v_ton := e.toneladas; end if;
  if p_fecha = e.entrega_vigente and v_ton = e.toneladas then
    raise exception 'No hay cambios: la fecha y las toneladas son las mismas.';
  end if;
  if public.toneladas_programadas(p.id, e.id) + v_ton > p.toneladas * 1.03 then
    raise exception 'Con % t el programa superaría las % t del pedido.', v_ton, p.toneladas;
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva,
                                         causa, nota, mueve_compromiso)
  values (p_envio, 'reprogramado', e.entrega_vigente, p_fecha, e.toneladas, v_ton, p_causa,
          nullif(trim(coalesce(p_nota, '')), ''), p_causa = 'cliente');
  update public.programa_envios
     set entrega_vigente = p_fecha,
         toneladas = v_ton,
         entrega_comprometida = case when p_causa = 'cliente' then p_fecha else entrega_comprometida end
   where id = p_envio;
  update public.pedidos set actualizado_en = now() where id = p.id;
end $$;
revoke execute on function public.reprogramar_envio(uuid, date, numeric, text, text) from public, anon;
grant execute on function public.reprogramar_envio(uuid, date, numeric, text, text) to authenticated;

create or replace function public.cancelar_envio(p_envio uuid, p_causa text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística cancelan envíos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado <> 'pendiente' then
    raise exception 'Solo se cancelan envíos confirmados y pendientes. Un envío planificado se quita en el programa.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa.';
  end if;
  if p_causa = 'otra' and coalesce(trim(p_nota), '') = '' then
    raise exception 'Con la causa «Otra», escriba una nota que explique la cancelación.';
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, toneladas_anterior, causa, nota, mueve_compromiso)
  values (p_envio, 'cancelado', e.entrega_vigente, e.toneladas, p_causa, nullif(trim(coalesce(p_nota, '')), ''), p_causa = 'cliente');
  update public.programa_envios set estado = 'cancelado' where id = p_envio;
  update public.pedidos set actualizado_en = now() where id = p.id;
end $$;

create or replace function public.guardar_pedido(p_pedido uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_pedido;
  v_cliente uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_incoterm text := upper(trim(coalesce(p_datos ->> 'incoterm', '')));
  v_ton numeric := nullif(p_datos ->> 'toneladas', '')::numeric;
  v_desde date := nullif(p_datos ->> 'entrega_desde', '')::date;
  v_hasta date := nullif(p_datos ->> 'entrega_hasta', '')::date;
  v_actual public.pedidos;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then
    raise exception 'Elija el cliente.';
  end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden cargar sus pedidos.' using errcode = '42501';
  end if;
  if coalesce(trim(p_datos ->> 'producto'), '') = '' then raise exception 'Escriba el producto.'; end if;
  if coalesce(v_ton, 0) <= 0 then raise exception 'Escriba las toneladas que pidió el cliente (mayor que 0).'; end if;
  if v_hasta is null then raise exception 'Elija la fecha límite de entrega que pide el cliente.'; end if;
  if v_desde is not null and v_desde > v_hasta then
    raise exception 'La fecha «desde» no puede ser posterior a la fecha límite.';
  end if;
  if not exists (select 1 from public.ubicaciones where id = nullif(p_datos ->> 'destino_id', '')::uuid) then
    raise exception 'Elija el destino.';
  end if;

  if v_id is not null then
    select * into v_actual from public.pedidos where id = v_id for update;
    if v_actual.id is null then raise exception 'No existe ese pedido.'; end if;
    if v_actual.estado <> 'borrador' then
      raise exception 'El pedido ya está confirmado: si el cliente cambió la orden, cancélelo y cárguelo de nuevo.';
    end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then
      raise exception 'Solo el administrador o el comercial de este cliente pueden cambiar sus pedidos.' using errcode = '42501';
    end if;
    if public.toneladas_programadas(v_id) > v_ton * 1.03 then
      raise exception 'El programa ya tiene % t: quite envíos antes de bajar el pedido a % t.', public.toneladas_programadas(v_id), v_ton;
    end if;
    update public.pedidos set
      cliente_id = v_cliente,
      orden_compra = nullif(trim(p_datos ->> 'orden_compra'), ''),
      producto = trim(p_datos ->> 'producto'),
      toneladas = v_ton, entrega_desde = v_desde, entrega_hasta = v_hasta,
      destino_id = (p_datos ->> 'destino_id')::uuid,
      incoterm = v_incoterm,
      hito = coalesce(nullif(p_datos ->> 'hito', ''), case when v_incoterm = 'EXW' then 'carga' else 'entrega' end),
      notas = nullif(trim(coalesce(p_datos ->> 'notas', '')), ''),
      comercial_id = coalesce((select comercial_id from public.clientes where id = v_cliente), comercial_id),
      actualizado_en = now()
     where id = v_id;
  else
    insert into public.pedidos (cliente_id, comercial_id, orden_compra, producto, toneladas, entrega_desde, entrega_hasta,
                                destino_id, incoterm, hito, notas, origen)
    values (v_cliente,
            coalesce((select comercial_id from public.clientes where id = v_cliente),
                     case when public.es_comercial() then auth.uid() end),
            nullif(trim(p_datos ->> 'orden_compra'), ''), trim(p_datos ->> 'producto'), v_ton, v_desde, v_hasta,
            (p_datos ->> 'destino_id')::uuid, v_incoterm,
            coalesce(nullif(p_datos ->> 'hito', ''), case when v_incoterm = 'EXW' then 'carga' else 'entrega' end),
            nullif(trim(coalesce(p_datos ->> 'notas', '')), ''),
            coalesce(nullif(p_datos ->> 'origen', ''), 'manual'))
    returning id into v_id;
  end if;
  return v_id;
exception
  when unique_violation then
    raise exception 'Ese cliente ya tiene un pedido con la orden de compra «%». Revise si es el mismo.', p_datos ->> 'orden_compra';
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revise los datos: hay una fecha o un número con formato incorrecto.';
end $$;

create or replace function public.recalcular_estado_pedido(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  v_despachadas numeric;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_despachadas
    from public.programa_envios where pedido_id = p_pedido and estado = 'cumplido';
  nuevo := case
    when vivos > 0 and cumplidos = vivos and v_despachadas >= p.toneladas * 0.97 then 'cumplido'
    when movidos > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $$;

drop function if exists public.puede_causa_cliente(uuid);
drop function if exists public.hoy_la_paz();
drop table if exists public.cambios_pedido;
alter table public.pedidos
  drop column if exists cierre_nota,
  drop column if exists cierre_motivo,
  drop column if exists cerrado_por,
  drop column if exists cerrado_en;
