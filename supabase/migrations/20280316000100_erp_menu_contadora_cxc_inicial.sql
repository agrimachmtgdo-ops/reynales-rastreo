-- Menú de navegación v2 (plan aprobado por Ronald el 16-dic-2026).
-- 1. La contadora registra (compras, facturas, cobros, pagos, gastos de caja chica y la propuesta de pagos), sin aprobar ni pagar.
-- 2. «Saldo inicial por cobrar»: las deudas de clientes que vienen de antes del ERP (hoy, en Cobranzas anterior) entran como
--    cuenta por cobrar. La registra administración, la aprueba el Gerente General (si él la registró, el Jefe adm. financiero)
--    y se cobra como cualquier factura: los cobros del cliente se aplican primero a lo más antiguo.
-- No borra ni cambia datos: solo agrega columnas, una tabla y funciones.

-- 1. Contadora --------------------------------------------------------------------------------------------------------
create or replace function public.erp_registra() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'contadora'), false) or public.es_administrador()
$$;

-- 2. Saldo inicial por cobrar ------------------------------------------------------------------------------------------
-- Una factura de saldo inicial no tiene venta, kilos ni precio: solo el documento, el monto y su vencimiento.
alter table public.erp_facturas alter column venta_id drop not null;
alter table public.erp_facturas alter column kg drop not null;
alter table public.erp_facturas alter column precio_t drop not null;
alter table public.erp_facturas add column inicial boolean not null default false;
alter table public.erp_facturas add column vence_fijo date;
alter table public.erp_facturas add constraint erp_facturas_origen check (
  (inicial and venta_id is null and vence_fijo is not null)
  or (not inicial and venta_id is not null and kg is not null and precio_t is not null));
comment on column public.erp_facturas.inicial is 'Saldo inicial por cobrar (deuda de antes del ERP): sin venta, kilos ni precio.';

create table public.erp_cxc_iniciales (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  documento      text not null check (length(btrim(documento)) between 1 and 40),
  fecha          date not null,
  vence          date not null,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  monto          numeric(14, 2) not null check (monto > 0),
  nota           text check (nota is null or length(nota) <= 300),
  estado         text not null default 'registrado' check (estado in ('registrado', 'aprobado', 'rechazado')),
  motivo         text,
  factura_id     uuid references public.erp_facturas (id) on delete restrict,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  decidido_por   uuid references public.usuarios (id) on delete set null,
  decidido_en    timestamptz,
  constraint erp_cxc_iniciales_vence check (vence >= fecha)
);
comment on table public.erp_cxc_iniciales is 'Saldo inicial por cobrar: deuda de un cliente de antes del ERP. Al aprobarse queda como factura (inicial).';
create index erp_cxc_iniciales_tercero on public.erp_cxc_iniciales (tercero_id, estado);

create function public.erp_cxc_inicial_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_tercero uuid := nullif(p->>'tercero_id', '')::uuid;
  v_doc text := nullif(btrim(p->>'documento'), '');
  v_fecha date := nullif(p->>'fecha', '')::date;
  v_vence date := nullif(p->>'vence', '')::date;
  v_moneda text := p->>'moneda';
  v_monto numeric := nullif(p->>'monto', '')::numeric;
begin
  if not public.erp_registra() then raise exception 'El saldo inicial por cobrar lo registra administración.'; end if;
  if v_tercero is null or not exists (select 1 from public.terceros where id = v_tercero) then raise exception 'Elija el cliente.'; end if;
  if v_doc is null then raise exception 'Indique el número de la factura o del documento.'; end if;
  if v_fecha is null then raise exception 'Indique la fecha del documento.'; end if;
  if v_fecha > public.erp__hoy() then raise exception 'La fecha del documento no puede ser posterior a hoy.'; end if;
  if v_vence is null then raise exception 'Indique el vencimiento.'; end if;
  if v_vence < v_fecha then raise exception 'El vencimiento no puede ser anterior a la fecha del documento.'; end if;
  if coalesce(v_moneda, '') not in ('USD', 'BOB') then raise exception 'Elija la moneda.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Indique el monto que se debe.'; end if;
  if exists (select 1 from public.erp_cxc_iniciales where tercero_id = v_tercero and upper(documento) = upper(v_doc) and estado <> 'rechazado') then
    raise exception 'El documento % de ese cliente ya está registrado como saldo inicial.', v_doc;
  end if;
  insert into public.erp_cxc_iniciales (tercero_id, documento, fecha, vence, moneda, monto, nota)
  values (v_tercero, v_doc, v_fecha, v_vence, v_moneda, round(v_monto, 2), nullif(btrim(p->>'nota'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- La aprueba el Gerente General; si él la registró, el Jefe administrativo financiero (como los cobros). Nadie aprueba lo suyo.
create function public.erp_cxc_inicial_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  s public.erp_cxc_iniciales;
  v_factura uuid;
begin
  select * into s from public.erp_cxc_iniciales where id = p_id for update;
  if not found or s.estado <> 'registrado' then raise exception 'Ese saldo inicial no existe o ya fue decidido.'; end if;
  if s.registrado_por = auth.uid() then raise exception 'Nadie aprueba lo que registró.'; end if;
  if not public.erp_confirma_cobro(s.registrado_por) then
    raise exception 'El saldo inicial por cobrar lo aprueba el Gerente General (si él lo registró, el Jefe administrativo financiero).';
  end if;
  if not p_aprobar then
    if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
    update public.erp_cxc_iniciales set estado = 'rechazado', motivo = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now()
     where id = p_id;
    return;
  end if;
  insert into public.erp_facturas (numero, venta_id, tercero_id, fecha, moneda, tc, kg, precio_t, importe, flete, registrado_por,
                                   inicial, vence_fijo)
  values (s.documento, null, s.tercero_id, s.fecha, s.moneda,
          case when s.moneda = 'USD' then public.tipo_cambio_del_dia(s.fecha) else 1 end,
          null, null, s.monto, 0, s.registrado_por, true, s.vence)
  returning id into v_factura;
  update public.erp_cxc_iniciales set estado = 'aprobado', factura_id = v_factura, decidido_por = auth.uid(), decidido_en = now()
   where id = p_id;
  -- Si el cliente ya tenía cobros a favor, se aplican a esta deuda.
  perform public.erp__aplicar_cobros(s.tercero_id, s.moneda);
end $$;

create function public.erp_cxc_iniciales_lista()
returns table (id uuid, numero bigint, tercero_id uuid, cliente text, documento text, fecha date, vence date, moneda text, monto numeric,
               nota text, estado text, motivo text, registrado_por text, registrado_en timestamptz, aprueba text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select s.id, s.numero, s.tercero_id, t.nombre, s.documento, s.fecha, s.vence, s.moneda, s.monto, s.nota, s.estado, s.motivo, u.nombre,
         s.registrado_en,
         case when public.erp_cargo_de(s.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
         s.estado = 'registrado' and s.registrado_por is distinct from auth.uid() and public.erp_confirma_cobro(s.registrado_por)
    from public.erp_cxc_iniciales s join public.terceros t on t.id = s.tercero_id left join public.usuarios u on u.id = s.registrado_por
   where public.erp_ve_ventas()
   order by (s.estado = 'registrado') desc, s.registrado_en desc
$$;

-- Vencimiento: el saldo inicial vence en su fecha fija; una factura de venta, según su plazo.
create or replace function public.erp__vence(p_factura uuid) returns date
language sql stable security definer set search_path = public as $$
  select coalesce(f.vence_fijo,
         case when v.plazo_desde = 'entrega'
              then (select max(a.llegada_destino at time zone 'America/La_Paz')::date from public.erp_factura_camiones fc
                      join public.asignaciones a on a.id = fc.asignacion_id where fc.factura_id = f.id and fc.activa) + v.plazo_dias
              else f.fecha + v.plazo_dias end)
    from public.erp_facturas f left join public.erp_ventas v on v.id = f.venta_id where f.id = p_factura
$$;

-- Lista de facturas: incluye el saldo inicial (tipo «saldo_inicial», sin número de venta).
create or replace function public.erp_facturas_lista(p_tercero uuid default null, p_abiertas boolean default false)
returns table (id uuid, numero_int bigint, numero text, venta_numero bigint, tipo text, tercero_id uuid, cliente text, fecha date,
               moneda text, tc numeric, sacos integer, peso_saco_kg numeric, kg numeric, precio_t numeric, importe numeric,
               flete numeric, total numeric, cobrado numeric, notas_credito numeric, saldo numeric, vence date,
               dias_vencida integer, camiones text, dex text, certificados text, estado text, motivo text)
language sql stable security definer set search_path = public as $$
  select * from (
    select f.id, f.numero_int, f.numero, v.numero, case when f.inicial then 'saldo_inicial' else v.tipo end, f.tercero_id, t.nombre, f.fecha,
           f.moneda, f.tc, f.sacos, f.peso_saco_kg,
           f.kg, f.precio_t, f.importe, f.flete, f.total,
           coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0),
           coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0),
           coalesce(public.erp__saldo_factura(f.id), 0) saldo, public.erp__vence(f.id),
           greatest(0, public.erp__hoy() - public.erp__vence(f.id))::integer,
           (select string_agg(coalesce(ve.placa, '¿placa?'), ', ') from public.erp_factura_camiones fc
              join public.asignaciones a on a.id = fc.asignacion_id left join public.vehiculos ve on ve.id = a.vehiculo_id
             where fc.factura_id = f.id and (fc.activa or f.estado = 'anulada')),
           f.dex, f.certificados, f.estado, f.motivo
      from public.erp_facturas f left join public.erp_ventas v on v.id = f.venta_id join public.terceros t on t.id = f.tercero_id
     where public.erp_ve_ventas() and (p_tercero is null or f.tercero_id = p_tercero)
  ) x
  where not p_abiertas or (x.estado = 'emitida' and x.saldo > 0)
  order by x.fecha desc, x.numero_int desc
$$;

-- Estado de cuenta: el saldo inicial se describe como tal (no tiene kilos).
create or replace function public.erp_estado_cuenta(p_tercero uuid)
returns table (fecha date, tipo text, documento text, detalle text, moneda text, cargo numeric, abono numeric, saldo numeric)
language sql stable security definer set search_path = public as $$
  with mov as (
    select f.fecha, 'factura' tipo, f.numero documento,
           case when f.inicial then 'Saldo inicial por cobrar' else coalesce(f.sacos || ' sacos · ', '') || f.kg || ' kg' end detalle,
           f.moneda, f.total cargo, 0::numeric abono, f.registrado_en orden
      from public.erp_facturas f where f.tercero_id = p_tercero and f.estado = 'emitida'
    union all
    select n.fecha, 'nota_credito', 'NC-' || n.numero, n.motivo, n.moneda, 0, n.monto, n.decidido_en
      from public.erp_notas_credito n where n.tercero_id = p_tercero and n.estado = 'aprobada'
    union all
    select k.fecha, k.tipo, 'C-' || k.numero, k.medio || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, 0, k.importe, k.confirmado_en
      from public.erp_cobros k where k.tercero_id = p_tercero and k.estado = 'confirmado'
  )
  select fecha, tipo, documento, detalle, moneda, cargo, abono,
         sum(cargo - abono) over (partition by moneda order by fecha, orden rows unbounded preceding)
    from mov where public.erp_ve_ventas()
   order by moneda, fecha, orden
$$;

-- Bandeja «Por aprobar»: suma el saldo inicial por cobrar.
create or replace function public.erp_pendientes_ventas()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric, registrado_por text,
               registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'venta', v.id, v.numero, t.nombre,
           'Exportación · ' || v.documento || coalesce(' ' || v.referencia, '') || ' · ' || v.incoterm || ' · ' || coalesce(v.toneladas || ' t', '')
             || ' a ' || v.precio_t || '/t', v.moneda, round(coalesce(v.toneladas, 0) * v.precio_t, 2), u.nombre, v.registrado_en,
           'Gerente General', public.erp_es_gg()
      from public.erp_ventas v join public.terceros t on t.id = v.tercero_id left join public.usuarios u on u.id = v.registrado_por
     where v.estado = 'registrada'
    union all
    select 'cobro', k.id, k.numero, t.nombre,
           initcap(k.tipo) || ' · ' || k.medio || case when k.medio = 'cheque' then ' (cobrar el ' || to_char(k.cheque_fecha, 'DD/MM') || ')' else '' end
             || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, k.importe, u.nombre, k.registrado_en,
           case when public.erp_cargo_de(k.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           public.erp_confirma_cobro(k.registrado_por)
      from public.erp_cobros k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado in ('registrado', 'en_cartera')
    union all
    select 'nota_credito', n.id, n.numero, t.nombre, 'Nota de crédito · factura ' || f.numero || ' · ' || n.motivo, n.moneda, n.monto,
           u.nombre, n.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
      left join public.usuarios u on u.id = n.registrado_por
     where n.estado = 'propuesta'
    union all
    select 'cxc_inicial', s.id, s.numero, t.nombre,
           'Saldo inicial por cobrar · documento ' || s.documento || ' del ' || to_char(s.fecha, 'DD/MM/YYYY') || ' · vence el '
             || to_char(s.vence, 'DD/MM/YYYY') || coalesce(' · ' || s.nota, ''),
           s.moneda, s.monto, u.nombre, s.registrado_en,
           case when public.erp_cargo_de(s.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           s.registrado_por is distinct from auth.uid() and public.erp_confirma_cobro(s.registrado_por)
      from public.erp_cxc_iniciales s join public.terceros t on t.id = s.tercero_id left join public.usuarios u on u.id = s.registrado_por
     where s.estado = 'registrado'
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

-- 3. Seguridad: lectura con acceso a ventas; nadie escribe directo en la tabla. ------------------------------------------
alter table public.erp_cxc_iniciales enable row level security;
revoke all on public.erp_cxc_iniciales from anon;
revoke insert, update, delete, truncate on public.erp_cxc_iniciales from authenticated;
create policy erp_cxc_iniciales_leer on public.erp_cxc_iniciales for select to authenticated using (public.erp_ve_ventas());

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace
              and p.proname in ('erp_registra', 'erp_cxc_inicial_registrar', 'erp_cxc_inicial_decidir', 'erp_cxc_iniciales_lista',
                                'erp__vence', 'erp_facturas_lista', 'erp_estado_cuenta', 'erp_pendientes_ventas') loop
    execute format('revoke all on function %s from public, anon', r.f);
    if r.proname like 'erp\_\_%' then
      execute format('revoke all on function %s from authenticated', r.f);
    else
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;
