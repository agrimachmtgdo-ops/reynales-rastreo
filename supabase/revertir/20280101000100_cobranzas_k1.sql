-- Reversión de Cobranzas K1 (20280101000100_cobranzas_k1.sql): vuelve a las funciones de R2.
-- Se detiene si ya se armaron cuotas con armar_cuotas_con_saldo (hay datos que dependen de K1).
do $$
begin
  if exists (select 1 from public.cxc_bitacora where accion = 'armar_con_saldo_inicial') then
    raise exception 'No se revierte K1: ya se armaron cuotas con un saldo inicial parcial. Revíselas antes.';
  end if;
end $$;

drop function if exists public.armar_cuotas_con_saldo(uuid, uuid, jsonb);

create or replace function public.cxc_cuadrar_pedido(p_pedido uuid)
returns numeric language plpgsql security definer
set search_path = public as $$
declare
  p       public.pedidos;
  c       public.condiciones_pedido;
  v_obj   numeric;
  v_act   numeric;
  v_dif   numeric;
  v_cuota public.cxc_cuotas;
  v_id    uuid;
  v_mot   text;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return 0; end if;
  -- Pedido con su saldo inicial (sin cuotas propias): lo resuelve Tesorería al unirlo.
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada and origen <> 'pedido') then return 0; end if;
  if not exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada) then
    if public.cxc_crear_cuotas_pedido(p_pedido) = 0 then return 0; end if;
  end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada and moneda <> c.moneda) then
    raise warning 'Cobranzas: el pedido % cambió de moneda; revise sus cuotas a mano.', p.codigo;
    return 0;
  end if;
  v_obj := public.cxc_valor_pedido(p_pedido);
  -- Un solo ajuste automático pendiente por pedido: el anterior se reemplaza por el nuevo cálculo.
  update public.cxc_ajustes j set estado = 'rechazado', resuelto_en = now(), resuelto_por = auth.uid(),
         nota_resolucion = 'Reemplazado por un nuevo cálculo automático'
    from public.cxc_cuotas x
   where x.id = j.cuota_id and x.pedido_id = p_pedido and j.estado = 'propuesto' and j.motivo like 'Automático:%';
  select coalesce(sum(q.monto), 0)
         + coalesce((select sum(case when j.tipo = 'debito' then j.monto else -j.monto end)
                       from public.cxc_ajustes j join public.cxc_cuotas x on x.id = j.cuota_id
                      where x.pedido_id = p_pedido and not x.anulada and j.estado in ('aprobado', 'propuesto')), 0)
    into v_act
    from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada;
  v_dif := round(v_obj - v_act, 2);
  if abs(v_dif) < 0.01 then return 0; end if;
  select * into v_cuota from public.cxc_cuotas where pedido_id = p_pedido and not anulada order by numero desc limit 1;
  v_mot := left(format('Automático: el pedido %s ahora vale %s %s%s; las cuotas y ajustes sumaban %s.',
                       p.codigo, c.moneda, to_char(v_obj, 'FM999G999G990D00'),
                       case when p.cerrado_en is not null then ' (cerrado con lo entregado)' else '' end,
                       to_char(v_act, 'FM999G999G990D00')), 300);
  insert into public.cxc_ajustes (cliente_id, cuota_id, tipo, monto, motivo, propuesto_por)
  values (p.cliente_id, v_cuota.id, case when v_dif > 0 then 'debito' else 'credito' end, abs(v_dif), v_mot, auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('ajuste', v_id, p.cliente_id, 'proponer_auto',
          jsonb_build_object('pedido', p.codigo, 'cuota_id', v_cuota.id, 'diferencia', v_dif, 'valor_pedido', v_obj));
  return v_dif;
end $$;

drop function if exists public.cxc_saldo_inicial_suelto(uuid);

drop function if exists public.pedidos_sin_cuotas();
create function public.pedidos_sin_cuotas()
returns table (pedido_id uuid, codigo text, cliente_id uuid, cliente text, estado text, toneladas numeric,
               precio_t numeric, moneda text, terminos_pago text, total numeric,
               saldo_id uuid, saldo_factura text, saldo_monto numeric, saldo_coincide boolean)
language sql stable security definer
set search_path = public as $$
  select p.id, p.codigo, p.cliente_id, cl.razon_social, p.estado, p.toneladas, c.precio_t, c.moneda, c.terminos_pago,
         round(p.toneladas * c.precio_t, 2), s.id, s.factura_numero, s.monto,
         s.id is not null and c.precio_t is not null and s.moneda = c.moneda and abs(s.monto - round(p.toneladas * c.precio_t, 2)) < 0.01
    from public.pedidos p
    join public.clientes cl on cl.id = p.cliente_id
    left join public.condiciones_pedido c on c.pedido_id = p.id
    left join lateral (
      select x.id, x.factura_numero, x.monto, x.moneda from public.cxc_cuotas x
       where x.cliente_id = p.cliente_id and x.origen = 'saldo_inicial' and not x.anulada
         and (x.pedido_id is null or x.pedido_id = p.id)
       order by (c.precio_t is not null and x.moneda = c.moneda and abs(x.monto - round(p.toneladas * c.precio_t, 2)) < 0.01) desc,
                (x.pedido_id = p.id) desc nulls last, x.creado_en
       limit 1) s on true
   where public.gestiona_cobranzas()
     and p.estado in ('confirmado', 'en_ejecucion')
     and not exists (select 1 from public.cxc_cuotas q where q.pedido_id = p.id and not q.anulada and q.origen = 'pedido')
   order by p.codigo
$$;

revoke execute on function public.cxc_cuadrar_pedido(uuid) from public, anon, authenticated;
revoke execute on function public.pedidos_sin_cuotas() from public, anon;
grant execute on function public.pedidos_sin_cuotas() to authenticated;
