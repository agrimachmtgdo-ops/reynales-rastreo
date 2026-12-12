-- Cobranzas R4 · Tesorería (diseño aprobado por Ronald el 11-dic).
--  1. Confirmar en banco con el monto que realmente entró. Si la cuota queda debiendo una diferencia pequeña
--     (hasta USD 50: comisión del banco, ITF, banco corresponsal, redondeo o diferencia de cambio),
--     Tesorería la cierra sola con una nota de crédito aprobada; si es mayor, queda propuesta para gerencia.
--  2. Rechazar un abono que no está en el banco: estado «rechazado» con motivo, sus aplicaciones se liberan
--     y el mismo depósito puede volver a registrarse si el dinero aparece después.
--  3. Quitar lo aplicado o pasarlo a otra cuota del mismo cliente, con motivo (Tesorería, gerencia o administrador).
--  4. Saldo a favor inicial del cliente (anticipos de antes del sistema): abono «Saldo inicial» ya confirmado.
--  5. Cierre de mes (gerencia o administrador): solo sin pendientes; guarda el saldo de cada cliente y bloquea
--     abonos y aplicaciones con fecha de ese mes. Reabrir: solo el administrador, con motivo.
-- No cambia datos existentes. Reversión: supabase/revertir/20270803000100_cobranzas_r4.sql

-- ---------------------------------------------------------------------------
-- Columnas y reglas nuevas
-- ---------------------------------------------------------------------------
alter table public.cxc_abonos drop constraint cxc_abonos_estado_check;
alter table public.cxc_abonos add constraint cxc_abonos_estado_check
  check (estado in ('declarado', 'confirmado', 'rechazado', 'anulado'));
alter table public.cxc_abonos
  add column rechazado_en     timestamptz,
  add column rechazado_por    uuid references public.usuarios (id) on delete set null,
  add column rechazado_motivo text,
  add column monto_declarado  numeric(14, 2) check (monto_declarado is null or monto_declarado > 0);
alter table public.cxc_abonos add constraint cxc_abonos_rechazado check (estado <> 'rechazado' or rechazado_motivo is not null);
comment on column public.cxc_abonos.monto_declarado is
  'Monto que avisó el comercial cuando Tesorería confirmó otro monto (el que entró al banco).';
-- El saldo a favor inicial no tiene cuenta ni comprobante.
alter table public.cxc_abonos drop constraint cxc_abonos_banco;
alter table public.cxc_abonos add constraint cxc_abonos_banco
  check (medio in ('efectivo', 'cheque') or cuenta_id is not null or origen = 'saldo_inicial');
-- Un abono rechazado no impide volver a registrar el mismo depósito.
drop index public.cxc_abonos_operacion_uidx;
create unique index cxc_abonos_operacion_uidx on public.cxc_abonos (cuenta_id, upper(btrim(numero_operacion)))
  where numero_operacion is not null and estado not in ('anulado', 'rechazado');
drop index public.cxc_abonos_archivo_uidx;
create unique index cxc_abonos_archivo_uidx on public.cxc_abonos (comprobante_sha256)
  where comprobante_sha256 is not null and estado not in ('anulado', 'rechazado');

alter table public.cxc_ajustes
  add column categoria text check (categoria is null or categoria in ('comision_banco', 'itf', 'corresponsal', 'redondeo', 'diferencia_cambio'));
comment on column public.cxc_ajustes.categoria is 'Diferencia de cobro cerrada desde la confirmación en banco.';

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste', 'mes'));

-- ---------------------------------------------------------------------------
-- Cierre de mes
-- ---------------------------------------------------------------------------
create table public.cxc_meses (
  id             uuid primary key default gen_random_uuid(),
  mes            date not null unique check (mes = date_trunc('month', mes)::date),
  cerrado        boolean not null default true,
  cerrado_en     timestamptz not null default now(),
  cerrado_por    uuid references public.usuarios (id) on delete set null,
  saldos         jsonb not null default '[]'::jsonb,
  reabierto_en   timestamptz,
  reabierto_por  uuid references public.usuarios (id) on delete set null,
  reabierto_motivo text
);
comment on table public.cxc_meses is
  'Meses cerrados de Cobranzas. saldos: [{cliente_id, cliente, moneda, cargos, abonos, saldo}] al último día del mes.';
alter table public.cxc_meses enable row level security;
create policy cxc_meses_leer on public.cxc_meses for select to authenticated using (public.gestiona_cobranzas());
revoke all on public.cxc_meses from anon;
revoke insert, update, delete, truncate, references, trigger on public.cxc_meses from authenticated;

create or replace function public.cxc_mes_cerrado(p_fecha date)
returns boolean language sql stable security definer
set search_path = public as $$
  select p_fecha is not null and exists (
    select 1 from public.cxc_meses where mes = date_trunc('month', p_fecha)::date and cerrado)
$$;

create or replace function public.cxc_nombre_mes(p_fecha date)
returns text language sql immutable
set search_path = public as $$
  select (array['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre',
                'octubre', 'noviembre', 'diciembre'])[extract(month from p_fecha)::int] || ' ' || extract(year from p_fecha)::int
$$;

create or replace function public.cxc_error_mes_cerrado(p_fecha date)
returns void language plpgsql stable security definer
set search_path = public as $$
begin
  if public.cxc_mes_cerrado(p_fecha) then
    raise exception 'El mes de % está cerrado: no se registran ni cambian abonos con fecha de ese mes. Corrija en el mes abierto con un ajuste o pida al administrador reabrir el mes.',
      public.cxc_nombre_mes(p_fecha) using errcode = '55000';
  end if;
end $$;

-- Ningún cambio de un abono (registrar, confirmar, rechazar, anular, corregir monto) con fecha en un mes cerrado.
create or replace function public.trg_cxc_abono_mes_cerrado()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform public.cxc_error_mes_cerrado(new.fecha_valor);
  elsif new.estado is distinct from old.estado or new.monto is distinct from old.monto
     or new.fecha_valor is distinct from old.fecha_valor or new.moneda is distinct from old.moneda then
    perform public.cxc_error_mes_cerrado(old.fecha_valor);
    perform public.cxc_error_mes_cerrado(new.fecha_valor);
  end if;
  return new;
end $$;
create trigger cxc_abono_mes_cerrado
  before insert or update on public.cxc_abonos
  for each row execute function public.trg_cxc_abono_mes_cerrado();

-- Aplicar un abono: nunca uno rechazado o anulado, ni con fecha en un mes cerrado.
-- (Cancelar un pedido sí libera lo aplicado: es un hecho del pedido y queda en la bitácora.)
create or replace function public.trg_cxc_aplicacion_control()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  -- Pasar lo aplicado de un saldo inicial a la cuota de su pedido (R2) solo cambia la cuota: se permite.
  if tg_op = 'UPDATE' and new.monto is not distinct from old.monto and new.abono_id is not distinct from old.abono_id then
    return new;
  end if;
  select * into b from public.cxc_abonos where id = new.abono_id;
  if tg_op = 'INSERT' and b.estado in ('rechazado', 'anulado') then
    raise exception 'El abono está %: no se aplica a cuotas.', b.estado;
  end if;
  perform public.cxc_error_mes_cerrado(b.fecha_valor);
  return new;
end $$;
create trigger cxc_aplicacion_control
  before insert or update on public.cxc_aplicaciones
  for each row execute function public.trg_cxc_aplicacion_control();

-- Saldo de cada cliente y moneda al último día del mes: cargos (cuotas con su fecha de factura, o de carga,
-- hasta ese día, con sus ajustes aprobados al momento del cierre: para cerrar, los ajustes de esas cuotas ya
-- debieron resolverse) menos abonos confirmados con fecha valor hasta ese día.
create or replace function public.cxc_saldos_al(p_fin date)
returns jsonb language sql stable security definer
set search_path = public as $$
  with cargos as (
    select q.cliente_id, q.moneda,
           sum(q.monto + coalesce((select sum(case when j.tipo = 'debito' then j.monto else -j.monto end)
                                     from public.cxc_ajustes j
                                    where j.cuota_id = q.id and j.estado = 'aprobado'), 0)) as monto
      from public.cxc_cuotas q
     where not q.anulada and coalesce(q.factura_fecha, (q.creado_en at time zone 'America/La_Paz')::date) <= p_fin
     group by 1, 2
  ), abonos as (
    select b.cliente_id, b.moneda, sum(b.monto) as monto
      from public.cxc_abonos b
     where b.estado = 'confirmado' and b.fecha_valor <= p_fin
     group by 1, 2
  ), t as (
    select coalesce(c.cliente_id, a.cliente_id) as cliente_id, coalesce(c.moneda, a.moneda) as moneda,
           coalesce(c.monto, 0) as cargos, coalesce(a.monto, 0) as abonos
      from cargos c full join abonos a on a.cliente_id = c.cliente_id and a.moneda = c.moneda
  )
  select coalesce(jsonb_agg(jsonb_build_object('cliente_id', t.cliente_id, 'cliente', cl.razon_social, 'moneda', t.moneda,
                                               'cargos', t.cargos, 'abonos', t.abonos, 'saldo', t.cargos - t.abonos)
                            order by cl.razon_social, t.moneda), '[]'::jsonb)
    from t join public.clientes cl on cl.id = t.cliente_id
$$;

-- Lo que impide cerrar un mes: abonos por confirmar con fecha hasta fin de mes y ajustes propuestos sobre
-- cuotas de ese mes o antes (o propuestos hasta ese día).
create or replace function public.cxc_pendientes_mes(p_mes date)
returns table (abonos_por_confirmar integer, ajustes_por_aprobar integer)
language sql stable security definer
set search_path = public as $$
  select (select count(*)::int from public.cxc_abonos
           where estado = 'declarado' and fecha_valor <= (date_trunc('month', p_mes) + interval '1 month - 1 day')::date),
         (select count(*)::int from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id
           where j.estado = 'propuesto' and not q.anulada
             and least((j.propuesto_en at time zone 'America/La_Paz')::date,
                       coalesce(q.factura_fecha, (q.creado_en at time zone 'America/La_Paz')::date))
                 <= (date_trunc('month', p_mes) + interval '1 month - 1 day')::date)
$$;

-- Meses de Cobranzas, desde el primer movimiento hasta el mes en curso, con su estado y pendientes.
create or replace function public.meses_cxc()
returns table (mes date, estado text, abonos_por_confirmar integer, ajustes_por_aprobar integer,
               cerrado_en timestamptz, cerrado_por text, reabierto_en timestamptz, reabierto_motivo text, saldos jsonb,
               movimientos integer)
language plpgsql stable security definer
set search_path = public as $$
#variable_conflict use_column
declare
  v_hoy    date := (now() at time zone 'America/La_Paz')::date;
  v_inicio date;
begin
  perform public.exigir_permiso(public.gestiona_cobranzas(), 'Los meses de Cobranzas los ven tesorería, gerencia o el administrador.');
  select date_trunc('month', least(
           (select min(fecha_valor) from public.cxc_abonos),
           (select min(coalesce(factura_fecha, (creado_en at time zone 'America/La_Paz')::date)) from public.cxc_cuotas),
           (select min(mes) from public.cxc_meses),
           v_hoy))::date into v_inicio;
  return query
    select m.mes::date,
           case when x.id is not null and x.cerrado then 'cerrado'
                when m.mes::date = date_trunc('month', v_hoy)::date then 'en_curso'
                when p.abonos_por_confirmar > 0 or p.ajustes_por_aprobar > 0 then 'con_pendientes'
                else 'listo' end,
           p.abonos_por_confirmar, p.ajustes_por_aprobar,
           x.cerrado_en, u.nombre, x.reabierto_en, x.reabierto_motivo, x.saldos,
           ((select count(*) from public.cxc_abonos b where date_trunc('month', b.fecha_valor) = m.mes and b.estado <> 'anulado')
            + (select count(*) from public.cxc_cuotas q where not q.anulada
                 and date_trunc('month', coalesce(q.factura_fecha, (q.creado_en at time zone 'America/La_Paz')::date)) = m.mes))::int
      from generate_series(v_inicio, date_trunc('month', v_hoy)::date, interval '1 month') m(mes)
      left join public.cxc_meses x on x.mes = m.mes::date
      left join public.usuarios u on u.id = x.cerrado_por
      cross join lateral public.cxc_pendientes_mes(m.mes::date) p
     order by m.mes desc;
end $$;

create or replace function public.cerrar_mes_cxc(p_mes date)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_mes  date := date_trunc('month', p_mes)::date;
  v_fin  date := (date_trunc('month', p_mes) + interval '1 month - 1 day')::date;
  v_pend record;
  v_id   uuid;
  v_saldos jsonb;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'El cierre de mes lo hacen gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_mes is null then raise exception 'Elija el mes.'; end if;
  if v_fin >= (now() at time zone 'America/La_Paz')::date then
    raise exception 'El mes de % todavía no terminó.', public.cxc_nombre_mes(v_mes);
  end if;
  -- Un cierre a la vez.
  perform pg_advisory_xact_lock(hashtext('cxc_cierre_mes'));
  if public.cxc_mes_cerrado(v_mes) then raise exception 'El mes de % ya está cerrado.', public.cxc_nombre_mes(v_mes); end if;
  select * into v_pend from public.cxc_pendientes_mes(v_mes);
  if v_pend.abonos_por_confirmar > 0 or v_pend.ajustes_por_aprobar > 0 then
    raise exception 'No se puede cerrar %: quedan % abono(s) por confirmar en banco y % ajuste(s) por aprobar.',
      public.cxc_nombre_mes(v_mes), v_pend.abonos_por_confirmar, v_pend.ajustes_por_aprobar;
  end if;
  v_saldos := public.cxc_saldos_al(v_fin);
  insert into public.cxc_meses (mes, cerrado, cerrado_en, cerrado_por, saldos)
  values (v_mes, true, now(), auth.uid(), v_saldos)
  on conflict (mes) do update
     set cerrado = true, cerrado_en = now(), cerrado_por = auth.uid(), saldos = excluded.saldos
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, accion, detalle)
  values ('mes', v_id, 'cerrar', jsonb_build_object('mes', v_mes, 'clientes', jsonb_array_length(v_saldos)));
  return jsonb_build_object('mes', v_mes, 'saldos', v_saldos);
end $$;

create or replace function public.reabrir_mes_cxc(p_mes date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  x public.cxc_meses;
begin
  if not public.es_administrador() then
    raise exception 'Reabrir un mes cerrado lo hace solo el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into x from public.cxc_meses where mes = date_trunc('month', p_mes)::date and cerrado for update;
  if x.id is null then raise exception 'Ese mes no está cerrado.'; end if;
  update public.cxc_meses
     set cerrado = false, reabierto_en = now(), reabierto_por = auth.uid(), reabierto_motivo = btrim(p_motivo)
   where id = x.id;
  insert into public.cxc_bitacora (entidad, entidad_id, accion, detalle)
  values ('mes', x.id, 'reabrir', jsonb_build_object('mes', x.mes, 'motivo', btrim(p_motivo), 'saldos_al_cerrar', x.saldos));
end $$;

-- ---------------------------------------------------------------------------
-- 1 · Confirmar en banco con el monto que entró y cerrar diferencias pequeñas
-- ---------------------------------------------------------------------------
create or replace function public.cxc_umbral_diferencia_usd()
returns numeric language sql immutable
set search_path = public as $$ select 50::numeric $$;

create or replace function public.cxc_nombre_categoria(p_cat text)
returns text language sql immutable
set search_path = public as $$
  select case p_cat when 'comision_banco' then 'comisión del banco' when 'itf' then 'ITF'
                    when 'corresponsal' then 'banco corresponsal' when 'redondeo' then 'redondeo'
                    when 'diferencia_cambio' then 'diferencia de cambio' end
$$;

-- p_monto_banco: lo que entró (vacío = lo avisado). Si entró menos de lo ya aplicado, se descuenta de las
-- últimas aplicaciones. p_diferencias: [{cuota_id, categoria}] cuotas que este abono paga y que quedan
-- debiendo: hasta USD 50 se cierran con nota de crédito aprobada; más, nota de crédito propuesta a gerencia.
create or replace function public.confirmar_abono_banco(p_abono uuid, p_monto_banco numeric default null, p_diferencias jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  b        public.cxc_abonos;
  v_monto  numeric;
  v_exceso numeric;
  ap       record;
  d        jsonb;
  q        public.cxc_cuotas;
  v_cat    text;
  v_sal    numeric;
  v_usd    numeric;
  v_id     uuid;
  v_cerradas integer := 0;
  v_propuestas integer := 0;
  v_reducido numeric := 0;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Confirmar en banco lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into b from public.cxc_abonos where id = p_abono for update;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado <> 'declarado' then raise exception 'Solo se confirma un abono por confirmar.'; end if;
  v_monto := round(coalesce(p_monto_banco, b.monto), 2);
  if v_monto <= 0 then raise exception 'Escriba el monto que entró al banco.'; end if;

  if v_monto <> b.monto then
    -- Entró menos de lo aplicado: se descuenta de las últimas aplicaciones (en la moneda de cada cuota).
    perform 1 from public.cxc_aplicaciones where abono_id = b.id order by id for update;
    select coalesce(sum(public.cxc_consumo(a.monto, c.moneda, b.moneda, b.tipo_cambio)), 0) - v_monto into v_exceso
      from public.cxc_aplicaciones a join public.cxc_cuotas c on c.id = a.cuota_id where a.abono_id = b.id;
    for ap in select a.id, a.monto, a.cuota_id, c.moneda from public.cxc_aplicaciones a join public.cxc_cuotas c on c.id = a.cuota_id
               where a.abono_id = b.id order by a.creado_en desc, a.id desc loop
      exit when v_exceso <= 0.005;
      if public.cxc_consumo(ap.monto, ap.moneda, b.moneda, b.tipo_cambio) <= v_exceso + 0.005 then
        delete from public.cxc_aplicaciones where id = ap.id;
        v_exceso := v_exceso - public.cxc_consumo(ap.monto, ap.moneda, b.moneda, b.tipo_cambio);
        v_reducido := v_reducido + ap.monto;
      else
        update public.cxc_aplicaciones
           set monto = round(ap.monto - public.cxc_consumo(v_exceso, b.moneda, ap.moneda, b.tipo_cambio), 2)
         where id = ap.id;
        v_reducido := v_reducido + round(public.cxc_consumo(v_exceso, b.moneda, ap.moneda, b.tipo_cambio), 2);
        v_exceso := 0;
      end if;
    end loop;
    update public.cxc_abonos set monto = v_monto, monto_declarado = coalesce(monto_declarado, b.monto) where id = b.id;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('abono', b.id, b.cliente_id, 'corregir_monto',
            jsonb_build_object('avisado', b.monto, 'en_banco', v_monto, 'aplicado_descontado', v_reducido));
  end if;

  update public.cxc_abonos set estado = 'confirmado', confirmado_en = now(), confirmado_por = auth.uid() where id = b.id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', b.id, b.cliente_id, 'confirmar', jsonb_build_object('monto', v_monto));

  for d in select * from jsonb_array_elements(coalesce(p_diferencias, '[]'::jsonb)) loop
    v_cat := d ->> 'categoria';
    if v_cat is null or public.cxc_nombre_categoria(v_cat) is null then
      raise exception 'Elija el motivo de la diferencia (comisión del banco, ITF, banco corresponsal, redondeo o diferencia de cambio).';
    end if;
    select * into q from public.cxc_cuotas where id = (d ->> 'cuota_id')::uuid and not anulada for update;
    if q.id is null or q.cliente_id <> b.cliente_id then raise exception 'La cuota no es de este cliente.'; end if;
    if not exists (select 1 from public.cxc_aplicaciones where abono_id = b.id and cuota_id = q.id) then
      raise exception 'Solo se cierra la diferencia de una cuota que este abono paga.';
    end if;
    v_sal := q.monto + public.cxc_ajuste_cuota(q.id) - public.cxc_pagado_cuota(q.id);
    if v_sal <= 0 then continue; end if;
    if exists (select 1 from public.cxc_ajustes where cuota_id = q.id and estado = 'propuesto' and categoria is not null) then
      raise exception 'La cuota ya tiene una diferencia esperando a gerencia.';
    end if;
    v_usd := case when q.moneda = 'USD' then v_sal else v_sal / b.tipo_cambio end;
    if v_usd <= public.cxc_umbral_diferencia_usd() then
      insert into public.cxc_ajustes (cliente_id, cuota_id, tipo, monto, motivo, estado, propuesto_por, resuelto_en, resuelto_por,
                                      nota_resolucion, categoria)
      values (q.cliente_id, q.id, 'credito', v_sal,
              'Diferencia cerrada por Tesorería: ' || public.cxc_nombre_categoria(v_cat), 'aprobado', auth.uid(), now(), auth.uid(),
              'Hasta USD ' || public.cxc_umbral_diferencia_usd() || ': la cierra Tesorería', v_cat)
      returning id into v_id;
      v_cerradas := v_cerradas + 1;
    else
      insert into public.cxc_ajustes (cliente_id, cuota_id, tipo, monto, motivo, propuesto_por, categoria)
      values (q.cliente_id, q.id, 'credito', v_sal,
              'Diferencia al confirmar el abono: ' || public.cxc_nombre_categoria(v_cat), auth.uid(), v_cat)
      returning id into v_id;
      v_propuestas := v_propuestas + 1;
    end if;
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('ajuste', v_id, q.cliente_id, case when v_usd <= public.cxc_umbral_diferencia_usd() then 'cerrar_diferencia' else 'proponer' end,
            jsonb_build_object('abono_id', b.id, 'cuota_id', q.id, 'monto', v_sal, 'moneda', q.moneda, 'categoria', v_cat));
  end loop;
  return jsonb_build_object('monto', v_monto, 'cerradas', v_cerradas, 'propuestas', v_propuestas, 'descontado', v_reducido);
end $$;

-- ---------------------------------------------------------------------------
-- 2 · Rechazar un abono que no está en el banco
-- ---------------------------------------------------------------------------
create or replace function public.rechazar_abono(p_abono uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Rechazar un abono lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into b from public.cxc_abonos where id = p_abono for update;
  if b.id is null then raise exception 'No existe ese abono.'; end if;
  if b.estado <> 'declarado' then raise exception 'Solo se rechaza un abono por confirmar.'; end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  select 'abono', b.id, b.cliente_id, 'desaplicar_por_rechazo', jsonb_build_object('cuota_id', a.cuota_id, 'monto', a.monto)
    from public.cxc_aplicaciones a where a.abono_id = b.id;
  delete from public.cxc_aplicaciones where abono_id = b.id;
  update public.cxc_abonos
     set estado = 'rechazado', rechazado_en = now(), rechazado_por = auth.uid(), rechazado_motivo = btrim(p_motivo)
   where id = b.id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', b.id, b.cliente_id, 'rechazar', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Quitar lo aplicado o pasarlo a otra cuota
-- ---------------------------------------------------------------------------
-- p_monto vacío = todo lo aplicado. p_cuota_destino vacío = queda a favor del cliente.
create or replace function public.mover_aplicacion(p_aplicacion uuid, p_motivo text, p_cuota_destino uuid default null, p_monto numeric default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a     public.cxc_aplicaciones;
  b     public.cxc_abonos;
  q     public.cxc_cuotas;
  d     public.cxc_cuotas;
  v_m   numeric;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'Quitar o pasar lo aplicado lo hacen tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  select * into a from public.cxc_aplicaciones where id = p_aplicacion for update;
  if a.id is null then raise exception 'Esa aplicación ya no existe.'; end if;
  select * into b from public.cxc_abonos where id = a.abono_id for update;
  if b.estado not in ('declarado', 'confirmado') then raise exception 'El abono está %.', b.estado; end if;
  perform public.cxc_error_mes_cerrado(b.fecha_valor);
  select * into q from public.cxc_cuotas where id = a.cuota_id;
  v_m := round(coalesce(p_monto, a.monto), 2);
  if v_m <= 0 or v_m > a.monto then raise exception 'El monto a mover debe ser mayor que cero y hasta %.', a.monto; end if;
  if p_cuota_destino is not null then
    select * into d from public.cxc_cuotas where id = p_cuota_destino and not anulada;
    if d.id is null or d.cliente_id <> b.cliente_id then raise exception 'La cuota de destino no es de este cliente.'; end if;
    if d.id = q.id then raise exception 'Elija otra cuota.'; end if;
    if d.moneda <> q.moneda then raise exception 'La cuota de destino es en otra moneda.'; end if;
  end if;
  if v_m = a.monto then
    delete from public.cxc_aplicaciones where id = a.id;
  else
    update public.cxc_aplicaciones set monto = a.monto - v_m where id = a.id;
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', b.id, b.cliente_id, case when p_cuota_destino is null then 'quitar_aplicacion' else 'pasar_aplicacion' end,
          jsonb_build_object('cuota_id', q.id, 'cuota_destino', p_cuota_destino, 'monto', v_m, 'motivo', btrim(p_motivo)));
  if p_cuota_destino is not null then
    perform public.aplicar_abono(b.id, jsonb_build_array(jsonb_build_object('cuota_id', p_cuota_destino, 'monto', v_m)));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Saldo a favor inicial
-- ---------------------------------------------------------------------------
-- p_datos: {cliente_id, moneda, monto, fecha, referencia}
create or replace function public.cargar_saldo_favor_inicial(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cli   uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_mon   text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_monto numeric := round(nullif(p_datos ->> 'monto', '')::numeric, 2);
  v_fecha date := nullif(p_datos ->> 'fecha', '')::date;
  v_ref   text := nullif(btrim(p_datos ->> 'referencia'), '');
  v_id    uuid;
begin
  if not public.gestiona_cobranzas() then
    raise exception 'El saldo a favor inicial lo cargan tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if v_mon not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto a favor.'; end if;
  if v_fecha is null then raise exception 'Escriba la fecha del saldo.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha del saldo no puede ser futura.'; end if;
  if v_ref is null or length(v_ref) < 3 then raise exception 'Escriba la referencia (de dónde sale el saldo).'; end if;
  if exists (select 1 from public.cxc_abonos where cliente_id = v_cli and origen = 'saldo_inicial' and estado = 'confirmado'
               and moneda = v_mon and upper(btrim(glosa)) = upper(v_ref)) then
    raise exception 'Ese saldo a favor ya está cargado para este cliente (misma referencia).';
  end if;
  insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, glosa, origen, estado,
                                 registrado_por, confirmado_en, confirmado_por)
  values (v_cli, v_fecha, v_mon, v_monto, public.tipo_cambio_del_dia(v_fecha), 'otro', left(v_ref, 300), 'saldo_inicial',
          'confirmado', auth.uid(), now(), auth.uid())
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, 'saldo_favor_inicial', jsonb_build_object('moneda', v_mon, 'monto', v_monto, 'fecha', v_fecha, 'referencia', v_ref));
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Registrar abono: un rechazado no cuenta como duplicado (igual que R1 en lo demás)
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
  perform public.cxc_error_mes_cerrado(v_fecha);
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
  -- Duplicados: el mismo n.º de operación en la misma cuenta o el mismo archivo (sin contar anulados ni rechazados).
  if v_op is not null then
    select b.id, b.fecha_valor, b.monto into v_previo from public.cxc_abonos b
     where b.cuenta_id is not distinct from v_cta and upper(btrim(b.numero_operacion)) = upper(v_op)
       and b.estado not in ('anulado', 'rechazado') limit 1;
    if v_previo.id is not null then
      raise exception 'Ese n.º de operación ya está registrado en esa cuenta (abono del %, monto %).', to_char(v_previo.fecha_valor, 'DD-MM-YYYY'), v_previo.monto
        using errcode = '23505';
    end if;
  end if;
  if v_sha is not null and exists (select 1 from public.cxc_abonos where comprobante_sha256 = v_sha and estado not in ('anulado', 'rechazado')) then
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
    raise exception 'Ese depósito ya fue registrado (mismo n.º de operación o mismo comprobante). Revise la lista de abonos.'
      using errcode = '23505';
  end;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('abono', v_id, v_cli, case when v_conf then 'registrar_confirmado' else 'registrar' end,
          (p_datos - 'aplicaciones' - 'comprobante_sha256' - 'ordenante' - 'banco_origen'));
  perform public.aplicar_abono(v_id, p_datos -> 'aplicaciones');
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function
  public.cxc_mes_cerrado(date), public.cxc_nombre_mes(date), public.cxc_error_mes_cerrado(date),
  public.trg_cxc_abono_mes_cerrado(), public.trg_cxc_aplicacion_control(),
  public.cxc_saldos_al(date), public.cxc_pendientes_mes(date),
  public.cxc_umbral_diferencia_usd(), public.cxc_nombre_categoria(text)
from public, anon, authenticated;
revoke execute on function
  public.meses_cxc(), public.cerrar_mes_cxc(date), public.reabrir_mes_cxc(date, text),
  public.confirmar_abono_banco(uuid, numeric, jsonb), public.rechazar_abono(uuid, text),
  public.mover_aplicacion(uuid, text, uuid, numeric), public.cargar_saldo_favor_inicial(jsonb),
  public.registrar_abono(jsonb)
from public, anon;
grant execute on function
  public.meses_cxc(), public.cerrar_mes_cxc(date), public.reabrir_mes_cxc(date, text),
  public.confirmar_abono_banco(uuid, numeric, jsonb), public.rechazar_abono(uuid, text),
  public.mover_aplicacion(uuid, text, uuid, numeric), public.cargar_saldo_favor_inicial(jsonb),
  public.registrar_abono(jsonb)
to authenticated;
