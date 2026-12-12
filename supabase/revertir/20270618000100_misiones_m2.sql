-- Reversión de Misiones · Entrega M2: vuelve a las funciones de M1.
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
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    -- ¿Es el teléfono que hizo el viaje (última activación) y el viaje se entregó hace menos de 48 h?
    select a.etapa into etapa_actual
      from public.asignaciones a
     where a.id = p_asignacion
       and exists (
         select 1 from public.invitaciones_chofer i
          where i.asignacion_id = a.id and i.usado_por = auth.uid() and auth.uid() is not null
            and i.usado_en = (select max(i2.usado_en) from public.invitaciones_chofer i2
                               where i2.asignacion_id = a.id));
    if etapa_actual is null then
      raise exception 'Sin acceso a este viaje' using errcode = '42501';
    end if;
    select max(ocurrido_en) into t_fin from public.eventos
     where asignacion_id = p_asignacion and etapa_nueva = 'entregado';
    if etapa_actual <> 'entregado' or t_fin is null or t_fin < now() - interval '48 hours' then
      return jsonb_build_object('recibidas', 0, 'nuevas', 0, 'descartadas', 0, 'etapa', etapa_actual,
                                'modo_peru', false, 'rastrear', false);
    end if;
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
    insert into public.posiciones (asignacion_id, capturado_en, punto, velocidad_kmh, precision_m, simulada)
    values (p_asignacion, fila.momento,
            st_setsrid(st_makepoint(fila.lon, fila.lat), 4326)::geography,
            fila.vel, fila.prec, fila.sim)
    on conflict do nothing;

    if found then
      nuevas := nuevas + 1;
      if not fila.sim and p_t is not null and fila.momento > p_t then
        dist_m := st_distance(st_setsrid(st_makepoint(fila.lon, fila.lat), 4326)::geography,
                              st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography);
        -- Más de 2 km a más de 150 km/h: el camión no pudo hacer ese recorrido.
        if dist_m > 2000 and dist_m / greatest(extract(epoch from fila.momento - p_t), 1) > 150 / 3.6 then
          saltos := saltos + 1;
          -- Se guarda como evidencia, marcado como no confiable: no cambia la etapa,
          -- ni el mapa, ni el recorrido.
          update public.posiciones set simulada = true
           where asignacion_id = p_asignacion and capturado_en = fila.momento;
          continue;
        end if;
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
  );
end $function$

;

CREATE OR REPLACE FUNCTION public.registrar_posiciones_v2(p_asignacion uuid, p_lote jsonb, p_meta jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  respuesta jsonb;
  version text;
  bateria numeric;
  pendientes numeric;
  v_puntos integer;
  v_desde timestamptz;
begin
  -- Mismas reglas de acceso, privacidad y validación que la función original.
  respuesta := public.registrar_posiciones(p_asignacion, p_lote);

  -- Estado del teléfono: solo del teléfono vigente del viaje y mientras el viaje sigue abierto.
  if (respuesta ->> 'rastrear')::boolean and (public.invitacion_de_sesion(p_asignacion)).id is not null then
    -- Puntos del lote (mismo formato que registrar_posiciones: [t en segundos, lat, lon, kmh, prec, simulada]).
    select count(*), min(to_timestamp(floor((e ->> 0)::numeric)::bigint))
      into v_puntos, v_desde
      from jsonb_array_elements(case when jsonb_typeof(p_lote) = 'array' then p_lote else '[]'::jsonb end) e
     where jsonb_typeof(e) = 'array' and jsonb_typeof(e -> 0) = 'number' and abs((e ->> 0)::numeric) < 1e11;

    if jsonb_typeof(p_meta) = 'object' then
      version := left(nullif(btrim(p_meta ->> 'v'), ''), 40);
      bateria := case when jsonb_typeof(p_meta -> 'bat') = 'number' then (p_meta ->> 'bat')::numeric end;
      pendientes := case when jsonb_typeof(p_meta -> 'cola') = 'number' then (p_meta ->> 'cola')::numeric end;
      update public.asignaciones
         set tel_version = coalesce(version, tel_version),
             tel_bateria = case when bateria between 0 and 100 then round(bateria)::smallint else tel_bateria end,
             tel_cargando = case when jsonb_typeof(p_meta -> 'carga') = 'boolean' then (p_meta ->> 'carga')::boolean else tel_cargando end,
             tel_gps = case when jsonb_typeof(p_meta -> 'gps') = 'boolean' then (p_meta ->> 'gps')::boolean else tel_gps end,
             tel_permiso = case when jsonb_typeof(p_meta -> 'perm') = 'boolean' then (p_meta ->> 'perm')::boolean else tel_permiso end,
             tel_pendientes = case when pendientes between 0 and 1e6 then round(pendientes)::integer else tel_pendientes end,
             tel_ahorro = case when jsonb_typeof(p_meta -> 'ahorro') = 'boolean' then (p_meta ->> 'ahorro')::boolean else tel_ahorro end,
             tel_datos = case when jsonb_typeof(p_meta -> 'red') = 'boolean' then (p_meta ->> 'red')::boolean else tel_datos end,
             tel_estado_en = now()
       where id = p_asignacion;
    end if;

    -- Lote con puntos: se guarda cuántos y desde cuándo. Los lotes del mismo envío
    -- (llegan seguidos, en menos de 2 minutos) se suman.
    if v_puntos > 0 then
      update public.asignaciones
         set tel_lote_puntos = v_puntos + case when tel_estado_en > now() - interval '2 minutes' and tel_lote_puntos is not null
                                                 and tel_lote_desde is not null then tel_lote_puntos else 0 end,
             tel_lote_desde = case when tel_estado_en > now() - interval '2 minutes' and tel_lote_desde is not null
                                   then least(tel_lote_desde, v_desde) else v_desde end,
             tel_estado_en = now()
       where id = p_asignacion;
    end if;
  end if;

  return respuesta || jsonb_build_object(
    -- A4: avisos de despacho que el teléfono todavía no confirmó (se repiten hasta que confirme).
    'avisos', case when (public.invitacion_de_sesion(p_asignacion)).id is not null then
      (select coalesce(jsonb_agg(jsonb_build_object('id', av.id, 'texto', av.texto, 'creado_en', av.creado_en) order by av.creado_en), '[]'::jsonb)
         from public.avisos_chofer av
        where av.asignacion_id = p_asignacion and av.recibido_en is null and av.creado_en > now() - interval '3 days')
      else '[]'::jsonb end,
    'version_minima', coalesce((select valor #>> '{}' from public.configuracion where clave = 'app_chofer_version_minima'), '0.1.9'),
    'actualizacion_critica', coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'app_chofer_actualizacion_critica'), false)
  );
end $function$

;

CREATE OR REPLACE FUNCTION public.marcar_etapa_chofer(p_asignacion uuid, p_etapa etapa_envio, p_hora_dispositivo timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  inv public.invitaciones_chofer;
  actual public.etapa_envio;
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then
    raise exception 'Debe aceptar la política de rastreo primero';
  end if;

  select etapa into actual from public.asignaciones where id = p_asignacion;

  if not (
       (p_etapa = 'cargado'     and actual = 'programado')
    or (p_etapa = 'en_frontera' and actual in ('cargado', 'en_ruta'))
    or (p_etapa = 'entregado'   and actual in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera'))
  ) then
    raise exception 'No se puede pasar de "%" a "%"', actual, p_etapa;
  end if;

  perform public.aplicar_etapa(p_asignacion, p_etapa, 'chofer', now(),
    case when p_hora_dispositivo is not null
         then jsonb_build_object('hora_dispositivo', p_hora_dispositivo) else '{}'::jsonb end);
  return jsonb_build_object('etapa', p_etapa);
end $function$

;

CREATE OR REPLACE FUNCTION public.registrar_entrega_chofer(p_asignacion uuid, p_datos jsonb, p_hora_dispositivo timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  inv public.invitaciones_chofer;
  actual public.etapa_envio;
  r public.pruebas_entrega;
  v_id uuid;
begin
  -- Reintento (se perdió la respuesta): la prueba ya está registrada por este teléfono.
  select id into v_id from public.pruebas_entrega
   where asignacion_id = p_asignacion and registrado_por = auth.uid() and auth.uid() is not null;
  if v_id is not null then return jsonb_build_object('id', v_id, 'etapa', 'entregado', 'repetida', true); end if;

  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then raise exception 'Sin acceso a este viaje' using errcode = '42501'; end if;
  if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then raise exception 'Debe aceptar la política de rastreo primero'; end if;
  if not public.es_ultimo_tramo(p_asignacion) then
    raise exception 'Este camión entrega en el transbordo: la recepción la confirma el operador.';
  end if;
  select etapa into actual from public.asignaciones where id = p_asignacion for update;
  if actual not in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera') then
    raise exception 'No se puede pasar de "%" a "entregado"', actual;
  end if;
  if exists (select 1 from public.pruebas_entrega where asignacion_id = p_asignacion) then
    raise exception 'La entrega de este camión ya está registrada.';
  end if;

  r := public.datos_entrega(p_asignacion, p_datos, true);
  insert into public.pruebas_entrega (asignacion_id, recibido_por, presentacion, unidades_recibidas, kg_recibidos, kg_despachados,
                                      novedad, nota, foto_guia, sin_guia, fotos_novedad, hora_dispositivo, origen, registrado_por)
  values (p_asignacion, r.recibido_por, r.presentacion, r.unidades_recibidas, r.kg_recibidos, r.kg_despachados,
          r.novedad, r.nota, r.foto_guia, r.sin_guia, r.fotos_novedad, p_hora_dispositivo, 'chofer', auth.uid())
  returning id into v_id;

  perform public.aplicar_etapa(p_asignacion, 'entregado', 'chofer', now(),
    case when p_hora_dispositivo is not null then jsonb_build_object('hora_dispositivo', p_hora_dispositivo) else '{}'::jsonb end
    || jsonb_build_object('prueba_entrega', true));
  return jsonb_build_object('id', v_id, 'etapa', 'entregado');
end $function$

;

drop function if exists public.reportar_emergencia(uuid, text, double precision, double precision, integer);
CREATE FUNCTION public.reportar_emergencia(p_asignacion uuid, p_motivo text, p_lat double precision DEFAULT NULL::double precision, p_lon double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  inv public.invitaciones_chofer;
  a record;
  con_ubicacion boolean := p_lat is not null and p_lon is not null
                           and p_lat between -90 and 90 and p_lon between -180 and 180;
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_motivo is null or p_motivo not in ('accidente', 'robo', 'mecanica', 'salud', 'otro') then
    raise exception 'Motivo de emergencia no válido';
  end if;

  select etapa, emergencia_en, emergencia_motivo into a
    from public.asignaciones where id = p_asignacion for update;
  if a.etapa in ('entregado', 'cancelado') then
    raise exception 'Este viaje ya está cerrado.';
  end if;

  -- Si el chofer pulsa varias veces (o la app reintenta), no se duplica el aviso.
  if a.emergencia_en is not null and a.emergencia_motivo = p_motivo
     and a.emergencia_en > now() - interval '2 minutes' then
    return jsonb_build_object('ok', true, 'repetida', true);
  end if;

  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (p_asignacion, 'emergencia', 'chofer',
          jsonb_build_object('motivo', p_motivo)
            || case when con_ubicacion then jsonb_build_object('lat', p_lat, 'lon', p_lon) else '{}'::jsonb end,
          auth.uid());

  update public.asignaciones
     set emergencia_en = now(),
         emergencia_motivo = p_motivo,
         ultima_lat = case when con_ubicacion then p_lat else ultima_lat end,
         ultima_lon = case when con_ubicacion then p_lon else ultima_lon end,
         ultima_senal = case when con_ubicacion then now() else ultima_senal end
   where id = p_asignacion;

  return jsonb_build_object('ok', true, 'repetida', false);
end $function$

;
revoke all on function public.reportar_emergencia(uuid, text, double precision, double precision) from public, anon;
grant execute on function public.reportar_emergencia(uuid, text, double precision, double precision) to authenticated;
drop function if exists public.aviso_cierre_viaje(uuid, public.etapa_envio);
drop function if exists public.telefono_del_viaje(uuid);
notify pgrst, 'reload schema';
commit;
