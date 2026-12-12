-- E6 · Requisitos del pedido (revisión del módulo de cotización del 12-dic-2026).
--  * El interruptor de Configuración («Exigir contrato y anticipo», exigir_contrato_anticipo) bloquea solo los
--    pedidos de EXPORTACIÓN (cliente con país distinto de Bolivia). En los pedidos nacionales solo avisa.
--  * El comprobante del anticipo lleva monto y fecha de pago (anticipo_registrar). Cuenta como cumplido cuando la
--    suma de los anticipos registrados llega al anticipo pedido: anticipo_pct del total de la cotización
--    (100 % si los términos son «anticipado»). Un comprobante sin monto no alcanza.
-- generar_pedido_cotizacion no cambia: ya lee cotizacion_requisitos_pedido.
-- Reversión: supabase/revertir/20270819000100_requisitos_pedido.sql
set search_path = public, extensions;

alter table public.documentos_comerciales
  add column if not exists anticipo_monto numeric(14, 2),
  add column if not exists anticipo_fecha date;
alter table public.documentos_comerciales drop constraint if exists documentos_comerciales_anticipo_datos;
alter table public.documentos_comerciales add constraint documentos_comerciales_anticipo_datos check (
  (anticipo_monto is null and anticipo_fecha is null)
  or (tipo = 'anticipo' and anticipo_monto > 0 and anticipo_fecha is not null));
comment on column public.documentos_comerciales.anticipo_monto is 'E6: monto del anticipo (moneda de la cotización), solo en comprobantes de anticipo.';
comment on column public.documentos_comerciales.anticipo_fecha is 'E6: fecha en que se pagó el anticipo.';

-- Monto y fecha del comprobante de anticipo (quien edita pedidos y ve precios del cliente).
create or replace function public.anticipo_registrar(p_documento uuid, p_monto numeric, p_fecha date)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.documentos_comerciales;
  v_cliente uuid;
begin
  select * into d from public.documentos_comerciales where id = p_documento for update;
  if d.id is null or d.anulado_en is not null then raise exception 'El comprobante no existe o está anulado.'; end if;
  if d.tipo <> 'anticipo' or d.cotizacion_id is null then raise exception 'Solo un comprobante de anticipo de una cotización lleva monto.'; end if;
  select cliente_id into v_cliente from public.cotizaciones where id = d.cotizacion_id;
  if not (public.puede_editar_pedidos(v_cliente) and public.puede_ver_precio(v_cliente)) then
    raise exception 'Solo el administrador o el comercial del cliente registran el anticipo.' using errcode = '42501';
  end if;
  if p_monto is null or p_monto <= 0 then raise exception 'Anote el monto del anticipo.'; end if;
  if p_fecha is null then raise exception 'Anote la fecha de pago del anticipo.'; end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha de pago no puede ser futura.'; end if;
  update public.documentos_comerciales set anticipo_monto = round(p_monto, 2), anticipo_fecha = p_fecha where id = d.id;
end $$;
revoke all on function public.anticipo_registrar(uuid, numeric, date) from public, anon;
grant execute on function public.anticipo_registrar(uuid, numeric, date) to authenticated;

create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_anticipo boolean;
  v_exige_anticipo boolean;
  v_bloquea boolean := coalesce((public.config_comercial('exigir_contrato_anticipo') #>> '{}')::boolean, false);
  v_exporta boolean;
  v_pct numeric;
  v_total numeric;
  v_requerido numeric;
  v_recibido numeric;
  v_sin_monto integer;
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then return null; end if;
  v_contrato := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'contrato')
             or exists (select 1 from public.contratos where cotizacion_id = p_id and estado = 'firmado');
  -- E6 · Exportación: el cliente es de otro país.
  v_exporta := exists (select 1 from public.clientes where id = c.cliente_id and coalesce(pais, 'BO') <> 'BO');
  -- E6 · Anticipo pedido = % del total (100 % si es «anticipado»); recibido = suma de los comprobantes con monto.
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  v_pct := case when c.terminos_pago = 'anticipado' then 100 when c.terminos_pago = 'anticipo_y_saldo' then c.anticipo_pct end;
  select sum(public.precio_neto_linea(l.id) * l.toneladas) into v_total from public.cotizacion_lineas l where l.cotizacion_id = p_id;
  v_requerido := case when v_exige_anticipo and v_pct is not null and v_total is not null then round(v_total * v_pct / 100, 2) end;
  select coalesce(sum(anticipo_monto), 0), count(*) filter (where anticipo_monto is null) into v_recibido, v_sin_monto
    from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'anticipo';
  v_anticipo := v_recibido > 0 and (v_requerido is null or v_recibido >= v_requerido - 0.01);
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object(
    'hay_contrato', v_contrato,
    'anticipo_exigido', v_exige_anticipo,
    'anticipo_pct', v_pct,
    'hay_anticipo', v_anticipo,
    'anticipo_requerido', v_requerido,
    'anticipo_recibido', v_recibido,
    'anticipo_sin_monto', v_sin_monto,
    'moneda', c.moneda,
    'exportacion', v_exporta,
    'modo', case when v_bloquea and v_exporta then 'bloqueo' else 'aviso' end,
    'pendientes', to_jsonb(v_pendientes));
end $$;
