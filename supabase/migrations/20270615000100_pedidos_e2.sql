-- =============================================================================
-- Pedidos · Entrega 2: datos correctos y permisos (revisión del 7-dic-2026, plan aprobado)
--
--  P4  La tolerancia es la del contrato o la cotización (condiciones_pedido.tolerancia_pct);
--      sin dato, 3 %. Se copia al pedido (visible para logística, no es precio) y la usan el
--      tope del programa, el ajuste, el cierre automático («cumplido») y el OTIF.
--  P5  El pedido generado desde la cotización ya no lleva «Prof. …» como orden de compra:
--      queda vacía y se anota al confirmar el pedido (confirmar_pedido con p_orden_compra).
--  P3  Un cliente sin comercial queda asignado al comercial que crea su primer pedido.
--      Al quitar el perfil comercial o desactivar a un comercial con clientes, primero hay que
--      reasignar su cartera (reasignar_cartera).
--  M9  Validaciones con mensajes claros: toneladas (1 a 100.000), Incoterm, precio y tolerancia.
--  P6  El precio por tonelada menor que 50 se rechaza (típico «1.395» leído como 1,395).
--
-- No borra datos. Los pedidos existentes con «Prof. …» como orden de compra no se tocan.
-- Reversión: supabase/revertir/20270615000100_pedidos_e2.sql
-- Va DESPUÉS de Programa · Entrega 3 (20270614000100_programa_e3): parcha sus versiones.
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- P4. Tolerancia del pedido
-- ---------------------------------------------------------------------------
alter table public.pedidos
  add column if not exists tolerancia_pct numeric(4, 2) check (tolerancia_pct is null or tolerancia_pct between 0 and 20);
comment on column public.pedidos.tolerancia_pct is 'Tolerancia ± % del contrato o la cotización (copia de condiciones_pedido). Vacía = 3 %.';

update public.pedidos p set tolerancia_pct = c.tolerancia_pct
  from public.condiciones_pedido c
 where c.pedido_id = p.id and c.tolerancia_pct is not null and p.tolerancia_pct is null;

-- Fracción de tolerancia del pedido (0,03 = 3 %).
create or replace function public.tolerancia_pedido(p_pedido uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select tolerancia_pct from public.pedidos where id = p_pedido), 3) / 100
$$;

-- Las condiciones comerciales son la fuente: al guardarlas, el pedido copia su tolerancia.
create or replace function public.trg_condiciones_tolerancia()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  update public.pedidos set tolerancia_pct = new.tolerancia_pct
   where id = new.pedido_id and tolerancia_pct is distinct from new.tolerancia_pct;
  return null;
end $$;
drop trigger if exists condiciones_pedido_tolerancia on public.condiciones_pedido;
create trigger condiciones_pedido_tolerancia
  after insert or update of tolerancia_pct on public.condiciones_pedido
  for each row execute function public.trg_condiciones_tolerancia();

-- Cambia un fragmento de una función existente (se detiene si el fragmento ya no está).
create or replace function pg_temp.parchear(p_funcion text, p_viejo text, p_nuevo text, p_todas boolean default false)
returns void language plpgsql as $$
declare
  v_src text := pg_get_functiondef(p_funcion::regprocedure);
begin
  if position(p_viejo in v_src) = 0 then
    raise exception 'La función % cambió (falta «%»): revise la migración de Pedidos · Entrega 2.', p_funcion, p_viejo;
  end if;
  if not p_todas and position(p_viejo in substr(v_src, position(p_viejo in v_src) + length(p_viejo))) > 0 then
    raise exception 'El fragmento «%» aparece más de una vez en %.', p_viejo, p_funcion;
  end if;
  execute replace(v_src, p_viejo, p_nuevo);
end $$;

-- Tope del programa: lo pedido + tolerancia del pedido.
-- (versión de Programa · Entrega 3: guardar_programa con versión y causa; el tope aparece
--  en cada envío y en el total)
select pg_temp.parchear('public.guardar_programa(uuid,jsonb,timestamptz,text)',
  'p.toneladas * 1.03',
  'p.toneladas * (1 + public.tolerancia_pedido(p.id))', true);
select pg_temp.parchear('public.guardar_programa(uuid,jsonb,timestamptz,text)',
  'raise exception ''El programa suma % t y el pedido es de % t (se acepta hasta 3 %% más por el peso real de cada camión).'',
      v_total, p.toneladas;',
  'raise exception ''El programa suma % t y el pedido es de % t (se acepta hasta % %% más, la tolerancia del pedido).'',
      v_total, p.toneladas, trim_scale(round(public.tolerancia_pedido(p.id) * 100, 1));');
select pg_temp.parchear('public.reprogramar_envio(uuid,date,numeric,text,text,boolean)',
  'if public.toneladas_programadas(p.id, e.id) + v_ton > p.toneladas * 1.03 then',
  'if public.toneladas_programadas(p.id, e.id) + v_ton > p.toneladas * (1 + public.tolerancia_pedido(p.id)) then');
select pg_temp.parchear('public.ajustar_pedido(uuid,jsonb)',
  'if v_prog > v_ton * 1.03 then',
  'if v_prog > v_ton * (1 + public.tolerancia_pedido(p.id)) then');
select pg_temp.parchear('public.ajustar_pedido(uuid,jsonb)',
  'if v_ton > 100000 then raise exception ''Revise las toneladas: % t es demasiado.'', v_ton; end if;',
  'if v_ton < 1 or v_ton > 100000 then raise exception ''Revise las toneladas: el pedido va de 1 a 100.000 t (escribió %).'', v_ton; end if;');
-- «Cumplido»: lo despachado con balanza llega a lo pedido menos la tolerancia.
select pg_temp.parchear('public.recalcular_estado_pedido(uuid)',
  'v_despachadas >= p.toneladas * 0.97',
  'v_despachadas >= p.toneladas * (1 - public.tolerancia_pedido(p.id))');

-- OTIF: «completo» con la tolerancia del pedido (sin dato, la general de Reportes).
select pg_temp.parchear('public.reporte_cumplimiento(date,date,uuid,text)',
  'p.codigo as pedido_codigo,',
  'p.codigo as pedido_codigo, p.tolerancia_pct as tol_pedido,');
select pg_temp.parchear('public.reporte_cumplimiento(date,date,uuid,text)',
  'cl.toneladas_comp * v_tol_pct / 100',
  'cl.toneladas_comp * coalesce(cl.tol_pedido, v_tol_pct) / 100');

-- ---------------------------------------------------------------------------
-- Condiciones: precio y tolerancia con mensajes claros (M9, P6)
-- ---------------------------------------------------------------------------
select pg_temp.parchear('public.guardar_condiciones_pedido(uuid,jsonb)',
  'if v_precio is null or v_precio <= 0 then raise exception ''Anote el precio por tonelada.''; end if;',
  'if v_precio is null or v_precio <= 0 then raise exception ''Anote el precio por tonelada.''; end if;
  if v_precio < 50 then
    raise exception ''Revise el precio: % por tonelada es muy bajo. Si es mil trescientos noventa y cinco, escriba 1395 o 1.395.'', v_precio;
  end if;
  if v_precio > 100000 then raise exception ''Revise el precio: % por tonelada es demasiado alto.'', v_precio; end if;
  if v_tol is not null and (v_tol < 0 or v_tol > 20) then
    raise exception ''La tolerancia va de 0 %% a 20 %% (escribió % %%).'', v_tol;
  end if;');

-- ---------------------------------------------------------------------------
-- P5. La orden de compra real del cliente
-- ---------------------------------------------------------------------------
select pg_temp.parchear('public.generar_pedido_cotizacion(uuid)',
  '''orden_compra'', ''Prof. '' || v_codigo || case when v_varias then ''-'' || r.orden else '''' end,',
  '''orden_compra'', null,');

drop function if exists public.confirmar_pedido(uuid);
create or replace function public.confirmar_pedido(p_pedido uuid, p_orden_compra text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.pedidos;
  v_oc text := nullif(trim(coalesce(p_orden_compra, '')), '');
begin
  select * into v from public.pedidos where id = p_pedido for update;
  if v.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_editar_pedidos(v.cliente_id) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden confirmar sus pedidos.' using errcode = '42501';
  end if;
  if v.estado <> 'borrador' then raise exception 'El pedido ya estaba confirmado o cancelado.'; end if;
  if v_oc is not null and length(v_oc) > 60 then raise exception 'La orden de compra puede tener hasta 60 caracteres.'; end if;
  update public.pedidos
     set estado = 'confirmado', confirmado_en = now(), confirmado_por = auth.uid(), actualizado_en = now(),
         orden_compra = coalesce(v_oc, orden_compra)
   where id = p_pedido;
exception
  when unique_violation then
    raise exception 'Ese cliente ya tiene un pedido con la orden de compra «%». Revise si es el mismo.', v_oc;
end $$;
revoke execute on function public.confirmar_pedido(uuid, text) from public, anon;
grant execute on function public.confirmar_pedido(uuid, text) to authenticated;

-- Anotar o corregir la orden de compra de un pedido ya confirmado (sin tocar toneladas ni plazo).
create or replace function public.anotar_orden_compra(p_pedido uuid, p_orden_compra text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v public.pedidos;
  v_oc text := nullif(trim(coalesce(p_orden_compra, '')), '');
begin
  select * into v from public.pedidos where id = p_pedido for update;
  if v.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_editar_pedidos(v.cliente_id) then
    raise exception 'Solo el administrador o el comercial de este cliente anotan la orden de compra.' using errcode = '42501';
  end if;
  if v.estado = 'cancelado' then raise exception 'El pedido está cancelado.'; end if;
  if v_oc is null then raise exception 'Escriba la orden de compra.'; end if;
  if length(v_oc) > 60 then raise exception 'La orden de compra puede tener hasta 60 caracteres.'; end if;
  update public.pedidos set orden_compra = v_oc, actualizado_en = now() where id = p_pedido;
exception
  when unique_violation then
    raise exception 'Ese cliente ya tiene un pedido con la orden de compra «%». Revise si es el mismo.', v_oc;
end $$;
revoke execute on function public.anotar_orden_compra(uuid, text) from public, anon;
grant execute on function public.anotar_orden_compra(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- guardar_pedido: validaciones (M9) y cliente sin comercial → del comercial que lo carga (P3)
-- ---------------------------------------------------------------------------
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
  v_oc text := nullif(trim(coalesce(p_datos ->> 'orden_compra', '')), '');
  v_actual public.pedidos;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then
    raise exception 'Elija el cliente.';
  end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden cargar sus pedidos.' using errcode = '42501';
  end if;
  if coalesce(trim(p_datos ->> 'producto'), '') = '' then raise exception 'Escriba el producto.'; end if;
  if length(trim(p_datos ->> 'producto')) > 120 then raise exception 'El nombre del producto puede tener hasta 120 caracteres.'; end if;
  if coalesce(v_ton, 0) <= 0 then raise exception 'Escriba las toneladas que pidió el cliente (mayor que 0).'; end if;
  if v_ton < 1 or v_ton > 100000 then
    raise exception 'Revise las toneladas: el pedido va de 1 a 100.000 t (escribió %). Para mil quinientas escriba 1500 o 1.500.', v_ton;
  end if;
  if v_oc is not null and length(v_oc) > 60 then raise exception 'La orden de compra puede tener hasta 60 caracteres.'; end if;
  if v_incoterm not in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF') then
    raise exception 'Elija un Incoterm de la lista (por ejemplo CPT, FCA o FOB).';
  end if;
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
    if public.toneladas_programadas(v_id) > v_ton * (1 + public.tolerancia_pedido(v_id)) then
      raise exception 'El programa ya tiene % t: quite envíos antes de bajar el pedido a % t.', public.toneladas_programadas(v_id), v_ton;
    end if;
  elsif v_hasta < public.hoy_la_paz() then
    raise exception 'La fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
  end if;

  -- Un cliente sin comercial queda en la cartera del comercial que carga su pedido.
  if public.es_comercial() and not public.es_administrador() then
    perform set_config('reynales.primer_pedido', 'si', true);
    update public.clientes set comercial_id = auth.uid() where id = v_cliente and comercial_id is null;
    perform set_config('reynales.primer_pedido', '', true);
  end if;

  if v_id is not null then
    update public.pedidos set
      cliente_id = v_cliente,
      orden_compra = v_oc,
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
            v_oc, trim(p_datos ->> 'producto'), v_ton, v_desde, v_hasta,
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
  when numeric_value_out_of_range then
    raise exception 'Revise las toneladas: el número es demasiado grande.';
end $$;

-- ---------------------------------------------------------------------------
-- P3. Cartera del comercial: no se deja huérfana al desactivarlo
-- ---------------------------------------------------------------------------
select pg_temp.parchear('public.guardar_personal(uuid,text,text[],boolean)',
  'update public.clientes set comercial_id = null where comercial_id = p_usuario;',
  'if exists (select 1 from public.clientes where comercial_id = p_usuario) then
      raise exception ''CARTERA_PENDIENTE: % tiene % clientes a su cargo. Reasígnelos a otro comercial con «Reasignar cartera» antes de quitarle el perfil o desactivarlo.'',
        trim(p_nombre), (select count(*) from public.clientes where comercial_id = p_usuario);
    end if;');

-- El disparador de clientes deja que el comercial tome un cliente SIN comercial solo desde
-- guardar_pedido (marca de la transacción); asignar o cambiar el comercial sigue siendo del administrador.
select pg_temp.parchear('public.trg_clientes_comercial()',
  'if not public.es_administrador() and auth.uid() is not null then',
  'if not public.es_administrador() and auth.uid() is not null
       and not (tg_op = ''UPDATE'' and old.comercial_id is null and new.comercial_id = auth.uid()
                and current_setting(''reynales.primer_pedido'', true) = ''si'') then');

-- Pasa todos los clientes (y sus pedidos abiertos) de un comercial a otro. Solo el administrador.
create or replace function public.reasignar_cartera(p_de uuid, p_a uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n int;
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador reasigna la cartera de un comercial.' using errcode = '42501';
  end if;
  if p_de is null or p_a is null or p_de = p_a then raise exception 'Elija a qué otro comercial pasa la cartera.'; end if;
  if not exists (select 1 from public.usuarios where id = p_a and activo and 'comercial' = any(perfiles)) then
    raise exception 'El nuevo responsable debe ser un comercial activo.';
  end if;
  update public.clientes set comercial_id = p_a where comercial_id = p_de;
  get diagnostics n = row_count;
  update public.pedidos set comercial_id = p_a, actualizado_en = now()
   where comercial_id = p_de and estado in ('borrador', 'confirmado', 'en_ejecucion');
  return n;
end $$;

revoke execute on function public.tolerancia_pedido(uuid), public.reasignar_cartera(uuid, uuid) from public, anon;
grant execute on function public.tolerancia_pedido(uuid), public.reasignar_cartera(uuid, uuid) to authenticated;
revoke execute on function public.trg_condiciones_tolerancia() from public, anon, authenticated;
