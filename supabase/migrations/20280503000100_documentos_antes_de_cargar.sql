-- Pedido al aceptar la proforma: el contrato firmado y el anticipo dejan de frenar el PEDIDO y pasan a exigirse ANTES DE CARGAR.
--  · La proforma aceptada genera su pedido aunque falten documentos; el pedido queda marcado con lo que falta.
--  · Se produce y se programan camiones. Al empezar la carga (inspección aprobada) la base exige lo que falte.
--  · Solo el Gerente General autoriza un camión sin ellos, con motivo (misma tabla que crédito y báscula).
-- Alcance: tramo 1, cliente fuera de Bolivia y pedidos creados desde «control_carga_desde». Los anteriores siguen igual:
-- no se cambia ningún pedido, camión ni documento existente.
-- generar_pedido_cotizacion no cambia: ya solo bloquea si «modo» es bloqueo, y desde aquí «modo» siempre es aviso.

-- 1. Interruptor -------------------------------------------------------------------------------------------------------
-- «exigir_contrato_anticipo» conserva su nombre y su función (fijar_exigir_contrato_anticipo); ahora rige la carga.
insert into public.configuracion (clave, valor) values ('control_carga_desde', '"2026-12-22T16:10:00Z"') on conflict (clave) do nothing;
update public.configuracion set valor = 'true', actualizado_en = now() where clave = 'exigir_contrato_anticipo';

-- 2. Qué falta ---------------------------------------------------------------------------------------------------------
-- Cálculo sin permisos (interno): también lo usa el control de la carga, que corre con el usuario de almacén, a quien
-- precio_neto_linea() no le responde. Por eso el neto se calcula aquí. Los importes nunca salen de las funciones públicas.
create function public.cotizacion__requisitos(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_exige_anticipo boolean;
  v_anticipo boolean;
  v_exporta boolean;
  v_pct numeric;
  v_total numeric;
  v_requerido numeric;
  v_recibido numeric;
  v_sin_monto integer;
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null then return null; end if;
  -- Vale el documento subido en la proforma o en cualquiera de sus pedidos.
  v_contrato := exists (select 1 from public.contratos where cotizacion_id = p_id and estado = 'firmado')
             or exists (select 1 from public.documentos_comerciales d where d.anulado_en is null and d.tipo = 'contrato'
                           and (d.cotizacion_id = p_id or d.pedido_id in (select id from public.pedidos where cotizacion_id = p_id)));
  v_exporta := exists (select 1 from public.clientes where id = c.cliente_id and coalesce(pais, 'BO') <> 'BO');
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  v_pct := case when c.terminos_pago = 'anticipado' then 100 when c.terminos_pago = 'anticipo_y_saldo' then c.anticipo_pct end;
  select sum(round(l.precio_base - coalesce(x.monto, 0) - l.precio_base * coalesce(x.pct, 0) / 100, 2) * l.toneladas) into v_total
    from public.cotizacion_lineas l
    left join lateral (select sum(valor) filter (where tipo = 'monto_t') monto, sum(valor) filter (where tipo = 'pct') pct
                         from public.cotizacion_descuentos where linea_id = l.id) x on true
   where l.cotizacion_id = p_id;
  v_requerido := case when v_exige_anticipo and v_pct is not null and v_total is not null then round(v_total * v_pct / 100, 2) end;
  select coalesce(sum(d.anticipo_monto), 0), count(*) filter (where d.anticipo_monto is null) into v_recibido, v_sin_monto
    from public.documentos_comerciales d where d.anulado_en is null and d.tipo = 'anticipo'
     and (d.cotizacion_id = p_id or d.pedido_id in (select id from public.pedidos where cotizacion_id = p_id));
  v_anticipo := v_recibido > 0 and (v_requerido is null or v_recibido >= v_requerido - 0.01);
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object('hay_contrato', v_contrato, 'anticipo_exigido', v_exige_anticipo, 'anticipo_pct', v_pct,
    'hay_anticipo', v_anticipo, 'anticipo_requerido', v_requerido, 'anticipo_recibido', v_recibido, 'anticipo_sin_monto', v_sin_monto,
    'moneda', c.moneda, 'exportacion', v_exporta, 'modo', 'aviso', 'pendientes', to_jsonb(v_pendientes));
end $$;

create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not exists (select 1 from public.cotizaciones where id = p_id and public.puede_ver_precio(cliente_id)) then return null; end if;
  return public.cotizacion__requisitos(p_id);
end $$;

-- Lo que le falta a un pedido para cargarse; vacío si no falta nada o si el control no lo alcanza.
create function public.pedido__faltan_carga(p_pedido uuid) returns text[]
language plpgsql stable security definer set search_path = public as $$
declare
  p public.pedidos;
  v_faltan text[] := '{}';
begin
  if not coalesce((select valor = 'true'::jsonb from public.configuracion where clave = 'exigir_contrato_anticipo'), false) then return v_faltan; end if;
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null or p.creado_en < coalesce((select (valor #>> '{}')::timestamptz from public.configuracion where clave = 'control_carga_desde'), 'infinity')
     or not exists (select 1 from public.clientes where id = p.cliente_id and coalesce(pais, 'BO') <> 'BO') then
    return v_faltan;
  end if;
  if p.cotizacion_id is not null then
    return array(select jsonb_array_elements_text(public.cotizacion__requisitos(p.cotizacion_id) -> 'pendientes'));
  end if;
  -- Pedido cargado a mano: valen los documentos subidos en el pedido y las condiciones de pago anotadas en él.
  if not exists (select 1 from public.documentos_comerciales where pedido_id = p.id and anulado_en is null and tipo = 'contrato') then
    v_faltan := array_append(v_faltan, 'contrato');
  end if;
  if exists (select 1 from public.condiciones_pedido where pedido_id = p.id and terminos_pago in ('anticipado', 'anticipo_y_saldo'))
     and not exists (select 1 from public.documentos_comerciales where pedido_id = p.id and anulado_en is null and tipo = 'anticipo') then
    v_faltan := array_append(v_faltan, 'anticipo');
  end if;
  return v_faltan;
end $$;

-- Estado de un camión: qué falta y si el Gerente General ya lo autorizó.
create function public.carga__documentos(p_asignacion uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('documentos_faltan', to_jsonb(f.faltan), 'documentos_requiere', cardinality(f.faltan) > 0,
           'documentos_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'documentos'))
    from (select case when coalesce(a.tramo, 1) = 1 and e.pedido_id is not null then public.pedido__faltan_carga(e.pedido_id) else '{}'::text[] end faltan
            from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.programa_envios e on e.id = m.envio_id
           where a.id = p_asignacion) f
$$;

-- Para las pantallas (sin importes): lo que falta por pedido y el estado de un camión.
create function public.pedidos_faltan_carga(p_pedidos uuid[]) returns table (pedido_id uuid, faltan text[])
language sql stable security definer set search_path = public as $$
  select x.id, x.faltan
    from (select p.id, public.pedido__faltan_carga(p.id) faltan from public.pedidos p
           where public.es_personal() and p.id = any (coalesce(p_pedidos, '{}'::uuid[])) and p.estado <> 'cancelado') x
   where cardinality(x.faltan) > 0
$$;

create function public.camion_documentos_carga(p_asignacion uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select public.carga__documentos(p_asignacion) where public.es_personal()
$$;

-- 3. Control antes de cargar ---------------------------------------------------------------------------------------------
create function public.carga__exigir_documentos(p_asignacion uuid) returns void
language plpgsql stable security definer set search_path = public as $$
declare j jsonb := public.carga__documentos(p_asignacion);
begin
  if (j ->> 'documentos_requiere')::boolean and not (j ->> 'documentos_autorizado')::boolean then
    raise exception 'No se puede cargar: falta %. Comercial lo completa en el pedido, o el Gerente General autoriza este camión en «Autorización de salida».',
      case when j -> 'documentos_faltan' ? 'contrato' and j -> 'documentos_faltan' ? 'anticipo' then 'el contrato firmado y el anticipo'
           when j -> 'documentos_faltan' ? 'contrato' then 'el contrato firmado' else 'el anticipo' end;
  end if;
end $$;

-- Se revisa una sola vez, al empezar la carga: inspección aprobada, cierre directo o salida de un camión liberado.
create function public.trg_carga_exige_documentos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(new.tramo, 1) = 1 and old.inicio_carga is null and old.etapa = 'programado' and new.etapa <> 'cancelado'
     and (new.inicio_carga is not null or new.fin_carga is not null or new.etapa <> 'programado') then
    perform public.carga__exigir_documentos(new.id);
  end if;
  return new;
end $$;
create trigger asignaciones_carga_documentos before update of inicio_carga, fin_carga, etapa on public.asignaciones
  for each row execute function public.trg_carga_exige_documentos();

-- Un camión liberado puede recibir lotes sin inspección: también pasa por el control.
create function public.trg_lote_exige_documentos() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from public.asignaciones where id = new.asignacion_id and coalesce(tramo, 1) = 1 and inicio_carga is null and etapa = 'programado') then
    perform public.carga__exigir_documentos(new.asignacion_id);
  end if;
  return new;
end $$;
create trigger cargas_lote_documentos before insert on public.cargas_lote
  for each row execute function public.trg_lote_exige_documentos();

-- 4. Autorización del Gerente General ------------------------------------------------------------------------------------
alter table public.erp_despacho_autorizaciones drop constraint erp_despacho_autorizaciones_tipo_check;
alter table public.erp_despacho_autorizaciones add constraint erp_despacho_autorizaciones_tipo_check check (tipo in ('credito', 'peso', 'documentos'));

create or replace function public.erp_despacho_autorizar(p_asignacion uuid, p_tipo text, p_accion text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_tipo = 'credito' and not public.erp_es_gg() then
    raise exception 'El despacho con deuda vencida o sobre el límite lo autoriza el Gerente General.';
  end if;
  if p_tipo = 'documentos' and not public.erp_es_gg() then
    raise exception 'La carga sin contrato firmado o sin anticipo la autoriza el Gerente General.';
  end if;
  if p_tipo = 'peso' and not public.erp_autoriza_peso() then
    raise exception 'La salida con diferencia de báscula la autoriza el gerente.';
  end if;
  if p_tipo not in ('credito', 'peso', 'documentos') then raise exception 'Tipo de autorización desconocido.'; end if;
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  if not exists (select 1 from public.asignaciones where id = p_asignacion) then raise exception 'El camión no existe.'; end if;
  insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, accion, motivo, autorizado_por)
  values (p_asignacion, p_tipo, case when p_tipo = 'peso' then coalesce(nullif(p_accion, ''), 'otro') end, btrim(p_motivo), auth.uid());
end $$;

-- La lista agrega el estado de los documentos y también muestra, antes de cargar, al camión que espera autorización.
create or replace function public.erp_despachos_control(p_dias integer default 7)
returns table (asignacion_id uuid, placa text, mision text, cliente text, etapa text, fecha timestamptz, control jsonb,
               autorizaciones text)
language sql stable security definer set search_path = public as $$
  select a.id, ve.placa, m.codigo, t.nombre, a.etapa::text, coalesce(a.fin_carga, a.inicio_carga, a.creado_en),
         public.erp__control(a.id) || dc.j,
         (select string_agg(d.tipo || ': ' || d.motivo || ' (' || coalesce(u.nombre, '?') || ')', ' · ' order by d.autorizado_en)
            from public.erp_despacho_autorizaciones d left join public.usuarios u on u.id = d.autorizado_por where d.asignacion_id = a.id)
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
    cross join lateral (select public.carga__documentos(a.id) j) dc
   where (public.erp_acceso() or public.erp_autoriza_peso() or public.tiene_perfil('logistica') or public.tiene_perfil('almacen'))
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
     and (a.etapa = 'programado' or coalesce(a.fin_carga, a.creado_en) >= now() - make_interval(days => greatest(coalesce(p_dias, 7), 1)))
     and (exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
          or (a.etapa = 'programado' and (dc.j ->> 'documentos_requiere')::boolean))
   order by a.etapa <> 'programado', 6 desc
$$;

-- 5. Documento subido en la ficha del pedido: queda también en su proforma, para poder anotarle el monto del anticipo. ----
create function public.trg_documento_a_proforma() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.cotizacion_id is null and new.pedido_id is not null then
    new.cotizacion_id := (select cotizacion_id from public.pedidos where id = new.pedido_id);
  end if;
  return new;
end $$;
create trigger documentos_comerciales_proforma before insert on public.documentos_comerciales
  for each row execute function public.trg_documento_a_proforma();

-- 6. Permisos --------------------------------------------------------------------------------------------------------------
revoke all on function public.cotizacion__requisitos(uuid), public.pedido__faltan_carga(uuid), public.carga__documentos(uuid), public.carga__exigir_documentos(uuid),
  public.trg_carga_exige_documentos(), public.trg_lote_exige_documentos(), public.trg_documento_a_proforma() from public, anon, authenticated;
revoke all on function public.pedidos_faltan_carga(uuid[]), public.camion_documentos_carga(uuid) from public, anon;
grant execute on function public.pedidos_faltan_carga(uuid[]), public.camion_documentos_carga(uuid) to authenticated;
comment on function public.pedidos_faltan_carga(uuid[]) is 'Pedidos de exportación que todavía no se pueden cargar y qué les falta (contrato, anticipo). Sin importes.';
comment on function public.camion_documentos_carga(uuid) is 'Qué documentos le faltan a un camión para cargarse y si el Gerente General lo autorizó. Sin importes.';
