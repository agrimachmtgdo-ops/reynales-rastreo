-- W5a.1 · El número del contrato sigue el formato de la proforma: 140/26 (no 140/2026).
-- Solo cambia emitir_contrato; los contratos ya emitidos conservan su número.
-- Reversión: supabase/revertir/20270517000100_contrato_numero.sql
set search_path = public, extensions;

create or replace function public.emitir_contrato(p_cotizacion uuid, p_contenido jsonb)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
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

  loop
    v_cod := upper(substr(translate(encode(gen_random_bytes(12), 'base64'), '+/=lIO0', ''), 1, 10));
    exit when v_cod ~ '^[0-9A-Z]{10}$' and not exists (select 1 from public.contratos where codigo = v_cod);
  end loop;

  insert into public.contratos (cotizacion_id, numero, contenido, huella, codigo, generado_por)
  values (p_cotizacion, lpad(c.numero::text, 3, '0') || '/' || lpad((c.anio % 100)::text, 2, '0'), p_contenido,
          encode(digest(convert_to(p_contenido::text, 'UTF8'), 'sha256'), 'hex'), v_cod, auth.uid())
  returning * into v;
  perform public.contrato_evento(v.id, 'generado', jsonb_build_object('proforma', v.numero, 'version', c.version));

  -- Firma automática de Reynales.
  select * into r from public.contrato_reglas;
  select * into v_tit from public.firmantes_empresa where rol = 'titular' and activo and tiene_firma;
  if coalesce(r.firma_automatica, false) and v_tit.id is not null and public.contrato_a_precio_lista(p_cotizacion) then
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
                            'firma_automatica', v_auto, 'falta', to_jsonb(coalesce(v_falta, '{}'::text[])));
end $$;
