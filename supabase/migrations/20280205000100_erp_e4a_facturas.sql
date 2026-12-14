-- =============================================================================
-- ERP · E4a · Facturas de venta, notas de crédito y libro de ventas
-- (diseño aprobado por Ronald el 2026-12-13 «Aprobar y programar E4»:
--  lienzo «ERP - Tesorería», páginas «Ventas - E4 facturas del pedido» y
--  «Ventas - E4 libro de ventas y notas de crédito»).
--
-- Qué hace:
--   * ventas_documentos: la factura pasa a ser un documento propio (número, fecha, envíos que cubre,
--     DEX, archivo). Se UNE a las cuotas que ya existen (cxc_cuotas.factura_id): nunca crea deuda.
--     Su monto es siempre la suma de sus cuotas (lo mantiene un disparador).
--   * Una factura por menos que la cuota la divide en dos: la parte facturada y el resto por facturar.
--     Facturar más de lo que falta facturar del pedido no se guarda.
--   * Las rutas de antes (registrar_factura_cuota, saldo inicial, armar cuotas, editor de cuotas) siguen
--     igual: al anotar un número de factura en una cuota, el disparador crea o une el documento.
--   * Nota de crédito: documento sobre una factura, con motivo; queda «por aprobar» y no rebaja nada
--     hasta que gerencia (otra persona) la apruebe. Al aprobarse rebaja la cuota con un ajuste de crédito;
--     si la cuota ya estaba pagada, lo pagado de más se desaplica y queda como saldo a favor del cliente.
--     No mueve dinero en Tesorería.
--   * libro_ventas(desde, hasta), facturas_pedido(pedido), ventas_por_facturar().
--   * Las facturas ya anotadas en cuotas se pasan a documentos (origen 'migracion').
--
-- Prueba:    supabase/tests/495_erp_e4a_facturas.sql
-- Reversión: supabase/revertir/20280205000100_erp_e4a_facturas.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Documentos de venta
-- ---------------------------------------------------------------------------
create table public.ventas_documentos (
  id               uuid primary key default gen_random_uuid(),
  tipo             text not null check (tipo in ('factura', 'nota_credito')),
  cliente_id       uuid not null references public.clientes (id),
  pedido_id        uuid references public.pedidos (id),
  numero           text not null check (length(btrim(numero)) between 1 and 40),
  fecha            date not null,
  moneda           text not null check (moneda in ('USD', 'BOB')),
  monto            numeric(14, 2) not null check (monto >= 0),
  dex_numero       text check (dex_numero is null or length(btrim(dex_numero)) between 1 and 40),
  dex_fecha        date,
  factura_id       uuid references public.ventas_documentos (id),
  cuota_id         uuid references public.cxc_cuotas (id),
  motivo           text check (motivo is null or motivo in ('merma', 'precio', 'calidad', 'devolucion', 'error', 'otro')),
  nota             text check (nota is null or length(btrim(nota)) between 1 and 300),
  archivo_ruta     text check (archivo_ruta is null or archivo_ruta ~ '^[0-9a-f-]{36}/ven/[0-9a-f-]{36}\.(pdf|jpg|jpeg|png|webp)$'),
  estado           text not null check (estado in ('vigente', 'por_aprobar', 'aprobada', 'rechazada', 'anulada')),
  origen           text not null default 'sistema' check (origen in ('sistema', 'cuota', 'migracion')),
  ajuste_id        uuid references public.cxc_ajustes (id),
  a_favor          numeric(14, 2) not null default 0 check (a_favor >= 0),
  registrado_por   uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en    timestamptz not null default now(),
  resuelto_por     uuid references public.usuarios (id) on delete set null,
  resuelto_en      timestamptz,
  nota_resolucion  text,
  anulado_motivo   text,
  anulado_por      uuid references public.usuarios (id) on delete set null,
  anulado_en       timestamptz,
  constraint ventas_documentos_factura check (
    tipo <> 'factura' or (factura_id is null and cuota_id is null and motivo is null and estado in ('vigente', 'anulada')
                          and (monto > 0 or estado = 'anulada'))),
  constraint ventas_documentos_nc check (
    tipo <> 'nota_credito' or (factura_id is not null and cuota_id is not null and motivo is not null and monto > 0
                               and dex_numero is null and estado in ('por_aprobar', 'aprobada', 'rechazada'))),
  constraint ventas_documentos_dex check (dex_fecha is null or dex_numero is not null)
);
-- Único por cliente (los saldos iniciales vienen de planillas); registrar una factura nueva exige número único en todo el sistema.
create unique index ventas_documentos_numero_uidx on public.ventas_documentos (tipo, cliente_id, upper(btrim(numero)))
  where estado not in ('anulada', 'rechazada');
create index ventas_documentos_fecha_idx on public.ventas_documentos (fecha);
create index ventas_documentos_pedido_idx on public.ventas_documentos (pedido_id);
create index ventas_documentos_cliente_idx on public.ventas_documentos (cliente_id, fecha);
create index ventas_documentos_factura_idx on public.ventas_documentos (factura_id);
comment on table public.ventas_documentos is
  'E4a · facturas y notas de crédito registradas (el sistema no las emite ante Impuestos). La factura se une a cuotas existentes; su monto = suma de sus cuotas.';
comment on column public.ventas_documentos.a_favor is 'Nota de crédito aprobada sobre lo ya pagado: monto que quedó como saldo a favor del cliente.';
alter table public.ventas_documentos enable row level security;
create policy ventas_documentos_leer on public.ventas_documentos for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke all on public.ventas_documentos from anon;
revoke insert, update, delete, truncate, references, trigger on public.ventas_documentos from authenticated;

create table public.ventas_documento_envios (
  documento_id uuid not null references public.ventas_documentos (id) on delete cascade,
  envio_id     uuid not null references public.programa_envios (id),
  primary key (documento_id, envio_id)
);
create index ventas_documento_envios_envio_idx on public.ventas_documento_envios (envio_id);
comment on table public.ventas_documento_envios is 'E4a · envíos que cubre cada factura (referencia; la deuda la llevan las cuotas).';
alter table public.ventas_documento_envios enable row level security;
create policy ventas_documento_envios_leer on public.ventas_documento_envios for select to authenticated
  using (exists (select 1 from public.ventas_documentos d where d.id = documento_id and public.ve_cobranzas(d.cliente_id)));
revoke all on public.ventas_documento_envios from anon;
revoke insert, update, delete, truncate, references, trigger on public.ventas_documento_envios from authenticated;

alter table public.cxc_cuotas add column factura_id uuid references public.ventas_documentos (id);
create index cxc_cuotas_factura_idx on public.cxc_cuotas (factura_id) where factura_id is not null;
comment on column public.cxc_cuotas.factura_id is 'E4a · factura (ventas_documentos) que cubre esta cuota. Lo pone el disparador cxc_cuota_factura.';

alter table public.cxc_ajustes add column documento_id uuid references public.ventas_documentos (id);
comment on column public.cxc_ajustes.documento_id is 'E4a · nota de crédito que originó el ajuste: se aprueba o rechaza desde la nota.';

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste', 'mes', 'documento'));

-- ---------------------------------------------------------------------------
-- 2 · Ayudantes internos
-- ---------------------------------------------------------------------------
create or replace function public.ventas_puede_registrar(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.gestiona_cobranzas() or (public.es_comercial() and public.ve_cobranzas(p_cliente))
$$;

create or replace function public.ventas_error_mes(p_fecha date)
returns void language plpgsql stable security definer
set search_path = public as $$
begin
  if public.cxc_mes_cerrado(p_fecha) then
    raise exception 'El mes de % está cerrado en Cobranzas: no se registran ni cambian documentos con fecha de ese mes.',
      public.cxc_nombre_mes(p_fecha) using errcode = '55000';
  end if;
end $$;

-- Vencimiento de una cuota al anotar su factura (misma regla que registrar_factura_cuota).
create or replace function public.ventas_vence_cuota(q public.cxc_cuotas, p_fecha date, p_vence_el date)
returns date language sql stable security definer
set search_path = public as $$
  select public.cxc_vence(q.vence_regla, q.vence_dias, p_fecha,
           (select (coalesce(p.confirmado_en, now()) at time zone 'America/La_Paz')::date from public.pedidos p where p.id = q.pedido_id),
           coalesce(p_vence_el, q.vence_el))
$$;

-- El monto de una factura vigente es la suma de sus cuotas. Sin cuotas, la factura queda anulada.
create or replace function public.ventas_recalcular_factura(p_doc uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_suma numeric;
begin
  if p_doc is null then return; end if;
  select coalesce(sum(q.monto), 0) into v_suma from public.cxc_cuotas q where q.factura_id = p_doc and not q.anulada;
  update public.ventas_documentos
     set monto = case when v_suma > 0 then v_suma else monto end,
         estado = case when v_suma > 0 then estado else 'anulada' end,
         anulado_motivo = case when v_suma > 0 then anulado_motivo else 'Sin cuotas: el pedido cambió o se canceló.' end,
         anulado_en = case when v_suma > 0 then anulado_en else now() end
   where id = p_doc and tipo = 'factura' and estado = 'vigente';
end $$;

-- ANTES de escribir una cuota: un número de factura anotado por cualquier ruta la une a su documento
-- (lo crea si no existe). Borrar el número la separa.
create or replace function public.trg_cxc_cuota_factura()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  d public.ventas_documentos;
begin
  if tg_op = 'UPDATE' and old.factura_id is not null and not old.anulada and new.monto is distinct from old.monto then
    raise exception 'La cuota % tiene la factura %: su monto no cambia. Anule la factura o registre una nota de crédito.',
      old.numero, old.factura_numero;
  end if;
  if new.anulada or new.factura_numero is null then
    new.factura_id := null;
    return new;
  end if;
  if new.factura_id is not null then
    select * into d from public.ventas_documentos where id = new.factura_id;
    if d.id is not null and d.estado = 'vigente' and upper(btrim(d.numero)) = upper(btrim(new.factura_numero))
       and d.cliente_id = new.cliente_id and d.moneda = new.moneda then
      return new;
    end if;
    new.factura_id := null;
  end if;
  select * into d from public.ventas_documentos
   where tipo = 'factura' and estado = 'vigente' and cliente_id = new.cliente_id and upper(btrim(numero)) = upper(btrim(new.factura_numero));
  if d.id is not null then
    if d.moneda <> new.moneda then
      raise exception 'La factura % de este cliente ya está registrada en otra moneda.', btrim(new.factura_numero);
    end if;
    new.factura_id := d.id;
    return new;
  end if;
  insert into public.ventas_documentos (tipo, cliente_id, pedido_id, numero, fecha, moneda, monto, estado, origen)
  values ('factura', new.cliente_id, new.pedido_id, btrim(new.factura_numero),
          coalesce(new.factura_fecha, (now() at time zone 'America/La_Paz')::date), new.moneda, new.monto, 'vigente',
          case when current_setting('ventas.migracion', true) = 'si' then 'migracion' else 'cuota' end)
  returning id into new.factura_id;
  return new;
end $$;
create trigger cxc_cuota_factura
  before insert or update of factura_numero, factura_id, anulada, cliente_id, moneda, monto on public.cxc_cuotas
  for each row execute function public.trg_cxc_cuota_factura();

-- DESPUÉS: el monto de la factura sigue a sus cuotas.
create or replace function public.trg_cxc_cuota_factura_monto()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    perform public.ventas_recalcular_factura(old.factura_id);
    return null;
  end if;
  if tg_op = 'UPDATE' and old.factura_id is distinct from new.factura_id then
    perform public.ventas_recalcular_factura(old.factura_id);
  end if;
  perform public.ventas_recalcular_factura(new.factura_id);
  return null;
end $$;
create trigger cxc_cuota_factura_monto
  after insert or update or delete on public.cxc_cuotas
  for each row execute function public.trg_cxc_cuota_factura_monto();

-- Un ajuste que nace de una nota de crédito se resuelve desde la nota (misma función de antes + esa regla).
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
  if j.documento_id is not null then
    raise exception 'Este ajuste es de una nota de crédito: apruébela o recházela desde Cobranzas → Facturas.';
  end if;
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

-- Las notas de crédito rebajan la deuda a propósito: el cuadre automático del pedido y el editor de cuotas
-- no las cuentan (si no, propondrían un ajuste que las deshace). Mismas funciones de K1 y R2 + «documento_id is null».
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
                      where x.pedido_id = p_pedido and not x.anulada and j.estado in ('aprobado', 'propuesto') and j.documento_id is null), 0)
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
                          where x.pedido_id = p_pedido and not x.anulada and x.origen = 'pedido' and j.estado in ('aprobado', 'propuesto') and j.documento_id is null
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
-- 3 · Registrar, completar y anular facturas
-- ---------------------------------------------------------------------------
-- p: {pedido_id?, cliente_id? (sin pedido), cuotas?: [uuid], envios?: [uuid], numero, fecha, monto,
--     vence_el?, dex_numero?, dex_fecha?, archivo_ruta?, nota?}
-- Sin «cuotas» toma las del pedido sin factura, en orden; una factura por menos que la cuota la divide.
create or replace function public.registrar_factura_venta(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_ped     public.pedidos;
  v_cli     uuid;
  v_num     text := nullif(btrim(p ->> 'numero'), '');
  v_fecha   date := nullif(p ->> 'fecha', '')::date;
  v_monto   numeric := round(nullif(p ->> 'monto', '')::numeric, 2);
  v_vence   date := nullif(p ->> 'vence_el', '')::date;
  v_resta   numeric;
  v_mon     text;
  v_doc     uuid;
  v_ids     uuid[] := '{}';
  q         public.cxc_cuotas;
  v_pag     numeric;
  v_t       numeric;
  v_env     uuid;
begin
  if (p ->> 'pedido_id') is not null then
    select * into v_ped from public.pedidos where id = (p ->> 'pedido_id')::uuid;
    if v_ped.id is null then raise exception 'No existe ese pedido.'; end if;
    v_cli := v_ped.cliente_id;
  else
    v_cli := nullif(p ->> 'cliente_id', '')::uuid;
    if v_cli is null then raise exception 'Indique el pedido o el cliente de la factura.'; end if;
  end if;
  if not public.ventas_puede_registrar(v_cli) then
    raise exception 'Las facturas las registran comercial (de sus clientes), tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_num is null or v_fecha is null then raise exception 'Escriba el número y la fecha de la factura.'; end if;
  if length(v_num) > 40 then raise exception 'El número de factura es demasiado largo.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha de la factura no puede ser futura.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto de la factura.'; end if;
  perform public.ventas_error_mes(v_fecha);
  if exists (select 1 from public.ventas_documentos where tipo = 'factura' and estado = 'vigente' and upper(btrim(numero)) = upper(v_num)) then
    raise exception 'La factura % ya está registrada.', v_num;
  end if;
  if (p ->> 'dex_fecha') is not null and nullif(btrim(p ->> 'dex_numero'), '') is null then
    raise exception 'Escriba el número del DEX.';
  end if;

  -- Cuotas a facturar.
  if jsonb_typeof(p -> 'cuotas') = 'array' and jsonb_array_length(p -> 'cuotas') > 0 then
    select array_agg(x::uuid) into v_ids from jsonb_array_elements_text(p -> 'cuotas') x;
    if exists (select 1 from unnest(v_ids) i left join public.cxc_cuotas c on c.id = i
                where c.id is null or c.anulada or c.cliente_id <> v_cli or (v_ped.id is not null and c.pedido_id is distinct from v_ped.id)) then
      raise exception 'Alguna cuota no es de este pedido o cliente.';
    end if;
  elsif v_ped.id is not null then
    select coalesce(array_agg(c.id order by c.numero), '{}') into v_ids from public.cxc_cuotas c
     where c.pedido_id = v_ped.id and not c.anulada and c.factura_numero is null;
  end if;
  if coalesce(array_length(v_ids, 1), 0) = 0 then
    raise exception 'El pedido no tiene cuotas por facturar. Si aún no tiene cuotas, genérelas primero desde la tarjeta «Pagos» del pedido.';
  end if;
  if exists (select 1 from public.cxc_cuotas c where c.id = any (v_ids) and c.factura_numero is not null) then
    raise exception 'Alguna de esas cuotas ya tiene factura.';
  end if;
  select min(c.moneda), count(distinct c.moneda) into v_mon, v_t from public.cxc_cuotas c where c.id = any (v_ids);
  if v_t > 1 then raise exception 'Las cuotas son de monedas distintas: registre una factura por moneda.'; end if;

  -- Reparte el monto en las cuotas, en orden; la última puede quedar dividida.
  insert into public.ventas_documentos (tipo, cliente_id, pedido_id, numero, fecha, moneda, monto, dex_numero, dex_fecha, archivo_ruta, nota, estado, origen)
  values ('factura', v_cli, v_ped.id, v_num, v_fecha, v_mon, v_monto, nullif(btrim(p ->> 'dex_numero'), ''), nullif(p ->> 'dex_fecha', '')::date,
          nullif(p ->> 'archivo_ruta', ''), nullif(btrim(p ->> 'nota'), ''), 'vigente', 'sistema')
  returning id into v_doc;
  v_resta := v_monto;
  for q in select c.* from public.cxc_cuotas c join unnest(v_ids) with ordinality u(id, n) on u.id = c.id order by u.n for update of c loop
    exit when v_resta <= 0;
    if v_resta < q.monto then
      v_pag := public.cxc_pagado_cuota(q.id);
      if v_pag > v_resta then
        raise exception 'La cuota % ya tiene pagos por %: la factura debe cubrir al menos ese monto.', q.numero, v_pag;
      end if;
      v_t := case when q.toneladas is not null then round(q.toneladas * v_resta / q.monto, 3) end;
      insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, toneladas, precio_t, moneda, monto, termino, vence_regla,
                                     vence_dias, vence_hecho, vence_el, nota, creado_por)
      values (q.cliente_id, q.pedido_id,
              (select coalesce(max(x.numero), 0) + 1 from public.cxc_cuotas x where x.pedido_id is not distinct from q.pedido_id
                 and (q.pedido_id is not null or x.cliente_id = q.cliente_id)),
              q.origen, case when v_t is not null and q.toneladas - v_t > 0 then q.toneladas - v_t end, q.precio_t, q.moneda,
              q.monto - v_resta, q.termino, q.vence_regla, q.vence_dias, q.vence_hecho,
              case when q.vence_regla = 'dias_factura' then null else q.vence_el end,
              left('Resto de la cuota ' || q.numero || ' (factura ' || v_num || ' parcial)', 300), auth.uid());
      update public.cxc_cuotas set monto = v_resta, toneladas = case when v_t is not null and v_t > 0 then v_t end where id = q.id;
      q.monto := v_resta;
    end if;
    update public.cxc_cuotas
       set factura_id = v_doc, factura_numero = v_num, factura_fecha = v_fecha, vence_el = public.ventas_vence_cuota(q, v_fecha, v_vence)
     where id = q.id;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('cuota', q.id, v_cli, 'factura', jsonb_build_object('numero', v_num, 'fecha', v_fecha, 'documento_id', v_doc, 'monto', q.monto));
    v_resta := v_resta - q.monto;
  end loop;
  if v_resta > 0 then
    raise exception 'La factura pasa lo que falta facturar en % %. Si el pedido cambió, cambie primero el pedido (gerencia aprueba).',
      v_mon, to_char(v_monto - v_resta, 'FM999G999G990D00');
  end if;

  -- Envíos que cubre (referencia).
  if jsonb_typeof(p -> 'envios') = 'array' then
    for v_env in select x::uuid from jsonb_array_elements_text(p -> 'envios') x loop
      if v_ped.id is null or not exists (select 1 from public.programa_envios e where e.id = v_env and e.pedido_id = v_ped.id) then
        raise exception 'Ese envío no es de este pedido.';
      end if;
      if exists (select 1 from public.ventas_documento_envios de join public.ventas_documentos d on d.id = de.documento_id
                  where de.envio_id = v_env and d.estado = 'vigente' and d.id <> v_doc) then
        raise exception 'Uno de los envíos ya está en otra factura vigente.';
      end if;
      insert into public.ventas_documento_envios (documento_id, envio_id) values (v_doc, v_env) on conflict do nothing;
    end loop;
  end if;

  perform public.ventas_recalcular_factura(v_doc);
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('documento', v_doc, v_cli, 'registrar_factura', jsonb_build_object('numero', v_num, 'fecha', v_fecha, 'monto', v_monto, 'moneda', v_mon));
  return v_doc;
end $$;

-- DEX, archivo o nota de una factura vigente (se pueden completar después).
create or replace function public.completar_factura_venta(p_doc uuid, p jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.ventas_documentos;
begin
  select * into d from public.ventas_documentos where id = p_doc and tipo = 'factura' for update;
  if d.id is null then raise exception 'No existe esa factura.'; end if;
  if not public.ventas_puede_registrar(d.cliente_id) then raise exception 'No tiene permiso para las facturas de este cliente.' using errcode = '42501'; end if;
  if d.estado <> 'vigente' then raise exception 'La factura está anulada.'; end if;
  if (p ->> 'dex_fecha') is not null and nullif(btrim(coalesce(p ->> 'dex_numero', d.dex_numero)), '') is null then
    raise exception 'Escriba el número del DEX.';
  end if;
  update public.ventas_documentos
     set dex_numero = case when p ? 'dex_numero' then nullif(btrim(p ->> 'dex_numero'), '') else dex_numero end,
         dex_fecha = case when p ? 'dex_fecha' then nullif(p ->> 'dex_fecha', '')::date else dex_fecha end,
         archivo_ruta = case when p ? 'archivo_ruta' then nullif(p ->> 'archivo_ruta', '') else archivo_ruta end,
         nota = case when p ? 'nota' then nullif(btrim(p ->> 'nota'), '') else nota end
   where id = p_doc;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('documento', p_doc, d.cliente_id, 'completar_factura', p - 'archivo_ruta');
end $$;

-- Anular una factura: las cuotas vuelven a «por facturar» y conservan sus pagos.
create or replace function public.anular_factura_venta(p_doc uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.ventas_documentos;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Anular una factura lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into d from public.ventas_documentos where id = p_doc and tipo = 'factura' for update;
  if d.id is null then raise exception 'No existe esa factura.'; end if;
  if d.estado <> 'vigente' then raise exception 'La factura ya está anulada.'; end if;
  perform public.ventas_error_mes(d.fecha);
  if exists (select 1 from public.ventas_documentos n where n.factura_id = d.id and n.estado in ('por_aprobar', 'aprobada')) then
    raise exception 'La factura tiene notas de crédito: no se anula. Registre otra nota de crédito o corrija el pedido.';
  end if;
  if exists (select 1 from public.cxc_cuotas q where q.factura_id = d.id and q.origen = 'saldo_inicial') then
    raise exception 'Es una factura de antes del sistema (saldo inicial): corríjala desde el saldo inicial en Cobranzas.';
  end if;
  update public.ventas_documentos set estado = 'anulada', anulado_motivo = btrim(p_motivo), anulado_por = auth.uid(), anulado_en = now()
   where id = d.id;
  update public.cxc_cuotas
     set factura_id = null, factura_numero = null, factura_fecha = null,
         vence_el = case when vence_regla = 'dias_factura' then null else vence_el end
   where factura_id = d.id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('documento', d.id, d.cliente_id, 'anular_factura', jsonb_build_object('numero', d.numero, 'motivo', btrim(p_motivo)));
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Notas de crédito
-- ---------------------------------------------------------------------------
-- p: {factura_id, numero, fecha, motivo, monto, cuota_id?, nota?, archivo_ruta?}
create or replace function public.registrar_nota_credito(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  f       public.ventas_documentos;
  v_num   text := nullif(btrim(p ->> 'numero'), '');
  v_fecha date := nullif(p ->> 'fecha', '')::date;
  v_monto numeric := round(nullif(p ->> 'monto', '')::numeric, 2);
  v_mot   text := p ->> 'motivo';
  v_cuota uuid := nullif(p ->> 'cuota_id', '')::uuid;
  v_usado numeric;
  v_doc   uuid;
  v_aj    uuid;
  v_nom   text;
begin
  select * into f from public.ventas_documentos where id = (p ->> 'factura_id')::uuid and tipo = 'factura';
  if f.id is null then raise exception 'Elija la factura.'; end if;
  if not public.ventas_puede_registrar(f.cliente_id) then
    raise exception 'Las notas de crédito las registran comercial (de sus clientes), tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if f.estado <> 'vigente' then raise exception 'La factura está anulada.'; end if;
  if v_num is null or v_fecha is null then raise exception 'Escriba el número y la fecha de la nota de crédito.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha no puede ser futura.'; end if;
  if v_fecha < f.fecha then raise exception 'La nota de crédito no puede ser anterior a su factura.'; end if;
  perform public.ventas_error_mes(v_fecha);
  v_nom := case v_mot when 'merma' then 'Merma o diferencia de peso' when 'precio' then 'Diferencia de precio' when 'calidad' then 'Calidad'
                      when 'devolucion' then 'Devolución' when 'error' then 'Error en la factura' when 'otro' then 'Otro' end;
  if v_nom is null then raise exception 'Elija el motivo.'; end if;
  if v_mot = 'otro' and nullif(btrim(p ->> 'nota'), '') is null then raise exception 'Con motivo «Otro», explique en la nota.'; end if;
  if v_monto is null or v_monto <= 0 then raise exception 'Escriba el monto de la nota de crédito.'; end if;
  select coalesce(sum(monto), 0) into v_usado from public.ventas_documentos
   where factura_id = f.id and tipo = 'nota_credito' and estado in ('por_aprobar', 'aprobada');
  if v_monto > f.monto - v_usado then
    raise exception 'La nota de crédito pasa lo que queda de la factura (% %).', f.moneda, to_char(f.monto - v_usado, 'FM999G999G990D00');
  end if;
  if exists (select 1 from public.ventas_documentos where tipo = 'nota_credito' and estado in ('por_aprobar', 'aprobada') and upper(btrim(numero)) = upper(v_num)) then
    raise exception 'La nota de crédito % ya está registrada.', v_num;
  end if;
  if v_cuota is not null then
    if not exists (select 1 from public.cxc_cuotas where id = v_cuota and factura_id = f.id and not anulada) then
      raise exception 'Esa cuota no es de la factura.';
    end if;
  else
    select q.id into v_cuota from public.cxc_cuotas q where q.factura_id = f.id and not q.anulada
     order by q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id) desc, q.numero desc limit 1;
  end if;
  insert into public.ventas_documentos (tipo, cliente_id, pedido_id, numero, fecha, moneda, monto, factura_id, cuota_id, motivo, nota,
                                        archivo_ruta, estado)
  values ('nota_credito', f.cliente_id, f.pedido_id, v_num, v_fecha, f.moneda, v_monto, f.id, v_cuota, v_mot,
          nullif(btrim(p ->> 'nota'), ''), nullif(p ->> 'archivo_ruta', ''), 'por_aprobar')
  returning id into v_doc;
  insert into public.cxc_ajustes (cliente_id, cuota_id, tipo, monto, motivo, propuesto_por, documento_id)
  values (f.cliente_id, v_cuota, 'credito', v_monto, left('Nota de crédito ' || v_num || ' sobre factura ' || f.numero || ': ' || v_nom, 300),
          auth.uid(), v_doc)
  returning id into v_aj;
  update public.ventas_documentos set ajuste_id = v_aj where id = v_doc;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('documento', v_doc, f.cliente_id, 'registrar_nota_credito',
          jsonb_build_object('numero', v_num, 'factura', f.numero, 'monto', v_monto, 'motivo', v_mot));
  return v_doc;
end $$;

-- Aprobar o rechazar una nota de crédito: gerencia o administración, y no quien la registró.
-- Aprobada sobre lo ya pagado: se desaplica lo pagado de más (lo más reciente primero) y queda a favor del cliente.
create or replace function public.resolver_nota_credito(p_doc uuid, p_aprobar boolean, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d       public.ventas_documentos;
  q       public.cxc_cuotas;
  v_saldo numeric;
  v_exc   numeric := 0;
  v_falta numeric;
  a       record;
  v_q     numeric;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Las notas de crédito las aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into d from public.ventas_documentos where id = p_doc and tipo = 'nota_credito' for update;
  if d.id is null then raise exception 'No existe esa nota de crédito.'; end if;
  if d.estado <> 'por_aprobar' then raise exception 'Esa nota de crédito ya fue resuelta.'; end if;
  if d.registrado_por = auth.uid() then raise exception 'La aprueba otra persona, no quien la registró.' using errcode = '42501'; end if;
  if not p_aprobar and coalesce(length(btrim(p_nota)), 0) < 5 then raise exception 'Escriba por qué la rechaza.'; end if;
  if p_aprobar then
    perform public.ventas_error_mes(d.fecha);
    select * into q from public.cxc_cuotas where id = d.cuota_id for update;
    v_saldo := q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id);
    v_exc := greatest(d.monto - greatest(v_saldo, 0), 0);
    v_falta := v_exc;
    for a in select ap.id, ap.monto, ap.abono_id, b.cliente_id
               from public.cxc_aplicaciones ap join public.cxc_abonos b on b.id = ap.abono_id
              where ap.cuota_id = q.id and b.estado <> 'anulado'
              order by b.fecha_valor desc, ap.id desc loop
      exit when v_falta <= 0;
      v_q := least(a.monto, v_falta);
      if v_q = a.monto then
        delete from public.cxc_aplicaciones where id = a.id;
      else
        update public.cxc_aplicaciones set monto = a.monto - v_q where id = a.id;
      end if;
      insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
      values ('abono', a.abono_id, a.cliente_id, 'quitar_aplicacion',
              jsonb_build_object('cuota_id', q.id, 'monto', v_q, 'motivo', 'Nota de crédito ' || d.numero || ': queda a favor del cliente'));
      v_falta := v_falta - v_q;
    end loop;
    update public.cxc_ajustes set estado = 'aprobado', resuelto_en = now(), resuelto_por = auth.uid(), nota_resolucion = nullif(btrim(p_nota), '')
     where id = d.ajuste_id;
    update public.ventas_documentos set estado = 'aprobada', a_favor = v_exc, resuelto_por = auth.uid(), resuelto_en = now(),
           nota_resolucion = nullif(btrim(p_nota), '')
     where id = d.id;
  else
    update public.cxc_ajustes set estado = 'rechazado', resuelto_en = now(), resuelto_por = auth.uid(), nota_resolucion = btrim(p_nota)
     where id = d.ajuste_id;
    update public.ventas_documentos set estado = 'rechazada', resuelto_por = auth.uid(), resuelto_en = now(), nota_resolucion = btrim(p_nota)
     where id = d.id;
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('documento', d.id, d.cliente_id, case when p_aprobar then 'aprobar_nota_credito' else 'rechazar_nota_credito' end,
          jsonb_build_object('numero', d.numero, 'a_favor', v_exc, 'nota', p_nota));
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Lecturas
-- ---------------------------------------------------------------------------
-- Libro de ventas: facturas y notas de crédito por fecha del documento (también las anuladas y rechazadas, que no suman).
create or replace function public.libro_ventas(p_desde date, p_hasta date)
returns table (id uuid, tipo text, numero text, fecha date, cliente_id uuid, cliente text, pedido_id uuid, pedido_codigo text,
               moneda text, monto numeric, tc numeric, monto_bs numeric, dex_numero text, dex_fecha date, estado text, origen text,
               factura_id uuid, factura_numero text, motivo text, a_favor numeric, saldo numeric, vence_el date, nota text,
               archivo_ruta text, registrado_por uuid, anulado_motivo text)
language sql stable security definer
set search_path = public as $$
  select d.id, d.tipo, d.numero, d.fecha, d.cliente_id, c.razon_social, d.pedido_id, p.codigo, d.moneda, d.monto,
         case when d.moneda = 'USD' then public.tipo_cambio_del_dia(d.fecha) else 1 end,
         round(d.monto * case when d.moneda = 'USD' then public.tipo_cambio_del_dia(d.fecha) else 1 end, 2),
         d.dex_numero, d.dex_fecha, d.estado, d.origen, d.factura_id, f.numero, d.motivo, d.a_favor,
         case when d.tipo = 'factura' and d.estado = 'vigente' then
           (select coalesce(sum(greatest(q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id), 0)), 0)
              from public.cxc_cuotas q where q.factura_id = d.id and not q.anulada) end,
         case when d.tipo = 'factura' then (select min(q.vence_el) from public.cxc_cuotas q where q.factura_id = d.id and not q.anulada) end,
         d.nota, d.archivo_ruta, d.registrado_por, d.anulado_motivo
    from public.ventas_documentos d
    join public.clientes c on c.id = d.cliente_id
    left join public.pedidos p on p.id = d.pedido_id
    left join public.ventas_documentos f on f.id = d.factura_id
   where public.ve_cobranzas(d.cliente_id)
     and (p_desde is null or d.fecha >= p_desde) and (p_hasta is null or d.fecha <= p_hasta)
   order by d.fecha, d.tipo, d.numero
$$;

-- Facturas de un pedido con sus cuotas y envíos; y los envíos del pedido con lo despachado y su factura.
create or replace function public.facturas_pedido(p_pedido uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when not exists (select 1 from public.pedidos p where p.id = p_pedido and public.ve_cobranzas(p.cliente_id)) then null else
    jsonb_build_object(
      'documentos', coalesce((select jsonb_agg(jsonb_build_object(
          'id', d.id, 'tipo', d.tipo, 'numero', d.numero, 'fecha', d.fecha, 'moneda', d.moneda, 'monto', d.monto, 'estado', d.estado,
          'origen', d.origen, 'dex_numero', d.dex_numero, 'dex_fecha', d.dex_fecha, 'factura_id', d.factura_id, 'motivo', d.motivo,
          'a_favor', d.a_favor, 'nota', d.nota, 'archivo_ruta', d.archivo_ruta, 'registrado_por', d.registrado_por,
          'anulado_motivo', d.anulado_motivo,
          'cuotas', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'numero', q.numero, 'monto', q.monto, 'termino', q.termino,
                               'vence_el', q.vence_el, 'toneladas', q.toneladas,
                               'saldo', q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id)) order by q.numero)
                               from public.cxc_cuotas q where q.factura_id = d.id and not q.anulada), '[]'::jsonb),
          'envios', coalesce((select jsonb_agg(e.numero order by e.numero) from public.ventas_documento_envios de
                               join public.programa_envios e on e.id = de.envio_id where de.documento_id = d.id), '[]'::jsonb))
          order by d.fecha, d.registrado_en)
        from public.ventas_documentos d
       where d.pedido_id = p_pedido
          or d.id in (select q.factura_id from public.cxc_cuotas q where q.pedido_id = p_pedido and q.factura_id is not null)
          or d.factura_id in (select q.factura_id from public.cxc_cuotas q where q.pedido_id = p_pedido and q.factura_id is not null)),
        '[]'::jsonb),
      'envios', coalesce((select jsonb_agg(jsonb_build_object(
          'id', e.id, 'numero', e.numero, 'toneladas', e.toneladas, 'estado', e.estado,
          'despachado', public.toneladas_despachadas_envio(e.id),
          'factura_mision', m.factura, 'dex_mision', m.dex,
          'factura', (select d.numero from public.ventas_documento_envios de join public.ventas_documentos d on d.id = de.documento_id
                       where de.envio_id = e.id and d.estado = 'vigente' limit 1)) order by e.numero)
        from public.programa_envios e
        left join public.misiones m on m.id = public.mision_de_envio(e.id)
       where e.pedido_id = p_pedido and e.estado <> 'cancelado'), '[]'::jsonb))
  end
$$;

-- Pedidos con cuotas sin factura: cuánto falta facturar y cuánto ya salió.
create or replace function public.ventas_por_facturar()
returns table (pedido_id uuid, codigo text, cliente_id uuid, cliente text, moneda text, por_facturar numeric, cuotas integer,
               toneladas numeric, despachado numeric, estado text)
language sql stable security definer
set search_path = public as $$
  select p.id, p.codigo, p.cliente_id, c.razon_social, min(q.moneda), sum(q.monto), count(*)::int, p.toneladas,
         coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                    where e.pedido_id = p.id and e.estado <> 'cancelado'), 0),
         p.estado
    from public.cxc_cuotas q
    join public.pedidos p on p.id = q.pedido_id
    join public.clientes c on c.id = p.cliente_id
   where not q.anulada and q.factura_numero is null and q.origen = 'pedido' and p.estado <> 'cancelado'
     and public.ve_cobranzas(p.cliente_id)
   group by p.id, p.codigo, p.cliente_id, c.razon_social, p.toneladas, p.estado
   order by 9 desc, p.codigo
$$;

-- ---------------------------------------------------------------------------
-- 6 · Facturas ya anotadas en cuotas → documentos
-- ---------------------------------------------------------------------------
do $$
begin
  perform set_config('ventas.migracion', 'si', false);
  update public.cxc_cuotas set factura_numero = factura_numero where factura_numero is not null and not anulada;
  perform set_config('ventas.migracion', '', false);
end $$;
-- La fecha del documento migrado es la más antigua de sus cuotas.
update public.ventas_documentos d
   set fecha = coalesce((select min(q.factura_fecha) from public.cxc_cuotas q where q.factura_id = d.id), d.fecha)
 where d.origen = 'migracion';

-- ---------------------------------------------------------------------------
-- 7 · Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.ventas_error_mes(date), public.ventas_vence_cuota(public.cxc_cuotas, date, date),
  public.ventas_recalcular_factura(uuid), public.trg_cxc_cuota_factura(), public.trg_cxc_cuota_factura_monto()
  from public, anon, authenticated;
revoke execute on function public.ventas_puede_registrar(uuid), public.registrar_factura_venta(jsonb), public.completar_factura_venta(uuid, jsonb),
  public.anular_factura_venta(uuid, text), public.registrar_nota_credito(jsonb), public.resolver_nota_credito(uuid, boolean, text),
  public.libro_ventas(date, date), public.facturas_pedido(uuid), public.ventas_por_facturar(), public.resolver_ajuste_cxc(uuid, boolean, text)
  from public, anon;
grant execute on function public.ventas_puede_registrar(uuid), public.registrar_factura_venta(jsonb), public.completar_factura_venta(uuid, jsonb),
  public.anular_factura_venta(uuid, text), public.registrar_nota_credito(jsonb), public.resolver_nota_credito(uuid, boolean, text),
  public.libro_ventas(date, date), public.facturas_pedido(uuid), public.ventas_por_facturar(), public.resolver_ajuste_cxc(uuid, boolean, text)
  to authenticated;
