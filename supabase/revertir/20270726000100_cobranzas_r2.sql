-- Revierte 20270726000100_cobranzas_r2: vuelven los disparadores y funciones de Cobranzas R1.
-- No borra datos: las cuotas generadas, los saldos unidos y los ajustes propuestos se conservan.

drop trigger if exists cxc_pedido_cambio on public.pedidos;
drop trigger if exists cxc_condiciones_cambio on public.condiciones_pedido;
drop function if exists public.pedidos_sin_cuotas();
drop function if exists public.unir_saldo_inicial(uuid, uuid, smallint);
drop function if exists public.generar_cuotas_pedido(uuid);
drop function if exists public.trg_cxc_pedido_cambio();
drop function if exists public.cxc_cancelar_cuotas_pedido(uuid);
drop function if exists public.cxc_cuadrar_pedido(uuid);

create or replace function public.cxc_crear_cuotas_pedido(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p     public.pedidos;
  c     public.condiciones_pedido;
  v_tot numeric;
  v_ant numeric;
  v_ant_t numeric;
  v_pct numeric;
  v_conf date;
  v_term text;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return 0; end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and origen = 'pedido') then return 0; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;
  v_tot := round(coalesce(p.toneladas, 0) * coalesce(c.precio_t, 0), 2);
  if v_tot <= 0 then return 0; end if;
  v_term := c.terminos_pago;
  v_pct := c.anticipo_pct;
  -- Anticipo sin porcentaje o de 0 %: todo el monto como saldo; de 100 %: anticipado.
  if v_term = 'anticipo_y_saldo' and coalesce(v_pct, 0) >= 100 then v_term := 'anticipado'; end if;
  if v_term = 'anticipo_y_saldo' and coalesce(v_pct, 0) <= 0 then v_term := 'solo_saldo'; end if;

  if v_term = 'anticipado' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'anticipado', 'al_confirmar', v_conf);
  elsif v_term = 'anticipo_y_saldo' then
    v_ant := round(v_tot * v_pct / 100, 2);
    v_ant_t := round(p.toneladas * v_pct / 100, 3);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, nullif(v_ant_t, 0), c.precio_t, c.moneda, v_ant, 'anticipo', 'al_confirmar', v_conf);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 2, nullif(p.toneladas - v_ant_t, 0), c.precio_t, c.moneda,
            v_tot - v_ant, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif v_term = 'solo_saldo' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif v_term = 'credito' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'credito', 'dias_factura', coalesce(c.saldo_dias, 0));
  else
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_hecho)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'contra_documentos', 'hecho', 'entrega de documentos al cliente');
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'cuota', q.id, q.cliente_id, 'crear', jsonb_build_object('pedido', p.codigo, 'monto', q.monto, 'termino', q.termino)
    from public.cxc_cuotas q where q.pedido_id = p_pedido and q.origen = 'pedido' and not q.anulada;
  return (select count(*) from public.cxc_cuotas where pedido_id = p_pedido and origen = 'pedido' and not anulada);
end $$;

create or replace function public.trg_cxc_pedido_confirmado()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ped uuid;
begin
  if tg_table_name = 'pedidos' then
    if not (new.estado = 'confirmado' and old.estado = 'borrador') then return null; end if;
    v_ped := new.id;
  else
    v_ped := new.pedido_id;
  end if;
  begin
    perform public.cxc_crear_cuotas_pedido(v_ped);
  exception when others then
    -- La confirmación del pedido sigue; las cuotas se generan a mano desde Cobranzas.
    raise warning 'Cobranzas: no se generaron las cuotas del pedido % (%).', v_ped, sqlerrm;
  end;
  return null;
end $$;

create or replace function public.guardar_cuotas_pedido(p_pedido uuid, p_cuotas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p      public.pedidos;
  c      public.condiciones_pedido;
  q      jsonb;
  v_prev public.cxc_cuotas;
  v_id   uuid;
  v_num  smallint;
  v_conf date;
  v_regla text;
  v_total numeric;
  v_suma  numeric;
  v_fac_num text;
  v_fac_fecha date;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Las cuotas del pedido las cambian tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if p.estado in ('borrador', 'cancelado') then raise exception 'Las cuotas se cargan a un pedido confirmado.'; end if;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null then raise exception 'Cargue primero el precio y las condiciones del pedido.'; end if;
  if jsonb_typeof(p_cuotas) <> 'array' or jsonb_array_length(p_cuotas) = 0 then raise exception 'Indique al menos una cuota.'; end if;
  if (select count(distinct (e ->> 'numero')) <> count(*) from jsonb_array_elements(p_cuotas) e) then
    raise exception 'Cada cuota necesita un número distinto.';
  end if;
  v_total := round(p.toneladas * c.precio_t, 2);
  select coalesce(sum(round((e ->> 'monto')::numeric, 2)), 0) into v_suma from jsonb_array_elements(p_cuotas) e;
  if abs(v_suma - v_total) > 0.01 then
    raise exception 'Las cuotas suman % y el pedido vale % (% t × %). Deben ser iguales; las diferencias van como ajuste.',
      v_suma, v_total, p.toneladas, c.precio_t;
  end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;
  perform 1 from public.cxc_cuotas where pedido_id = p_pedido and origen = 'pedido' and not anulada order by id for update;

  -- Cuotas que desaparecen: solo sin pagos aplicados.
  if exists (select 1 from public.cxc_cuotas x
              where x.pedido_id = p_pedido and x.origen = 'pedido' and not x.anulada
                and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero)
                and public.cxc_pagado_cuota(x.id) > 0) then
    raise exception 'Una cuota con pagos aplicados no se puede quitar. Anule primero el abono o reasígnelo.';
  end if;
  update public.cxc_cuotas x set anulada = true, anulada_motivo = 'Quitada al cambiar las cuotas del pedido'
   where x.pedido_id = p_pedido and x.origen = 'pedido' and not x.anulada
     and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero);

  for q in select * from jsonb_array_elements(p_cuotas) loop
    v_num := (q ->> 'numero')::smallint;
    v_regla := q ->> 'vence_regla';
    if v_num is null then raise exception 'Cada cuota necesita su número.'; end if;
    if coalesce((q ->> 'monto')::numeric, 0) <= 0 then raise exception 'La cuota % necesita un monto mayor que cero.', v_num; end if;
    if v_regla = 'dias_factura' and (q ->> 'vence_dias') is null then raise exception 'Indique los días de crédito de la cuota %.', v_num; end if;
    if v_regla = 'hecho' and coalesce(btrim(q ->> 'vence_hecho'), '') = '' then raise exception 'Indique el hecho que vence la cuota % (ej. «antes de la nacionalización»).', v_num; end if;
    if v_regla = 'fecha' and (q ->> 'vence_el') is null then raise exception 'Indique la fecha de vencimiento de la cuota %.', v_num; end if;
    if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and numero = v_num and origen <> 'pedido' and not anulada) then
      raise exception 'El número % ya lo usa un saldo inicial de este pedido. Use otro número.', v_num;
    end if;
    select * into v_prev from public.cxc_cuotas where pedido_id = p_pedido and numero = v_num and origen = 'pedido' and not anulada;
    v_id := v_prev.id;
    if v_id is not null and round((q ->> 'monto')::numeric, 2) + public.cxc_ajuste_cuota(v_id) < public.cxc_pagado_cuota(v_id) then
      raise exception 'La cuota % ya tiene pagos por más de ese monto.', v_num;
    end if;
    if v_id is not null and v_prev.moneda <> c.moneda and public.cxc_pagado_cuota(v_id) > 0 then
      raise exception 'La cuota % tiene pagos en %; no se cambia de moneda.', v_num, v_prev.moneda;
    end if;
    -- La factura se conserva si no viene en el pedido de cambio.
    v_fac_num := case when q ? 'factura_numero' then nullif(btrim(q ->> 'factura_numero'), '') else v_prev.factura_numero end;
    v_fac_fecha := case when q ? 'factura_fecha' then nullif(q ->> 'factura_fecha', '')::date else v_prev.factura_fecha end;
    if v_id is null then
      insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla,
                                     vence_dias, vence_hecho, vence_el, factura_numero, factura_fecha, nota, creado_por)
      values (p.cliente_id, p.id, v_num, nullif(q ->> 'toneladas', '')::numeric, c.precio_t, c.moneda, round((q ->> 'monto')::numeric, 2),
              q ->> 'termino', v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(btrim(q ->> 'vence_hecho'), ''),
              public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, v_fac_fecha, v_conf, nullif(q ->> 'vence_el', '')::date),
              v_fac_num, v_fac_fecha, nullif(btrim(q ->> 'nota'), ''), auth.uid())
      returning id into v_id;
    else
      update public.cxc_cuotas
         set toneladas = nullif(q ->> 'toneladas', '')::numeric, precio_t = c.precio_t, moneda = c.moneda,
             monto = round((q ->> 'monto')::numeric, 2),
             termino = q ->> 'termino', vence_regla = v_regla, vence_dias = nullif(q ->> 'vence_dias', '')::smallint,
             vence_hecho = nullif(btrim(q ->> 'vence_hecho'), ''),
             vence_el = public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, v_fac_fecha, v_conf,
                                         coalesce(nullif(q ->> 'vence_el', '')::date, case when v_regla = v_prev.vence_regla and v_regla = 'hecho' then v_prev.vence_el end)),
             factura_numero = v_fac_num, factura_fecha = v_fac_fecha,
             nota = case when q ? 'nota' then nullif(btrim(q ->> 'nota'), '') else v_prev.nota end
       where id = v_id;
    end if;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('cuota', v_id, p.cliente_id, 'guardar', q || jsonb_build_object('pedido', p.codigo));
  end loop;
end $$;

drop function if exists public.cxc_valor_pedido(uuid);

create trigger cxc_pedido_confirmado
  after update of estado on public.pedidos
  for each row execute function public.trg_cxc_pedido_confirmado();
create trigger cxc_condiciones_cargadas
  after insert on public.condiciones_pedido
  for each row execute function public.trg_cxc_pedido_confirmado();
revoke execute on function public.cxc_crear_cuotas_pedido(uuid), public.trg_cxc_pedido_confirmado() from public, anon, authenticated;
