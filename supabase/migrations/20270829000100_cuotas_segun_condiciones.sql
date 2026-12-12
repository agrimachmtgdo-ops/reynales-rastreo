-- F6 · Cuotas de cobro según las condiciones del pedido (encargo «Formulario de cotización: pago, validez y seguimiento», 12-dic-2026).
-- cxc_crear_cuotas_pedido arma las cuotas como siempre (anticipo al confirmar, saldo a días de la factura, etc.)
-- y ahora, justo después, las ajusta con lo que dicen F1 (cuándo paga el saldo), F2 (cómo recibe los documentos)
-- y F3 (plazo del anticipo). Sin esos datos (pedidos anteriores) las cuotas salen exactamente como hoy.
-- Se usan las reglas de vencimiento que ya existen (al_confirmar, dias_factura, fecha, hecho): no se agregan valores.
--   Anticipo · fecha fija                         → fecha, vence el día anotado
--   Anticipo · N días hábiles desde la proforma   → fecha, vence = emisión de la proforma + N días hábiles
--   Anticipo · N días hábiles desde la firma      → fecha si el contrato ya está firmado; si no, hecho «N días hábiles desde la firma del contrato»
--   Saldo · fecha fija                            → fecha
--   Saldo · contra documentos                     → hecho «entrega de documentos al cliente (copias electrónicas)»
--   Saldo · N días desde el B/L o la llegada      → hecho «N días desde …» (vence_dias = N; la fecha se anota al ocurrir el hecho)
--   Saldo · N días desde la factura / antes de cargar → como hoy (días desde la factura)
-- Las cuotas que ya existen NO cambian (la función solo actúa al crear las cuotas de un pedido).
-- Reversión: supabase/revertir/20270829000100_cuotas_segun_condiciones.sql
set search_path = public, extensions;

create or replace function public.cxc_cuotas_segun_condiciones(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c   public.condiciones_pedido;
  cot public.cotizaciones;
  v_firma date;
  v_modo text;
  v_doc text;
begin
  select * into c from public.condiciones_pedido where pedido_id = p_pedido;
  if c.pedido_id is null then return; end if;
  select q.* into cot from public.pedidos p join public.cotizaciones q on q.id = p.cotizacion_id where p.id = p_pedido;
  v_modo := case c.documentos_modo when 'copias_electronicas' then 'copias electrónicas'
                                   when 'originales_banco' then 'originales por banco'
                                   when 'originales_courier' then 'originales por courier' end;
  v_doc := 'entrega de documentos al cliente' || coalesce(' (' || v_modo || ')', '');

  -- Anticipo (F3).
  if c.terminos_pago = 'anticipo_y_saldo' and c.anticipo_vence = 'fecha' and c.anticipo_fecha is not null then
    update public.cxc_cuotas set vence_regla = 'fecha', vence_el = c.anticipo_fecha
     where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino = 'anticipo';
  elsif c.terminos_pago = 'anticipo_y_saldo' and c.anticipo_vence = 'dias_desde' and c.anticipo_plazo_dias is not null then
    if c.anticipo_desde = 'emision_proforma' and cot.emitida_en is not null then
      update public.cxc_cuotas
         set vence_regla = 'fecha',
             vence_el = public.sumar_dias_habiles((cot.emitida_en at time zone 'America/La_Paz')::date, c.anticipo_plazo_dias)
       where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino = 'anticipo';
    else
      select (min(k.firma_cliente_en) at time zone 'America/La_Paz')::date into v_firma
        from public.contratos k where k.cotizacion_id = cot.id and k.estado = 'firmado';
      if v_firma is not null then
        update public.cxc_cuotas set vence_regla = 'fecha', vence_el = public.sumar_dias_habiles(v_firma, c.anticipo_plazo_dias)
         where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino = 'anticipo';
      else
        update public.cxc_cuotas
           set vence_regla = 'hecho', vence_el = null,
               vence_hecho = format('%s %s desde la firma del contrato', c.anticipo_plazo_dias,
                                    case when c.anticipo_plazo_dias = 1 then 'día hábil' else 'días hábiles' end)
         where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino = 'anticipo';
      end if;
    end if;
  end if;

  -- Saldo o crédito (F1 y F2).
  if c.terminos_pago in ('anticipo_y_saldo', 'credito') then
    if c.saldo_vence = 'fecha' and c.saldo_fecha is not null then
      update public.cxc_cuotas set vence_regla = 'fecha', vence_el = c.saldo_fecha, vence_dias = null
       where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino in ('saldo', 'credito');
    elsif c.saldo_vence = 'contra_documentos' then
      update public.cxc_cuotas set vence_regla = 'hecho', vence_hecho = v_doc, vence_dias = null, vence_el = null
       where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino in ('saldo', 'credito');
    elsif c.saldo_vence = 'dias_desde' and c.saldo_desde in ('documento_transporte', 'llegada_destino') and c.saldo_dias is not null then
      update public.cxc_cuotas
         set vence_regla = 'hecho', vence_dias = c.saldo_dias, vence_el = null,
             vence_hecho = format('%s días desde %s', c.saldo_dias,
                                  case c.saldo_desde when 'documento_transporte' then 'la fecha del documento de transporte (B/L)'
                                                     else 'la llegada a destino' end)
       where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino in ('saldo', 'credito');
    end if;
  end if;

  -- Contra documentos: dice cómo llegan los documentos (F2).
  if c.terminos_pago = 'contra_documentos' and v_modo is not null then
    update public.cxc_cuotas set vence_hecho = v_doc
     where pedido_id = p_pedido and origen = 'pedido' and not anulada and termino = 'contra_documentos' and vence_regla = 'hecho';
  end if;
end $$;
revoke all on function public.cxc_cuotas_segun_condiciones(uuid) from public, anon, authenticated;

-- Llama al ajuste justo después de crear las cuotas (antes de anotarlas en la bitácora).
do $$
declare
  v_src text := replace(pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure), E'\r\n', E'\n');
  v_de text := E'  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)\n  select ''cuota''';
  v_a  text := E'  perform public.cxc_cuotas_segun_condiciones(p_pedido);   -- F6\n' || v_de;
begin
  if position(v_de in v_src) = 0 or position('F6' in v_src) > 0 then
    raise exception 'cxc_crear_cuotas_pedido cambió: revise la migración F6.';
  end if;
  execute replace(v_src, v_de, v_a);
end $$;
