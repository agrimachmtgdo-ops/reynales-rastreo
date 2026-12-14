-- =============================================================================
-- ERP financiero · E5b: propuesta de pagos y pago agrupado de cuentas por pagar (diseño E5 aprobado por Ronald el
-- 2026-12-13, «Aprobar y programar E5»; lienzo Subframe «ERP - Tesorería», página «CxP - E5 propuesta de pagos y
-- pago agrupado»)
--
--  * Se eligen cuotas aprobadas (las de un documento en disputa no se pueden pagar) y una cuenta o caja de salida.
--    Cada tercero (y la retención, que se paga al SIN) es un PAGO propio (cxp_pagos) con el detalle por cuota
--    (cxp_aplicaciones), y un hecho propio en el libro de tesorería, POR REVISAR: otra persona lo confirma al verlo
--    en el banco o al contar la caja. Un pago parcial deja el resto de la cuota pendiente.
--  * Efectivo sale de una caja; lo demás, de un banco; siempre en la moneda de la cuenta. Lo que debe bancarizarse
--    (desde Bs 50.000) no se paga en efectivo.
--  * Lo fechado hasta el corte rebaja la deuda pero no entra al libro (está en el saldo inicial).
--  * Desde Tesorería no se devuelve un pago de Por pagar: se anula aquí (anular_pago_cxp) y el libro se corrige
--    solo (pendiente → sin efecto; confirmado → reversa).
--  * Lo pagado de una cuota = lo aplicado de pagos vigentes (cxp_pagado_cuota deja de ser 0).
--
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280208000100_erp_e5b_pagos_cxp.sql (se detiene si ya hay pagos).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Concepto del sistema y bitácora
-- ---------------------------------------------------------------------------
update public.conceptos_financieros set clave_sistema = 'retenciones_sin' where nombre = 'Retenciones pagadas al SIN' and clave_sistema is null;
do $$
begin
  if not exists (select 1 from public.conceptos_financieros where clave_sistema = 'retenciones_sin') then
    raise exception 'Falta el concepto «Retenciones pagadas al SIN»: revise Tesorería → Conceptos antes de aplicar E5b.';
  end if;
end $$;

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion', 'cxp_pago'));

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create sequence public.cxp_pagos_numero_seq;

create table public.cxp_pagos (
  id                uuid primary key default gen_random_uuid(),
  numero            text not null unique,
  -- Clave del formulario: el mismo envío dos veces devuelve los mismos pagos.
  lote              text not null check (length(lote) between 8 and 80),
  tercero_id        uuid not null references public.terceros (id) on delete restrict,
  destino           text not null check (destino in ('proveedor', 'retencion')),
  cuenta_id         uuid not null references public.cuentas_bancarias (id) on delete restrict,
  medio             text not null check (medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  fecha             date not null,
  moneda            text not null check (moneda in ('BOB', 'USD')),
  monto             numeric(14, 2) not null check (monto > 0),
  referencia        text check (referencia is null or length(referencia) <= 120),
  nota              text check (nota is null or length(nota) <= 500),
  comprobante_ruta  text check (comprobante_ruta is null or comprobante_ruta ~ '^cxp/'),
  operacion_id      uuid references public.tesoreria_operaciones (id) on delete restrict,
  estado            text not null default 'vigente' check (estado in ('vigente', 'anulado')),
  registrado_por    uuid default auth.uid() references public.usuarios (id) on delete set null,
  registrado_en     timestamptz not null default now(),
  anulado_por       uuid references public.usuarios (id) on delete set null,
  anulado_en        timestamptz,
  motivo_anulacion  text,
  unique (lote, tercero_id, destino),
  check (estado <> 'anulado' or motivo_anulacion is not null)
);
create index cxp_pagos_tercero_idx on public.cxp_pagos (tercero_id, fecha desc);
comment on table public.cxp_pagos is
  'Pago a un tercero (o al SIN por retenciones) desde una cuenta o caja; detalle por cuota en cxp_aplicaciones. '
  'Llega al libro de tesorería como hecho de origen cxp, por revisar.';

create table public.cxp_aplicaciones (
  pago_id   uuid not null references public.cxp_pagos (id) on delete restrict,
  cuota_id  uuid not null references public.cxp_cuotas (id) on delete restrict,
  monto     numeric(14, 2) not null check (monto > 0),
  primary key (pago_id, cuota_id)
);
create index cxp_aplicaciones_cuota_idx on public.cxp_aplicaciones (cuota_id);

alter table public.cxp_pagos enable row level security;
alter table public.cxp_aplicaciones enable row level security;
create policy cxp_pagos_leer on public.cxp_pagos for select to authenticated using (public.gestiona_tesoreria());
create policy cxp_aplicaciones_leer on public.cxp_aplicaciones for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.cxp_pagos, public.cxp_aplicaciones from anon;
revoke insert, update, delete, truncate on public.cxp_pagos, public.cxp_aplicaciones from authenticated;
revoke all on sequence public.cxp_pagos_numero_seq from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Lo pagado de una cuota: pagos vigentes
-- ---------------------------------------------------------------------------
create or replace function public.cxp_pagado_cuota(p_cuota uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(a.monto), 0)::numeric
    from public.cxp_aplicaciones a join public.cxp_pagos p on p.id = a.pago_id
   where a.cuota_id = p_cuota and p.estado = 'vigente'
$$;

-- Un pago de Por pagar no se devuelve desde Tesorería: se anula en Por pagar.
create or replace function public.trg_tesoreria_origen_modulo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.origen <> 'manual' and old.tipo <> 'reversa' and new.estado in ('rechazado', 'anulado')
     and new.estado is distinct from old.estado
     and coalesce(current_setting('tesoreria.desde_modulo', true), '') <> '1' then
    raise exception 'Este movimiento viene de %: si está mal, anúlelo allí y el libro se corrige solo.',
      case old.origen when 'cobranzas' then 'Cobranzas' when 'acopio' then 'Acopio' when 'estiba' then 'Estiba'
                      when 'cxp' then 'Tesorería → Por pagar' else old.origen end;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Pagar (agrupado)
-- ---------------------------------------------------------------------------
-- p_datos: {clave, cuenta_id, medio, fecha, referencia?, nota?, comprobante_ruta?, cuotas: [{cuota_id, monto}]}
-- Devuelve los pagos creados (o los ya creados con esa clave).
create or replace function public.pagar_cuotas_cxp(p_datos jsonb)
returns table (pago_id uuid, numero text, tercero text, monto numeric, operacion_id uuid)
language plpgsql security definer
set search_path = public as $$
#variable_conflict use_column
declare
  v_clave  text := nullif(btrim(p_datos ->> 'clave'), '');
  v_cta    public.cuentas_bancarias;
  v_medio  text := p_datos ->> 'medio';
  v_fecha  date := (p_datos ->> 'fecha')::date;
  v_cor    date := public.tesoreria_fecha_corte();
  v_ret    uuid := public.concepto_sistema('retenciones_sin');
  v_ref    text := nullif(btrim(p_datos ->> 'referencia'), '');
  v_nota   text := nullif(btrim(p_datos ->> 'nota'), '');
  v_ruta   text := nullif(p_datos ->> 'comprobante_ruta', '');
  c        jsonb;
  q        record;
  g        record;
  l        record;
  v_pago   uuid;
  v_op     uuid;
  v_n      smallint;
  v_vistas uuid[] := '{}';
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Pagan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_clave is null or length(v_clave) < 8 then raise exception 'Falta la clave del formulario. Vuelva a abrir la página.'; end if;
  -- El mismo envío dos veces: devolver lo ya creado.
  if exists (select 1 from public.cxp_pagos x where x.lote = v_clave) then
    return query select x.id, x.numero, t.nombre, x.monto, x.operacion_id
                   from public.cxp_pagos x join public.terceros t on t.id = x.tercero_id where x.lote = v_clave order by x.numero;
    return;
  end if;
  if v_medio is null or v_medio not in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito') then raise exception 'Elija cómo se paga.'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha del pago.'; end if;
  if v_fecha > public.tesoreria_hoy() then raise exception 'La fecha del pago no puede ser futura.'; end if;
  if v_ruta is not null and v_ruta !~ '^cxp/' then raise exception 'El comprobante no es válido.'; end if;
  v_cta := public.tesoreria_cuenta_activa((p_datos ->> 'cuenta_id')::uuid);
  if jsonb_typeof(p_datos -> 'cuotas') <> 'array' or jsonb_array_length(p_datos -> 'cuotas') = 0 then
    raise exception 'Elija al menos una cuota.';
  end if;

  if to_regclass('pg_temp.cxp_elegidas') is null then
  create temp table cxp_elegidas (cuota_id uuid primary key, documento_id uuid, numero_doc text, tercero_id uuid,
    destino text, moneda text, monto numeric, concepto_id uuid, centro_id uuid, bancarizar boolean) on commit drop;
  end if;
  delete from pg_temp.cxp_elegidas;
  for c in select * from jsonb_array_elements(p_datos -> 'cuotas') loop
    select qq.id, qq.monto - public.cxp_pagado_cuota(qq.id) as saldo, qq.destino, d.id as doc, d.numero, d.estado, d.en_disputa,
           d.tercero_id, d.moneda, d.concepto_id, d.centro_id, d.requiere_bancarizar
      into q
      from public.cxp_cuotas qq join public.cxp_documentos d on d.id = qq.documento_id
     where qq.id = (c ->> 'cuota_id')::uuid
       for update of qq;
    if q.id is null then raise exception 'Una de las cuotas no existe.'; end if;
    if q.id = any (v_vistas) then raise exception 'La misma cuota está dos veces.'; end if;
    v_vistas := v_vistas || q.id;
    if q.estado <> 'aprobado' then raise exception 'El documento % no está aprobado: no se paga.', q.numero; end if;
    if q.en_disputa then raise exception 'El documento % está en disputa: no se paga hasta cerrar la disputa.', q.numero; end if;
    if q.moneda <> v_cta.moneda then
      raise exception 'El documento % es en % y la cuenta «%» en %: pague con una cuenta de la misma moneda.',
        q.numero, q.moneda, v_cta.banco, v_cta.moneda;
    end if;
    if q.requiere_bancarizar and v_medio = 'efectivo' then
      raise exception 'El documento % se paga por banco (bancarización): no en efectivo.', q.numero;
    end if;
    if (c ->> 'monto') is null or round((c ->> 'monto')::numeric, 2) <= 0 then raise exception 'Escriba cuánto paga de cada cuota.'; end if;
    if round((c ->> 'monto')::numeric, 2) > round(q.saldo, 2) then
      raise exception 'De la cuota del documento % quedan % por pagar: no se paga más que eso.', q.numero, to_char(q.saldo, 'FM999G999G990D00');
    end if;
    insert into pg_temp.cxp_elegidas values (q.id, q.doc, q.numero, q.tercero_id, q.destino, q.moneda, round((c ->> 'monto')::numeric, 2),
      case when q.destino = 'retencion' then v_ret else q.concepto_id end, q.centro_id, q.requiere_bancarizar);
  end loop;
  perform public.tesoreria_validar_cuenta_modulo(v_cta.id, v_cta.moneda, v_medio);

  -- Un pago (y un hecho del libro) por tercero y destino.
  for g in select e.tercero_id, e.destino, sum(e.monto) as total, string_agg(distinct e.numero_doc, ', ') as docs
             from pg_temp.cxp_elegidas e group by e.tercero_id, e.destino order by 1, 2 loop
    insert into public.cxp_pagos (numero, lote, tercero_id, destino, cuenta_id, medio, fecha, moneda, monto, referencia, nota, comprobante_ruta)
    values ('PAG-' || to_char(v_fecha, 'YYYY') || '-' || lpad(nextval('public.cxp_pagos_numero_seq')::text, 5, '0'),
            v_clave, g.tercero_id, g.destino, v_cta.id, v_medio, v_fecha, v_cta.moneda, g.total, v_ref, v_nota, v_ruta)
    returning id into v_pago;
    insert into public.cxp_aplicaciones (pago_id, cuota_id, monto)
    select v_pago, e.cuota_id, e.monto from pg_temp.cxp_elegidas e where e.tercero_id = g.tercero_id and e.destino = g.destino;

    v_op := null;
    if v_cor is null or v_fecha > v_cor then
      -- Una línea por concepto y centro (normalmente una sola).
      v_n := 0;
      for l in select e.concepto_id, e.centro_id, sum(e.monto) as monto from pg_temp.cxp_elegidas e
                where e.tercero_id = g.tercero_id and e.destino = g.destino group by 1, 2 order by 3 desc loop
        v_n := v_n + 1;
        if v_n = 1 then
          v_op := public.tesoreria_hecho_modulo('cxp', 'pago:' || v_pago, 'sale', v_cta.id, v_fecha, g.total, l.concepto_id, l.centro_id,
                    g.tercero_id, coalesce(v_ref, g.docs),
                    left(case when g.destino = 'retencion' then 'Retención al SIN · ' else '' end || g.docs || coalesce(' · ' || v_nota, ''), 500),
                    'por_revisar', 0::smallint, auth.uid(), null);
          -- La primera línea lleva solo su parte; las siguientes se agregan.
          update public.tesoreria_movimientos set monto = l.monto where operacion_id = v_op and linea = 1;
        else
          insert into public.tesoreria_movimientos (operacion_id, linea, cuenta_id, direccion, monto, moneda, concepto_id, centro_id, fecha_valor)
          values (v_op, v_n, v_cta.id, 'sale', l.monto, v_cta.moneda, l.concepto_id, l.centro_id, v_fecha);
        end if;
      end loop;
      update public.cxp_pagos set operacion_id = v_op where id = v_pago;
    end if;
    insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
    values ('cxp_pago', v_pago, 'pagar', jsonb_build_object('monto', g.total, 'moneda', v_cta.moneda, 'cuenta', v_cta.banco,
                                                           'documentos', g.docs, 'libro', v_op));
  end loop;

  return query select x.id, x.numero, t.nombre, x.monto, x.operacion_id
                 from public.cxp_pagos x join public.terceros t on t.id = x.tercero_id where x.lote = v_clave order by x.numero;
end $$;

-- Anular un pago: la deuda vuelve y el libro se corrige solo. Un pago ya confirmado en el libro lo anulan
-- administración o gerencia; uno pendiente, también quien lo registró.
create or replace function public.anular_pago_cxp(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p  public.cxp_pagos;
  o  public.tesoreria_operaciones;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into p from public.cxp_pagos where id = p_id for update;
  if p.id is null then raise exception 'No existe ese pago.'; end if;
  if p.estado = 'anulado' then raise exception 'Este pago ya está anulado.'; end if;
  select * into o from public.tesoreria_operaciones where id = p.operacion_id;
  if not public.configura_tesoreria() and (o.estado = 'confirmado' or p.registrado_por is distinct from auth.uid()) then
    raise exception 'Anulan administración o gerencia (o quien lo registró, mientras no esté confirmado en el libro).' using errcode = '42501';
  end if;
  update public.cxp_pagos set estado = 'anulado', anulado_por = auth.uid(), anulado_en = now(), motivo_anulacion = btrim(p_motivo) where id = p_id;
  if p.operacion_id is not null then
    perform public.tesoreria_retirar_modulo('cxp', 'pago:' || p.id, 'Pago ' || p.numero || ' anulado en Por pagar: ' || btrim(p_motivo));
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cxp_pago', p_id, 'anular', jsonb_build_object('motivo', btrim(p_motivo), 'libro', p.operacion_id, 'estado_libro', o.estado));
end $$;

-- Pagos recientes con su estado en el libro.
create or replace function public.cxp_pagos_lista(p_desde date default null)
returns table (pago_id uuid, numero text, fecha date, tercero text, destino text, cuenta text, medio text, moneda text, monto numeric,
               documentos text, estado text, libro_numero text, libro_estado text, registrado_por text, puedo_anular boolean)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  return query
  select p.id, p.numero, p.fecha, t.nombre, p.destino,
         c.banco || case when c.ultimos4 is not null then ' ••••' || c.ultimos4 else '' end, p.medio, p.moneda, p.monto,
         (select string_agg(distinct d.numero, ', ') from public.cxp_aplicaciones a join public.cxp_cuotas q on q.id = a.cuota_id
            join public.cxp_documentos d on d.id = q.documento_id where a.pago_id = p.id),
         p.estado, o.numero, o.estado, u.nombre,
         p.estado = 'vigente' and (public.configura_tesoreria() or (p.registrado_por = auth.uid() and coalesce(o.estado, '') <> 'confirmado'))
    from public.cxp_pagos p
    join public.terceros t on t.id = p.tercero_id
    join public.cuentas_bancarias c on c.id = p.cuenta_id
    left join public.tesoreria_operaciones o on o.id = p.operacion_id
    left join public.usuarios u on u.id = p.registrado_por
   where p.fecha >= coalesce(p_desde, public.tesoreria_hoy() - 60)
   order by p.fecha desc, p.numero desc;
end $$;

-- Ruta para abrir en Por pagar un hecho que vino de allí (Tesorería → Por revisar).
create or replace function public.tesoreria_origenes(p_operaciones uuid[])
returns table (operacion_id uuid, origen text, ruta text, movimiento_id uuid, concepto_id uuid, centro_id uuid)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with o as (
    select x.id, x.origen, coalesce(x.origen_ref, r.origen_ref) as ref
      from public.tesoreria_operaciones x
      left join public.tesoreria_operaciones r on r.id = x.reversa_de
     where x.id = any (p_operaciones)
  ), e as (
    select o.id, o.origen, split_part(o.ref, ':', 1) as clase,
           case when split_part(o.ref, ':', 2) ~ '^[0-9a-f-]{36}$' then split_part(o.ref, ':', 2)::uuid end as ref_id
      from o
  )
  select e.id, e.origen,
         case
           when e.origen = 'acopio' then (select '/acopio/cuentas/' || p.proveedor_id || '?pago=' || p.id from public.pagos_acopio p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'pago' then (select '/almacen/estiba/cuadrilla/' || p.cuadrilla_id from public.pagos_estiba p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'anticipo' then (select '/almacen/estiba/cuadrilla/' || a.cuadrilla_id from public.anticipos_estiba a where a.id = e.ref_id)
           when e.origen = 'cobranzas' then (select '/cobranzas?ver=abonos&cliente=' || b.cliente_id from public.cxc_abonos b where b.id = e.ref_id)
           when e.origen = 'cxp' then (select '/tesoreria/pagar/pagos#' || p.numero from public.cxp_pagos p where p.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.cxp_pagado_cuota(uuid), public.trg_tesoreria_origen_modulo() from public, anon, authenticated;
revoke execute on function public.pagar_cuotas_cxp(jsonb), public.anular_pago_cxp(uuid, text), public.cxp_pagos_lista(date),
  public.tesoreria_origenes(uuid[]) from public, anon;
grant execute on function public.pagar_cuotas_cxp(jsonb), public.anular_pago_cxp(uuid, text), public.cxp_pagos_lista(date),
  public.tesoreria_origenes(uuid[]) to authenticated;
