-- Fase 1 de la auditoría de proformas (aprobada por gerencia el 17-dic-2026).
-- 1. Si no hay precio en el lugar exacto, se usa el precio habitual del Incoterm (piso y lista).
-- 2. Una línea sin precio piso no se emite sola: la proforma pasa a gerencia.
-- 3. En exportación (cliente fuera de Bolivia) la emisión pasa siempre por gerencia
--    y el contrato nunca se firma de forma automática.
-- 4. En exportación, la aprobación telefónica exige la captura del mensaje subida en Documentos.

create or replace function public.cotizacion_es_exportacion(p_cotizacion uuid)
returns boolean
language sql stable security definer
set search_path to 'public'
as $$
  select exists (select 1 from public.cotizaciones c join public.clientes k on k.id = c.cliente_id
                  where c.id = p_cotizacion and coalesce(k.pais, 'BO') <> 'BO');
$$;

create or replace function public.emitir_cotizacion(p_id uuid, p_motivo text default null::text)
returns text
language plpgsql security definer
set search_path to 'public'
as $function$
declare
  c public.cotizaciones;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_tc numeric;
  v_bajo text := '';
  v_sin_piso text;
  v_export boolean;
  v_gerencia boolean := public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia');
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  -- El mismo tipo de cambio que fijar_emision_cotizacion congela en la cotización.
  v_tc := (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1);
  if c.moneda = 'BOB' and (v_tc is null or v_tc <= 0) then
    raise exception 'SIN_TC: La cotización está en bolivianos y no hay tipo de cambio cargado: sin él no se puede comparar con el piso (en USD). Pida al administrador que cargue el tipo de cambio del día en «Tipo de cambio» y vuelva a intentar.';
  end if;
  -- Fase 1: piso del lugar exacto; si no hay, el habitual del Incoterm.
  update public.cotizacion_lineas l
     set precio_piso = coalesce(
           (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id, v_hoy) limit 1),
           (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, v_hoy) limit 1))
   where l.cotizacion_id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  for r in select p.nombre, x.neto, x.piso,
                  case when c.moneda = 'USD' then x.neto else round(x.neto / v_tc, 2) end as neto_usd
             from public.cotizacion_lineas l
             join public.productos p on p.id = l.producto_id
             cross join lateral (select public.precio_neto_linea(l.id) as neto, l.precio_piso as piso) x
            where l.cotizacion_id = p_id and x.piso is not null
              and case when c.moneda = 'USD' then x.neto else round(x.neto / v_tc, 2) end < x.piso
            order by l.orden loop
    v_bajo := v_bajo || case when v_bajo = '' then '' else '; ' end || r.nombre || ' '
              || case when c.moneda = 'USD'
                   then 'USD ' || to_char(r.neto, 'FM999G990D00') || ' (piso USD ' || to_char(r.piso, 'FM999G990D00') || ')'
                   else 'Bs ' || to_char(r.neto, 'FM999G990D00') || ' (USD ' || to_char(r.neto_usd, 'FM999G990D00') || '), piso Bs '
                        || to_char(round(r.piso * v_tc, 2), 'FM999G990D00') || ' (USD ' || to_char(r.piso, 'FM999G990D00') || ')'
                 end;
  end loop;
  select string_agg(p.nombre, ', ' order by l.orden) into v_sin_piso
    from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
   where l.cotizacion_id = p_id and l.precio_piso is null;
  v_export := public.cotizacion_es_exportacion(p_id);

  if not v_gerencia and (v_bajo <> '' or v_sin_piso is not null or v_export) then
    -- En Bs se guarda ya el tipo de cambio: con él la ficha y la lista muestran el detalle del piso a quien aprueba.
    update public.cotizaciones
       set estado = 'pendiente_aprobacion',
           tipo_cambio = case when c.moneda = 'BOB' then v_tc else tipo_cambio end
     where id = p_id;
    return 'pendiente_aprobacion';
  end if;
  if v_bajo <> '' then
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: bajo el piso: %. Anote el motivo para emitir bajo el piso.', v_bajo;
    end if;
  end if;
  if v_motivo is not null and length(v_motivo) > 300 then raise exception 'El motivo admite hasta 300 caracteres.'; end if;
  perform public.fijar_emision_cotizacion(p_id);
  -- Gerencia emite ella misma lo que pedía su autorización: queda registrado.
  if v_bajo <> '' or v_sin_piso is not null or v_export then
    update public.cotizaciones set autorizada_en = now(), autorizada_por = auth.uid(), autorizacion_origen = 'emision',
           nota_autorizacion = v_motivo
     where id = p_id;
  end if;
  return 'enviada';
end $function$;

create or replace function public.autorizar_cotizacion(p_id uuid, p_autorizar boolean, p_nota text)
returns void
language plpgsql security definer
set search_path to 'public'
as $function$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo gerencia o el administrador autorizan esta proforma.';
  end if;
  if c.estado <> 'pendiente_aprobacion' then raise exception 'La cotización no espera autorización.'; end if;
  if not p_autorizar and length(btrim(coalesce(p_nota, ''))) < 3 then raise exception 'Anote por qué se devuelve.'; end if;
  update public.cotizaciones set autorizada_en = case when p_autorizar then now() end, autorizada_por = case when p_autorizar then auth.uid() end,
         nota_autorizacion = nullif(btrim(coalesce(p_nota, '')), ''), estado = case when p_autorizar then estado else 'borrador' end
   where id = p_id;
  if p_autorizar then perform public.fijar_emision_cotizacion(p_id); end if;
end $function$;

create or replace function public.contrato_a_precio_lista(p_cotizacion uuid)
returns boolean
language sql stable security definer
set search_path to 'public'
as $function$
  select exists (select 1 from public.cotizacion_lineas where cotizacion_id = p_cotizacion)
     and not exists (
       select 1
         from public.cotizacion_lineas l
         join public.cotizaciones c on c.id = l.cotizacion_id
         cross join lateral (select coalesce((c.emitida_en at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date) as dia) f
         cross join lateral (
           select coalesce(
             (select pr.precio_lista from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id, f.dia) pr limit 1),
             (select pr.precio_lista from public.precio_vigente(l.producto_id, c.incoterm, f.dia) pr limit 1)) as precio_lista
         ) lista
        where l.cotizacion_id = p_cotizacion
          and (lista.precio_lista is null
               or round(l.precio_base
                        - coalesce((select sum(valor) from public.cotizacion_descuentos d where d.linea_id = l.id and d.tipo = 'monto_t'), 0)
                        - l.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos d where d.linea_id = l.id and d.tipo = 'pct'), 0) / 100, 2)
                  < lista.precio_lista))
$function$;

create or replace function public.emitir_contrato(p_cotizacion uuid, p_contenido jsonb)
returns jsonb
language plpgsql security definer
set search_path to 'public', 'extensions'
as $function$
declare
  c      public.cotizaciones;
  cli    public.clientes;
  r      public.contrato_reglas;
  v      public.contratos;
  v_tit  public.firmantes_empresa;
  v_cod  text;
  v_auto boolean := false;
  v_falta text[];
  v_resp uuid;
  v_dif  text[];
  v_vigente boolean;
begin
  select * into c from public.cotizaciones where id = p_cotizacion for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente generan el contrato.' using errcode = '42501';
  end if;
  select * into v from public.contratos where cotizacion_id = p_cotizacion and anulado_en is null;
  if v.id is not null then
    return jsonb_build_object('id', v.id, 'codigo', v.codigo, 'huella', v.huella, 'nuevo', false, 'estado', v.estado);
  end if;
  if c.estado <> 'aprobada' then raise exception 'El contrato se genera cuando el cliente aprueba la proforma.'; end if;
  if c.numero is null or c.anio is null then raise exception 'La proforma no tiene número.'; end if;
  if p_contenido is null or jsonb_typeof(p_contenido) <> 'object' or jsonb_typeof(p_contenido -> 'clausulas') <> 'array'
     or jsonb_array_length(p_contenido -> 'clausulas') = 0 then
    raise exception 'El contrato llegó vacío. Vuelva a intentarlo.';
  end if;
  -- E12: el contenido debe coincidir con la cotización antes de congelarlo.
  v_dif := public.contrato_diferencias_cotizacion(p_cotizacion, p_contenido);
  if array_length(v_dif, 1) > 0 then
    raise exception 'El contrato no coincide con la cotización (%). Recargue la página y vuelva a generarlo.', array_to_string(v_dif, ', ');
  end if;

  -- E5 · Con datos del cliente incompletos no se genera: el mensaje dice qué falta.
  v_falta := public.cliente_faltantes_contrato(c.cliente_id);
  if coalesce(array_length(v_falta, 1), 0) > 0 then
    raise exception 'No se puede generar el contrato: a % le falta %. Complételo en Catálogos → Clientes.',
      (select razon_social from public.clientes where id = c.cliente_id), array_to_string(v_falta, ', ');
  end if;
  v_falta := null;

  loop
    v_cod := upper(substr(translate(encode(gen_random_bytes(12), 'base64'), '+/=lIO0', ''), 1, 10));
    exit when v_cod ~ '^[0-9A-Z]{10}$' and not exists (select 1 from public.contratos where codigo = v_cod);
  end loop;

  insert into public.contratos (cotizacion_id, numero, contenido, huella, codigo, generado_por)
  values (p_cotizacion, lpad(c.numero::text, 3, '0') || '/' || lpad((c.anio % 100)::text, 2, '0'), p_contenido,
          encode(digest(convert_to(p_contenido::text, 'UTF8'), 'sha256'), 'hex'), v_cod, auth.uid())
  returning * into v;
  perform public.contrato_evento(v.id, 'generado', jsonb_build_object('proforma', v.numero, 'version', c.version));
  -- E1 · ¿La plantilla usada está vigente? La decide la base, no el panel.
  v_vigente := exists (select 1 from public.plantillas_contrato pc
                        where pc.version = case when (p_contenido ->> 'plantilla') ~ '^[0-9]{1,9}$' then (p_contenido ->> 'plantilla')::integer end
                          and pc.estado = 'vigente');
  update public.contratos set plantilla_vigente = v_vigente where id = v.id;

  -- Firma automática de Reynales. Fase 1: nunca en exportación (la firma gerencia).
  select * into r from public.contrato_reglas;
  select * into v_tit from public.firmantes_empresa where rol = 'titular' and activo and tiene_firma;
  if coalesce(r.firma_automatica, false) and v_vigente and v_tit.id is not null
     and not public.cotizacion_es_exportacion(p_cotizacion)
     and public.contrato_a_precio_lista(p_cotizacion) then
    perform public.contrato_firmar_reynales(v.id, v_tit.id, 'automatica');
    v_auto := true;
  end if;

  -- Datos del cliente que faltan: una tarea para el comercial (o para quien generó).
  select * into cli from public.clientes where id = c.cliente_id;
  v_falta := array_remove(array[
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is null then 'dirección' end,
    case when nullif(btrim(coalesce(cli.nit_ruc, '')), '') is null then 'NIT/RUC' end], null);
  if array_length(v_falta, 1) > 0 then
    select u.id into v_resp from public.usuarios u where u.id = cli.comercial_id and u.activo;
    v_resp := coalesce(v_resp, auth.uid());
    if v_resp is not null and not exists (
         select 1 from public.tareas_comerciales t
          where t.cliente_id = c.cliente_id and t.estado = 'pendiente' and t.titulo like 'Completar datos del cliente%') then
      insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, origen, creado_por)
      values ('Completar datos del cliente para el contrato',
              'Falta ' || array_to_string(v_falta, ' y ') || ' de ' || coalesce(cli.razon_social, 'el cliente')
                || ' en Catálogos → Clientes. El contrato ' || v.numero || ' salió sin ese dato.',
              now() + interval '1 day', v_resp, c.cliente_id, c.id, 'manual', auth.uid());
    end if;
  end if;

  select * into v from public.contratos where id = v.id;
  return jsonb_build_object('id', v.id, 'codigo', v.codigo, 'huella', v.huella, 'nuevo', true, 'estado', v.estado,
                            'firma_automatica', v_auto, 'plantilla_vigente', v_vigente, 'falta', to_jsonb(coalesce(v_falta, '{}'::text[])));
end $function$;

create or replace function public.aprobar_cotizacion(p_id uuid, p_tipo text, p_nota text, p_fecha timestamp with time zone default null::timestamp with time zone)
returns void
language plpgsql security definer
set search_path to 'public'
as $function$
declare
  c public.cotizaciones;
  -- Sin fecha (pantalla anterior): se toma el momento del registro, como antes.
  v_fecha timestamptz := coalesce(p_fecha, now());
  v_dia date := (coalesce(p_fecha, now()) at time zone 'America/La_Paz')::date;
  v_constancia boolean;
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
  v_constancia := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null
                            and tipo in ('aceptacion', 'proforma', 'contrato'));
  -- E10: con fecha de otro día, la constancia subida es obligatoria.
  if v_dia <> (now() at time zone 'America/La_Paz')::date and not v_constancia then
    raise exception 'La aprobación es del % (otro día): suba primero la constancia del cliente (proforma firmada, correo o captura de WhatsApp) en Documentos.',
      to_char(v_dia, 'DD/MM/YYYY');
  end if;
  if p_tipo = 'documento' then
    if not v_constancia then
      raise exception 'Suba primero la constancia del cliente: proforma firmada, correo o captura de WhatsApp.';
    end if;
  elsif p_tipo = 'telefono' then
    if length(btrim(coalesce(p_nota, ''))) < 5 then
      raise exception 'Anote quién aprobó y por qué medio (por ejemplo: «Juana Quispe por teléfono»).';
    end if;
    -- Fase 1: en exportación, la aprobación telefónica exige la captura del mensaje.
    if public.cotizacion_es_exportacion(p_id) and not v_constancia then
      raise exception 'Es una exportación: suba primero en Documentos la captura del mensaje en que el cliente aprueba.';
    end if;
  else
    raise exception 'Indique la constancia de la aprobación.';
  end if;
  update public.cotizaciones set estado = 'aprobada', aprobada_en = v_fecha, aprobada_registrada_en = now(), aprobada_registro = auth.uid(),
         aprobacion_tipo = p_tipo, aprobacion_nota = nullif(btrim(coalesce(p_nota, '')), '')
   where id = p_id;
end $function$;

revoke all on function public.cotizacion_es_exportacion(uuid) from public, anon;
grant execute on function public.cotizacion_es_exportacion(uuid) to authenticated;
