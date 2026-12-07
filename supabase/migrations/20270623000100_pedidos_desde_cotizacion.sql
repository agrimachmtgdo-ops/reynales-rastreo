-- =============================================================================
-- Nuevo pedido · paso 2: crear desde la cotización, presentación del pedido y vínculo
-- (diseño Subframe «Nuevo pedido - v2 escritorio», aprobado el 7-dic-2026)
--
--  1. pedidos.presentacion: sacos de 50 kg, sacos de 40 kg, big bag de 1.200 kg o granel
--     (los mismos códigos de cargas_lote y tarifas_estiba). Vacía = sin dato (pedidos anteriores).
--     fijar_presentacion_pedido() la anota en un pedido abierto.
--  2. generar_pedido_cotizacion(p_id, p_entrega_hasta): la cotización trae fechas de DESPACHO;
--     ahora se puede dar la fecha límite de ENTREGA (sin ella, se usa el fin del despacho como antes).
--     Copia la presentación de cada línea al pedido.
--  3. vincular_pedido_cotizacion(): une un pedido cargado a mano con su cotización aprobada sin
--     pedido (caso 138/26 y 139/26). No crea pedidos ni cambia toneladas o fechas; copia las
--     condiciones solo si el pedido no tiene, y cierra las tareas «generar pedido» como al generarlo.
--
-- No borra datos. Reversión: supabase/revertir/20270623000100_pedidos_desde_cotizacion.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Presentación del pedido
-- ---------------------------------------------------------------------------
alter table public.pedidos add column if not exists presentacion text
  check (presentacion is null or presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel'));
comment on column public.pedidos.presentacion is
  'Presentación que pidió el cliente: saco_50, saco_40, big_bag_1200 o granel. Vacía = sin dato.';

-- Texto libre de la cotización o del producto («Sacos de 50 kg», «Granel», «Big bag») → código.
create or replace function public.presentacion_codigo(p_texto text)
returns text language sql immutable
set search_path = public as $$
  select case
    when p_texto is null or btrim(p_texto) = '' then null
    when lower(p_texto) in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then lower(p_texto)
    when lower(p_texto) like '%granel%' then 'granel'
    when lower(p_texto) ~ 'big\s*-?\s*bag|maxi\s*saco|1[\.,]?200' then 'big_bag_1200'
    when lower(p_texto) ~ '(^|\D)40\s*kg' then 'saco_40'
    when lower(p_texto) ~ '(^|\D)50\s*kg' or lower(p_texto) like '%saco%' then 'saco_50'
    else null
  end
$$;

create or replace function public.fijar_presentacion_pedido(p_pedido uuid, p_presentacion text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'El pedido no existe.'; end if;
  if not public.puede_editar_pedidos(p.cliente_id) then raise exception 'No puede cambiar este pedido.'; end if;
  if p.estado in ('cancelado', 'cumplido') or p.cerrado_en is not null then
    raise exception 'El pedido está cerrado: no se cambia la presentación.';
  end if;
  if p_presentacion is null or p_presentacion not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Elija la presentación: sacos de 50 kg, sacos de 40 kg, big bag o granel.';
  end if;
  update public.pedidos set presentacion = p_presentacion, actualizado_en = now() where id = p_pedido;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Generar con la fecha límite de entrega y la presentación
-- ---------------------------------------------------------------------------
do $$
declare
  v_src text := pg_get_functiondef('public.generar_pedido_cotizacion(uuid)'::regprocedure);
  v_cambios text[][] := array[
    array['generar_pedido_cotizacion(p_id uuid)',
          'generar_pedido_cotizacion(p_id uuid, p_entrega_hasta date DEFAULT NULL::date)'],
    array['''entrega_hasta'', c.despacho_hasta',
          '''entrega_hasta'', coalesce(p_entrega_hasta, c.despacho_hasta)'],
    array['update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id where id = v_pedido;',
          'update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id, presentacion = public.presentacion_codigo(r.presentacion) where id = v_pedido;'],
    array['  v_codigo := public.codigo_cotizacion(c.anio, c.numero);',
          '  if p_entrega_hasta is not null and c.despacho_desde is not null and p_entrega_hasta < c.despacho_desde then
    raise exception ''La fecha límite de entrega (%) no puede ser anterior al inicio del despacho (%).'',
      to_char(p_entrega_hasta, ''DD/MM/YYYY''), to_char(c.despacho_desde, ''DD/MM/YYYY'');
  end if;
  v_codigo := public.codigo_cotizacion(c.anio, c.numero);']
  ];
  i int;
begin
  for i in 1 .. array_length(v_cambios, 1) loop
    if position(v_cambios[i][1] in v_src) = 0 then
      raise exception 'generar_pedido_cotizacion cambió (falta «%»): revise la migración del paso 2 de Nuevo pedido.', v_cambios[i][1];
    end if;
    v_src := replace(v_src, v_cambios[i][1], v_cambios[i][2]);
  end loop;
  drop function public.generar_pedido_cotizacion(uuid);
  execute v_src;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Vincular un pedido cargado a mano con su cotización aprobada
-- ---------------------------------------------------------------------------
create or replace function public.vincular_pedido_cotizacion(p_pedido uuid, p_cotizacion uuid, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  c public.cotizaciones;
  l public.cotizacion_lineas;
  v_codigo text;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'El pedido no existe.'; end if;
  select * into c from public.cotizaciones where id = p_cotizacion for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(p.cliente_id) then raise exception 'No puede vincular este pedido.'; end if;
  if p.estado = 'cancelado' then raise exception 'Un pedido cancelado no se vincula.'; end if;
  if p.cotizacion_id is not null then raise exception 'Este pedido ya está vinculado a una cotización.'; end if;
  if c.cliente_id <> p.cliente_id then raise exception 'La cotización es de otro cliente.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo se vincula una cotización aprobada.'; end if;
  if exists (select 1 from public.cotizacion_pedidos_activos(p_cotizacion)) then
    raise exception 'Esta cotización ya tiene pedido.';
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota admite hasta 300 caracteres.'; end if;

  -- La línea del mismo producto (por catálogo o por nombre).
  select l2.* into l from public.cotizacion_lineas l2
    join public.productos pr on pr.id = l2.producto_id
   where l2.cotizacion_id = p_cotizacion
     and (l2.producto_id = p.producto_id or lower(btrim(pr.nombre)) = lower(btrim(p.producto)))
   order by l2.orden limit 1;
  if l.id is null then
    raise exception 'La cotización no tiene el producto de este pedido (%).', p.producto;
  end if;

  v_codigo := public.codigo_cotizacion(c.anio, c.numero);
  update public.pedidos
     set cotizacion_id = p_cotizacion,
         producto_id = coalesce(producto_id, l.producto_id),
         presentacion = coalesce(presentacion, public.presentacion_codigo(l.presentacion)),
         actualizado_en = now()
   where id = p_pedido;
  update public.cotizacion_lineas set pedido_id = p_pedido where id = l.id;
  update public.cotizaciones set pedido_id = p_pedido where id = p_cotizacion;
  -- Las condiciones se copian solo si el pedido no tiene (no se pisa lo que ya se cargó).
  if not exists (select 1 from public.condiciones_pedido where pedido_id = p_pedido) then
    insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                           tolerancia_pct, nota, actualizado_por)
    values (p_pedido, public.precio_neto_linea(l.id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
            c.seguro, l.tolerancia_pct, 'Precio neto de la proforma ' || v_codigo || ' (vinculada después).', auth.uid());
  end if;
  update public.documentos_comerciales set pedido_id = p_pedido where cotizacion_id = p_cotizacion and pedido_id is null;
  -- Mismo evento que al generar: cierra la tarea «generar pedido» y gana el prospecto.
  insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo, con_pendientes, detalle)
  values (p_cotizacion, p_pedido, 'pedido_generado', false,
          jsonb_build_object('vinculado', true, 'pedido', p.codigo, 'nota', v_nota, 'pedidos', jsonb_build_array(p_pedido)));
end $$;

-- Cotizaciones aprobadas sin pedido del cliente del pedido (para elegir al vincular).
create or replace function public.cotizaciones_para_vincular(p_pedido uuid)
returns table (id uuid, codigo text, toneladas numeric, incoterm text, despacho_desde date, despacho_hasta date)
language sql stable security definer
set search_path = public as $$
  select c.id, public.codigo_cotizacion(c.anio, c.numero),
         (select sum(l.toneladas) from public.cotizacion_lineas l where l.cotizacion_id = c.id),
         c.incoterm, c.despacho_desde, c.despacho_hasta
    from public.cotizaciones c
    join public.pedidos p on p.id = p_pedido and p.cliente_id = c.cliente_id
   where c.estado = 'aprobada'
     and p.cotizacion_id is null
     and public.puede_editar_pedidos(p.cliente_id)
     and not exists (select 1 from public.cotizacion_pedidos_activos(c.id))
   order by c.anio desc, c.numero desc
$$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.generar_pedido_cotizacion(uuid, date), public.vincular_pedido_cotizacion(uuid, uuid, text),
  public.fijar_presentacion_pedido(uuid, text), public.cotizaciones_para_vincular(uuid), public.presentacion_codigo(text) from public, anon;
grant execute on function public.generar_pedido_cotizacion(uuid, date), public.vincular_pedido_cotizacion(uuid, uuid, text),
  public.fijar_presentacion_pedido(uuid, text), public.cotizaciones_para_vincular(uuid), public.presentacion_codigo(text) to authenticated;
