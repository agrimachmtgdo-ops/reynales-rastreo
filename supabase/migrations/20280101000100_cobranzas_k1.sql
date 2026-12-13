-- Cobranzas K1 · datos y flujo (revisión de punta a punta del 13-dic-2026, plan aprobado por Ronald).
--
--  1. C2 · Sin doble cobro con saldos iniciales: al cargar el precio de un pedido cuyo cliente tiene una factura de
--     antes del sistema sin pedido (misma moneda), NO se crean cuotas solas; el pedido queda en el aviso para que
--     Tesorería la una. Nueva función armar_cuotas_con_saldo: une un saldo inicial que cubre SOLO UNA PARTE del pedido
--     (caso Cari, PED-V9PR3W: fac. 70 = 60 t) y crea la cuota del resto; si el resto ya se pagó antes del sistema
--     (fac. 68), lo deja pagado con un abono «Saldo inicial» confirmado.
--  2. C3 / I5 · pedidos_sin_cuotas incluye pedidos CUMPLIDOS, dice cuánto se despachó y por qué falta (sin precio,
--     saldo inicial por unir, sin cuotas) y lo ve también el comercial del cliente (para cargar el precio).
--
-- Reversible: supabase/revertir/20280101000100_cobranzas_k1.sql (se detiene si ya se usó armar_cuotas_con_saldo).

-- ---------------------------------------------------------------------------
-- 1 · Cuadrar el pedido: no crear cuotas solas si hay una factura de antes del sistema por unir
-- ---------------------------------------------------------------------------
create or replace function public.cxc_saldo_inicial_suelto(p_pedido uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select x.id
    from public.pedidos p
    join public.condiciones_pedido c on c.pedido_id = p.id
    join public.cxc_cuotas x on x.cliente_id = p.cliente_id and x.origen = 'saldo_inicial' and not x.anulada
                            and (x.pedido_id is null or x.pedido_id = p.id) and x.moneda = c.moneda
   where p.id = p_pedido
   order by (x.pedido_id = p.id) desc nulls last, x.creado_en
   limit 1
$$;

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
    -- K1 · el cliente tiene una factura de antes del sistema sin pedido: si se crearan las cuotas ahora, esa deuda
    -- se contaría dos veces. Queda en el aviso «pedidos sin cuotas» para unirla o generar a mano.
    if public.cxc_saldo_inicial_suelto(p_pedido) is not null then return 0; end if;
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

-- ---------------------------------------------------------------------------
-- 2 · Armar las cuotas de un pedido con una factura de antes del sistema que cubre solo una parte
-- ---------------------------------------------------------------------------
-- p_resto: { termino, vence_el, factura_numero, factura_fecha, pagado_antes (bool), fecha_pago, referencia }
create or replace function public.armar_cuotas_con_saldo(p_pedido uuid, p_saldo uuid, p_resto jsonb default '{}'::jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p        public.pedidos;
  c        public.condiciones_pedido;
  s        public.cxc_cuotas;
  v_val    numeric;
  v_resto  numeric;
  v_t_sal  numeric;
  v_t_res  numeric;
  v_term   text := coalesce(nullif(p_resto ->> 'termino', ''), 'otro');
  v_vence  date := nullif(p_resto ->> 'vence_el', '')::date;
  v_fnum   text := nullif(btrim(p_resto ->> 'factura_numero'), '');
  v_ffec   date := nullif(p_resto ->> 'factura_fecha', '')::date;
  v_pagado boolean := coalesce((p_resto ->> 'pagado_antes')::boolean, false);
  v_fpago  date := nullif(p_resto ->> 'fecha_pago', '')::date;
  v_ref    text := nullif(btrim(p_resto ->> 'referencia'), '');
  v_hoy    date := (now() at time zone 'America/La_Paz')::date;
  v_q1     uuid;
  v_q2     uuid;
  v_ab     uuid;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Unir saldos iniciales lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then raise exception 'El saldo se une a un pedido confirmado.'; end if;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null or c.precio_t is null then
    raise exception 'El pedido no tiene precio ni condiciones: el comercial debe cargarlos antes de unir el saldo.';
  end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada and origen = 'pedido') then
    raise exception 'El pedido ya tiene cuotas: use «Unir factura» en la ficha del pedido o el editor de cuotas.';
  end if;
  select * into s from public.cxc_cuotas where id = p_saldo for update;
  if s.id is null or s.anulada or s.origen <> 'saldo_inicial' then raise exception 'Ese saldo inicial no existe o ya fue unido.'; end if;
  if s.cliente_id <> p.cliente_id then raise exception 'El saldo inicial es de otro cliente.'; end if;
  if s.pedido_id is not null and s.pedido_id <> p_pedido then raise exception 'Ese saldo inicial ya está anotado en otro pedido.'; end if;
  if s.moneda <> c.moneda then raise exception 'La factura es en % y el pedido en %.', s.moneda, c.moneda; end if;
  if exists (select 1 from public.cxc_ajustes where cuota_id = s.id and estado in ('propuesto', 'aprobado')) then
    raise exception 'El saldo inicial tiene ajustes: resuélvalos antes de unirlo.';
  end if;
  if v_term not in ('anticipado', 'anticipo', 'saldo', 'credito', 'contra_entrega', 'contra_documentos', 'otro') then
    raise exception 'Término de pago no válido.';
  end if;
  if (v_fnum is null) <> (v_ffec is null) then raise exception 'Anote número y fecha de la factura del resto, o ninguno de los dos.'; end if;
  if v_ffec > v_hoy or v_fpago > v_hoy then raise exception 'Las fechas no pueden ser futuras.'; end if;

  v_val := public.cxc_valor_pedido(p_pedido);
  v_resto := round(v_val - s.monto, 2);
  if v_resto < 0.01 then
    raise exception 'La factura % (% %) vale lo mismo o más que el pedido (% %): use «Unir saldo inicial».',
      s.factura_numero, s.moneda, s.monto, c.moneda, v_val;
  end if;
  v_t_sal := round(s.monto / c.precio_t, 3);
  v_t_res := round(v_val / c.precio_t - v_t_sal, 3);
  if v_pagado and v_ref is null then raise exception 'Escriba de dónde sale el pago anterior (por ejemplo, la factura y el extracto).'; end if;
  if v_pagado and coalesce(v_fpago, v_ffec) is null then raise exception 'Escriba la fecha del pago anterior.'; end if;

  -- Cuota 1: el resto del pedido. Cuota 2: la factura de antes del sistema (sus pagos pasan con ella).
  insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el,
                                 factura_numero, factura_fecha, nota)
  values (p.cliente_id, p.id, 1, nullif(v_t_res, 0), c.precio_t, c.moneda, v_resto, v_term, 'fecha',
          case when v_pagado then coalesce(v_fpago, v_ffec) else v_vence end, v_fnum, v_ffec,
          case when v_pagado then left('Pagada antes del sistema · ' || v_ref, 300) end)
  returning id into v_q1;
  insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el,
                                 factura_numero, factura_fecha, nota)
  values (p.cliente_id, p.id, 2, nullif(v_t_sal, 0), c.precio_t, c.moneda, s.monto, s.termino, 'fecha', s.vence_el,
          s.factura_numero, s.factura_fecha, left('Unida al saldo inicial de la factura ' || coalesce(s.factura_numero, ''), 300))
  returning id into v_q2;
  update public.cxc_aplicaciones set cuota_id = v_q2 where cuota_id = s.id;
  update public.cxc_cuotas set anulada = true, anulada_motivo = format('Unido a la cuota 2 de %s', p.codigo) where id = s.id;

  if v_pagado then
    insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, glosa, origen, estado,
                                   registrado_por, confirmado_en, confirmado_por)
    values (p.cliente_id, coalesce(v_fpago, v_ffec), c.moneda, v_resto, public.tipo_cambio_del_dia(coalesce(v_fpago, v_ffec)), 'otro',
            left('Pagado antes del sistema · ' || v_ref, 300), 'saldo_inicial', 'confirmado', auth.uid(), now(), auth.uid())
    returning id into v_ab;
    insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (v_ab, v_q1, v_resto);
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('abono', v_ab, p.cliente_id, 'pago_antes_sistema', jsonb_build_object('pedido', p.codigo, 'monto', v_resto, 'referencia', v_ref));
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', v_q2, p.cliente_id, 'armar_con_saldo_inicial',
          jsonb_build_object('pedido', p.codigo, 'saldo_inicial', s.id, 'factura', s.factura_numero, 'monto_saldo', s.monto,
                             'cuota_resto', v_q1, 'monto_resto', v_resto, 'pagado_antes', v_pagado));
  return 2;
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Pedidos sin cuotas: también los cumplidos, con lo despachado y el motivo; los ve el comercial del cliente
-- ---------------------------------------------------------------------------
drop function if exists public.pedidos_sin_cuotas();
create function public.pedidos_sin_cuotas()
returns table (pedido_id uuid, codigo text, cliente_id uuid, cliente text, estado text, toneladas numeric,
               precio_t numeric, moneda text, terminos_pago text, total numeric,
               saldo_id uuid, saldo_factura text, saldo_monto numeric, saldo_coincide boolean,
               despachado numeric, motivo text, gestiona boolean)
language sql stable security definer
set search_path = public as $$
  with yo as (select public.gestiona_cobranzas() as todo, public.es_comercial() as comercial, auth.uid() as uid)
  select p.id, p.codigo, p.cliente_id, cl.razon_social, p.estado, p.toneladas, c.precio_t, c.moneda, c.terminos_pago,
         round(p.toneladas * c.precio_t, 2), s.id, s.factura_numero, s.monto,
         s.id is not null and c.precio_t is not null and s.moneda = c.moneda and abs(s.monto - round(p.toneladas * c.precio_t, 2)) < 0.01,
         coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                    where e.pedido_id = p.id and e.estado <> 'cancelado'), 0),
         case when c.precio_t is null then 'sin_precio'
              when s.id is not null and s.moneda = c.moneda then 'saldo_inicial'
              else 'sin_cuotas' end,
         yo.todo
    from public.pedidos p
    cross join yo
    join public.clientes cl on cl.id = p.cliente_id
    left join public.condiciones_pedido c on c.pedido_id = p.id
    left join lateral (
      select x.id, x.factura_numero, x.monto, x.moneda from public.cxc_cuotas x
       where x.cliente_id = p.cliente_id and x.origen = 'saldo_inicial' and not x.anulada
         and (x.pedido_id is null or x.pedido_id = p.id)
       order by (c.precio_t is not null and x.moneda = c.moneda and abs(x.monto - round(p.toneladas * c.precio_t, 2)) < 0.01) desc,
                (x.pedido_id = p.id) desc nulls last, x.creado_en
       limit 1) s on true
   where (yo.todo or (yo.comercial and cl.comercial_id = yo.uid))
     and p.estado in ('confirmado', 'en_ejecucion', 'cumplido')
     and not exists (select 1 from public.cxc_cuotas q where q.pedido_id = p.id and not q.anulada and q.origen = 'pedido')
   order by (c.precio_t is null) desc, p.codigo
$$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.cxc_saldo_inicial_suelto(uuid), public.cxc_cuadrar_pedido(uuid) from public, anon, authenticated;
revoke execute on function public.armar_cuotas_con_saldo(uuid, uuid, jsonb), public.pedidos_sin_cuotas() from public, anon;
grant execute on function public.armar_cuotas_con_saldo(uuid, uuid, jsonb), public.pedidos_sin_cuotas() to authenticated;
