-- Reversión de 20270702000100_misiones_m3b.sql: quita «Cambiar chofer» y «Pasar la carga a otro camión».
-- Los cambios ya hechos quedan en los camiones (chofer, placa y precinto nuevos); se pierde solo su historial.
begin;

CREATE OR REPLACE FUNCTION public.registrar_posiciones(p_asignacion uuid, p_lote jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  inv public.invitaciones_chofer;
  etapa_actual public.etapa_envio;
  cierre boolean := false;        -- true = último tramo enviado después de la entrega
  t_inicio timestamptz;
  t_fin timestamptz;
  recibidas int;
  validas int := 0;
  nuevas int := 0;
  simuladas int := 0;
  fila record;
  u_momento timestamptz;
  u_lat double precision;
  u_lon double precision;
  u_vel smallint;
  -- Detección de saltos imposibles (posible GPS falso o error grave del teléfono).
  p_lat double precision;
  p_lon double precision;
  p_t timestamptz;
  dist_m double precision;
  saltos int := 0;
  es_salto boolean;
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    -- M2 (APP-3): el teléfono que hizo el viaje (última activación) sigue enviando los puntos que
    -- guardó sin señal hasta 7 días después de la entrega o de la cancelación (antes: 48 h y solo entregas).
    select a.etapa into etapa_actual
      from public.asignaciones a
     where a.id = p_asignacion and public.telefono_del_viaje(a.id);
    if etapa_actual is null then
      raise exception 'Sin acceso a este viaje' using errcode = '42501';
    end if;
    select max(ocurrido_en) into t_fin from public.eventos
     where asignacion_id = p_asignacion and tipo = 'cambio_etapa' and etapa_nueva = etapa_actual;
    if etapa_actual not in ('entregado', 'cancelado') or t_fin is null or t_fin < now() - interval '7 days' then
      return jsonb_build_object('recibidas', 0, 'nuevas', 0, 'descartadas', 0, 'etapa', etapa_actual,
                                'modo_peru', false, 'rastrear', false)
             || public.aviso_cierre_viaje(p_asignacion, etapa_actual);
    end if;
    -- Solo hasta el cierre: lo capturado después no se guarda (privacidad del chofer).
    t_fin := t_fin + interval '2 minutes';
    cierre := true;
  else
    if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then
      raise exception 'Debe aceptar la política de rastreo primero';
    end if;
    select etapa into etapa_actual from public.asignaciones where id = p_asignacion;
    if etapa_actual = 'programado' then
      -- Aún no inició el viaje: no se guarda ubicación (privacidad del chofer).
      return jsonb_build_object('recibidas', 0, 'nuevas', 0, 'descartadas', 0, 'etapa', etapa_actual,
                                'modo_peru', false, 'rastrear', false);
    end if;
    t_fin := now() + interval '2 minutes';
  end if;

  if jsonb_typeof(p_lote) <> 'array' then
    raise exception 'El lote debe ser un arreglo';
  end if;
  recibidas := jsonb_array_length(p_lote);
  if recibidas > 500 then
    raise exception 'Máximo 500 posiciones por lote';
  end if;

  -- Solo desde "Iniciar viaje" (privacidad) y como máximo 7 días atrás.
  select max(ocurrido_en) into t_inicio from public.eventos
   where asignacion_id = p_asignacion and etapa_nueva = 'cargado';
  t_inicio := greatest(coalesce(t_inicio, now() - interval '7 days'), now() - interval '7 days');

  -- Punto de referencia para detectar saltos: la última posición real conocida.
  select ultima_lat, ultima_lon, ultima_senal into p_lat, p_lon, p_t
    from public.asignaciones where id = p_asignacion;

  for fila in
    with crudo as (
      -- Se ignoran los puntos mal formados (no rechazan el lote completo).
      select e
        from jsonb_array_elements(p_lote) e
       where jsonb_typeof(e) = 'array' and jsonb_array_length(e) = 6
         and jsonb_typeof(e -> 0) = 'number' and jsonb_typeof(e -> 1) = 'number'
         and jsonb_typeof(e -> 2) = 'number' and jsonb_typeof(e -> 3) = 'number'
         and jsonb_typeof(e -> 4) = 'number' and jsonb_typeof(e -> 5) = 'number'
         and abs((e ->> 0)::numeric) < 1e11
    ), valores as (
      select to_timestamp(floor((e ->> 0)::numeric)::bigint) as momento,
             (e ->> 1)::double precision / 1e5 as lat,
             (e ->> 2)::double precision / 1e5 as lon,
             least(greatest(round((e ->> 3)::numeric), 0), 300)::smallint as vel,
             least(greatest(round((e ->> 4)::numeric), 0), 30000)::smallint as prec,
             (e ->> 5)::numeric = 1 as sim
        from crudo
    )
    select * from valores
     where lat between -90 and 90 and lon between -180 and 180
       and momento between t_inicio and least(t_fin, now() + interval '10 minutes')
     order by momento
  loop
    validas := validas + 1;
    -- M2 (APP-6): el salto imposible se detecta ANTES de guardar el punto, para que la llegada
    -- automática y la alerta de desvío (que ignoran los puntos marcados) no lo evalúen.
    es_salto := false;
    if not fila.sim and p_t is not null and fila.momento > p_t then
      dist_m := st_distance(st_setsrid(st_makepoint(fila.lon, fila.lat), 4326)::geography,
                            st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography);
      -- Más de 2 km a más de 150 km/h: el camión no pudo hacer ese recorrido.
      es_salto := dist_m > 2000 and dist_m / greatest(extract(epoch from fila.momento - p_t), 1) > 150 / 3.6;
    end if;

    insert into public.posiciones (asignacion_id, capturado_en, punto, velocidad_kmh, precision_m, simulada)
    values (p_asignacion, fila.momento,
            st_setsrid(st_makepoint(fila.lon, fila.lat), 4326)::geography,
            fila.vel, fila.prec, fila.sim or es_salto)
    on conflict do nothing;

    if found then
      nuevas := nuevas + 1;
      if es_salto then
        -- Se guarda como evidencia, marcado como no confiable: no cambia la etapa,
        -- ni el mapa, ni el recorrido.
        saltos := saltos + 1;
        continue;
      end if;

      if fila.sim then
        simuladas := simuladas + 1;
      else
        p_lat := fila.lat; p_lon := fila.lon; p_t := fila.momento;
        -- Solo puntos reales y con precisión aceptable cambian la etapa (nunca tras la entrega).
        if not cierre and fila.prec <= 200 then
          etapa_actual := public.evaluar_geocercas(
            p_asignacion, st_setsrid(st_makepoint(fila.lon, fila.lat), 4326)::geography,
            fila.momento, fila.prec);
        end if;
        u_momento := fila.momento; u_lat := fila.lat; u_lon := fila.lon; u_vel := fila.vel;
      end if;
    end if;
  end loop;

  -- Última posición real para el mapa en vivo (nunca en el futuro).
  if u_momento is not null then
    update public.asignaciones
       set ultima_lat = u_lat, ultima_lon = u_lon,
           ultima_velocidad_kmh = u_vel, ultima_senal = least(u_momento, now())
     where id = p_asignacion and (ultima_senal is null or ultima_senal < least(u_momento, now()));
  end if;

  if simuladas > 0 then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'ubicacion_simulada', 'cantidad', simuladas), auth.uid());
  end if;

  if saltos > 0 then
    insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'salto_ubicacion', 'cantidad', saltos), auth.uid());
  end if;

  select etapa into etapa_actual from public.asignaciones where id = p_asignacion;
  return jsonb_build_object(
    'recibidas', recibidas,
    'nuevas', nuevas,
    'descartadas', recibidas - validas,
    'etapa', etapa_actual,
    'modo_peru', etapa_actual = 'cruzo_frontera',
    'rastrear', not cierre and etapa_actual not in ('entregado', 'cancelado')
  ) || public.aviso_cierre_viaje(p_asignacion, etapa_actual);
end $function$;

CREATE OR REPLACE FUNCTION public.precintos_camion(p_asignacion uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(distinct x order by x), '{}')
    from (select p.numero as x from public.precintos p where p.asignacion_id = p_asignacion and p.estado <> 'anulado'
          union all
          select nullif(btrim(a.precinto), '') from public.asignaciones a where a.id = p_asignacion) s
   where x is not null
$function$;

drop function if exists public.cambiar_camion(uuid, jsonb);
drop function if exists public.aviso_reemplazo(public.cambios_camion);
drop function if exists public.cambio_del_telefono(uuid);
drop table if exists public.cambios_camion;

notify pgrst, 'reload schema';
commit;
