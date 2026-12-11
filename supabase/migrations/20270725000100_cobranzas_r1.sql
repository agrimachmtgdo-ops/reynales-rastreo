-- Cobranzas R1 · Seguridad y cifras (corrige hallazgos de la revisión de punta a punta del 10-dic).
--  1. Las funciones internas (cálculos y creación de cuotas) ya no se pueden llamar desde el panel;
--     nadie del panel puede vaciar (TRUNCATE) las tablas de cobranza.
--  2. Aplicar un abono bloquea el abono y las cuotas (dos personas a la vez no pueden sobreaplicar);
--     el disponible se calcula sin redondear cada línea (sin «fugas» de centavos).
--  3. Lo DECLARADO no cuenta como pagado: estado «por_confirmar» y semáforo «Pago por confirmar».
--  4. Las cuotas de un pedido las cambia solo tesorería, gerencia o el administrador, y deben sumar el
--     total del pedido (toneladas × precio). Lo no enviado (factura) se conserva.
--  5. El saldo inicial no se duplica con las cuotas del pedido ni se carga a un pedido cancelado.
--  6. Confirmar un pedido nunca falla por las cuotas (anticipo vacío, 0 % o 100 %).
--  7. registrar_abono: la cuenta debe ser de la moneda del abono, el comprobante debe estar en la carpeta
--     del cliente, «saldo inicial» solo tesorería, mensaje claro ante duplicados, sin datos del ordenante
--     en la bitácora.
--  8. Clientes sin comercial asignado: solo los ven administrador, gerencia y tesorería.
-- Reversión: supabase/revertir/20270725000100_cobranzas_r1.sql

-- ---------------------------------------------------------------------------
-- 8 · Quién ve las cuentas de un cliente
-- ---------------------------------------------------------------------------
create or replace function public.ve_cobranzas(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.gestiona_cobranzas()
      or (public.es_comercial() and exists (
            select 1 from public.clientes c where c.id = p_cliente and c.comercial_id = auth.uid()))
$$;

-- ---------------------------------------------------------------------------
-- 2 · Conversión sin redondeo (para el consumo de un abono) y disponible exacto
-- ---------------------------------------------------------------------------
create or replace function public.cxc_consumo(p_monto numeric, p_de text, p_a text, p_tc numeric)
returns numeric language sql immutable
set search_path = public as $$
  select case when p_de = p_a then p_monto
              when p_de = 'BOB' and p_a = 'USD' then p_monto / p_tc
              else p_monto * p_tc end
$$;

-- Lo no aplicado de un abono, en su moneda (redondeado a centavos solo al final).
create or replace function public.cxc_disponible_abono(p_abono uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(b.monto - coalesce((select sum(public.cxc_consumo(a.monto, q.moneda, b.moneda, b.tipo_cambio))
                                     from public.cxc_aplicaciones a join public.cxc_cuotas q on q.id = a.cuota_id
                                    where a.abono_id = b.id), 0), 2)
    from public.cxc_abonos b where b.id = p_abono
$$;

-- ---------------------------------------------------------------------------
-- 2 · Aplicar un abono con bloqueo
-- ---------------------------------------------------------------------------
create or replace function public.aplicar_abono(p_abono uuid, p_aplicaciones jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b      public.cxc_abonos;
  a      jsonb;
  q      public.cxc_cuotas;
  v_m    numeric;
  v_sal  numeric;
  v_disp numeric;
  v_max  numeric;
begin
  select * into b from public.cxc_abonos where id = p_abono for update;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono está anulado.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(b.cliente_id) and public.es_comercial())) then
    raise exception 'No tiene permiso para los abonos de este cliente.' using errcode = '42501';
  end if;
  if p_aplicaciones is null or jsonb_typeof(p_aplicaciones) <> 'array' then return; end if;
  -- Bloquea las cuotas en orden fijo (evita bloqueos cruzados entre dos usuarios).
  perform 1 from public.cxc_cuotas x
   where x.id in (select (e ->> 'cuota_id')::uuid from jsonb_array_elements(p_aplicaciones) e)
   order by x.id for update;
  for a in select * from jsonb_array_elements(p_aplicaciones) loop
    v_m := round(coalesce(nullif(a ->> 'monto', '')::numeric, 0), 2);
    if v_m = 0 then continue; end if;
    if v_m < 0.01 then raise exception 'El monto a aplicar debe ser de al menos 0,01.'; end if;
    select * into q from public.cxc_cuotas where id = (a ->> 'cuota_id')::uuid and not anulada;
    if q.id is null or q.cliente_id <> b.cliente_id then raise exception 'La cuota no es de este cliente.'; end if;
    v_sal := q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id);
    if v_m > v_sal then
      raise exception 'Se aplica % a una cuota que debe %. Deje la diferencia a cuenta del cliente.', v_m, v_sal;
    end if;
    -- Disponible exacto del abono, expresado en la moneda de la cuota (a centavos).
    select b.monto - coalesce(sum(public.cxc_consumo(x.monto, c.moneda, b.moneda, b.tipo_cambio)), 0) into v_disp
      from public.cxc_aplicaciones x join public.cxc_cuotas c on c.id = x.cuota_id
     where x.abono_id = b.id;
    v_max := round(public.cxc_consumo(v_disp, b.moneda, q.moneda, b.tipo_cambio), 2);
    if v_m > v_max then
      raise exception 'Lo aplicado supera lo disponible del abono (quedan %).', greatest(v_max, 0);
    end if;
    insert into public.cxc_aplicaciones (abono_id, cuota_id, monto, creado_por) values (b.id, q.id, v_m, auth.uid());
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('abono', b.id, b.cliente_id, 'aplicar', jsonb_build_object('cuota_id', q.id, 'monto', v_m));
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Registrar un abono
-- ---------------------------------------------------------------------------
create or replace function public.registrar_abono(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id     uuid;
  v_cli    uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_cta    uuid := nullif(p_datos ->> 'cuenta_id', '')::uuid;
  v_fecha  date := nullif(p_datos ->> 'fecha_valor', '')::date;
  v_mon    text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_monto  numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_op     text := nullif(btrim(p_datos ->> 'numero_operacion'), '');
  v_sha    text := nullif(lower(btrim(p_datos ->> 'comprobante_sha256')), '');
  v_ruta   text := nullif(btrim(p_datos ->> 'comprobante_ruta'), '');
  v_origen text := coalesce(nullif(p_datos ->> 'origen', ''), 'manual');
  v_conf   boolean := coalesce((p_datos ->> 'confirmar')::boolean, false);
  v_cta_mon text;
  v_previo record;
begin
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if not (public.gestiona_cobranzas() or (public.ve_cobranzas(v_cli) and public.es_comercial())) then
    raise exception 'No tiene permiso para registrar abonos de este cliente.' using errcode = '42501';
  end if;
  if v_conf and not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador. Guárdelo como declarado.' using errcode = '42501';
  end if;
  if v_origen not in ('manual', 'whatsapp', 'saldo_inicial') then raise exception 'Origen del abono no válido.'; end if;
  if v_origen = 'saldo_inicial' and not public.gestiona_cobranzas() then
    raise exception 'Los saldos iniciales los cargan tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_fecha is null then raise exception 'Escriba la fecha valor del depósito.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date + 1 then raise exception 'La fecha del depósito no puede ser futura.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto del depósito.'; end if;
  if v_mon not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if v_cta is not null then
    select moneda into v_cta_mon from public.cuentas_bancarias where id = v_cta and activa;
    if v_cta_mon is null then raise exception 'La cuenta que recibió no es una cuenta activa de la empresa.'; end if;
    if v_cta_mon <> v_mon then
      raise exception 'La cuenta elegida es en %, pero el depósito es en %. Elija una cuenta de la misma moneda.',
        case v_cta_mon when 'USD' then 'USD' else 'Bs' end, case v_mon when 'USD' then 'USD' else 'Bs' end;
    end if;
  end if;
  if coalesce(p_datos ->> 'medio', 'transferencia') not in ('efectivo', 'cheque') and v_cta is null then
    raise exception 'Elija la cuenta de la empresa que recibió el depósito.';
  end if;
  if v_ruta is not null and (v_ruta not like v_cli::text || '/%' or v_ruta like '%..%') then
    raise exception 'El comprobante no corresponde a la carpeta de este cliente.';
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

  begin
    insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, numero_operacion,
                                   banco_origen, ordenante, glosa, comprobante_ruta, comprobante_sha256, origen, estado,
                                   registrado_por, confirmado_en, confirmado_por)
    values (v_cli, v_cta, v_fecha, v_mon, v_monto, public.tipo_cambio_del_dia(v_fecha),
            coalesce(nullif(p_datos ->> 'medio', ''), 'transferencia'), v_op,
            nullif(btrim(p_datos ->> 'banco_origen'), ''), nullif(btrim(p_datos ->> 'ordenante'), ''), nullif(btrim(p_datos ->> 'glosa'), ''),
            v_ruta, v_sha, v_origen,
            case when v_conf then 'confirmado' else 'declarado' end, auth.uid(),
            case when v_conf then now() end, case when v_conf then auth.uid() end)
    returning id into v_id;
  exception when unique_violation then
    -- Dos personas registraron el mismo depósito a la vez.
    raise exception 'Ese depósito ya fue registrado (mismo n.º de operación o mismo comprobante). Revise la lista de abonos.'
      using errcode = '23505';
  end;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, case when v_conf then 'registrar_confirmado' else 'registrar' end,
          (p_datos - 'aplicaciones' - 'comprobante_sha256' - 'ordenante' - 'banco_origen'));
  perform public.aplicar_abono(v_id, p_datos -> 'aplicaciones');
  return v_id;
end $$;

-- Confirmar y anular bloquean el abono (no se cruzan con una aplicación en curso).
create or replace function public.confirmar_abono(p_abono uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into b from public.cxc_abonos where id = p_abono for update;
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
  select * into b from public.cxc_abonos where id = p_abono for update;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado = 'anulado' then raise exception 'El abono ya está anulado.'; end if;
  update public.cxc_abonos
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = btrim(p_motivo)
   where id = p_abono;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', p_abono, b.cliente_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'estado_anterior', b.estado));
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Cuotas por defecto al confirmar: nunca hace fallar la confirmación
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 4 · Cuotas del pedido: solo quien lleva las cuentas y cuadrando con el total
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 5 · Saldo inicial sin duplicar
-- ---------------------------------------------------------------------------
create or replace function public.cargar_saldo_inicial(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id  uuid;
  v_ped uuid := nullif(p_datos ->> 'pedido_id', '')::uuid;
  v_cli uuid := (p_datos ->> 'cliente_id')::uuid;
  v_est text;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Solo el administrador, gerencia o tesorería cargan saldos iniciales.' using errcode = '42501';
  end if;
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if v_ped is not null then
    select estado into v_est from public.pedidos where id = v_ped and cliente_id = v_cli for update;
    if v_est is null then raise exception 'El pedido no es de ese cliente.'; end if;
    if v_est = 'cancelado' then raise exception 'El pedido está cancelado; no se le cargan saldos.'; end if;
    if exists (select 1 from public.cxc_cuotas where pedido_id = v_ped and origen = 'pedido' and not anulada) then
      raise exception 'Ese pedido ya tiene sus cuotas en el sistema. Anote la factura en la cuota que corresponde en lugar de cargar un saldo inicial.';
    end if;
  end if;
  if coalesce((p_datos ->> 'monto')::numeric, 0) <= 0 then raise exception 'Escriba el monto de la factura.'; end if;
  if coalesce(btrim(p_datos ->> 'factura_numero'), '') = '' or (p_datos ->> 'factura_fecha') is null then
    raise exception 'Escriba el número y la fecha de la factura.';
  end if;
  if exists (select 1 from public.cxc_cuotas where cliente_id = v_cli and origen = 'saldo_inicial' and not anulada
               and upper(btrim(factura_numero)) = upper(btrim(p_datos ->> 'factura_numero'))) then
    raise exception 'La factura % de este cliente ya está cargada como saldo inicial.', btrim(p_datos ->> 'factura_numero');
  end if;
  insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el,
                                 factura_numero, factura_fecha, nota, creado_por)
  values (v_cli, v_ped,
          coalesce((select max(numero) + 1 from public.cxc_cuotas where pedido_id = v_ped and not anulada), 1),
          'saldo_inicial', coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'), round((p_datos ->> 'monto')::numeric, 2),
          coalesce(nullif(p_datos ->> 'termino', ''), 'otro'), 'fecha', nullif(p_datos ->> 'vence_el', '')::date,
          btrim(p_datos ->> 'factura_numero'), (p_datos ->> 'factura_fecha')::date, nullif(btrim(p_datos ->> 'nota'), ''), auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', v_id, v_cli, 'saldo_inicial', p_datos);
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Lecturas: lo declarado no cuenta como pagado
-- ---------------------------------------------------------------------------
-- Estados: pagada (cubierta con lo confirmado en banco) · por_confirmar (cubierta, pero con abonos
-- solo declarados) · vencida · por_vencer · sin_vencimiento. «saldo» descuenta todo lo aplicado
-- (para no aplicar dos veces); «saldo_confirmado» descuenta solo lo confirmado en banco.
drop function public.cuotas_cxc(uuid, uuid);
create function public.cuotas_cxc(p_cliente uuid default null, p_pedido uuid default null)
returns table (id uuid, cliente_id uuid, pedido_id uuid, pedido_codigo text, numero smallint, origen text, toneladas numeric,
               precio_t numeric, moneda text, monto numeric, ajustes numeric, pagado numeric, pagado_confirmado numeric,
               saldo numeric, termino text, vence_regla text, vence_dias smallint, vence_hecho text, vence_el date,
               factura_numero text, factura_fecha date, nota text, estado text, dias_vencida integer, saldo_confirmado numeric)
language sql stable security definer
set search_path = public as $$
  with permiso as (
    select public.gestiona_cobranzas() as todo, public.es_comercial() as comercial, auth.uid() as yo,
           (now() at time zone 'America/La_Paz')::date as hoy
  ), base as (
    select q.*, p.codigo as pedido_codigo, j.ajustes, x.pagado, x.confirmado,
           q.monto + j.ajustes - x.pagado as saldo,
           q.monto + j.ajustes - x.confirmado as saldo_conf, pm.hoy
      from public.cxc_cuotas q
      join public.clientes cl on cl.id = q.cliente_id
      cross join permiso pm
      left join public.pedidos p on p.id = q.pedido_id
      cross join lateral (
        select coalesce(sum(case when aj.tipo = 'debito' then aj.monto else -aj.monto end), 0) as ajustes
          from public.cxc_ajustes aj where aj.cuota_id = q.id and aj.estado = 'aprobado') j
      cross join lateral (
        select coalesce(sum(a.monto), 0) as pagado,
               coalesce(sum(a.monto) filter (where b.estado = 'confirmado'), 0) as confirmado
          from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
         where a.cuota_id = q.id and b.estado <> 'anulado') x
     where not q.anulada
       and (pm.todo or (pm.comercial and cl.comercial_id = pm.yo))
       and (p_cliente is null or q.cliente_id = p_cliente)
       and (p_pedido is null or q.pedido_id = p_pedido)
  )
  select id, cliente_id, pedido_id, pedido_codigo, numero, origen, toneladas, precio_t, moneda, monto, ajustes,
         pagado, confirmado, saldo, termino, vence_regla, vence_dias, vence_hecho, vence_el, factura_numero, factura_fecha, nota,
         case when saldo_conf <= 0 then 'pagada'
              when saldo <= 0 then 'por_confirmar'
              when vence_el is null then 'sin_vencimiento'
              when vence_el < hoy then 'vencida'
              else 'por_vencer' end,
         case when vence_el is not null and saldo > 0 then greatest(hoy - vence_el, 0) end,
         saldo_conf
    from base
   order by vence_el nulls last, numero
$$;

-- Semáforo sin montos: vencido → pendiente → por confirmar (cubierto solo con declarados) → al día.
create or replace function public.semaforo_pago_pedido(p_pedido uuid)
returns text language sql stable security definer
set search_path = public as $$
  with c as (
    select q.vence_el,
           q.monto + public.cxc_ajuste_cuota(q.id) - x.pagado as saldo,
           q.monto + public.cxc_ajuste_cuota(q.id) - x.confirmado as saldo_conf
      from public.cxc_cuotas q
      cross join lateral (
        select coalesce(sum(a.monto), 0) as pagado,
               coalesce(sum(a.monto) filter (where b.estado = 'confirmado'), 0) as confirmado
          from public.cxc_aplicaciones a join public.cxc_abonos b on b.id = a.abono_id
         where a.cuota_id = q.id and b.estado <> 'anulado') x
     where q.pedido_id = p_pedido and not q.anulada
  )
  select case
           when not public.es_personal() then null
           when not exists (select 1 from c) then 'sin_cuotas'
           when exists (select 1 from c where saldo > 0 and vence_el < (now() at time zone 'America/La_Paz')::date) then 'vencido'
           when exists (select 1 from c where saldo > 0) then 'pendiente'
           when exists (select 1 from c where saldo_conf > 0) then 'por_confirmar'
           else 'al_dia' end
$$;

-- ---------------------------------------------------------------------------
-- 1 · Permisos
-- ---------------------------------------------------------------------------
-- Funciones internas: solo las usan otras funciones (que corren como dueño) y los disparadores.
revoke execute on function
  public.cxc_crear_cuotas_pedido(uuid), public.trg_cxc_pedido_confirmado(),
  public.cxc_pagado_cuota(uuid), public.cxc_ajuste_cuota(uuid),
  public.cxc_vence(text, smallint, date, date, date), public.cxc_convertir(numeric, text, text, numeric),
  public.cxc_consumo(numeric, text, text, numeric), public.cxc_disponible_abono(uuid)
from public, anon, authenticated;
revoke execute on function public.cuotas_cxc(uuid, uuid) from public, anon;
grant execute on function public.cuotas_cxc(uuid, uuid) to authenticated;
-- Nadie del panel vacía ni referencia las tablas de cobranza.
revoke truncate, references, trigger on table
  public.cuentas_bancarias, public.cxc_bitacora, public.cxc_cuotas, public.cxc_abonos,
  public.cxc_aplicaciones, public.cxc_ajustes
from public, anon, authenticated;
