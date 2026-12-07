-- Reversión de Pedidos · Entrega 2 (20270615000100_pedidos_e2).
-- Vuelve al 3 % fijo, a «Prof. …» como orden de compra, a confirmar sin orden de compra y a
-- dejar sin comercial a los clientes de un comercial desactivado. No borra pedidos ni clientes.
set search_path = public, extensions;

create or replace function pg_temp.parchear(p_funcion text, p_viejo text, p_nuevo text, p_todas boolean default false)
returns void language plpgsql as $$
declare
  v_src text := pg_get_functiondef(p_funcion::regprocedure);
begin
  if position(p_viejo in v_src) = 0 then
    raise exception 'La función % cambió (falta «%»).', p_funcion, p_viejo;
  end if;
  execute replace(v_src, p_viejo, p_nuevo);
end $$;

select pg_temp.parchear('public.guardar_programa(uuid,jsonb,timestamptz,text)',
  'p.toneladas * (1 + public.tolerancia_pedido(p.id))', 'p.toneladas * 1.03', true);
select pg_temp.parchear('public.guardar_programa(uuid,jsonb,timestamptz,text)',
  'raise exception ''El programa suma % t y el pedido es de % t (se acepta hasta % %% más, la tolerancia del pedido).'',
      v_total, p.toneladas, trim_scale(round(public.tolerancia_pedido(p.id) * 100, 1));',
  'raise exception ''El programa suma % t y el pedido es de % t (se acepta hasta 3 %% más por el peso real de cada camión).'',
      v_total, p.toneladas;');
select pg_temp.parchear('public.reprogramar_envio(uuid,date,numeric,text,text,boolean)',
  'p.toneladas * (1 + public.tolerancia_pedido(p.id))', 'p.toneladas * 1.03');
select pg_temp.parchear('public.ajustar_pedido(uuid,jsonb)',
  'v_ton * (1 + public.tolerancia_pedido(p.id))', 'v_ton * 1.03');
select pg_temp.parchear('public.ajustar_pedido(uuid,jsonb)',
  'if v_ton < 1 or v_ton > 100000 then raise exception ''Revise las toneladas: el pedido va de 1 a 100.000 t (escribió %).'', v_ton; end if;',
  'if v_ton > 100000 then raise exception ''Revise las toneladas: % t es demasiado.'', v_ton; end if;');
select pg_temp.parchear('public.recalcular_estado_pedido(uuid)',
  'p.toneladas * (1 - public.tolerancia_pedido(p.id))', 'p.toneladas * 0.97');
select pg_temp.parchear('public.reporte_cumplimiento(date,date,uuid,text)',
  'p.codigo as pedido_codigo, p.tolerancia_pct as tol_pedido,', 'p.codigo as pedido_codigo,');
select pg_temp.parchear('public.reporte_cumplimiento(date,date,uuid,text)',
  'cl.toneladas_comp * coalesce(cl.tol_pedido, v_tol_pct) / 100', 'cl.toneladas_comp * v_tol_pct / 100');
select pg_temp.parchear('public.guardar_condiciones_pedido(uuid,jsonb)',
  'if v_precio < 50 then
    raise exception ''Revise el precio: % por tonelada es muy bajo. Si es mil trescientos noventa y cinco, escriba 1395 o 1.395.'', v_precio;
  end if;
  if v_precio > 100000 then raise exception ''Revise el precio: % por tonelada es demasiado alto.'', v_precio; end if;
  if v_tol is not null and (v_tol < 0 or v_tol > 20) then
    raise exception ''La tolerancia va de 0 %% a 20 %% (escribió % %%).'', v_tol;
  end if;', '');
select pg_temp.parchear('public.generar_pedido_cotizacion(uuid)',
  '''orden_compra'', null,',
  '''orden_compra'', ''Prof. '' || v_codigo || case when v_varias then ''-'' || r.orden else '''' end,');
select pg_temp.parchear('public.guardar_personal(uuid,text,text[],boolean)',
  'if exists (select 1 from public.clientes where comercial_id = p_usuario) then
      raise exception ''CARTERA_PENDIENTE: % tiene % clientes a su cargo. Reasígnelos a otro comercial con «Reasignar cartera» antes de quitarle el perfil o desactivarlo.'',
        trim(p_nombre), (select count(*) from public.clientes where comercial_id = p_usuario);
    end if;',
  'update public.clientes set comercial_id = null where comercial_id = p_usuario;');

select pg_temp.parchear('public.trg_clientes_comercial()',
  'if not public.es_administrador() and auth.uid() is not null
       and not (tg_op = ''UPDATE'' and old.comercial_id is null and new.comercial_id = auth.uid()
                and current_setting(''reynales.primer_pedido'', true) = ''si'') then',
  'if not public.es_administrador() and auth.uid() is not null then');

drop function if exists public.confirmar_pedido(uuid, text);
create or replace function public.confirmar_pedido(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.pedidos;
begin
  select * into v from public.pedidos where id = p_pedido for update;
  if v.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_editar_pedidos(v.cliente_id) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden confirmar sus pedidos.' using errcode = '42501';
  end if;
  if v.estado <> 'borrador' then raise exception 'El pedido ya estaba confirmado o cancelado.'; end if;
  update public.pedidos set estado = 'confirmado', confirmado_en = now(), confirmado_por = auth.uid(), actualizado_en = now()
   where id = p_pedido;
end $$;
revoke execute on function public.confirmar_pedido(uuid) from public, anon;
grant execute on function public.confirmar_pedido(uuid) to authenticated;

-- guardar_pedido de Pedidos · Entrega 1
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
      raise exception 'El pedido ya está confirmado: use «Ajustar toneladas o plazo» en su ficha.';
    end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then
      raise exception 'Solo el administrador o el comercial de este cliente pueden cambiar sus pedidos.' using errcode = '42501';
    end if;
    if v_hasta is distinct from v_actual.entrega_hasta and v_hasta < public.hoy_la_paz() then
      raise exception 'La fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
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
    if v_hasta < public.hoy_la_paz() then
      raise exception 'La fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
    end if;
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

drop function if exists public.reasignar_cartera(uuid, uuid);
drop function if exists public.anotar_orden_compra(uuid, text);
drop trigger if exists condiciones_pedido_tolerancia on public.condiciones_pedido;
drop function if exists public.trg_condiciones_tolerancia();
drop function if exists public.tolerancia_pedido(uuid);
alter table public.pedidos drop column if exists tolerancia_pct;
