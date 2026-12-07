-- Misiones · Entrega M2: app del chofer confiable (revisión de punta a punta del 7 de diciembre de 2026).
-- APP-3  el teléfono del viaje envía sus puntos guardados hasta 7 días después de la entrega o de la
--        cancelación (antes 48 h y solo entregas), y se corrige la hora de un teléfono con el reloj adelantado.
-- APP-4  «Iniciar viaje» y «Entregado» repetidos (se perdió la respuesta) responden «ok» en lugar de error.
-- APP-5  la entrega guardada sin señal se registra con la hora en que el chofer la confirmó.
-- APP-6  el salto imposible de GPS se marca antes de evaluar la llegada y el desvío.
-- APP-7  la emergencia enviada tarde guarda su hora real y no congela el mapa.
-- APP-10 el chofer recibe el motivo cuando despacho cancela su viaje.
-- APP-2  (señal sin puntos cada 10 minutos) no necesita cambios: registrar_posiciones_v2 ya acepta lotes vacíos.
-- No cambia ni borra datos. Reversión: supabase/revertir/20270618000100_misiones_m2.sql
begin;

-- ¿La sesión es el teléfono que hizo el viaje (la última activación de su código)? Sirve también
-- después de cerrar el viaje, cuando el código ya quedó revocado.
create or replace function public.telefono_del_viaje(p_asignacion uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and exists (
    select 1 from public.invitaciones_chofer i
     where i.asignacion_id = p_asignacion and i.usado_por = auth.uid()
       and i.usado_en = (select max(i2.usado_en) from public.invitaciones_chofer i2 where i2.asignacion_id = p_asignacion))
$$;
revoke all on function public.telefono_del_viaje(uuid) from public, anon, authenticated;

-- APP-10: si despacho canceló el viaje, la app recibe el motivo para mostrárselo al chofer.
create or replace function public.aviso_cierre_viaje(p_asignacion uuid, p_etapa public.etapa_envio)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when p_etapa = 'cancelado' then
    coalesce((select jsonb_build_object('cierre', jsonb_build_object(
                       'etapa', 'cancelado', 'en', e.ocurrido_en,
                       'nota', left(nullif(btrim(e.detalle ->> 'nota'), ''), 300)))
                from public.eventos e
               where e.asignacion_id = p_asignacion and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'cancelado'
               order by e.ocurrido_en desc limit 1),
             jsonb_build_object('cierre', jsonb_build_object('etapa', 'cancelado')))
  else '{}'::jsonb end
$$;
revoke all on function public.aviso_cierre_viaje(uuid, public.etapa_envio) from public, anon, authenticated;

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
  v_desfase bigint := 0;
begin
  -- M2 (APP-3): reloj del teléfono adelantado o atrasado. La app envía su hora actual (meta.ahora, en ms);
  -- si difiere más de 2 minutos de la del servidor, se corrige la hora de cada punto con esa diferencia
  -- (así los puntos «del futuro» ya no se descartan). Diferencias de más de 7 días no se corrigen.
  if jsonb_typeof(p_meta) = 'object' and jsonb_typeof(p_meta -> 'ahora') = 'number'
     and jsonb_typeof(p_lote) = 'array' then
    v_desfase := round(extract(epoch from now()) - (p_meta ->> 'ahora')::numeric / 1000);
    if abs(v_desfase) > 120 and abs(v_desfase) < 7 * 86400 then
      select coalesce(jsonb_agg(
               case when jsonb_typeof(e) = 'array' and jsonb_typeof(e -> 0) = 'number' and abs((e ->> 0)::numeric) < 1e11
                    then jsonb_set(e, '{0}', to_jsonb(floor((e ->> 0)::numeric)::bigint + v_desfase))
                    else e end order by n), '[]'::jsonb)
        into p_lote
        from jsonb_array_elements(p_lote) with ordinality as x(e, n);
    else
      v_desfase := 0;
    end if;
  end if;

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
    'desfase_s', v_desfase,
    'version_minima', coalesce((select valor #>> '{}' from public.configuracion where clave = 'app_chofer_version_minima'), '0.1.9'),
    'actualizacion_critica', coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'app_chofer_actualizacion_critica'), false)
  );
end $function$;

-- APP-4: si la respuesta se perdió y la app reintenta, la etapa ya registrada responde «ok».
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
    -- «Entregado» repetido: el código ya se revocó al cerrar, pero es el mismo teléfono y la misma etapa.
    select etapa into actual from public.asignaciones where id = p_asignacion;
    if actual = p_etapa and public.telefono_del_viaje(p_asignacion) then
      return jsonb_build_object('etapa', p_etapa, 'repetida', true);
    end if;
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if not public.consentimiento_viaje(inv.conductor_id, p_asignacion) then
    raise exception 'Debe aceptar la política de rastreo primero';
  end if;

  select etapa into actual from public.asignaciones where id = p_asignacion;
  if actual = p_etapa then
    return jsonb_build_object('etapa', p_etapa, 'repetida', true);
  end if;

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
end $function$;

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
  v_retraso integer;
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

  -- M2 (APP-5): entrega guardada sin señal. La app envía hace cuántos segundos la confirmó el chofer
  -- (no depende de que el reloj del teléfono esté en hora); se acepta hasta 3 días.
  v_retraso := case when jsonb_typeof(p_datos -> 'retraso_s') = 'number'
                    then least(greatest((p_datos ->> 'retraso_s')::numeric, 0), 3 * 86400)::integer else 0 end;
  perform public.aplicar_etapa(p_asignacion, 'entregado', 'chofer', now() - make_interval(secs => v_retraso),
    case when p_hora_dispositivo is not null then jsonb_build_object('hora_dispositivo', p_hora_dispositivo) else '{}'::jsonb end
    || jsonb_build_object('prueba_entrega', true)
    || case when v_retraso > 120 then jsonb_build_object('enviada_tarde', true, 'retraso_min', round(v_retraso / 60.0)) else '{}'::jsonb end);
  return jsonb_build_object('id', v_id, 'etapa', 'entregado');
end $function$;

-- APP-7: la emergencia guardada sin señal llega con su hora real. Se cambia la firma (parámetro nuevo
-- p_retraso_s con valor por defecto): las apps actuales llaman con 4 argumentos y siguen funcionando.
drop function if exists public.reportar_emergencia(uuid, text, double precision, double precision);
create function public.reportar_emergencia(p_asignacion uuid, p_motivo text, p_lat double precision DEFAULT NULL::double precision,
  p_lon double precision DEFAULT NULL::double precision, p_retraso_s integer DEFAULT NULL::integer)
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
  -- Hace cuántos segundos la pulsó el chofer (como mucho 24 h): no depende del reloj del teléfono.
  v_retraso integer := least(greatest(coalesce(p_retraso_s, 0), 0), 86400);
  v_momento timestamptz := now() - make_interval(secs => least(greatest(coalesce(p_retraso_s, 0), 0), 86400));
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_motivo is null or p_motivo not in ('accidente', 'robo', 'mecanica', 'salud', 'otro') then
    raise exception 'Motivo de emergencia no válido';
  end if;

  select etapa, emergencia_en, emergencia_motivo, ultima_senal into a
    from public.asignaciones where id = p_asignacion for update;
  if a.etapa in ('entregado', 'cancelado') then
    raise exception 'Este viaje ya está cerrado.';
  end if;

  -- Si el chofer pulsa varias veces (o la app reintenta), no se duplica el aviso.
  if a.emergencia_en is not null and a.emergencia_motivo = p_motivo
     and a.emergencia_en > now() - interval '2 minutes' then
    return jsonb_build_object('ok', true, 'repetida', true);
  end if;
  -- Reintento de un aviso guardado sin señal que ya llegó (misma hora y motivo).
  if v_retraso > 120 and exists (
       select 1 from public.eventos e
        where e.asignacion_id = p_asignacion and e.tipo = 'emergencia' and e.detalle ->> 'motivo' = p_motivo
          and e.ocurrido_en between v_momento - interval '3 minutes' and v_momento + interval '3 minutes') then
    return jsonb_build_object('ok', true, 'repetida', true);
  end if;

  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle, registrado_por)
  values (p_asignacion, 'emergencia', 'chofer', v_momento,
          jsonb_build_object('motivo', p_motivo)
            || case when con_ubicacion then jsonb_build_object('lat', p_lat, 'lon', p_lon) else '{}'::jsonb end
            || case when v_retraso > 120 then jsonb_build_object('enviada_tarde', true, 'retraso_min', round(v_retraso / 60.0)) else '{}'::jsonb end,
          auth.uid());

  -- La alerta se muestra ahora; la posición solo se actualiza si es más nueva que la última conocida
  -- (antes una emergencia vieja movía el camión hacia atrás y congelaba el mapa).
  update public.asignaciones
     set emergencia_en = now(),
         emergencia_motivo = p_motivo,
         ultima_lat = case when con_ubicacion and (a.ultima_senal is null or a.ultima_senal < v_momento) then p_lat else ultima_lat end,
         ultima_lon = case when con_ubicacion and (a.ultima_senal is null or a.ultima_senal < v_momento) then p_lon else ultima_lon end,
         ultima_senal = case when con_ubicacion and (a.ultima_senal is null or a.ultima_senal < v_momento) then v_momento else ultima_senal end
   where id = p_asignacion;

  return jsonb_build_object('ok', true, 'repetida', false);
end $function$;
revoke all on function public.reportar_emergencia(uuid, text, double precision, double precision, integer) from public, anon;
grant execute on function public.reportar_emergencia(uuid, text, double precision, double precision, integer) to authenticated;

notify pgrst, 'reload schema';
commit;
