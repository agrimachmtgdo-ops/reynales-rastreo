-- Reversión de 20270619000100_misiones_m3a.sql: vuelve las funciones a la versión de M2 y quita lo nuevo.
-- Las recepciones y entregas registradas se conservan; solo se pierden las columnas nuevas (precinto, ticket, conformidad).
begin;

drop trigger if exists recepciones_precinto on public.recepciones_transbordo;
drop trigger if exists pruebas_precinto on public.pruebas_entrega;
drop function if exists public.trg_precinto_llegada();
drop function if exists public.registrar_recepcion_despacho(uuid, jsonb);
drop function if exists public.chofer_llegue_transbordo(uuid, timestamptz);
drop function if exists public.recepcion_para_chofer(uuid);
drop function if exists public.chofer_conformidad_recepcion(uuid, boolean, text);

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

CREATE OR REPLACE FUNCTION public.operador_registrar_recepcion(p_asignacion uuid, p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  o public.operadores_transbordo := public.exigir_operador();
  a public.asignaciones;
  d jsonb := coalesce(p_datos, '{}'::jsonb);
  v_pres text := nullif(d ->> 'presentacion', '');
  v_unid integer := nullif(d ->> 'unidades', '')::integer;
  v_kg numeric;
  v_nov text := coalesce(nullif(d ->> 'novedad', ''), 'sin_novedad');
  v_nota text := nullif(btrim(coalesce(d ->> 'nota', '')), '');
  v_fotos text[] := coalesce(array(select jsonb_array_elements_text(coalesce(d -> 'fotos', '[]'::jsonb))), '{}');
  v_esp numeric;
  v_dif numeric;
begin
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null or public.operador_tramo_de(a.mision_id) is distinct from (coalesce(a.tramo, 1) + 1)::smallint then
    raise exception 'Este camión no entrega la carga a su empresa.' using errcode = '42501';
  end if;
  if exists (select 1 from public.recepciones_transbordo where asignacion_id = a.id) then
    raise exception 'La recepción de este camión ya está registrada. Pida a despacho cualquier corrección.';
  end if;
  if a.etapa in ('programado', 'cancelado') then
    raise exception 'Este camión todavía no inició el viaje (o fue cancelado). Consulte con despacho.';
  end if;
  if v_pres is not null and v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel', 'mixta') then
    raise exception 'Presentación no válida.';
  end if;
  if v_pres in ('saco_50', 'saco_40', 'big_bag_1200') and v_unid is null then
    raise exception 'Escriba cuántos sacos o big bags recibió.';
  end if;
  v_kg := public.kg_de_conteo(v_pres, v_unid, nullif(d ->> 'kg', '')::numeric);
  if v_kg is null or v_kg < 0 then raise exception 'Escriba los kilos que recibió.'; end if;
  if v_nov not in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra') then raise exception 'Novedad no válida.'; end if;
  if v_nov = 'otra' and length(coalesce(v_nota, '')) < 3 then raise exception 'Describa la novedad.'; end if;
  if cardinality(v_fotos) < 1 then raise exception 'Tome al menos una foto de la carga recibida.'; end if;
  if cardinality(v_fotos) > 4 then raise exception 'Hasta 4 fotos.'; end if;
  if not public.fotos_transbordo_validas(a.mision_id, v_fotos) then raise exception 'Fotos no válidas para esta carga.'; end if;

  v_esp := (public.carga_esperada(a.id) ->> 'kg')::numeric;
  v_dif := case when coalesce(v_esp, 0) > 0 then (v_kg - v_esp) / v_esp * 100 end;
  if v_dif is not null and v_dif < -public.tolerancia_entrega_pct() and v_nov = 'sin_novedad' then
    raise exception 'Recibió menos de lo que salió (% kg de % kg): marque la novedad «Faltante» o revise el conteo.',
      round(v_kg), round(v_esp);
  end if;

  insert into public.recepciones_transbordo (asignacion_id, presentacion, unidades, kg_recibidos, kg_esperados, novedad, nota, fotos, operador_id)
  values (a.id, v_pres, v_unid, v_kg, v_esp, v_nov, v_nota, v_fotos, o.id);

  if v_dif is not null and abs(v_dif) > public.tolerancia_entrega_pct() then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (a.id, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_transbordo', 'operador', o.nombre, 'kg_esperados', v_esp,
                               'kg_recibidos', v_kg, 'diferencia_kg', v_kg - v_esp, 'novedad', v_nov, 'nota', v_nota));
  end if;

  if a.etapa <> 'entregado' then
    perform public.aplicar_etapa(a.id, 'entregado', 'sistema', now(),
      jsonb_build_object('motivo', 'recibido_en_transbordo', 'operador', o.nombre, 'kg_recibidos', v_kg,
                         'novedad', v_nov, 'nota', v_nota));
  end if;
  perform public.revisar_diferencia_tramo(a.mision_id, (coalesce(a.tramo, 1) + 1)::smallint, a.id);
  return jsonb_build_object('kg_esperados', v_esp, 'kg_recibidos', v_kg, 'diferencia_pct', round(v_dif, 2));
end $function$;

CREATE OR REPLACE FUNCTION public.revisar_diferencia_tramo(p_mision uuid, p_tramo smallint, p_asignacion uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cargado numeric;
  v_recibido numeric;
  v_faltan int;
begin
  select count(*) filter (where c.id is null), sum(c.kg) into v_faltan, v_cargado
    from public.asignaciones a left join public.conteos_transbordo c on c.asignacion_id = a.id
   where a.mision_id = p_mision and a.tramo = p_tramo and a.etapa <> 'cancelado';
  if v_faltan > 0 or v_cargado is null then return; end if;
  select count(*) filter (where r.id is null), sum(r.kg_recibidos) into v_faltan, v_recibido
    from public.asignaciones a left join public.recepciones_transbordo r on r.asignacion_id = a.id
   where a.mision_id = p_mision and coalesce(a.tramo, 1) = p_tramo - 1 and a.etapa <> 'cancelado';
  if v_faltan > 0 or coalesce(v_recibido, 0) <= 0 then return; end if;
  if abs(v_cargado - v_recibido) / v_recibido * 100 > public.tolerancia_entrega_pct()
     and not exists (select 1 from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
                      where a.mision_id = p_mision and e.detalle ->> 'motivo' = 'diferencia_carga_transbordo'
                        and (e.detalle ->> 'kg_cargados')::numeric = v_cargado
                        and (e.detalle ->> 'kg_recibidos')::numeric = v_recibido) then
    insert into public.eventos (asignacion_id, tipo, origen, detalle)
    values (p_asignacion, 'incidencia', 'sistema',
            jsonb_build_object('motivo', 'diferencia_carga_transbordo', 'tramo', p_tramo,
                               'kg_recibidos', v_recibido, 'kg_cargados', v_cargado,
                               'diferencia_kg', v_cargado - v_recibido));
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.trg_llegada_destino()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  a record;
begin
  if new.simulada then return null; end if;
  select x.id, x.etapa, x.llegada_destino, u.punto
    into a
    from public.asignaciones x
    join public.misiones m on m.id = x.mision_id
    join public.ubicaciones u on u.id = m.destino_id
   where x.id = new.asignacion_id;
  if a.id is null or a.etapa in ('programado', 'cancelado') then return null; end if;
  if a.llegada_destino is not null and a.llegada_destino <= new.capturado_en then return null; end if;
  if not extensions.st_dwithin(new.punto, a.punto, public.radio_llegada_destino_m()) then return null; end if;
  if not public.es_ultimo_tramo(a.id) then return null; end if;
  -- Una ubicación de antes de iniciar el viaje (llegada tarde por falta de señal) no cuenta.
  if new.capturado_en < coalesce(public.inicio_viaje(a.id), '-infinity') then return null; end if;
  update public.asignaciones set llegada_destino = new.capturado_en where id = a.id;
  if a.llegada_destino is null then
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
            jsonb_build_object('motivo', 'llegada_destino', 'automatica', true));
  end if;
  return null;
end $function$;

CREATE OR REPLACE FUNCTION public.resumen_viaje(p_asignacion uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'asignacion_id', a.id,
    'mision_codigo', m.codigo,
    'etapa', a.etapa,
    'tramo', a.tramo,
    'transbordo', sig.id is not null,
    'origen', case when a.tramo > 1 then coalesce(ti.lugar_inicio, 'Punto de transbordo') else o.nombre end,
    'destino', case when sig.id is not null
                    then 'Transbordo: ' || coalesce(sig.lugar_inicio, 'lugar indicado por despacho')
                    else d.nombre || coalesce(' (' || d.ciudad || ')', '') end,
    'destino_pais', case when sig.id is not null then 'BO' else d.pais end,
    'placa', v.placa,
    'conductor', c.nombre,
    'telefono_coordinador', m.telefono_coordinador,
    'requiere_consentimiento', not public.consentimiento_viaje(a.conductor_id, a.id),
    'politica', (select jsonb_build_object('version', p.version, 'texto', p.texto, 'resumen', to_jsonb(p.resumen))
                   from public.politica_vigente() p),
    -- A3: a dónde lleva «Cómo llegar» y dónde avisa «Está llegando» (2 km).
    'llegar', case
      when sig.id is null then jsonb_build_object(
        'lat', extensions.st_y(d.punto::extensions.geometry), 'lon', extensions.st_x(d.punto::extensions.geometry),
        'texto', d.nombre || coalesce(', ' || d.ciudad, ''))
      when ut.id is not null then jsonb_build_object(
        'lat', extensions.st_y(ut.punto::extensions.geometry), 'lon', extensions.st_x(ut.punto::extensions.geometry),
        'texto', ut.nombre || coalesce(', ' || ut.ciudad, ''))
      when sig.lugar_inicio is not null then jsonb_build_object('lat', null, 'lon', null, 'texto', sig.lugar_inicio || ', Bolivia')
    end,
    'llegada_m', 2000
  )
  from public.asignaciones a
  join public.misiones m on m.id = a.mision_id
  join public.ubicaciones o on o.id = m.origen_id
  join public.ubicaciones d on d.id = m.destino_id
  join public.vehiculos v on v.id = a.vehiculo_id
  join public.conductores c on c.id = a.conductor_id
  left join public.tramos ti on ti.mision_id = m.id and ti.numero = a.tramo
  left join public.tramos sig on sig.mision_id = m.id and sig.numero = a.tramo + 1
  left join public.ubicaciones ut on ut.id = sig.ubicacion_id and ut.punto is not null
  where a.id = p_asignacion
$function$;

CREATE OR REPLACE FUNCTION public.carga_para_entrega(p_asignacion uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare inv public.invitaciones_chofer := public.invitacion_de_sesion(p_asignacion);
begin
  if inv.id is null then raise exception 'Sin acceso a este viaje' using errcode = '42501'; end if;
  return public.carga_esperada(p_asignacion)
         || jsonb_build_object('mision_id', (select mision_id from public.asignaciones where id = p_asignacion),
                               'ultimo_tramo', public.es_ultimo_tramo(p_asignacion),
                               'tolerancia_pct', coalesce((select (valor #>> '{}')::numeric from public.configuracion
                                                            where clave = 'entrega_tolerancia_pct'), 0.5));
end $function$;

CREATE OR REPLACE FUNCTION public.datos_entrega(p_asignacion uuid, p_datos jsonb, p_con_fotos boolean)
 RETURNS pruebas_entrega
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  esp jsonb := public.carga_esperada(p_asignacion);
  r public.pruebas_entrega;
  v_kg_unidad numeric;
  v_tol numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'entrega_tolerancia_pct'), 0.5);
  v_completo boolean;
  f text;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  if coalesce(jsonb_typeof(p_datos), '') <> 'object' then raise exception 'Complete los datos de la entrega.'; end if;
  r.asignacion_id := p_asignacion;
  r.recibido_por := btrim(coalesce(p_datos ->> 'recibido_por', ''));
  if length(r.recibido_por) < 2 then raise exception 'Escriba quién recibió la carga.'; end if;
  if length(r.recibido_por) > 120 then raise exception 'El nombre de quien recibe tiene hasta 120 caracteres.'; end if;

  r.presentacion := esp ->> 'presentacion';
  r.kg_despachados := (esp ->> 'kg')::numeric;
  v_kg_unidad := public.kg_por_unidad(r.presentacion);
  v_completo := coalesce((p_datos ->> 'completo')::boolean, false);
  if v_completo and r.kg_despachados is null then
    raise exception 'No hay peso de salida para este camión: escriba la cantidad recibida.';
  end if;
  if v_completo then
    r.unidades_recibidas := (esp ->> 'unidades')::int;
    r.kg_recibidos := r.kg_despachados;
  elsif v_kg_unidad is not null and coalesce(jsonb_typeof(p_datos -> 'unidades'), '') = 'number' then
    r.unidades_recibidas := (p_datos ->> 'unidades')::numeric;
    if r.unidades_recibidas::numeric <> (p_datos ->> 'unidades')::numeric or r.unidades_recibidas < 0 or r.unidades_recibidas > 5000 then
      raise exception 'Escriba cuántas unidades recibieron (número entero).';
    end if;
    r.kg_recibidos := r.unidades_recibidas * v_kg_unidad;
  elsif coalesce(jsonb_typeof(p_datos -> 'kg'), '') = 'number' then
    r.kg_recibidos := round((p_datos ->> 'kg')::numeric, 1);
    if r.kg_recibidos < 0 or r.kg_recibidos > 60000 then raise exception 'Los kg recibidos deben estar entre 0 y 60.000.'; end if;
  else
    raise exception 'Escriba la cantidad recibida.';
  end if;

  r.novedad := coalesce(nullif(p_datos ->> 'novedad', ''), 'sin_novedad');
  if r.novedad not in ('sin_novedad', 'faltante', 'dano', 'humedad', 'otra') then raise exception 'Novedad no válida.'; end if;
  r.nota := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  if length(r.nota) > 300 then raise exception 'La nota tiene hasta 300 caracteres.'; end if;
  if r.novedad = 'otra' and length(coalesce(r.nota, '')) < 3 then raise exception 'Describa la novedad.'; end if;
  if r.novedad = 'sin_novedad' and r.kg_despachados is not null
     and r.kg_recibidos < r.kg_despachados * (1 - v_tol / 100) then
    raise exception 'Recibieron menos de lo despachado: marque la novedad «Faltante».';
  end if;

  r.foto_guia := nullif(p_datos ->> 'foto_guia', '');
  r.sin_guia := coalesce((p_datos ->> 'sin_guia')::boolean, false);
  r.fotos_novedad := coalesce((select array_agg(x) from jsonb_array_elements_text(
                       case when jsonb_typeof(p_datos -> 'fotos_novedad') = 'array' then p_datos -> 'fotos_novedad' else '[]' end) x), '{}');
  if cardinality(r.fotos_novedad) > 2 then raise exception 'Hasta 2 fotos de la novedad.'; end if;
  if p_con_fotos then
    if r.foto_guia is null and not r.sin_guia then
      raise exception 'Tome la foto de la guía firmada, o indique que no le dieron guía.';
    end if;
    if r.foto_guia is not null and r.sin_guia then r.sin_guia := false; end if;
  elsif r.foto_guia is not null or cardinality(r.fotos_novedad) > 0 then
    raise exception 'Desde el panel, la guía firmada se sube en Documentos.';
  end if;
  foreach f in array array_remove(r.fotos_novedad || r.foto_guia, null) loop
    if f not like a.mision_id::text || '/entrega-%' or f ~ '\.\.' then raise exception 'Fotos no válidas para este camión.'; end if;
  end loop;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.registrar_entrega_despacho(p_asignacion uuid, p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  previa public.pruebas_entrega;
  r public.pruebas_entrega;
  v_id uuid;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran la entrega.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa <> 'entregado' then raise exception 'Primero marque el camión como entregado.'; end if;
  if not public.es_ultimo_tramo(p_asignacion) then
    raise exception 'Este camión entrega en el transbordo: la recepción la confirma el operador.';
  end if;
  select * into previa from public.pruebas_entrega where asignacion_id = p_asignacion;
  if previa.origen = 'chofer' then raise exception 'El chofer ya registró la prueba de entrega de este camión.'; end if;

  r := public.datos_entrega(p_asignacion, p_datos, false);
  if previa.id is null then
    insert into public.pruebas_entrega (asignacion_id, recibido_por, presentacion, unidades_recibidas, kg_recibidos, kg_despachados,
                                        novedad, nota, origen, registrado_por)
    values (p_asignacion, r.recibido_por, r.presentacion, r.unidades_recibidas, r.kg_recibidos, r.kg_despachados,
            r.novedad, r.nota, 'logistica', auth.uid())
    returning id into v_id;
  else
    update public.pruebas_entrega
       set recibido_por = r.recibido_por, presentacion = r.presentacion, unidades_recibidas = r.unidades_recibidas,
           kg_recibidos = r.kg_recibidos, kg_despachados = r.kg_despachados, novedad = r.novedad, nota = r.nota,
           registrado_por = auth.uid()
     where id = previa.id
    returning id into v_id;
  end if;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.foto_entrega_subida(p_asignacion uuid, p_ruta text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'storage'
AS $function$
declare
  pe public.pruebas_entrega;
  a public.asignaciones;
  v_personal uuid := (select id from public.usuarios where id = auth.uid());
begin
  select * into pe from public.pruebas_entrega where asignacion_id = p_asignacion for update;
  if pe.id is null then raise exception 'Este camión no tiene prueba de entrega.'; end if;
  if not ((pe.registrado_por = auth.uid() and auth.uid() is not null) or public.puede_editar()) then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  if p_ruta is distinct from pe.foto_guia and not (p_ruta = any (pe.fotos_novedad)) then
    raise exception 'Esa foto no es de esta entrega.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'documentos' and name = p_ruta) then
    raise exception 'El archivo no se subió. Intente de nuevo.';
  end if;
  if p_ruta = any (pe.fotos_subidas) then return; end if;
  update public.pruebas_entrega set fotos_subidas = fotos_subidas || p_ruta where id = pe.id;
  if p_ruta = pe.foto_guia and not exists (select 1 from public.documentos where ruta_archivo = p_ruta) then
    select * into a from public.asignaciones where id = p_asignacion;
    insert into public.documentos (mision_id, asignacion_id, tipo, etiqueta, ruta_archivo, nombre_original, subido_por, tipo_mime)
    values (a.mision_id, a.id, 'otro', 'guia_firmada', p_ruta, 'Guía firmada (foto del chofer)', v_personal, 'image/jpeg');
  end if;
end $function$;

CREATE OR REPLACE FUNCTION public.recalcular_etapa_mision(p_mision uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ultimo smallint := public.ultimo_tramo(p_mision);
  activo smallint;
  movimiento public.etapa_envio;
  hay_programados boolean;
  entregados int;
  total int;
  nueva public.etapa_envio;
begin
  select coalesce(max(tramo) filter (where etapa not in ('programado', 'cancelado')), 1)
    into activo from public.asignaciones where mision_id = p_mision;

  select min(etapa) filter (where etapa not in ('programado', 'entregado', 'cancelado')),
         coalesce(bool_or(etapa = 'programado'), false),
         count(*) filter (where etapa = 'entregado'),
         count(*)
    into movimiento, hay_programados, entregados, total
    from public.asignaciones where mision_id = p_mision and tramo = activo;

  if activo = 1 then
    nueva := case
      when hay_programados then 'programado'
      when movimiento is not null then movimiento
      when entregados > 0 and activo < ultimo then 'en_ruta'   -- en transbordo
      when entregados > 0 then 'entregado'
      when total > 0 then 'cancelado'
      else 'programado'
    end;
  else
    -- Tramos 2 y 3: la carga ya viene en camino, la misión nunca vuelve atrás de «En ruta».
    nueva := case
      when movimiento is not null then greatest(movimiento, 'en_ruta'::public.etapa_envio)
      when hay_programados then 'en_ruta'
      when entregados > 0 and activo = ultimo then 'entregado'
      else 'en_ruta'
    end;
  end if;

  update public.misiones set etapa = nueva where id = p_mision and etapa is distinct from nueva;
end $function$;

drop function if exists public.registrar_recepcion_transbordo(uuid, jsonb, uuid, text);
drop function if exists public.precintos_camion(uuid);
drop function if exists public.tolerancia_transbordo_pct();

alter table public.pruebas_entrega
  drop column if exists precinto_estado, drop column if exists precinto_leido, drop column if exists precinto_foto;
alter table public.recepciones_transbordo
  drop column if exists precinto_estado, drop column if exists precinto_leido, drop column if exists precinto_foto,
  drop column if exists ticket_balanza, drop column if exists ticket_foto, drop column if exists origen,
  drop column if exists registrado_por, drop column if exists conforme_chofer, drop column if exists conforme_nota,
  drop column if exists conforme_en;
alter table public.asignaciones drop column if exists llegada_transbordo;
delete from public.configuracion where clave = 'transbordo_tolerancia_granel_pct';

notify pgrst, 'reload schema';
commit;
