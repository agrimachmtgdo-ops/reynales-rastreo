-- Flujo comercial · controles de la cotización (mejoras A a D, diseño «Cotización - v2 avisos, piso y fechas»)
--  A. Bajo el piso también cuando emite el administrador o gerencia: pide motivo y queda registrado (quién, cuándo, por qué).
--     Las proformas ya emitidas bajo el piso sin registro (138/26) quedan anotadas como «registro posterior».
--  B. Fechas: no se emite si el despacho empieza (o termina) antes del día de emisión; la validez no pasa el fin del
--     despacho; la aprobación guarda la fecha real en que aprobó el cliente (entre la emisión y la validez).
--  C. Requisitos para generar el pedido: contrato firmado (documento tipo «contrato», venga de una subida o de la firma
--     electrónica) y comprobante de anticipo (tipo nuevo «anticipo») cuando los términos llevan anticipo. Un interruptor
--     (configuración «exigir_contrato_anticipo») decide si solo avisa o bloquea. Al generar el pedido queda un evento.
--  D. (Solo pantallas: tolerancia 0 %, sin comercial, sin ficha técnica.)
-- Reversible: supabase/revertir/20270226000100_cotizaciones_controles.sql

-- ---------------------------------------------------------------------------
-- Columnas nuevas
-- ---------------------------------------------------------------------------
alter table public.cotizaciones
  add column autorizacion_origen text check (autorizacion_origen in ('emision', 'registro_posterior')),
  add column aprobada_registrada_en timestamptz;
comment on column public.cotizaciones.autorizacion_origen is
  'Cómo se autorizó el precio bajo el piso: null = gerencia la revisó; emision = la emitió el administrador o gerencia con motivo; registro_posterior = anotada después.';
comment on column public.cotizaciones.aprobada_en is 'Fecha y hora reales en que aprobó el cliente (la que se anota al registrar).';
comment on column public.cotizaciones.aprobada_registrada_en is 'Cuándo se registró la aprobación en el sistema.';

update public.cotizaciones set aprobada_registrada_en = aprobada_en where aprobada_en is not null;

-- A · Proformas ya emitidas bajo el piso sin registro: quedan anotadas a nombre de quien las emitió.
update public.cotizaciones c
   set autorizada_en = c.emitida_en, autorizada_por = c.emitida_por, autorizacion_origen = 'registro_posterior',
       nota_autorizacion = 'Registro posterior: se emitió bajo el piso antes de que el sistema lo anotara.'
 where c.emitida_en is not null and c.autorizada_en is null and c.moneda = 'USD' and c.precio_piso is not null
   and round(c.precio_base
             - coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'monto_t'), 0)
             - c.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'pct'), 0) / 100, 2)
       < c.precio_piso;

-- C · Tipo de documento «anticipo» (comprobante del pago anticipado).
alter table public.documentos_comerciales drop constraint documentos_comerciales_tipo_check;
alter table public.documentos_comerciales add constraint documentos_comerciales_tipo_check
  check (tipo in ('proforma', 'contrato', 'orden_compra', 'aceptacion', 'anticipo', 'otro'));

-- C · Interruptor: false = solo avisa; true = bloquea «Generar pedido».
insert into public.configuracion (clave, valor) values ('exigir_contrato_anticipo', 'false') on conflict (clave) do nothing;

-- C · Eventos de la cotización (por ahora «pedido_generado»; la firma electrónica podrá sumar otros).
create table public.cotizacion_eventos (
  id             uuid primary key default gen_random_uuid(),
  cotizacion_id  uuid not null references public.cotizaciones (id) on delete cascade,
  pedido_id      uuid references public.pedidos (id) on delete set null,
  tipo           text not null check (length(tipo) between 3 and 40),
  con_pendientes boolean not null default false,
  detalle        jsonb not null default '{}'::jsonb,
  creado_en      timestamptz not null default now(),
  creado_por     uuid default auth.uid() references public.usuarios (id) on delete set null
);
comment on table public.cotizacion_eventos is 'Historial de hechos de la cotización. pedido_generado: detalle.pendientes = requisitos que faltaban.';
create index cotizacion_eventos_cotizacion on public.cotizacion_eventos (cotizacion_id, creado_en desc);
alter table public.cotizacion_eventos enable row level security;
create policy cotizacion_eventos_leer on public.cotizacion_eventos for select to authenticated
  using (exists (select 1 from public.cotizaciones c where c.id = cotizacion_id and public.puede_ver_precio(c.cliente_id)));
revoke all on public.cotizacion_eventos from anon;
revoke insert, update, delete on public.cotizacion_eventos from authenticated;

-- ---------------------------------------------------------------------------
-- B · Emisión: fechas coherentes y validez cortada al fin del despacho
-- ---------------------------------------------------------------------------
create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.despacho_desde is not null and c.despacho_desde < v_hoy then
    raise exception 'El despacho empieza el %, antes de la emisión (%). Cambie «Despacho desde» al % o después.',
      to_char(c.despacho_desde, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
  if c.despacho_hasta < v_hoy then
    raise exception 'El despacho termina el %, antes de la emisión (%). Corrija las fechas de despacho.',
      to_char(c.despacho_hasta, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    -- La oferta no vale más allá del último día de despacho.
    vence_el = least(public.sumar_dias_habiles(v_hoy, c.validez_dias), c.despacho_hasta),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador'),
    ficha_id = (select id from public.fichas_especificacion where producto_id = c.producto_id and vigente)
  where id = p_id;
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- A · Emitir: bajo el piso, el administrador o gerencia anotan el motivo; queda registrado
-- ---------------------------------------------------------------------------
drop function public.emitir_cotizacion(uuid);
create function public.emitir_cotizacion(p_id uuid, p_motivo text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_piso numeric;
  v_neto numeric;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  select precio_piso into v_piso from public.precio_vigente(c.producto_id, c.incoterm, (now() at time zone 'America/La_Paz')::date);
  v_neto := public.precio_neto_cotizacion(p_id);
  update public.cotizaciones set precio_piso = v_piso where id = p_id;
  if c.moneda = 'USD' and v_piso is not null and v_neto < v_piso then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
      return 'pendiente_aprobacion';
    end if;
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: el precio neto (USD %) queda USD % bajo el piso (USD %). Anote el motivo para emitir bajo el piso.',
        to_char(v_neto, 'FM999G990D00'), to_char(v_piso - v_neto, 'FM999G990D00'), to_char(v_piso, 'FM999G990D00');
    end if;
    if length(v_motivo) > 300 then raise exception 'El motivo admite hasta 300 caracteres.'; end if;
    perform public.fijar_emision_cotizacion(p_id);
    update public.cotizaciones set autorizada_en = now(), autorizada_por = auth.uid(), autorizacion_origen = 'emision',
           nota_autorizacion = v_motivo
     where id = p_id;
    return 'enviada';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

-- ---------------------------------------------------------------------------
-- B · Aprobar con la fecha real en que aprobó el cliente
-- ---------------------------------------------------------------------------
drop function public.aprobar_cotizacion(uuid, text, text);
create function public.aprobar_cotizacion(p_id uuid, p_tipo text, p_nota text, p_fecha timestamptz default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  -- Sin fecha (pantalla anterior): se toma el momento del registro, como antes.
  v_fecha timestamptz := coalesce(p_fecha, now());
  v_dia date := (coalesce(p_fecha, now()) at time zone 'America/La_Paz')::date;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'enviada' then raise exception 'Solo se aprueba una cotización enviada al cliente.'; end if;
  if v_fecha > now() + interval '10 minutes' then raise exception 'La fecha de aprobación no puede ser futura.'; end if;
  if v_dia < (c.emitida_en at time zone 'America/La_Paz')::date then
    raise exception 'La fecha de aprobación (%) es anterior a la emisión (%).',
      to_char(v_dia, 'DD/MM/YYYY'), to_char(c.emitida_en at time zone 'America/La_Paz', 'DD/MM/YYYY');
  end if;
  if v_dia > c.vence_el then
    raise exception 'El cliente aprobó el %, después de la validez (%). Cree una nueva versión con la fecha y el tipo de cambio de hoy.',
      to_char(v_dia, 'DD/MM/YYYY'), to_char(c.vence_el, 'DD/MM/YYYY');
  end if;
  if p_tipo = 'documento' then
    if not exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null
                     and tipo in ('aceptacion', 'proforma', 'contrato')) then
      raise exception 'Suba primero la constancia del cliente: proforma firmada, correo o captura de WhatsApp.';
    end if;
  elsif p_tipo = 'telefono' then
    if length(btrim(coalesce(p_nota, ''))) < 5 then
      raise exception 'Anote quién aprobó y por qué medio (por ejemplo: «Juana Quispe por teléfono»).';
    end if;
  else
    raise exception 'Indique la constancia de la aprobación.';
  end if;
  update public.cotizaciones set estado = 'aprobada', aprobada_en = v_fecha, aprobada_registrada_en = now(), aprobada_registro = auth.uid(),
         aprobacion_tipo = p_tipo, aprobacion_nota = nullif(btrim(coalesce(p_nota, '')), '')
   where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- C · Requisitos para generar el pedido (solo lectura; la usan la ficha, el pedido y WhatsApp)
-- ---------------------------------------------------------------------------
create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_anticipo boolean;
  v_exige_anticipo boolean;
  v_bloquea boolean := coalesce((public.config_comercial('exigir_contrato_anticipo') #>> '{}')::boolean, false);
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then return null; end if;
  v_contrato := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'contrato');
  v_anticipo := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'anticipo');
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object(
    'hay_contrato', v_contrato,
    'anticipo_exigido', v_exige_anticipo,
    'anticipo_pct', c.anticipo_pct,
    'hay_anticipo', v_anticipo,
    'modo', case when v_bloquea then 'bloqueo' else 'aviso' end,
    'pendientes', to_jsonb(v_pendientes));
end $$;

-- Solo el administrador cambia el interruptor.
create or replace function public.fijar_exigir_contrato_anticipo(p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia esta regla.';
  end if;
  update public.configuracion set valor = to_jsonb(coalesce(p_activo, false)), actualizado_en = now() where clave = 'exigir_contrato_anticipo';
end $$;

-- ---------------------------------------------------------------------------
-- C · Generar el pedido: revisa requisitos (aviso o bloqueo) y deja el evento
-- ---------------------------------------------------------------------------
create or replace function public.generar_pedido_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_producto text;
  v_req jsonb;
  v_pend jsonb;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  if c.pedido_id is not null then raise exception 'Esta cotización ya generó su pedido.'; end if;
  v_req := public.cotizacion_requisitos_pedido(p_id);
  v_pend := coalesce(v_req -> 'pendientes', '[]'::jsonb);
  if v_req ->> 'modo' = 'bloqueo' and jsonb_array_length(v_pend) > 0 then
    raise exception 'Falta %: suba % en Documentos antes de generar el pedido.',
      case when v_pend ? 'contrato' and v_pend ? 'anticipo' then 'el contrato firmado y el comprobante del anticipo'
           when v_pend ? 'contrato' then 'el contrato firmado' else 'el comprobante del anticipo' end,
      case when jsonb_array_length(v_pend) > 1 then 'ambos' else 'el documento' end;
  end if;
  select nombre into v_producto from public.productos where id = c.producto_id;
  v_pedido := public.guardar_pedido(null, jsonb_build_object(
    'cliente_id', c.cliente_id, 'orden_compra', 'Prof. ' || public.codigo_cotizacion(c.anio, c.numero),
    'producto', v_producto || coalesce(' · ' || c.presentacion, ''), 'toneladas', c.toneladas,
    'entrega_desde', c.despacho_desde, 'entrega_hasta', c.despacho_hasta, 'destino_id', c.lugar_id, 'incoterm', c.incoterm,
    'origen', 'cotizacion',
    'notas', 'Generado desde la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || case when c.version > 1 then ' v' || c.version else '' end || '.'));
  update public.pedidos set cotizacion_id = p_id where id = v_pedido;
  insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                         tolerancia_pct, nota, actualizado_por)
  values (v_pedido, public.precio_neto_cotizacion(p_id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
          c.seguro, c.tolerancia_pct, 'Precio neto de la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || '.', auth.uid());
  update public.documentos_comerciales set pedido_id = v_pedido where cotizacion_id = p_id;
  update public.cotizaciones set pedido_id = v_pedido where id = p_id;
  insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo, con_pendientes, detalle)
  values (p_id, v_pedido, 'pedido_generado', jsonb_array_length(v_pend) > 0,
          jsonb_build_object('pendientes', v_pend, 'modo', v_req ->> 'modo'));
  return v_pedido;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.emitir_cotizacion(uuid, text), public.aprobar_cotizacion(uuid, text, text, timestamptz),
  public.cotizacion_requisitos_pedido(uuid), public.fijar_exigir_contrato_anticipo(boolean) from public, anon;
grant execute on function public.emitir_cotizacion(uuid, text), public.aprobar_cotizacion(uuid, text, text, timestamptz),
  public.cotizacion_requisitos_pedido(uuid), public.fijar_exigir_contrato_anticipo(boolean) to authenticated;
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;
