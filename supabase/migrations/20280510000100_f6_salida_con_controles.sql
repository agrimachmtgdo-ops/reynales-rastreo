-- F6 (T09, T10, A18) · Portería no da por autorizada una salida con el crédito, el peso o la calidad sin resolver.
-- La salida que ya ocurrió se registra igual, con hora, motivo y lo que faltó, y queda una alarma abierta hasta que alguien la tome y la cierre.
-- Usa el control de despacho que ya existe: si está apagado, Portería funciona como antes. No cambia salidas anteriores.
alter table public.asignaciones add column salida_porteria_faltaron text[], add column salida_porteria_excepciones text[], add column salida_porteria_datos jsonb;
comment on column public.asignaciones.salida_porteria_faltaron is 'Controles sin resolver cuando el camión salió por Portería. Vacío si salió autorizado o si la salida es anterior a este registro.';
comment on column public.asignaciones.salida_porteria_excepciones is 'Autorizaciones excepcionales de Gerencia con que salió el camión. No son faltantes: están resueltas por quien puede hacerlo.';
comment on column public.asignaciones.salida_porteria_datos is 'Placa, conductor y pedido tal como estaban en una salida irregular: no cambian si después se corrige la misión.';

-- Solo dice qué falta, sin importes: Portería no ve deudas ni límites.
create function public.porteria__pendientes(p_asignacion uuid) returns text[]
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare j jsonb; v_calidad text[] := '{}';
begin
  if not exists (select 1 from public.asignaciones where id = p_asignacion and etapa = 'programado' and coalesce(tramo, 1) = 1) then return '{}'; end if;
  -- Calidad (F5) va aparte: no depende del control de crédito y peso, ni ninguna autorización comercial la resuelve.
  -- Sin carga cerrada ya falta eso; con ella cerrada, el producto tiene que estar apto ahora.
  if to_regprocedure('public.exi__salida_pendientes(uuid)') is not null
     and exists (select 1 from public.asignaciones where id = p_asignacion and (fin_carga is not null or liberado_en is not null)) then
    execute 'select public.exi__salida_pendientes($1)' into v_calidad using p_asignacion;
  end if;
  if not public.erp_control_despacho_activo() then return v_calidad; end if;
  j := public.erp__control(p_asignacion);
  return array_remove(array[
    case when (j ->> 'credito_requiere')::boolean and not (j ->> 'credito_autorizado')::boolean then 'Autorización de crédito' end,
    case when (j ->> 'peso_requiere')::boolean and not (j ->> 'peso_autorizado')::boolean then 'Diferencia de peso sin resolver' end], null) || v_calidad;
end $$;
revoke execute on function public.porteria__pendientes(uuid) from public, anon, authenticated;

-- Lo que Gerencia autorizó por excepción para ese camión, sin importes ni motivos.
create function public.porteria__excepciones(p_asignacion uuid) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg(distinct case x.tipo when 'credito' then 'Crédito' when 'peso' then 'Diferencia de peso' else 'Contrato o anticipo' end), '{}')
    from public.erp_despacho_autorizaciones x where x.asignacion_id = p_asignacion
$$;
create function public.porteria_excepciones(p_ids uuid[]) returns table (asignacion_id uuid, excepciones text[])
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.usa_porteria() then raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  return query select a.id, case when a.salida_porteria is null then public.porteria__excepciones(a.id) else coalesce(a.salida_porteria_excepciones, '{}') end
                 from public.asignaciones a where a.id = any (p_ids[1:200]);
end $$;

-- Expediente de cada salida irregular: el hecho, lo que faltó, la alarma, quién la tomó y cómo se cerró.
create function public.porteria_irregulares(p_dias integer default 30)
returns table (asignacion_id uuid, salida timestamptz, registro text, placa text, conductor text, pedido text, mision text, motivo text, faltaron text[],
               alarma_id uuid, responsable text, tomada_en timestamptz, cerrada_en timestamptz, cerrada_por text, cierre text)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.usa_porteria() then raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501'; end if;
  return query
  select a.id, a.salida_porteria, u.nombre, coalesce(a.salida_porteria_datos ->> 'placa', v.placa), coalesce(a.salida_porteria_datos ->> 'conductor', c.nombre),
         coalesce(a.salida_porteria_datos ->> 'pedido', p.codigo), m.codigo, a.salida_porteria_motivo, coalesce(a.salida_porteria_faltaron, array['Cierre de carga']),
         k.id, k.tomada_nombre, k.tomada_en, k.resuelta_en, r.nombre, k.nota
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
    left join public.programa_envios e on e.id = m.envio_id left join public.pedidos p on p.id = e.pedido_id
    left join public.vehiculos v on v.id = a.vehiculo_id left join public.conductores c on c.id = a.conductor_id left join public.usuarios u on u.id = a.salida_porteria_por
    left join lateral (select * from public.alarmas z where z.tipo = 'salida_sin_autorizacion' and z.ref_id = a.id::text order by z.creada_en desc limit 1) k on true
    left join public.usuarios r on r.id = k.resuelta_por
   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - make_interval(days => greatest(1, least(coalesce(p_dias, 30), 365)))
   order by a.salida_porteria desc limit 200;
end $$;
revoke execute on function public.porteria__excepciones(uuid) from public, anon, authenticated;
revoke execute on function public.porteria_excepciones(uuid[]), public.porteria_irregulares(integer) from public, anon;
grant execute on function public.porteria_excepciones(uuid[]), public.porteria_irregulares(integer) to authenticated;

-- Las funciones publicadas desde el editor pueden tener saltos de línea de Windows: se quitan antes de buscar el texto.
do $do$
declare
  v_lista text := replace(pg_get_functiondef('public.porteria_camiones(text)'::regprocedure), chr(13), '');
  v_salida text := replace(pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure), chr(13), '');
  v_alarma text := replace(pg_get_functiondef('public.despacho_alarmas_fuentes'::regproc), chr(13), '');
  v_cambio text[];
begin
  foreach v_cambio slice 1 in array array[
    ['lista', 'and public.seguimiento_app_lista(a.id)) as lista,', 'and public.seguimiento_app_lista(a.id) and (a.salida_porteria is not null or public.porteria__pendientes(a.id) = ''{}'')) as lista,'],
    ['lista', '''Aplicación del chofer sin verificar'' end' || chr(10) || '           ], null) as faltan,', '''Aplicación del chofer sin verificar'' end' || chr(10) || '           ], null) || case when a.salida_porteria is null then public.porteria__pendientes(a.id) else ''{}'' end as faltan,'],
    ['salida', '  v_lista boolean;', '  v_lista boolean;' || chr(10) || '  v_faltan text[];'],
    ['salida', '  v_lista := a.fin_carga is not null or a.liberado_en is not null;', '  v_faltan := public.porteria__pendientes(a.id);' || chr(10) || '  if a.fin_carga is null and a.liberado_en is null then v_faltan := array_prepend(''Cierre de carga'', v_faltan); end if;' || chr(10) || '  v_lista := v_faltan = ''{}'';'],
    ['salida', '    raise exception ''El camión no tiene la carga cerrada. Si sale igual', '    if a.fin_carga is not null or a.liberado_en is not null then' || chr(10) || '      raise exception ''Falta: %. Si el camión ya salió, escriba el motivo (10 letras o más).'', array_to_string(v_faltan, '', '');' || chr(10) || '    end if;' || chr(10) || '    raise exception ''El camión no tiene la carga cerrada. Si sale igual'],
    ['salida', '         salida_porteria_motivo = v_motivo', '         salida_porteria_motivo = v_motivo, salida_porteria_faltaron = nullif(v_faltan, ''{}''), salida_porteria_excepciones = nullif(public.porteria__excepciones(a.id), ''{}''),' || chr(10) || '         salida_porteria_datos = case when not v_lista then (select jsonb_build_object(''placa'', v.placa, ''conductor'', c.nombre, ''pedido'', p.codigo) from public.misiones m left join public.programa_envios e on e.id = m.envio_id left join public.pedidos p on p.id = e.pedido_id left join public.vehiculos v on v.id = a.vehiculo_id left join public.conductores c on c.id = a.conductor_id where m.id = a.mision_id) end'],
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
