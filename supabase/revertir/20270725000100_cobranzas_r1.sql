-- Revierte 20270725000100_cobranzas_r1: vuelven las definiciones de Cobranzas C1a.
-- No borra datos. Se mantienen, por seguridad, los permisos retirados (funciones internas y TRUNCATE),
-- salvo cxc_disponible_abono que C1a daba a authenticated.

drop function if exists public.cuotas_cxc(uuid, uuid);

create or replace function public.ve_cobranzas(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.gestiona_cobranzas()
      or (public.es_comercial() and exists (
            select 1 from public.clientes c
             where c.id = p_cliente and (c.comercial_id is null or c.comercial_id = auth.uid())))
$$;

create or replace function public.cxc_disponible_abono(p_abono uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select b.monto - coalesce((select sum(public.cxc_convertir(a.monto, q.moneda, b.moneda, b.tipo_cambio))
                               from public.cxc_aplicaciones a join public.cxc_cuotas q on q.id = a.cuota_id
                              where a.abono_id = b.id), 0)
    from public.cxc_abonos b where b.id = p_abono
$$;

create or replace function public.aplicar_abono(p_abono uuid, p_aplicaciones jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b      public.cxc_abonos;
  a      jsonb;
  q      public.cxc_cuotas;
  v_m    numeric;
  v_sal  numeric;
begin
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono está anulado.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(b.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para los abonos de este cliente.' using errcode = '42501';
  end if;
  for a in select * from jsonb_array_elements(coalesce(p_aplicaciones, '[]'::jsonb)) loop
    v_m := (a ->> 'monto')::numeric;
    if coalesce(v_m, 0) <= 0 then continue; end if;
    select * into q from public.cxc_cuotas where id = (a ->> 'cuota_id')::uuid and not anulada;
    if q.id is null or q.cliente_id <> b.cliente_id then raise exception 'La cuota no es de este cliente.'; end if;
    v_sal := q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id);
    if v_m > v_sal then
      raise exception 'Se aplica % a una cuota que debe %. Deje la diferencia a cuenta del cliente.', v_m, v_sal;
    end if;
    if public.cxc_convertir(v_m, q.moneda, b.moneda, b.tipo_cambio) > public.cxc_disponible_abono(b.id) + 0.01 then
      raise exception 'Lo aplicado supera el monto del abono.';
    end if;
    insert into public.cxc_aplicaciones (abono_id, cuota_id, monto, creado_por) values (b.id, q.id, v_m, auth.uid());
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('abono', b.id, b.cliente_id, 'aplicar', jsonb_build_object('cuota_id', q.id, 'monto', v_m));
  end loop;
end $$;

create or replace function public.registrar_abono(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id    uuid;
  v_cli   uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_cta   uuid := nullif(p_datos ->> 'cuenta_id', '')::uuid;
  v_fecha date := nullif(p_datos ->> 'fecha_valor', '')::date;
  v_mon   text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_monto numeric := nullif(p_datos ->> 'monto', '')::numeric;
  v_op    text := nullif(btrim(p_datos ->> 'numero_operacion'), '');
  v_sha   text := nullif(lower(btrim(p_datos ->> 'comprobante_sha256')), '');
  v_conf  boolean := coalesce((p_datos ->> 'confirmar')::boolean, false);
  v_previo record;
begin
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(v_cli) and public.es_comercial())) then
    raise exception 'No tiene permiso para registrar abonos de este cliente.' using errcode = '42501';
  end if;
  if v_conf and not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador. Guárdelo como declarado.' using errcode = '42501';
  end if;
  if v_fecha is null then raise exception 'Escriba la fecha valor del depósito.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date + 1 then raise exception 'La fecha del depósito no puede ser futura.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto del depósito.'; end if;
  if v_mon not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if v_cta is not null and not exists (select 1 from public.cuentas_bancarias where id = v_cta and activa) then
    raise exception 'La cuenta que recibió no es una cuenta activa de la empresa.';
  end if;
  if coalesce(p_datos ->> 'medio', 'transferencia') not in ('efectivo', 'cheque') and v_cta is null then
    raise exception 'Elija la cuenta de la empresa que recibió el depósito.';
  end if;
  -- Duplicados: el mismo n.º de operación en la misma cuenta o el mismo archivo.
  if v_op is not null then
    select b.id, b.fecha_valor, b.monto into v_previo from public.cxc_abonos b
     where b.cuenta_id is not distinct from v_cta and upper(btrim(b.numero_operacion)) = upper(v_op) and b.estado <> 'anulado' limit 1;
    if v_previo.id is not null then
      raise exception 'Ese n.º de operación ya está registrado en esa cuenta (abono del %, monto %).', to_char(v_previo.fecha_valor, 'DD-MM-YYYY'), v_previo.monto
        using errcode = '23505';
    end if;
  end if;
  if v_sha is not null and exists (select 1 from public.cxc_abonos where comprobante_sha256 = v_sha and estado <> 'anulado') then
    raise exception 'Ese comprobante ya se registró antes (mismo archivo).' using errcode = '23505';
  end if;

  insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion,
                                 banco_origen, ordenante, glosa, comprobante_ruta, comprobante_sha256, origen, estado,
                                 registrado_por, confirmado_en, confirmado_por)
  values (v_cli, v_cta, v_fecha, v_mon, v_monto, public.tipo_cambio_del_dia(v_fecha),
          coalesce(nullif(p_datos ->> 'medio', ''), 'transferencia'), v_op,
          nullif(btrim(p_datos ->> 'banco_origen'), ''), nullif(btrim(p_datos ->> 'ordenante'), ''), nullif(btrim(p_datos ->> 'glosa'), ''),
          nullif(p_datos ->> 'comprobante_ruta', ''), v_sha, coalesce(nullif(p_datos ->> 'origen', ''), 'manual'),
          case when v_conf then 'confirmado' else 'declarado' end, auth.uid(),
          case when v_conf then now() end, case when v_conf then auth.uid() end)
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, case when v_conf then 'registrar_confirmado' else 'registrar' end,
          (p_datos - 'aplicaciones' - 'comprobante_sha256'));
  perform public.aplicar_abono(v_id, p_datos -> 'aplicaciones');
  return v_id;
end $$;

create or replace function public.confirmar_abono(p_abono uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado <> 'declarado' then raise exception 'Solo se confirma un abono declarado.'; end if;
  update public.cxc_abonos set estado = 'confirmado', confirmado_en = now(), confirmado_por = auth.uid() where id = p_abono;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion) values ('abono', p_abono, b.cliente_id, 'confirmar');
end $$;

create or replace function public.anular_abono(p_abono uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Anular un abono lo hacen gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into b from public.cxc_abonos where id = p_abono;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono ya está anulado.'; end if;
  update public.cxc_abonos
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = btrim(p_motivo)
   where id = p_abono;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', p_abono, b.cliente_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_anterior', b.estado));
end $$;

create or replace function public.cxc_crear_cuotas_pedido(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p     public.pedidos;
  c     public.condiciones_pedido;
  v_tot numeric;
  v_ant numeric;
  v_conf date;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return 0; end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido) then return 0; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;
  v_tot := round(p.toneladas * c.precio_t, 2);
  if c.terminos_pago = 'anticipado' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'anticipado', 'al_confirmar', v_conf);
  elsif c.terminos_pago = 'anticipo_y_saldo' then
    v_ant := round(v_tot * coalesce(c.anticipo_pct, 0) / 100, 2);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, 1, round(p.toneladas * c.anticipo_pct / 100, 3), c.precio_t, c.moneda, v_ant, 'anticipo', 'al_confirmar', v_conf);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 2, p.toneladas - round(p.toneladas * c.anticipo_pct / 100, 3), c.precio_t, c.moneda,
            v_tot - v_ant, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif c.terminos_pago = 'credito' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'credito', 'dias_factura', coalesce(c.saldo_dias, 0));
  else
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_hecho)
    values (p.cliente_id, p.id, 1, p.toneladas, c.precio_t, c.moneda, v_tot, 'contra_documentos', 'hecho', 'entrega de documentos al cliente');
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'cuota', q.id, q.cliente_id, 'crear', jsonb_build_object('pedido', p.codigo, 'monto', q.monto, 'termino', q.termino)
    from public.cxc_cuotas q where q.pedido_id = p_pedido;
  return (select count(*) from public.cxc_cuotas where pedido_id = p_pedido);
end $$;

create or replace function public.trg_cxc_pedido_confirmado()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_table_name = 'pedidos' then
    if new.estado = 'confirmado' and old.estado = 'borrador' then
      perform public.cxc_crear_cuotas_pedido(new.id);
    end if;
  else
    perform public.cxc_crear_cuotas_pedido(new.pedido_id);
  end if;
  return null;
end $$;

create or replace function public.guardar_cuotas_pedido(p_pedido uuid, p_cuotas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p      public.pedidos;
  c      public.condiciones_pedido;
  q      jsonb;
  v_id   uuid;
  v_num  smallint;
  v_conf date;
  v_regla text;
begin
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(p.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para cambiar las cuotas de este cliente.' using errcode = '42501';
  end if;
  if p.estado in ('borrador', 'cancelado') then raise exception 'Las cuotas se cargan a un pedido confirmado.'; end if;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null then raise exception 'Cargue primero el precio y las condiciones del pedido.'; end if;
  if jsonb_typeof(p_cuotas) <> 'array' or jsonb_array_length(p_cuotas) = 0 then raise exception 'Indique al menos una cuota.'; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;

  -- Cuotas que desaparecen: solo sin pagos aplicados.
  if exists (select 1 from public.cxc_cuotas x
              where x.pedido_id = p_pedido and not x.anulada
                and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero)
                and public.cxc_pagado_cuota(x.id) > 0) then
    raise exception 'Una cuota con pagos aplicados no se puede quitar. Anule primero el abono o reasígnelo.';
  end if;
  update public.cxc_cuotas x set anulada = true, anulada_motivo = 'Quitada al cambiar las cuotas del pedido'
   where x.pedido_id = p_pedido and not x.anulada
     and not exists (select 1 from jsonb_array_elements(p_cuotas) e where (e ->> 'numero')::smallint = x.numero);

  for q in select * from jsonb_array_elements(p_cuotas) loop
    v_num := (q ->> 'numero')::smallint;
    v_regla := q ->> 'vence_regla';
    if v_num is null then raise exception 'Cada cuota necesita su número.'; end if;
    if coalesce((q ->> 'monto')::numeric, 0) <= 0 then raise exception 'La cuota % necesita un monto mayor que cero.', v_num; end if;
    if v_regla = 'dias_factura' and (q ->> 'vence_dias') is null then raise exception 'Indique los días de crédito de la cuota %.', v_num; end if;
    if v_regla = 'hecho' and coalesce(btrim(q ->> 'vence_hecho'), '') = '' then raise exception 'Indique el hecho que vence la cuota % (ej. «antes de la nacionalización»).', v_num; end if;
    if v_regla = 'fecha' and (q ->> 'vence_el') is null then raise exception 'Indique la fecha de vencimiento de la cuota %.', v_num; end if;
    select id into v_id from public.cxc_cuotas where pedido_id = p_pedido and numero = v_num and not anulada;
    if v_id is not null and (q ->> 'monto')::numeric + public.cxc_ajuste_cuota(v_id) < public.cxc_pagado_cuota(v_id) then
      raise exception 'La cuota % ya tiene pagos por más de ese monto.', v_num;
    end if;
    if v_id is null then
      insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla,
                                     vence_dias, vence_hecho, vence_el, factura_numero, factura_fecha, nota, creado_por)
      values (p.cliente_id, p.id, v_num, nullif(q ->> 'toneladas', '')::numeric, c.precio_t, c.moneda, (q ->> 'monto')::numeric,
              q ->> 'termino', v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(btrim(q ->> 'vence_hecho'), ''),
              public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(q ->> 'factura_fecha', '')::date, v_conf, nullif(q ->> 'vence_el', '')::date),
              nullif(btrim(q ->> 'factura_numero'), ''), nullif(q ->> 'factura_fecha', '')::date, nullif(btrim(q ->> 'nota'), ''), auth.uid())
      returning id into v_id;
    else
      update public.cxc_cuotas
         set toneladas = nullif(q ->> 'toneladas', '')::numeric, precio_t = c.precio_t, monto = (q ->> 'monto')::numeric,
             termino = q ->> 'termino', vence_regla = v_regla, vence_dias = nullif(q ->> 'vence_dias', '')::smallint,
             vence_hecho = nullif(btrim(q ->> 'vence_hecho'), ''),
             vence_el = public.cxc_vence(v_regla, nullif(q ->> 'vence_dias', '')::smallint, nullif(q ->> 'factura_fecha', '')::date, v_conf, nullif(q ->> 'vence_el', '')::date),
             factura_numero = nullif(btrim(q ->> 'factura_numero'), ''), factura_fecha = nullif(q ->> 'factura_fecha', '')::date,
             nota = nullif(btrim(q ->> 'nota'), '')
       where id = v_id;
    end if;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('cuota', v_id, p.cliente_id, 'guardar', q || jsonb_build_object('pedido', p.codigo));
  end loop;
end $$;

create or replace function public.cargar_saldo_inicial(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id  uuid;
  v_ped uuid := nullif(p_datos ->> 'pedido_id', '')::uuid;
  v_cli uuid := (p_datos ->> 'cliente_id')::uuid;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Solo el administrador, gerencia o tesorería cargan saldos iniciales.' using errcode = '42501';
  end if;
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if v_ped is not null and not exists (select 1 from public.pedidos where id = v_ped and cliente_id = v_cli) then
    raise exception 'El pedido no es de ese cliente.';
  end if;
  if coalesce((p_datos ->> 'monto')::numeric, 0) <= 0 then raise exception 'Escriba el monto de la factura.'; end if;
  if coalesce(btrim(p_datos ->> 'factura_numero'), '') = '' or (p_datos ->> 'factura_fecha') is null then
    raise exception 'Escriba el número y la fecha de la factura.';
  end if;
  insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el,
                                 factura_numero, factura_fecha, nota, creado_por)
  values (v_cli, v_ped,
          coalesce((select max(numero) + 1 from public.cxc_cuotas where pedido_id = v_ped and not anulada), 1),
          'saldo_inicial', coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'), (p_datos ->> 'monto')::numeric,
          coalesce(nullif(p_datos ->> 'termino', ''), 'otro'), 'fecha', nullif(p_datos ->> 'vence_el', '')::date,
          btrim(p_datos ->> 'factura_numero'), (p_datos ->> 'factura_fecha')::date, nullif(btrim(p_datos ->> 'nota'), ''), auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', v_id, v_cli, 'saldo_inicial', p_datos);
  return v_id;
end $$;

create or replace function public.semaforo_pago_pedido(p_pedido uuid)
returns text language sql stable security definer
set search_path = public as $$
  select case
           when not public.es_personal() then null
           when not exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada) then 'sin_cuotas'
           when exists (select 1 from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada
                          and q.vence_el < (now() at time zone 'America/La_Paz')::date
                          and q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) > 0) then 'vencido'
           when exists (select 1 from public.cxc_cuotas q where q.pedido_id = p_pedido and not q.anulada
                          and q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) > 0) then 'pendiente'
           else 'al_dia' end
$$;

create function public.cuotas_cxc(p_cliente uuid default null, p_pedido uuid default null)
returns table (id uuid, cliente_id uuid, pedido_id uuid, pedido_codigo text, numero smallint, origen text, toneladas numeric,
               precio_t numeric, moneda text, monto numeric, ajustes numeric, pagado numeric, pagado_confirmado numeric,
               saldo numeric, termino text, vence_regla text, vence_dias smallint, vence_hecho text, vence_el date,
               factura_numero text, factura_fecha date, nota text, estado text, dias_vencida integer)
language sql stable security definer
set search_path = public as $$
  select q.id, q.cliente_id, q.pedido_id, p.codigo, q.numero, q.origen, q.toneladas, q.precio_t, q.moneda, q.monto,
         public.cxc_ajuste_cuota(q.id) as ajustes,
         x.pagado, x.confirmado,
         q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado as saldo,
         q.termino, q.vence_regla, q.vence_dias, q.vence_hecho, q.vence_el, q.factura_numero, q.factura_fecha, q.nota,
         case when q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado <= 0 then 'pagada'
              when q.vence_el is null then 'sin_vencimiento'
              when q.vence_el < (now() at time zone 'America/La_Paz')::date then 'vencida'
              else 'por_vencer' end as estado,
         case when q.vence_el is not null and q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado > 0
              then greatest((now() at time zone 'America/La_Paz')::date - q.vence_el, 0) end as dias_vencida
    from public.cxc_cuotas q
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (
      select coalesce(sum(a.monto), 0) as pagado,
             coalesce(sum(a.monto) filter (where b.estado = 'confirmado'), 0) as confirmado
        from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
       where a.cuota_id = q.id and b.estado <> 'anulado') x
   where not q.anulada and public.ve_cobranzas(q.cliente_id)
     and (p_cliente is null or q.cliente_id = p_cliente)
     and (p_pedido is null or q.pedido_id = p_pedido)
   order by q.vence_el nulls last, q.numero
$$;

drop function if exists public.cxc_consumo(numeric, text, text, numeric);

revoke execute on function public.cuotas_cxc(uuid, uuid) from public, anon;
grant execute on function public.cuotas_cxc(uuid, uuid), public.cxc_disponible_abono(uuid) to authenticated;
