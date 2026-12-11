-- Cobranzas R2 · Pedidos y cuotas siempre unidos (diseño aprobado por Ronald el 10-dic).
--  1. «Generar según los términos» para pedidos confirmados que aún no tienen cuotas.
--  2. Unir un saldo inicial (factura de antes del sistema) a la cuota de su pedido, sin cobrar dos veces:
--     los abonos aplicados pasan a la cuota y el saldo inicial queda anulado (nada se borra).
--  3. Cuando el pedido cambia (toneladas, precio, cierre con menos toneladas), Cobranzas PROPONE un ajuste
--     por la diferencia; gerencia lo aprueba o rechaza. Las cuotas nunca cambian solas de monto.
--  4. Pedido cancelado: sus cuotas se anulan con motivo y lo aplicado vuelve a quedar a cuenta del cliente.
--  5. Precio cargado o corregido después de confirmar: las cuotas se generan (o se propone el ajuste).
--  6. Lista de pedidos activos sin cuotas, con el saldo inicial que coincide (para Tesorería).
-- Reversión: supabase/revertir/20270726000100_cobranzas_r2.sql

-- ---------------------------------------------------------------------------
-- Cuotas por defecto: numeración tras las existentes y nunca si el pedido ya tiene cuotas vigentes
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
  v_n   smallint;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then return 0; end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada) then return 0; end if;
  v_conf := (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date;
  v_tot := round(coalesce(p.toneladas, 0) * coalesce(c.precio_t, 0), 2);
  if v_tot <= 0 then return 0; end if;
  v_n := 1;
  v_term := c.terminos_pago;
  v_pct := c.anticipo_pct;
  if v_term = 'anticipo_y_saldo' and coalesce(v_pct, 0) >= 100 then v_term := 'anticipado'; end if;
  if v_term = 'anticipo_y_saldo' and coalesce(v_pct, 0) <= 0 then v_term := 'solo_saldo'; end if;

  if v_term = 'anticipado' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, v_n, p.toneladas, c.precio_t, c.moneda, v_tot, 'anticipado', 'al_confirmar', v_conf);
  elsif v_term = 'anticipo_y_saldo' then
    v_ant := round(v_tot * v_pct / 100, 2);
    v_ant_t := round(p.toneladas * v_pct / 100, 3);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_el)
    values (p.cliente_id, p.id, v_n, nullif(v_ant_t, 0), c.precio_t, c.moneda, v_ant, 'anticipo', 'al_confirmar', v_conf);
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, v_n + 1, nullif(p.toneladas - v_ant_t, 0), c.precio_t, c.moneda,
            v_tot - v_ant, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif v_term = 'solo_saldo' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, v_n, p.toneladas, c.precio_t, c.moneda, v_tot, 'saldo', 'dias_factura', coalesce(c.saldo_dias, 0));
  elsif v_term = 'credito' then
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_dias)
    values (p.cliente_id, p.id, v_n, p.toneladas, c.precio_t, c.moneda, v_tot, 'credito', 'dias_factura', coalesce(c.saldo_dias, 0));
  else
    insert into public.cxc_cuotas (cliente_id, pedido_id, numero, toneladas, precio_t, moneda, monto, termino, vence_regla, vence_hecho)
    values (p.cliente_id, p.id, v_n, p.toneladas, c.precio_t, c.moneda, v_tot, 'contra_documentos', 'hecho', 'entrega de documentos al cliente');
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'cuota', q.id, q.cliente_id, 'crear', jsonb_build_object('pedido', p.codigo, 'monto', q.monto, 'termino', q.termino)
    from public.cxc_cuotas q where q.pedido_id = p_pedido and q.origen = 'pedido' and not q.anulada;
  return (select count(*) from public.cxc_cuotas where pedido_id = p_pedido and origen = 'pedido' and not anulada);
end $$;

-- Lo que vale hoy el pedido: toneladas × precio; cerrado con lo entregado, solo lo entregado.
create or replace function public.cxc_valor_pedido(p_pedido uuid)
returns numeric language plpgsql stable security definer
set search_path = public as $$
declare
  p      public.pedidos;
  c      public.condiciones_pedido;
  v_tons numeric;
  v_desp numeric;
begin
  select * into p from public.pedidos where id = p_pedido;
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if p.id is null or c.pedido_id is null then return null; end if;
  v_tons := p.toneladas;
  if p.cerrado_en is not null then
    select coalesce(sum(public.toneladas_despachadas_envio(e.id)), 0) into v_desp
      from public.programa_envios e where e.pedido_id = p_pedido and e.estado = 'cumplido';
    if v_desp > 0 and v_desp < v_tons then v_tons := v_desp; end if;
  end if;
  return round(v_tons * c.precio_t, 2);
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Cuadrar el pedido: lo que vale hoy contra lo que suman sus cuotas (+ ajustes aprobados y propuestos)
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- 4 · Pedido cancelado: cuotas anuladas, lo aplicado vuelve a quedar a cuenta del cliente
-- ---------------------------------------------------------------------------
create or replace function public.cxc_cancelar_cuotas_pedido(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  q   public.cxc_cuotas;
  v_n integer := 0;
  v_cod text;
begin
  select codigo into v_cod from public.pedidos where id = p_pedido;
  for q in select * from public.cxc_cuotas where pedido_id = p_pedido and not anulada order by id for update loop
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    select 'abono', a.abono_id, q.cliente_id, 'desaplicar_por_cancelacion',
           jsonb_build_object('pedido', v_cod, 'cuota_id', q.id, 'monto', a.monto)
      from public.cxc_aplicaciones a where a.cuota_id = q.id;
    delete from public.cxc_aplicaciones where cuota_id = q.id;
    update public.cxc_ajustes set estado = 'rechazado', resuelto_en = now(), resuelto_por = auth.uid(),
           nota_resolucion = 'Pedido cancelado'
     where cuota_id = q.id and estado = 'propuesto';
    update public.cxc_cuotas set anulada = true, anulada_motivo = 'Pedido cancelado' where id = q.id;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('cuota', q.id, q.cliente_id, 'anular', jsonb_build_object('pedido', v_cod, 'motivo', 'Pedido cancelado'));
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- Disparadores: confirmar, cambiar toneladas, cerrar, cancelar; cargar o corregir el precio
-- ---------------------------------------------------------------------------
create or replace function public.trg_cxc_pedido_cambio()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_ped uuid;
begin
  begin
    if tg_table_name = 'pedidos' then
      v_ped := new.id;
      if new.estado = 'cancelado' and old.estado is distinct from 'cancelado' then
        perform public.cxc_cancelar_cuotas_pedido(new.id);
      elsif new.estado in ('confirmado', 'en_ejecucion', 'cumplido')
            and (old.estado = 'borrador' or new.toneladas is distinct from old.toneladas
                 or new.cerrado_en is distinct from old.cerrado_en) then
        perform public.cxc_cuadrar_pedido(new.id);
      end if;
    else
      v_ped := new.pedido_id;
      if tg_op = 'INSERT' or new.precio_t is distinct from old.precio_t or new.moneda is distinct from old.moneda then
        perform public.cxc_cuadrar_pedido(new.pedido_id);
      end if;
    end if;
  exception when others then
    -- El pedido sigue; Tesorería ve el aviso de pedidos sin cuotas o corrige a mano.
    raise warning 'Cobranzas: no se actualizaron las cuotas del pedido % (%).', v_ped, sqlerrm;
  end;
  return null;
end $$;

drop trigger if exists cxc_pedido_confirmado on public.pedidos;
drop trigger if exists cxc_condiciones_cargadas on public.condiciones_pedido;
create trigger cxc_pedido_cambio
  after update of estado, toneladas, cerrado_en on public.pedidos
  for each row execute function public.trg_cxc_pedido_cambio();
create trigger cxc_condiciones_cambio
  after insert or update of precio_t, moneda on public.condiciones_pedido
  for each row execute function public.trg_cxc_pedido_cambio();

-- Editor de cuotas: deben cuadrar con lo que vale hoy el pedido (incluido el cierre con lo entregado).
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

-- ---------------------------------------------------------------------------
-- 1 · Generar según los términos (pedidos ya confirmados sin cuotas)
-- ---------------------------------------------------------------------------
create or replace function public.generar_cuotas_pedido(p_pedido uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  v_n integer;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Las cuotas del pedido las generan tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then raise exception 'Las cuotas se generan para un pedido confirmado.'; end if;
  if not exists (select 1 from public.condiciones_pedido where pedido_id = p_pedido) then
    raise exception 'El pedido no tiene precio ni condiciones: el comercial debe cargarlos primero.';
  end if;
  if exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada) then
    raise exception 'El pedido ya tiene cuotas. Use el editor para dividirlas o corregirlas.';
  end if;
  v_n := public.cxc_crear_cuotas_pedido(p_pedido);
  if v_n = 0 then raise exception 'No se pudieron generar cuotas: revise toneladas y precio del pedido.'; end if;
  perform public.cxc_cuadrar_pedido(p_pedido);
  return v_n;
end $$;

-- ---------------------------------------------------------------------------
-- 2 · Unir un saldo inicial a la cuota de su pedido
-- p_numero: la cuota destino; vacío = la cuota que vale lo mismo que la factura.
-- ---------------------------------------------------------------------------
create or replace function public.unir_saldo_inicial(p_saldo uuid, p_pedido uuid, p_numero smallint default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  s      public.cxc_cuotas;
  p      public.pedidos;
  q      public.cxc_cuotas;
  v_val  numeric;
  v_cand integer;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Unir saldos iniciales lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') then raise exception 'El saldo se une a un pedido confirmado.'; end if;
  select * into s from public.cxc_cuotas where id = p_saldo for update;
  if s.id is null or s.anulada or s.origen <> 'saldo_inicial' then raise exception 'Ese saldo inicial no existe o ya fue unido.'; end if;
  if s.cliente_id <> p.cliente_id then raise exception 'El saldo inicial es de otro cliente.'; end if;
  if s.pedido_id is not null and s.pedido_id <> p_pedido then raise exception 'Ese saldo inicial ya está anotado en otro pedido.'; end if;
  if exists (select 1 from public.cxc_ajustes where cuota_id = s.id and estado in ('propuesto', 'aprobado')) then
    raise exception 'El saldo inicial tiene ajustes: resuélvalos antes de unirlo.';
  end if;
  -- El saldo deja de contar como cuota del pedido mientras se generan las cuotas propias.
  update public.cxc_cuotas set pedido_id = null where id = s.id;
  if not exists (select 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada and origen = 'pedido') then
    if public.cxc_crear_cuotas_pedido(p_pedido) = 0 then
      raise exception 'El pedido no tiene precio ni condiciones: el comercial debe cargarlos antes de unir el saldo.';
    end if;
  end if;
  perform 1 from public.cxc_cuotas where pedido_id = p_pedido and not anulada order by id for update;
  if p_numero is not null then
    select * into q from public.cxc_cuotas where pedido_id = p_pedido and numero = p_numero and not anulada and origen = 'pedido';
    if q.id is null then raise exception 'El pedido no tiene la cuota %.', p_numero; end if;
  else
    select count(*) into v_cand from public.cxc_cuotas x
     where x.pedido_id = p_pedido and not x.anulada and x.origen = 'pedido' and x.moneda = s.moneda
       and abs(x.monto + public.cxc_ajuste_cuota(x.id) - s.monto) < 0.01;
    if v_cand <> 1 then
      raise exception 'Ninguna cuota del pedido vale lo mismo que la factura % (% %). Divida las cuotas primero o elija la cuota.',
        s.factura_numero, s.moneda, s.monto;
    end if;
    select * into q from public.cxc_cuotas x
     where x.pedido_id = p_pedido and not x.anulada and x.origen = 'pedido' and x.moneda = s.moneda
       and abs(x.monto + public.cxc_ajuste_cuota(x.id) - s.monto) < 0.01;
  end if;
  if q.moneda <> s.moneda then raise exception 'La cuota es en % y la factura en %.', q.moneda, s.moneda; end if;
  v_val := q.monto + public.cxc_ajuste_cuota(q.id);
  if abs(v_val - s.monto) >= 0.01 then
    raise exception 'La factura % vale % y la cuota % vale %. Ajuste las cuotas para que coincidan.', s.factura_numero, s.monto, q.numero, v_val;
  end if;
  if public.cxc_pagado_cuota(q.id) + public.cxc_pagado_cuota(s.id) > v_val + 0.005 then
    raise exception 'Entre la cuota y el saldo inicial ya hay pagos por más de lo que vale la cuota.';
  end if;

  update public.cxc_aplicaciones set cuota_id = q.id where cuota_id = s.id;
  update public.cxc_cuotas
     set factura_numero = coalesce(factura_numero, s.factura_numero),
         factura_fecha  = coalesce(factura_fecha, s.factura_fecha),
         vence_regla    = case when s.vence_el is not null then 'fecha' else vence_regla end,
         vence_el       = coalesce(s.vence_el, vence_el),
         nota           = left(concat_ws(' · ', nota, 'Unida al saldo inicial de la factura ' || s.factura_numero), 300)
   where id = q.id;
  update public.cxc_cuotas
     set anulada = true, anulada_motivo = format('Unido a la cuota %s de %s', q.numero, p.codigo)
   where id = s.id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('cuota', q.id, p.cliente_id, 'unir_saldo_inicial',
          jsonb_build_object('pedido', p.codigo, 'saldo_inicial', s.id, 'factura', s.factura_numero, 'monto', s.monto));
  return q.id;
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Pedidos activos sin cuotas (aviso de Cobranzas), con el saldo inicial que coincide
-- ---------------------------------------------------------------------------
create or replace function public.pedidos_sin_cuotas()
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

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function
  public.cxc_valor_pedido(uuid), public.cxc_cuadrar_pedido(uuid), public.cxc_cancelar_cuotas_pedido(uuid), public.trg_cxc_pedido_cambio(),
  public.cxc_crear_cuotas_pedido(uuid)
from public, anon, authenticated;
revoke execute on function
  public.generar_cuotas_pedido(uuid), public.unir_saldo_inicial(uuid, uuid, smallint), public.pedidos_sin_cuotas()
from public, anon;
grant execute on function
  public.generar_cuotas_pedido(uuid), public.unir_saldo_inicial(uuid, uuid, smallint), public.pedidos_sin_cuotas()
to authenticated;
-- La función del disparador anterior ya no se usa (se conserva para la reversión).
revoke execute on function public.trg_cxc_pedido_confirmado() from public, anon, authenticated;
