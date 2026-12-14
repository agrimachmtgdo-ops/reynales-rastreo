-- Reversión de 20280205000100_erp_e4a_facturas.sql (ERP · E4a · facturas, notas de crédito y libro de ventas).
-- Se detiene si ya se registró una factura o una nota de crédito desde el sistema (no las que la migración
-- pasó desde las cuotas ni las que creó el disparador al anotar un número en una cuota): borrarlas perdería datos.
-- Las cuotas conservan su número y fecha de factura (como antes de E4a). Las divisiones de cuotas no se deshacen
-- (solo ocurren al registrar facturas desde el sistema, y eso detiene la reversión).
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.ventas_documentos where origen = 'sistema' or tipo = 'nota_credito') then
    raise exception 'Hay facturas o notas de crédito registradas desde el sistema: no se revierte E4a.';
  end if;
  if exists (select 1 from public.cxc_bitacora where entidad = 'documento') then
    raise exception 'La bitácora de Cobranzas tiene movimientos de documentos de venta: no se revierte E4a.';
  end if;
end $$;

drop function if exists public.ventas_por_facturar();
drop function if exists public.facturas_pedido(uuid);
drop function if exists public.libro_ventas(date, date);
drop function if exists public.resolver_nota_credito(uuid, boolean, text);
drop function if exists public.registrar_nota_credito(jsonb);
drop function if exists public.anular_factura_venta(uuid, text);
drop function if exists public.completar_factura_venta(uuid, jsonb);
drop function if exists public.registrar_factura_venta(jsonb);

drop trigger if exists cxc_cuota_factura_monto on public.cxc_cuotas;
drop trigger if exists cxc_cuota_factura on public.cxc_cuotas;
drop function if exists public.trg_cxc_cuota_factura_monto();
drop function if exists public.trg_cxc_cuota_factura();
drop function if exists public.ventas_recalcular_factura(uuid);
drop function if exists public.ventas_vence_cuota(public.cxc_cuotas, date, date);
drop function if exists public.ventas_error_mes(date);
drop function if exists public.ventas_puede_registrar(uuid);

-- resolver_ajuste_cxc como estaba (C1a).
create or replace function public.resolver_ajuste_cxc(p_ajuste uuid, p_aprobar boolean, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  j public.cxc_ajustes;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Los ajustes los aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into j from public.cxc_ajustes where id = p_ajuste;
  if j.id is null then raise exception 'No existe ese ajuste.'; end if;
  if j.estado <> 'propuesto' then raise exception 'Ese ajuste ya fue resuelto.'; end if;
  if p_aprobar and j.tipo = 'credito'
     and (select q.monto from public.cxc_cuotas q where q.id = j.cuota_id) + public.cxc_ajuste_cuota(j.cuota_id) - j.monto
         < public.cxc_pagado_cuota(j.cuota_id) then
    raise exception 'La nota de crédito deja la cuota por debajo de lo ya pagado.';
  end if;
  update public.cxc_ajustes
     set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, resuelto_en = now(), resuelto_por = auth.uid(),
         nota_resolucion = nullif(btrim(p_nota), '')
   where id = p_ajuste;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('ajuste', p_ajuste, j.cliente_id, case when p_aprobar then 'aprobar' else 'rechazar' end, jsonb_build_object('nota', p_nota));
end $$;
revoke execute on function public.resolver_ajuste_cxc(uuid, boolean, text) from public, anon;
grant execute on function public.resolver_ajuste_cxc(uuid, boolean, text) to authenticated;

-- cxc_cuadrar_pedido (K1) y guardar_cuotas_pedido (R2) como estaban.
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
  -- Las cuotas + los ajustes (aprobados o propuestos) de las cuotas que siguen = lo que vale hoy el pedido.
  v_total := public.cxc_valor_pedido(p_pedido)
             - coalesce((select sum(case when j.tipo = 'debito' then j.monto else -j.monto end)
                           from public.cxc_ajustes j join public.cxc_cuotas x on x.id = j.cuota_id
                          where x.pedido_id = p_pedido and not x.anulada and x.origen = 'pedido' and j.estado in ('aprobado', 'propuesto')
                            and exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero)), 0);
  select coalesce(sum(round((e ->> 'monto')::numeric, 2)), 0) into v_suma from jsonb_array_elements(p_cuotas) e;
  if abs(v_suma - v_total) > 0.01 then
    raise exception 'Las cuotas suman % y deben sumar % (valor del pedido menos los ajustes ya anotados). Las diferencias van como ajuste.',
      v_suma, v_total;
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
  update public.cxc_ajustes j set estado = 'rechazado', resuelto_en = now(), resuelto_por = auth.uid(), nota_resolucion = 'Cuota quitada'
    from public.cxc_cuotas x
   where j.cuota_id = x.id and j.estado = 'propuesto' and x.pedido_id = p_pedido and x.origen = 'pedido' and not x.anulada
     and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero);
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

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste', 'mes'));

alter table public.cxc_ajustes drop column if exists documento_id;
alter table public.cxc_cuotas drop column if exists factura_id;
drop table if exists public.ventas_documento_envios;
drop table if exists public.ventas_documentos;
