-- Misiones · Entrega M1: seguridad e integridad (revisión de punta a punta del 7 de diciembre de 2026).
-- QA-1  el panel escribe solo las columnas que edita; una misión con camiones no se borra.
-- QA-2  no se agregan camiones a misiones cerradas ni a envíos cumplidos o cancelados.
-- QA-3  el comercial deja de ver expediente, recorrido, ruta y tablero de clientes ajenos.
-- QA-7  cerrar o cancelar un camión a mano exige el motivo.
-- QA-8  la llegada a destino no puede ser anterior a la salida del camión.
-- LOG-5 la misión manual («Nueva misión») pide el motivo «fuera de programa» (marca visible).
-- QA-14 un doble envío del formulario no crea dos misiones.
-- APP-1 publicar una política nueva no corta los viajes ya iniciados: se pide en el viaje siguiente.
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270616000100_misiones_m1.sql
begin;

alter table public.misiones
  add column if not exists fuera_programa_motivo text
    check (fuera_programa_motivo is null or length(fuera_programa_motivo) between 5 and 300),
  add column if not exists clave_alta uuid;
comment on column public.misiones.fuera_programa_motivo is
  'Motivo de una misión creada a mano, sin envío del Programa (M1, LOG-5). Null en las del Programa y en las anteriores a la regla.';
comment on column public.misiones.clave_alta is
  'Clave del formulario «Nueva misión»: el mismo envío repetido devuelve la misión ya creada (M1, QA-14).';
create unique index if not exists misiones_clave_alta on public.misiones (clave_alta) where clave_alta is not null;

-- QA-1: el panel solo cambia estos datos de la misión; la etapa, el envío, el cliente y el código
-- los mueven las funciones del sistema (que no dependen de estos permisos).
revoke update on table public.misiones from authenticated, anon;
grant update (factura, guia, dex, producto_id, tonelaje_objetivo, telefono_coordinador, notas, entrega_comprometida)
  on table public.misiones to authenticated;
revoke update on table public.tramos from authenticated, anon;
grant update (transportista_id, lugar_inicio, ubicacion_id) on table public.tramos to authenticated;

drop policy if exists misiones_borrar on public.misiones;
create policy misiones_borrar on public.misiones for delete
  using (public.puede_editar()
         and not exists (select 1 from public.asignaciones a where a.mision_id = misiones.id));

-- QA-2: ¿se puede agregar un camión a esta misión?
create or replace function public.validar_mision_abierta(p_mision uuid)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_etapa public.etapa_envio;
  v_envio uuid;
  v_estado text;
begin
  select m.etapa, m.envio_id, e.estado into v_etapa, v_envio, v_estado
    from public.misiones m left join public.programa_envios e on e.id = m.envio_id
   where m.id = p_mision;
  if v_etapa = 'cancelado' then
    raise exception 'La misión está cancelada: no se le agregan camiones. Si el viaje sigue, créelo de nuevo desde el Programa.'
      using errcode = '22023';
  end if;
  if v_estado in ('cumplido', 'cancelado') then
    raise exception 'El envío del Programa ya está %: no se le agregan camiones.',
      case v_estado when 'cumplido' then 'cumplido' else 'cancelado' end using errcode = '22023';
  end if;
  if v_envio is null and v_etapa = 'entregado' then
    raise exception 'La misión ya fue entregada: no se le agregan camiones.' using errcode = '22023';
  end if;
end $$;
revoke execute on function public.validar_mision_abierta(uuid) from public, anon, authenticated;

-- APP-1: el viaje ya iniciado sigue con la política que el chofer aceptó; la nueva se pide al iniciar el siguiente.
create or replace function public.consentimiento_viaje(p_conductor uuid, p_asignacion uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.tiene_consentimiento(p_conductor)
      or (exists (select 1 from public.consentimientos c where c.conductor_id = p_conductor)
          and exists (select 1 from public.asignaciones a where a.id = p_asignacion and a.etapa <> 'programado'))
$$;
revoke execute on function public.consentimiento_viaje(uuid, uuid) from public, anon, authenticated;

-- QA-2: camiones solo en misiones abiertas
CREATE OR REPLACE FUNCTION public.trg_validar_tramo_camion()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  fabrica numeric;
  declaradas numeric;
begin
  -- M1 (QA-2): un camión nuevo no reabre una misión cerrada ni un envío cumplido o cancelado.
  if tg_op = 'INSERT' then
    perform public.validar_mision_abierta(new.mision_id);
  end if;
  if new.tramo > public.ultimo_tramo(new.mision_id) then
    raise exception 'La misión no tiene tramo %. Agregue primero el transbordo.', new.tramo;
  end if;
  if new.tramo > 1 and new.toneladas_cargadas is not null
     and (tg_op = 'INSERT' or new.toneladas_cargadas is distinct from old.toneladas_cargadas) then
    raise exception 'En el tramo % anote las toneladas declaradas: el peso de balanza se registra solo en fábrica (tramo 1).', new.tramo;
  end if;
  if new.tramo = 1 and new.toneladas_declaradas is not null then
    raise exception 'Las toneladas declaradas son solo para camiones después del transbordo.';
  end if;
  if new.tramo > 1 and new.toneladas_declaradas is not null and new.etapa <> 'cancelado' then
    select sum(toneladas_cargadas) into fabrica
      from public.asignaciones where mision_id = new.mision_id and tramo = 1 and etapa <> 'cancelado';
    select coalesce(sum(toneladas_declaradas), 0) + new.toneladas_declaradas into declaradas
      from public.asignaciones
     where mision_id = new.mision_id and tramo = new.tramo and etapa <> 'cancelado' and id <> new.id;
    if fabrica > 0 and declaradas > fabrica * 1.005 then
      raise exception 'Las toneladas declaradas del tramo % sumarían % TN y superan en más de 0,5 %% las % TN pesadas en fábrica.',
        new.tramo, declaradas, fabrica;
    end if;
  end if;
  return new;
end $function$;

-- QA-7: motivo obligatorio
CREATE OR REPLACE FUNCTION public.cambiar_etapa_manual(p_asignacion uuid, p_etapa etapa_envio, p_nota text DEFAULT NULL::text)
 RETURNS etapa_envio
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_otra text;
begin
  if not public.puede_editar() then
    raise exception 'No tiene permiso para cambiar etapas' using errcode = '42501';
  end if;
  -- M1 (QA-7): cerrar o cancelar a mano deja siempre el motivo en el historial.
  if p_etapa in ('entregado', 'cancelado') and length(trim(coalesce(p_nota, ''))) < 5 then
    raise exception 'Escriba el motivo (al menos 5 letras): queda en el historial del camión.' using errcode = '22023';
  end if;
  -- M1 (QA-6): reabrir un camión de una misión cancelada cuyo envío ya tiene otra misión da un mensaje claro.
  if p_etapa <> 'cancelado' then
    select o.codigo into v_otra
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      join public.misiones o on o.envio_id = m.envio_id and o.id <> m.id and o.etapa <> 'cancelado'
     where a.id = p_asignacion and m.etapa = 'cancelado'
     limit 1;
    if v_otra is not null then
      raise exception 'Este envío ya sigue en la misión %: no se reabre la misión cancelada.', v_otra using errcode = '22023';
    end if;
  end if;
  return public.aplicar_etapa(p_asignacion, p_etapa, 'despacho', now(),
                              jsonb_build_object('nota', p_nota));
end $function$;

-- QA-8: llegada después de la salida
CREATE OR REPLACE FUNCTION public.registrar_llegada_destino(p_asignacion uuid, p_momento timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
  v_salida timestamptz;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran la llegada a destino.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa in ('programado', 'cancelado') then raise exception 'El camión todavía no salió (o fue anulado).'; end if;
  if not public.es_ultimo_tramo(a.id) then
    raise exception 'La llegada a destino es solo para los camiones que llevan la carga al cliente.';
  end if;
  -- M1 (QA-8): un error de mes o de año no puede dejar la entrega «a tiempo».
  select min(e.ocurrido_en) into v_salida
    from public.eventos e
   where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva in ('cargado', 'en_ruta');
  if v_salida is not null and v_momento < v_salida then
    raise exception 'La llegada (%) es anterior a la salida del camión (%). Revise la fecha.',
      to_char(v_momento at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'),
      to_char(v_salida at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI') using errcode = '22023';
  end if;
  update public.asignaciones set llegada_destino = v_momento where id = a.id;
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (a.id, 'nota', 'despacho', v_momento,
          jsonb_build_object('motivo', 'llegada_destino', 'automatica', false, 'anterior', a.llegada_destino));
end $function$;

-- LOG-5 / QA-14: alta manual con motivo y sin duplicados
CREATE OR REPLACE FUNCTION public.crear_mision_completa(p_mision jsonb, p_asignacion jsonb, p_tramo2 jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  m public.misiones;
  v_clave uuid := nullif(p_mision ->> 'clave_alta', '')::uuid;
  v_motivo text := nullif(trim(coalesce(p_mision ->> 'fuera_programa_motivo', '')), '');
begin
  -- M1 (QA-14): un doble clic o un reintento con la misma clave devuelve la misión ya creada.
  if v_clave is not null then
    select * into m from public.misiones where clave_alta = v_clave;
    if m.id is not null then
      return jsonb_build_object('id', m.id, 'codigo', m.codigo, 'repetida', true);
    end if;
  end if;
  -- M1 (LOG-5): las misiones de un pedido se crean desde el Programa; aquí solo con motivo.
  if v_motivo is null or length(v_motivo) < 5 then
    raise exception 'Escriba por qué este viaje va fuera del Programa (al menos 5 letras).' using errcode = '22023';
  end if;
  insert into public.misiones (cliente_id, origen_id, destino_id, factura, guia, dex, producto_id,
                               tonelaje_objetivo, telefono_coordinador, notas, entrega_comprometida,
                               fuera_programa_motivo, clave_alta)
  values ((p_mision ->> 'cliente_id')::uuid, (p_mision ->> 'origen_id')::uuid, (p_mision ->> 'destino_id')::uuid,
          p_mision ->> 'factura', p_mision ->> 'guia', p_mision ->> 'dex', (p_mision ->> 'producto_id')::uuid,
          (p_mision ->> 'tonelaje_objetivo')::numeric, p_mision ->> 'telefono_coordinador', p_mision ->> 'notas',
          (p_mision ->> 'entrega_comprometida')::timestamptz,
          left(v_motivo, 300), v_clave)
  returning * into m;

  if p_tramo2 is not null then
    insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio)
    values (m.id, 2, (p_tramo2 ->> 'transportista_id')::uuid, p_tramo2 ->> 'lugar_inicio');
  end if;

  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_cargadas)
  values (m.id, (p_asignacion ->> 'transportista_id')::uuid, (p_asignacion ->> 'conductor_id')::uuid,
          (p_asignacion ->> 'vehiculo_id')::uuid, 1, (p_asignacion ->> 'toneladas_cargadas')::numeric);

  return jsonb_build_object('id', m.id, 'codigo', m.codigo);
end $function$;

-- QA-3: expediente
CREATE OR REPLACE FUNCTION public.expediente_mision(p_mision uuid)
 RETURNS TABLE(documento text, momento text, asignacion_id uuid, placa text, tiene boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.es_personal() and public.operador_tramo_de(p_mision) is null then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  -- M1 (QA-3): el comercial solo ve el expediente de sus clientes.
  if public.es_personal() and public.solo_clientes_propios() and not public.mision_propia(p_mision)
     and public.operador_tramo_de(p_mision) is null then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
    select e.* from public.expediente_calcular(p_mision) e
     order by case e.momento when 'salida_fabrica' then 1 when 'salida_transbordo' then 2 when 'entrega' then 3 else 4 end,
              e.documento, e.placa nulls first;
end $function$;

-- QA-3: recorrido
CREATE OR REPLACE FUNCTION public.recorrido_por_tramos(p_asignacion uuid, p_desde timestamp with time zone DEFAULT NULL::timestamp with time zone, p_tolerancia_m numeric DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  c_corredor constant double precision := 300;   -- m: más cerca que esto, va por la ruta
  c_hueco constant interval := interval '10 minutes';
  c_salto constant double precision := 3000;     -- m entre dos puntos: siempre es hueco
  c_quieto constant double precision := 500;     -- m: menos que esto, una pausa larga no es hueco (estacionado)
  c_retroceso constant double precision := 500;  -- m hacia atrás por la ruta que se toleran (ruido del GPS)
  c_vel_max constant double precision := 150;    -- km/h
  v_tol double precision := greatest(coalesce(p_tolerancia_m, 25), 1) / 111320.0;
  v_ruta uuid;
  v_linea geometry;
  v_geog geography;
  v_largo double precision;
  r record;
  v_prev geometry;
  v_prev_t timestamptz;
  v_prev_f double precision;
  v_f double precision;
  v_punto geometry;
  v_d double precision;
  v_dt double precision;
  v_rechazos integer := 0;
  v_hueco boolean;
  v_tipo text;
  v_pieza geometry;
  v_tipo_actual text;
  v_piezas geometry[] := '{}';
  v_salida jsonb := '[]'::jsonb;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  -- M1 (QA-3): el comercial solo ve el recorrido de los camiones de sus clientes.
  if public.solo_clientes_propios() and not public.asignacion_propia(p_asignacion) then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;

  v_ruta := public.ruta_referencia_camion(p_asignacion);
  if v_ruta is not null then
    -- Trazado algo simplificado (≈ 10 m): mismo dibujo, menos vértices para ubicar cada punto.
    select st_simplifypreservetopology(t.trazado::geometry, 0.0001) into v_linea from public.ruta_del_camion(p_asignacion, false, null) t;
    v_geog := v_linea::geography;
    v_largo := st_length(v_geog);
    if coalesce(v_largo, 0) <= 0 then
      v_linea := null;
    end if;
  end if;

  for r in
    select p.punto::geometry as g, p.capturado_en as t
      from public.posiciones p
     where p.asignacion_id = p_asignacion and not p.simulada
       and (p_desde is null or p.capturado_en >= p_desde)
     order by p.capturado_en
  loop
    v_f := case when v_linea is not null and st_dwithin(v_geog, r.g::geography, c_corredor)
                then st_linelocatepoint(v_linea, r.g) end;

    if v_prev is null then
      v_prev := case when v_f is not null then st_lineinterpolatepoint(v_linea, v_f) else r.g end;
      v_prev_t := r.t;
      v_prev_f := v_f;
      continue;
    end if;

    v_d := st_distance(v_prev::geography, r.g::geography);
    v_dt := greatest(extract(epoch from r.t - v_prev_t), 1);
    -- Punto imposible (salto a más de 150 km/h): se descarta, salvo que se repita.
    if v_d > 1000 and v_d / v_dt * 3.6 > c_vel_max and v_rechazos < 3 then
      v_rechazos := v_rechazos + 1;
      continue;
    end if;
    v_rechazos := 0;

    v_hueco := v_d > c_salto or (r.t - v_prev_t > c_hueco and v_d > c_quieto);
    if v_prev_f is not null and v_f is not null and (v_f - v_prev_f) * v_largo > -c_retroceso then
      -- Sobre la ruta: se avanza por el trazado (sin retroceder por el ruido del GPS).
      v_f := greatest(v_f, v_prev_f);
      v_tipo := case when v_hueco then 'hueco' else 'ruta' end;
      v_pieza := case when v_f > v_prev_f then st_linesubstring(v_linea, v_prev_f, v_f) end;
      v_punto := st_lineinterpolatepoint(v_linea, v_f);
    else
      v_punto := case when v_f is not null then st_lineinterpolatepoint(v_linea, v_f) else r.g end;
      v_tipo := case when v_hueco then 'hueco' else 'gps' end;
      v_pieza := case when not st_equals(v_prev, v_punto) then st_makeline(v_prev, v_punto) end;
    end if;

    if v_pieza is not null and st_npoints(v_pieza) >= 2 then
      if v_tipo_actual is distinct from v_tipo and cardinality(v_piezas) > 0 then
        v_salida := v_salida || jsonb_build_array(public.tramo_recorrido_json(v_tipo_actual, v_piezas, v_tol));
        v_piezas := '{}';
      end if;
      v_tipo_actual := v_tipo;
      v_piezas := v_piezas || v_pieza;
    end if;

    v_prev := v_punto;
    v_prev_t := r.t;
    v_prev_f := v_f;
  end loop;

  if cardinality(v_piezas) > 0 then
    v_salida := v_salida || jsonb_build_array(public.tramo_recorrido_json(v_tipo_actual, v_piezas, v_tol));
  end if;
  return v_salida;
end $function$;

-- QA-3: ruta de la misión
CREATE OR REPLACE FUNCTION public.ruta_mision(p_mision uuid, p_tolerancia_m numeric DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_resultado jsonb;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  -- M1 (QA-3): el comercial solo ve la ruta de las misiones de sus clientes.
  if public.solo_clientes_propios() and not public.mision_propia(p_mision) then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.misiones where id = p_mision) then
    return null;
  end if;

  with camiones as (
    select a.id, a.etapa,
           case when a.ultima_lat is not null and a.ultima_lon is not null
                then st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography end as pos
      from public.asignaciones a
     where a.mision_id = p_mision and a.etapa <> 'cancelado'
  ),
  eleccion as (
    select c.id, c.etapa, c.pos, r.id as ruta_id, r.nombre, r.perfil, r.trazado, r.distancia_km,
           r.duracion_min, r.trazado_vencido, r.tipo, r.partes
      from camiones c
      left join lateral public.ruta_del_camion(c.id, true, c.pos) r on true
  ),
  avance as (
    select e.id, e.ruta_id, e.etapa, e.distancia_km,
           case when e.ruta_id is not null and e.pos is not null
                then st_linelocatepoint(e.trazado::geometry, e.pos::geometry) end as fraccion,
           case when e.ruta_id is not null and e.pos is not null
                then st_distance(e.trazado, e.pos) / 1000.0 end as fuera_km
      from eleccion e
  ),
  rutas_unicas as (
    select distinct on (e.ruta_id) e.*
      from eleccion e where e.ruta_id is not null
     order by e.ruta_id
  )
  select jsonb_build_object(
    'rutas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.ruta_id, 'nombre', r.nombre, 'perfil', r.perfil,
               'trazado_vencido', r.trazado_vencido,
               'distancia_km', r.distancia_km, 'duracion_min', r.duracion_min,
               'tipo', r.tipo, 'partes', to_jsonb(r.partes),
               'coordenadas', st_asgeojson(
                  st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
                  5)::jsonb -> 'coordinates')
             order by r.nombre)
        from rutas_unicas r), '[]'::jsonb),
    'avance', coalesce((
      select jsonb_agg(jsonb_build_object(
               'asignacion_id', a.id,
               'ruta_id', a.ruta_id,
               'recorrido_km', case when a.etapa = 'entregado' and a.ruta_id is not null then a.distancia_km
                                    when a.fraccion is not null then round(a.distancia_km * a.fraccion::numeric, 1) end,
               'restante_km', case when a.etapa = 'entregado' and a.ruta_id is not null then 0
                                   when a.fraccion is not null then round(a.distancia_km * (1 - a.fraccion::numeric), 1) end,
               'avance_pct', case when a.etapa = 'entregado' and a.ruta_id is not null then 100
                                  when a.fraccion is not null then round(100 * a.fraccion::numeric)::integer end,
               'fuera_ruta_km', case when a.fuera_km is not null then round(a.fuera_km::numeric, 1) end))
        from avance a), '[]'::jsonb)
  ) into v_resultado;
  return v_resultado;
end $function$;

-- QA-3: tablero en vivo
CREATE OR REPLACE FUNCTION public.rutas_en_curso(p_tolerancia_m numeric DEFAULT 150)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_mision uuid;
  v_parcial jsonb;
  v_ruta jsonb;
  v_rutas jsonb := '[]'::jsonb;
  v_avance jsonb := '[]'::jsonb;
  v_vistas uuid[] := '{}';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  for v_mision in
    select distinct a.mision_id from public.asignaciones a where a.etapa not in ('entregado', 'cancelado')
       -- M1 (QA-3): el tablero del comercial muestra solo sus clientes.
       and (not public.solo_clientes_propios() or public.mision_propia(a.mision_id))
  loop
    v_parcial := public.ruta_mision(v_mision, p_tolerancia_m);
    v_avance := v_avance || coalesce(v_parcial -> 'avance', '[]'::jsonb);
    for v_ruta in select * from jsonb_array_elements(coalesce(v_parcial -> 'rutas', '[]'::jsonb)) loop
      if not ((v_ruta ->> 'id')::uuid = any (v_vistas)) then
        v_vistas := v_vistas || (v_ruta ->> 'id')::uuid;
        v_rutas := v_rutas || jsonb_build_array(v_ruta);
      end if;
    end loop;
  end loop;
  return jsonb_build_object('rutas', v_rutas, 'avance', v_avance);
end $function$;

-- APP-1: registrar_posiciones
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
end $function$;

-- APP-1: marcar_etapa_chofer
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
end $function$;

-- APP-1: registrar_entrega_chofer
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
end $function$;

-- APP-1: resumen_viaje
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

notify pgrst, 'reload schema';
commit;
