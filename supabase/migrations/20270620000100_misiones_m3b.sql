-- Misiones · Entrega M3b: cambiar el chofer o pasar la carga a otro camión (revisión del 7 de diciembre de 2026).
-- LOG-3  Hoy no hay forma de cambiar el chofer ni el camión de un viaje: la única salida era cancelar el
--        camión cargado, lo que descuadra toneladas, lotes y OTIF, y el código del chofer anterior seguía activo.
--        Ahora despacho registra el cambio en el mismo viaje (la carga, los lotes, la balanza y el OTIF no se
--        tocan): «Cambiar chofer» (relevo, mismo camión y empresa) o «Pasar la carga a otro camión» (avería),
--        con motivo, el precinto nuevo y el historial de cambios. El código anterior se revoca; el teléfono del
--        chofer reemplazado envía lo que guardó hasta el momento del cambio y la app le avisa.
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270620000100_misiones_m3b.sql
begin;

create table if not exists public.cambios_camion (
  id                    uuid primary key default gen_random_uuid(),
  asignacion_id         uuid not null references public.asignaciones (id) on delete cascade,
  tipo                  text not null check (tipo in ('chofer', 'camion')),
  etapa                 public.etapa_envio not null,
  transportista_antes   uuid references public.transportistas (id) on delete set null,
  transportista_nuevo   uuid references public.transportistas (id) on delete set null,
  conductor_antes       uuid references public.conductores (id) on delete set null,
  conductor_nuevo       uuid references public.conductores (id) on delete set null,
  vehiculo_antes        uuid references public.vehiculos (id) on delete set null,
  vehiculo_nuevo        uuid references public.vehiculos (id) on delete set null,
  precinto_antes        text,
  precinto_nuevo        text check (precinto_nuevo is null or length(precinto_nuevo) between 2 and 60),
  motivo                text not null check (length(btrim(motivo)) between 5 and 300),
  lat                   double precision,
  lon                   double precision,
  registrado_por        uuid default auth.uid(),
  creado_en             timestamptz not null default now()
);
create index if not exists cambios_camion_asignacion on public.cambios_camion (asignacion_id, creado_en);
comment on table public.cambios_camion is
  'Cambios de chofer o de camión de un viaje en curso (M3b, LOG-3). Se escribe solo con cambiar_camion.';
alter table public.cambios_camion enable row level security;
drop policy if exists cambios_camion_leer on public.cambios_camion;
create policy cambios_camion_leer on public.cambios_camion for select to authenticated
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
revoke all on public.cambios_camion from anon;
revoke insert, update, delete on public.cambios_camion from authenticated;
grant select on public.cambios_camion to authenticated;

-- Primer cambio hecho después de que este teléfono activó su código del viaje (null si no hay).
create or replace function public.cambio_del_telefono(p_asignacion uuid)
returns public.cambios_camion
language sql
stable
security definer
set search_path = public
as $$
  select c.*
    from public.cambios_camion c
   where c.asignacion_id = p_asignacion
     and auth.uid() is not null
     and c.creado_en > (select max(i.usado_en) from public.invitaciones_chofer i
                         where i.asignacion_id = p_asignacion and i.usado_por = auth.uid())
   order by c.creado_en
   limit 1
$$;
revoke all on function public.cambio_del_telefono(uuid) from public, anon, authenticated;

-- Aviso para la app del chofer reemplazado.
create or replace function public.aviso_reemplazo(c public.cambios_camion)
returns jsonb
language sql
immutable
as $$
  select jsonb_build_object('cierre', jsonb_build_object(
    'etapa', 'reemplazado', 'en', c.creado_en,
    'nota', case when c.tipo = 'chofer' then 'Despacho cambió el chofer de este viaje: ' else 'Despacho pasó la carga a otro camión: ' end
            || left(c.motivo, 250)))
$$;
revoke all on function public.aviso_reemplazo(public.cambios_camion) from public, anon, authenticated;

-- LOG-3: cambiar el chofer (relevo) o pasar la carga a otro camión (avería), en el mismo viaje.
create or replace function public.cambiar_camion(p_asignacion uuid, p_datos jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  a public.asignaciones;
  d jsonb := coalesce(p_datos, '{}'::jsonb);
  v_tipo text := d ->> 'tipo';
  v_conductor uuid := nullif(d ->> 'conductor_id', '')::uuid;
  v_vehiculo uuid := nullif(d ->> 'vehiculo_id', '')::uuid;
  v_precinto text := nullif(btrim(coalesce(d ->> 'precinto_nuevo', '')), '');
  v_motivo text := btrim(coalesce(d ->> 'motivo', ''));
  v_trans uuid;
  c_trans uuid;
  v_ocupado record;
  v_id uuid;
  v_quien text;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística cambian el chofer o el camión.' using errcode = '42501';
  end if;
  select * into a from public.asignaciones where id = p_asignacion for update;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa in ('entregado', 'cancelado') then raise exception 'Este viaje ya está cerrado.'; end if;
  if v_tipo is null or v_tipo not in ('chofer', 'camion') then raise exception 'Elija qué cambia: el chofer o el camión.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (queda en el historial).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo tiene hasta 300 caracteres.'; end if;
  if v_conductor is null then raise exception 'Elija el chofer.'; end if;

  if v_tipo = 'chofer' then
    -- Relevo: mismo camión y misma empresa.
    if v_conductor = a.conductor_id then raise exception 'Es el mismo chofer.'; end if;
    v_vehiculo := a.vehiculo_id;
    v_trans := a.transportista_id;
    v_precinto := null;
  else
    if v_vehiculo is null then raise exception 'Elija el camión que recibe la carga.'; end if;
    if v_vehiculo = a.vehiculo_id then raise exception 'Es el mismo camión: use «Cambiar chofer».'; end if;
    select transportista_id into v_trans from public.vehiculos where id = v_vehiculo;
    if v_trans is null then raise exception 'No existe ese camión.'; end if;
    -- Con la carga ya cerrada, el camión nuevo sale con otro precinto.
    if a.etapa <> 'programado' and (v_precinto is null or length(v_precinto) < 2) then
      raise exception 'Escriba el número del precinto nuevo.';
    end if;
    if length(v_precinto) > 60 then raise exception 'El precinto tiene hasta 60 caracteres.'; end if;
  end if;
  select transportista_id into c_trans from public.conductores where id = v_conductor and activo;
  if c_trans is null then raise exception 'Ese chofer no existe o está inactivo.'; end if;
  if c_trans <> v_trans then raise exception 'El chofer y el camión deben ser de la misma empresa.'; end if;
  select * into v_ocupado from public.viajes_activos_de(v_conductor, case when v_tipo = 'camion' then v_vehiculo end, a.mision_id) limit 1;
  if v_ocupado.mision_codigo is not null then
    raise exception '% ya está en la misión % (%).',
      case when v_ocupado.por_vehiculo then 'El camión ' || v_ocupado.placa else 'El chofer ' || v_ocupado.chofer end,
      v_ocupado.mision_codigo, case when v_ocupado.por_vehiculo then v_ocupado.chofer else v_ocupado.placa end;
  end if;

  insert into public.cambios_camion (asignacion_id, tipo, etapa, transportista_antes, transportista_nuevo, conductor_antes, conductor_nuevo,
                                     vehiculo_antes, vehiculo_nuevo, precinto_antes, precinto_nuevo, motivo, lat, lon)
  values (a.id, v_tipo, a.etapa, a.transportista_id, v_trans, a.conductor_id, v_conductor, a.vehiculo_id, v_vehiculo,
          a.precinto, v_precinto, v_motivo, a.ultima_lat, a.ultima_lon)
  returning id into v_id;

  -- El código del chofer anterior deja de servir; despacho genera uno nuevo para el chofer que sigue.
  update public.invitaciones_chofer set revocada = true where asignacion_id = a.id and not revocada;
  update public.asignaciones
     set conductor_id = v_conductor, vehiculo_id = v_vehiculo, transportista_id = v_trans,
         precinto = coalesce(v_precinto, precinto),
         -- El estado del teléfono era del anterior: se espera el del nuevo.
         tel_version = null, tel_bateria = null, tel_cargando = null, tel_gps = null, tel_permiso = null, tel_estado_en = null,
         tel_lote_puntos = null, tel_lote_desde = null, tel_pendientes = null, tel_ahorro = null, tel_datos = null,
         emergencia_en = null, emergencia_motivo = null
   where id = a.id;

  select (select nombre from public.conductores where id = a.conductor_id) || ' → ' || (select nombre from public.conductores where id = v_conductor)
    into v_quien;
  insert into public.eventos (asignacion_id, tipo, origen, detalle, registrado_por)
  values (a.id, 'nota', 'despacho',
          jsonb_build_object('motivo', case when v_tipo = 'chofer' then 'cambio_chofer' else 'cambio_camion' end,
                             'nota', v_motivo, 'choferes', v_quien,
                             'placa_antes', (select placa from public.vehiculos where id = a.vehiculo_id),
                             'placa_nueva', (select placa from public.vehiculos where id = v_vehiculo),
                             'precinto_nuevo', v_precinto, 'cambio_id', v_id),
          auth.uid());
  return jsonb_build_object('cambio_id', v_id, 'tipo', v_tipo);
end $$;
revoke all on function public.cambiar_camion(uuid, jsonb) from public, anon;
grant execute on function public.cambiar_camion(uuid, jsonb) to authenticated;

-- LOG-2 + LOG-3: después de pasar la carga, el precinto que se revisa al llegar es el nuevo.
CREATE OR REPLACE FUNCTION public.precintos_camion(p_asignacion uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(
    (select array[c.precinto_nuevo] from public.cambios_camion c
      where c.asignacion_id = p_asignacion and c.precinto_nuevo is not null
      order by c.creado_en desc limit 1),
    (select coalesce(array_agg(distinct x order by x), '{}')
       from (select p.numero as x from public.precintos p where p.asignacion_id = p_asignacion and p.estado <> 'anulado'
             union all
             select nullif(btrim(a.precinto), '') from public.asignaciones a where a.id = p_asignacion) s
      where x is not null))
$function$;

-- LOG-3: el teléfono del chofer reemplazado envía lo guardado hasta el cambio y recibe el aviso.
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
  v_cambio public.cambios_camion;   -- M3b: el chofer o el camión de este viaje se cambió
begin
  inv := public.invitacion_de_sesion(p_asignacion);
  if inv.id is null then
    v_cambio := public.cambio_del_telefono(p_asignacion);
  end if;
  if v_cambio.id is not null then
    -- M3b (LOG-3): el teléfono del chofer reemplazado envía lo que guardó hasta el momento del cambio
    -- (7 días como máximo); después no se guarda nada (privacidad) y la app se detiene.
    select etapa into etapa_actual from public.asignaciones where id = p_asignacion;
    if v_cambio.creado_en < now() - interval '7 days' then
      return jsonb_build_object('recibidas', 0, 'nuevas', 0, 'descartadas', 0, 'etapa', etapa_actual,
                                'modo_peru', false, 'rastrear', false)
             || public.aviso_reemplazo(v_cambio);
    end if;
    t_fin := v_cambio.creado_en + interval '2 minutes';
    cierre := true;
  elsif inv.id is null then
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
  ) || public.aviso_cierre_viaje(p_asignacion, etapa_actual)
    || case when v_cambio.id is not null then public.aviso_reemplazo(v_cambio) else '{}'::jsonb end;
end $function$;

notify pgrst, 'reload schema';
commit;
