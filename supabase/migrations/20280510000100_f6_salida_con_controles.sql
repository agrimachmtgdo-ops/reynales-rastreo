-- F6 (T09, T10, A18) · Portería no da por autorizada una salida con el crédito o el peso sin resolver.
-- La salida que ya ocurrió se registra igual, con hora, motivo y lo que faltó, y queda una alarma abierta hasta que alguien la tome y la cierre.
-- Usa el control de despacho que ya existe: si está apagado, Portería funciona como antes. No cambia salidas anteriores.
alter table public.asignaciones add column salida_porteria_faltaron text[];
comment on column public.asignaciones.salida_porteria_faltaron is 'Controles sin resolver cuando el camión salió por Portería. Vacío si salió autorizado o si la salida es anterior a este registro.';

-- Solo dice qué falta, sin importes: Portería no ve deudas ni límites.
create function public.porteria__pendientes(p_asignacion uuid) returns text[]
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare j jsonb;
begin
  if not public.erp_control_despacho_activo()
     or not exists (select 1 from public.asignaciones where id = p_asignacion and etapa = 'programado' and coalesce(tramo, 1) = 1) then
    return '{}';
  end if;
  j := public.erp__control(p_asignacion);
  return array_remove(array[
    case when (j ->> 'credito_requiere')::boolean and not (j ->> 'credito_autorizado')::boolean then 'Autorización de crédito' end,
    case when (j ->> 'peso_requiere')::boolean and not (j ->> 'peso_autorizado')::boolean then 'Diferencia de peso sin resolver' end], null);
end $$;
revoke execute on function public.porteria__pendientes(uuid) from public, anon, authenticated;

do $do$
declare
  v_lista text := pg_get_functiondef('public.porteria_camiones(text)'::regprocedure);
  v_salida text := pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure);
  v_alarma text := pg_get_functiondef('public.despacho_alarmas_fuentes'::regproc);
  v_cambio text[];
begin
  foreach v_cambio slice 1 in array array[
    ['lista', 'and public.seguimiento_app_lista(a.id)) as lista,', 'and public.seguimiento_app_lista(a.id) and (a.salida_porteria is not null or public.porteria__pendientes(a.id) = ''{}'')) as lista,'],
    ['lista', '''Aplicación del chofer sin verificar'' end' || chr(10) || '           ], null) as faltan,', '''Aplicación del chofer sin verificar'' end' || chr(10) || '           ], null) || case when a.salida_porteria is null then public.porteria__pendientes(a.id) else ''{}'' end as faltan,'],
    ['salida', '  v_lista boolean;', '  v_lista boolean;' || chr(10) || '  v_faltan text[];'],
    ['salida', '  v_lista := a.fin_carga is not null or a.liberado_en is not null;', '  v_faltan := public.porteria__pendientes(a.id);' || chr(10) || '  if a.fin_carga is null and a.liberado_en is null then v_faltan := array_prepend(''Cierre de carga'', v_faltan); end if;' || chr(10) || '  v_lista := v_faltan = ''{}'';'],
    ['salida', '    raise exception ''El camión no tiene la carga cerrada. Si sale igual', '    if a.fin_carga is not null or a.liberado_en is not null then' || chr(10) || '      raise exception ''Falta: %. Si el camión ya salió, escriba el motivo (10 letras o más).'', array_to_string(v_faltan, '', '');' || chr(10) || '    end if;' || chr(10) || '    raise exception ''El camión no tiene la carga cerrada. Si sale igual'],
    ['salida', '         salida_porteria_motivo = v_motivo', '         salida_porteria_motivo = v_motivo, salida_porteria_faltaron = nullif(v_faltan, ''{}'')'],
    ['alarma', '         ''Salió sin carga cerrada · '' ||', '         case when a.salida_porteria_faltaron is null or ''Cierre de carga'' = any (a.salida_porteria_faltaron) then ''Salió sin carga cerrada · '' else ''Salió con controles sin resolver · '' end ||'],
    ['alarma', ' || a.salida_porteria_motivo || ''»'',', ' || a.salida_porteria_motivo || ''»'' || coalesce('' · Faltó: '' || lower(array_to_string(a.salida_porteria_faltaron, '', '')), ''''),']
  ] loop
    if (case v_cambio[1] when 'lista' then v_lista when 'salida' then v_salida else v_alarma end) not like '%' || replace(v_cambio[2], '_', '\_') || '%' then
      raise exception 'F6: la función de % no tiene el texto esperado: %', v_cambio[1], v_cambio[2];
    end if;
    case v_cambio[1]
      when 'lista' then v_lista := replace(v_lista, v_cambio[2], v_cambio[3]);
      when 'salida' then v_salida := replace(v_salida, v_cambio[2], v_cambio[3]);
      else v_alarma := replace(v_alarma, v_cambio[2], v_cambio[3]);
    end case;
  end loop;
  execute v_lista; execute v_salida; execute v_alarma;
end $do$;
