-- Vuelve a la versión anterior de Portería y de su alarma. Se niega si ya hay salidas con controles sin resolver anotados.
do $$ begin
  if exists (select 1 from public.asignaciones where salida_porteria_faltaron is not null or salida_porteria_excepciones is not null) then
    raise exception 'Ya hay salidas con lo que faltó anotado: conserve la migración y corrija hacia adelante.';
  end if;
end $$;
CREATE OR REPLACE FUNCTION public.porteria_camiones(p_placa text DEFAULT NULL::text)
 RETURNS TABLE(asignacion_id uuid, placa text, chofer text, transportista text, destino text, mision text, presentacion timestamp with time zone, llegada timestamp with time zone, salida timestamp with time zone, salida_autorizada boolean, puede_salir boolean, faltantes text[])
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_placa text := nullif(upper(regexp_replace(coalesce(p_placa, ''), '[^A-Za-z0-9]', '', 'g')), '');
begin
  if not public.usa_porteria() then
    raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501';
  end if;
  return query
  with base as (
    select a.id, coalesce(v.placa, 'Sin placa') as placa, c.nombre as chofer, t.razon_social as transportista,
           d.nombre as destino, m.codigo as mision, coalesce(s.presentacion, e.presentacion) as presentacion,
           a.llegada_fabrica, a.salida_porteria, a.salida_porteria_autorizada,
           ((a.fin_carga is not null or a.liberado_en is not null) and public.seguimiento_app_lista(a.id)) as lista,
           array_remove(array[
             case when a.llegada_fabrica is null then 'Llegada a planta' end,
             case when a.liberado_en is null and not exists (select 1 from public.inspecciones_camion i
                    where i.asignacion_id = a.id and i.resultado = 'aprobado') then 'Inspección' end,
             case when a.liberado_en is null and not exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id) then 'Lotes cargados' end,
             case when a.liberado_en is null and nullif(btrim(a.ticket_balanza), '') is null then 'Ticket de balanza' end,
             case when a.liberado_en is null and nullif(btrim(a.precinto), '') is null then 'Precinto' end,
             case when a.fin_carga is null and a.liberado_en is null then 'Cierre de carga' end, case when not public.seguimiento_app_lista(a.id) then 'Aplicación del chofer sin verificar' end
           ], null) as faltan,
           a.etapa
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.conductores c on c.id = a.conductor_id
      left join public.transportistas t on t.id = a.transportista_id
      left join public.ubicaciones d on d.id = m.destino_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
  )
  select b.id, b.placa, b.chofer, b.transportista, b.destino, b.mision, b.presentacion, b.llegada_fabrica,
         b.salida_porteria, b.salida_porteria_autorizada, b.lista, b.faltan
    from base b
   where case
           when v_placa is not null then
             upper(regexp_replace(b.placa, '[^A-Za-z0-9]', '', 'g')) like '%' || v_placa || '%'
             and (b.salida_porteria is null or b.salida_porteria > now() - interval '3 days')
             and (b.etapa = 'programado' or b.salida_porteria > now() - interval '3 days'
                  or b.llegada_fabrica > now() - interval '3 days')
           else
             (b.etapa = 'programado' and b.salida_porteria is null
              and (b.llegada_fabrica is not null
                   or b.presentacion between now() - interval '3 days' and now() + interval '1 day'))
             or (b.salida_porteria at time zone 'America/La_Paz')::date = (now() at time zone 'America/La_Paz')::date
         end
   order by (b.salida_porteria is not null), b.presentacion nulls last, b.placa
   limit 100;
end $function$;

CREATE OR REPLACE FUNCTION public.porteria_marcar_salida(p_asignacion uuid, p_motivo text DEFAULT NULL::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  a public.asignaciones;
  v_lista boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not public.usa_porteria() then
    raise exception 'Esta pantalla es de portería, logística, almacén, producción, gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa = 'cancelado' then raise exception 'El camión está anulado.'; end if;
  if coalesce(a.tramo, 1) <> 1 then raise exception 'La portería es solo para camiones del primer tramo.'; end if;
  if a.salida_porteria is not null then raise exception 'La salida de este camión ya está marcada.'; end if; perform public.seguimiento_salida_sin_app(a.id, p_motivo);
  v_lista := a.fin_carga is not null or a.liberado_en is not null;
  if not v_lista and length(coalesce(v_motivo, '')) < 10 then
    raise exception 'El camión no tiene la carga cerrada. Si sale igual, escriba el motivo (10 letras o más).';
  end if;
  update public.asignaciones
     set salida_porteria = now(), salida_porteria_por = auth.uid(), salida_porteria_autorizada = v_lista,
         salida_porteria_motivo = v_motivo
   where id = a.id;
  return v_lista;
end $function$;

CREATE OR REPLACE FUNCTION public.despacho_alarmas_fuentes(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with camiones as (
    select a.id, a.mision_id, a.llegada_fabrica, a.fin_carga, a.liberado_en, a.etapa,
           coalesce(s.presentacion, e.presentacion) as presentacion,
           coalesce(v.placa, 'Sin placa') as placa, m.codigo, c.razon_social as cliente
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.programa_envios e on e.id = m.envio_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.clientes c on c.id = m.cliente_id
     where coalesce(a.tramo, 1) = 1 and a.etapa = 'programado' and a.salida_porteria is null
  )
  -- Presentación vencida hace más de N horas (3) y nadie marcó la llegada (últimos 7 días).
  select 'camion_sin_llegada', x.id::text,
         'Camión sin llegada a planta · ' || x.placa,
         coalesce(x.cliente, 'Sin cliente') || ' · ' || x.codigo || ' · presentación ' || to_char(x.presentacion at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. ¿Llegó, cargó o no se presentó?',
         null::text, '/almacen/' || x.id, x.presentacion, jsonb_build_object('mision_id', x.mision_id)
    from camiones x
   where x.llegada_fabrica is null and x.presentacion is not null
     and x.presentacion < now() - make_interval(hours => public.config_entero('camion_sin_llegada_h', 3))
     and x.presentacion > now() - interval '7 days'
  union all
  -- En planta más de N horas (8) sin cerrar la carga ni liberar.
  select 'carga_sin_cerrar', k.id::text,
         'Carga sin cerrar · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || '. Cierre la carga o avise si ya salió.',
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_h', 8))
  union all
  -- Lo mismo a gerencia pasadas N horas (24).
  select 'carga_sin_cerrar_gerencia', k.id::text,
         'Un día sin cerrar la carga · ' || k.placa,
         coalesce(k.cliente, 'Sin cliente') || ' · ' || k.codigo || ' · llegó ' || to_char(k.llegada_fabrica at time zone 'America/La_Paz', 'DD/MM HH24:MI'),
         null::text, '/almacen/' || k.id, k.llegada_fabrica, jsonb_build_object('mision_id', k.mision_id)
    from camiones k
   where k.llegada_fabrica is not null and k.fin_carga is null and k.liberado_en is null
     and k.llegada_fabrica < now() - make_interval(hours => public.config_entero('carga_sin_cerrar_gerencia_h', 24))
  union all
  -- Revisión de las 20:00 (La Paz): camiones con presentación hoy que siguen sin llegada o sin carga cerrada.
  select 'camiones_dia_incompletos', to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD'),
         'Camiones de hoy con registro incompleto (' || count(*) || ')',
         string_agg(k.placa || case when k.llegada_fabrica is null then ' (sin llegada)' else ' (sin cerrar)' end, ', ' order by k.presentacion),
         null::text, '/almacen', min(k.presentacion), '{}'::jsonb
    from camiones k
   where (now() at time zone 'America/La_Paz')::time >= time '20:00'
     and (k.presentacion at time zone 'America/La_Paz')::date = (now() at time zone 'America/La_Paz')::date
     and k.fin_carga is null and k.liberado_en is null
  having count(*) > 0
  union all
  -- Salió por portería sin la carga cerrada (últimos 7 días; se cierra a mano en el centro de alarmas).
  select 'salida_sin_autorizacion', a.id::text,
         'Salió sin carga cerrada · ' || coalesce(v.placa, 'Sin placa'),
         coalesce(c.razon_social, 'Sin cliente') || ' · ' || m.codigo || ' · ' || to_char(a.salida_porteria at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || ' · ' || coalesce(u.nombre, 'sin nombre') || ': «' || a.salida_porteria_motivo || '»',
         null::text, '/almacen/' || a.id, a.salida_porteria, jsonb_build_object('mision_id', a.mision_id)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.clientes c on c.id = m.cliente_id
    left join public.usuarios u on u.id = a.salida_porteria_por
   where a.salida_porteria_autorizada = false and a.salida_porteria > now() - interval '7 days'
$function$;

drop function public.porteria__pendientes(uuid), public.porteria__excepciones(uuid), public.porteria_excepciones(uuid[]), public.porteria_irregulares(integer);
alter table public.asignaciones drop column salida_porteria_faltaron, drop column salida_porteria_excepciones, drop column salida_porteria_datos;
