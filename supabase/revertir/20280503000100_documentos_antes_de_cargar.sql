-- Revierte 20280503000100_documentos_antes_de_cargar. Se detiene si ya hay camiones autorizados sin documentos: primero hay que copiarlos.
-- El interruptor queda APAGADO, como estaba el día de la migración: encenderlo volvería a bloquear la generación del pedido.
do $$
begin
  if exists (select 1 from public.erp_despacho_autorizaciones where tipo = 'documentos') then
    raise exception 'Ya hay autorizaciones de carga sin documentos: cópielas y bórrelas antes de revertir.';
  end if;
end $$;
drop trigger asignaciones_carga_documentos on public.asignaciones;
drop trigger cargas_lote_documentos on public.cargas_lote;
drop trigger documentos_comerciales_proforma on public.documentos_comerciales;
drop function public.trg_carga_exige_documentos(), public.trg_lote_exige_documentos(), public.trg_documento_a_proforma();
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
create or replace function public.erp_despacho_autorizar(p_asignacion uuid, p_tipo text, p_accion text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_tipo = 'credito' and not public.erp_es_gg() then
    raise exception 'El despacho con deuda vencida o sobre el límite lo autoriza el Gerente General.';
  end if;
  if p_tipo = 'peso' and not public.erp_autoriza_peso() then
    raise exception 'La salida con diferencia de báscula la autoriza el gerente.';
  end if;
  if p_tipo not in ('credito', 'peso') then raise exception 'Tipo de autorización desconocido.'; end if;
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  if not exists (select 1 from public.asignaciones where id = p_asignacion) then raise exception 'El camión no existe.'; end if;
  insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, accion, motivo, autorizado_por)
  values (p_asignacion, p_tipo, case when p_tipo = 'peso' then coalesce(nullif(p_accion, ''), 'otro') end, btrim(p_motivo), auth.uid());
end $$;
create or replace function public.erp_despachos_control(p_dias integer default 7)
returns table (asignacion_id uuid, placa text, mision text, cliente text, etapa text, fecha timestamptz, control jsonb,
               autorizaciones text)
language sql stable security definer set search_path = public as $$
  select a.id, ve.placa, m.codigo, t.nombre, a.etapa::text, coalesce(a.fin_carga, a.inicio_carga, a.creado_en),
         public.erp__control(a.id),
         (select string_agg(d.tipo || ': ' || d.motivo || ' (' || coalesce(u.nombre, '?') || ')', ' · ' order by d.autorizado_en)
            from public.erp_despacho_autorizaciones d left join public.usuarios u on u.id = d.autorizado_por where d.asignacion_id = a.id)
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
   where (public.erp_acceso() or public.erp_autoriza_peso() or public.tiene_perfil('logistica') or public.tiene_perfil('almacen'))
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
     and (a.etapa = 'programado' or coalesce(a.fin_carga, a.creado_en) >= now() - make_interval(days => greatest(coalesce(p_dias, 7), 1)))
     and exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
   order by a.etapa <> 'programado', 6 desc
$$;
drop function public.camion_documentos_carga(uuid), public.pedidos_faltan_carga(uuid[]), public.carga__exigir_documentos(uuid), public.carga__documentos(uuid),
  public.pedido__faltan_carga(uuid), public.cotizacion__requisitos(uuid);
alter table public.erp_despacho_autorizaciones drop constraint erp_despacho_autorizaciones_tipo_check;
alter table public.erp_despacho_autorizaciones add constraint erp_despacho_autorizaciones_tipo_check check (tipo in ('credito', 'peso'));
delete from public.configuracion where clave = 'control_carga_desde';
update public.configuracion set valor = 'false', actualizado_en = now() where clave = 'exigir_contrato_anticipo';
