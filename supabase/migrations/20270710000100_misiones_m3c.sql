-- Misiones · Entrega M3c: bloqueos de ruta (revisión del 7 de diciembre de 2026, LOG-4).
-- Plan aprobado por Ronald el 2026-12-09 («empieza m3c», con las recomendaciones):
--   * Despacho (administrador o logística) registra el bloqueo: lugar, causa, inicio y nota.
--     Queda activo hasta que despacho lo cierra con la hora de fin.
--   * Camiones afectados: el sistema sugiere los camiones en viaje a 30 km o menos
--     (configurable) y despacho marca cuáles quedan detenidos; se pueden agregar o quitar.
--   * El chofer avisa con «Avisar demora → Bloqueo de ruta» (ya existe en la app): llega a
--     despacho como alarma «El chofer avisó un bloqueo» para confirmarlo; no lo activa solo.
--   * Mientras dure: sin alarmas de «sin contacto», «detenido» ni «fuera de ruta» para esos
--     camiones, sin límite de horas. Al cerrarse vuelven solas.
--   * Cada camión guarda desde y hasta cuándo estuvo detenido (bloqueo_camiones): el plan de
--     Reportes lo usa para el OTIF (cuenta en el bruto, sale del controlable, horas fuera del
--     tránsito del transportista). horas_bloqueo(asignación) da las horas.
--   * Bloqueo de más de 24 horas (configurable): alarma para gerencia.
--
-- Nota para otras migraciones: alarmas_fuentes() ahora es un filtro sobre
-- alarmas_fuentes_base(). Para agregar una fuente nueva, cambie alarmas_fuentes_base().
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270710000100_misiones_m3c.sql
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('bloqueo_radio_km', '30'::jsonb),
  ('bloqueo_aviso_gerencia_h', '24'::jsonb)
on conflict (clave) do nothing;

-- ── Bloqueos ───────────────────────────────────────────────────────────────────────────────
create table if not exists public.bloqueos (
  id             uuid primary key default gen_random_uuid(),
  lugar          text not null check (length(btrim(lugar)) between 3 and 120),
  causa          text not null check (causa in ('social', 'clima', 'frontera', 'otro')),
  nota           text check (nota is null or length(nota) <= 500),
  ubicacion_id   uuid references public.ubicaciones (id) on delete set null,
  lat            double precision not null check (lat between -90 and 90),
  lon            double precision not null check (lon between -180 and 180),
  inicio         timestamptz not null,
  fin            timestamptz,
  registrado_por uuid default auth.uid(),
  creado_en      timestamptz not null default now(),
  cerrado_por    uuid,
  cierre_nota    text check (cierre_nota is null or length(cierre_nota) <= 300),
  check (fin is null or fin >= inicio)
);
create index if not exists bloqueos_activos on public.bloqueos (inicio) where fin is null;
comment on table public.bloqueos is
  'Bloqueos de ruta registrados por despacho (M3c, LOG-4). Se escriben solo con registrar_bloqueo y cerrar_bloqueo.';

create table if not exists public.bloqueo_camiones (
  id             uuid primary key default gen_random_uuid(),
  bloqueo_id     uuid not null references public.bloqueos (id) on delete cascade,
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  desde          timestamptz not null,
  hasta          timestamptz,
  agregado_por   uuid default auth.uid(),
  quitado_por    uuid,
  nota           text check (nota is null or length(nota) <= 300),
  check (hasta is null or hasta >= desde)
);
create unique index if not exists bloqueo_camiones_uno_activo on public.bloqueo_camiones (asignacion_id) where hasta is null;
create index if not exists bloqueo_camiones_bloqueo on public.bloqueo_camiones (bloqueo_id);
comment on table public.bloqueo_camiones is
  'Camiones detenidos en cada bloqueo, con desde y hasta cuándo (M3c). Base del OTIF por bloqueo.';

alter table public.asignaciones add column if not exists bloqueo_id uuid references public.bloqueos (id) on delete set null;
comment on column public.asignaciones.bloqueo_id is
  'Bloqueo registrado en el que está detenido ahora el camión (M3c). Pausa sus alarmas. Lo maneja la base.';

alter table public.bloqueos enable row level security;
alter table public.bloqueo_camiones enable row level security;
drop policy if exists bloqueos_leer on public.bloqueos;
create policy bloqueos_leer on public.bloqueos for select to authenticated using ((select public.es_personal()));
drop policy if exists bloqueo_camiones_leer on public.bloqueo_camiones;
create policy bloqueo_camiones_leer on public.bloqueo_camiones for select to authenticated
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.asignacion_propia(asignacion_id)));
revoke all on public.bloqueos, public.bloqueo_camiones from anon;
revoke insert, update, delete on public.bloqueos, public.bloqueo_camiones from authenticated;
grant select on public.bloqueos, public.bloqueo_camiones to authenticated;

-- ── Horas detenido por bloqueos de un camión (las abiertas cuentan hasta ahora) ───────────
create or replace function public.horas_bloqueo(p_asignacion uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(round(sum(extract(epoch from coalesce(bc.hasta, now()) - bc.desde)) / 3600.0, 2), 0)
    from public.bloqueo_camiones bc
   where bc.asignacion_id = p_asignacion
$$;
revoke all on function public.horas_bloqueo(uuid) from public, anon;
grant execute on function public.horas_bloqueo(uuid) to authenticated;

-- ── Camiones en viaje cerca de un punto (para sugerir los afectados) ──────────────────────
create or replace function public.camiones_cerca_bloqueo(p_lat double precision, p_lon double precision, p_km numeric default null)
returns table (asignacion_id uuid, mision_id uuid, mision_codigo text, placa text, chofer text, cliente text,
               etapa text, km numeric, ultima_senal timestamptz, demora_motivo text, demora_desde timestamptz, bloqueo_id uuid)
language sql stable security definer
set search_path = public, extensions as $$
  select a.id, m.id, m.codigo, v.placa, c.nombre, cl.razon_social, a.etapa::text,
         round((st_distance(st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography,
                            st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography) / 1000.0)::numeric, 1),
         a.ultima_senal, a.demora_motivo, a.demora_desde, a.bloqueo_id
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where public.es_personal()
     and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and a.ultima_lat is not null and a.ultima_lon is not null
     and p_lat between -90 and 90 and p_lon between -180 and 180
     and st_dwithin(st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography,
                    st_setsrid(st_makepoint(p_lon, p_lat), 4326)::geography,
                    least(coalesce(p_km, public.config_entero('bloqueo_radio_km', 30)), 500) * 1000)
   order by 8
$$;
revoke all on function public.camiones_cerca_bloqueo(double precision, double precision, numeric) from public, anon;
grant execute on function public.camiones_cerca_bloqueo(double precision, double precision, numeric) to authenticated;

-- ── Agregar camiones a un bloqueo activo ──────────────────────────────────────────────────
create or replace function public.bloqueo_agregar_camiones(p_bloqueo uuid, p_asignaciones uuid[], p_desde timestamptz default null)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  b public.bloqueos;
  a record;
  v_desde timestamptz;
  n integer := 0;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran bloqueos.' using errcode = '42501';
  end if;
  select * into b from public.bloqueos where id = p_bloqueo for update;
  if b.id is null then raise exception 'No existe ese bloqueo.'; end if;
  if b.fin is not null then raise exception 'Ese bloqueo ya está cerrado.'; end if;
  if p_desde is not null and p_desde > now() + interval '10 minutes' then
    raise exception 'La hora desde la que el camión está detenido no puede ser futura.';
  end if;

  for a in
    select x.id, x.etapa, x.bloqueo_id, x.demora_motivo, x.demora_desde, v.placa
      from public.asignaciones x left join public.vehiculos v on v.id = x.vehiculo_id
     where x.id = any(coalesce(p_asignaciones, '{}'))
       for update of x
  loop
    if a.bloqueo_id = b.id then continue; end if;
    if a.etapa not in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera') then
      raise exception 'El camión % no está en viaje.', coalesce(a.placa, '');
    end if;
    if a.bloqueo_id is not null then
      raise exception 'El camión % ya está en otro bloqueo. Quítelo de ese bloqueo primero.', coalesce(a.placa, '');
    end if;
    -- Desde: la hora indicada; si no, la hora en que el chofer avisó el bloqueo; si no, ahora.
    v_desde := coalesce(p_desde,
                        case when a.demora_motivo = 'bloqueo' and a.demora_desde >= b.inicio then a.demora_desde end,
                        now());
    v_desde := least(greatest(v_desde, b.inicio), now());
    insert into public.bloqueo_camiones (bloqueo_id, asignacion_id, desde) values (b.id, a.id, v_desde);
    update public.asignaciones set bloqueo_id = b.id where id = a.id;
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle, registrado_por)
    values (a.id, 'nota', 'despacho', v_desde,
            jsonb_build_object('motivo', 'bloqueo', 'bloqueo_id', b.id, 'lugar', b.lugar, 'causa', b.causa), auth.uid());
    n := n + 1;
  end loop;
  if n = 0 and coalesce(cardinality(p_asignaciones), 0) > 0
     and not exists (select 1 from public.asignaciones where id = any(p_asignaciones) and bloqueo_id = b.id) then
    raise exception 'No se encontraron esos camiones.';
  end if;
  return n;
end $$;
revoke all on function public.bloqueo_agregar_camiones(uuid, uuid[], timestamptz) from public, anon;
grant execute on function public.bloqueo_agregar_camiones(uuid, uuid[], timestamptz) to authenticated;

-- ── Registrar un bloqueo ──────────────────────────────────────────────────────────────────
-- p_datos: lugar, causa (social|clima|frontera|otro), nota, inicio (por defecto ahora),
-- y el punto: ubicacion_id, o lat y lon, o desde_asignacion (última posición de ese camión).
-- asignaciones: camiones detenidos desde el inicio (opcional).
create or replace function public.registrar_bloqueo(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_lugar text := nullif(btrim(coalesce(p_datos ->> 'lugar', '')), '');
  v_causa text := coalesce(nullif(p_datos ->> 'causa', ''), 'social');
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_inicio timestamptz;
  v_ubic uuid;
  v_lat double precision;
  v_lon double precision;
  v_id uuid;
  v_camiones uuid[];
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran bloqueos.' using errcode = '42501';
  end if;
  if v_lugar is null or length(v_lugar) < 3 then raise exception 'Escriba el lugar del bloqueo.'; end if;
  if length(v_lugar) > 120 then raise exception 'El lugar puede tener hasta 120 caracteres.'; end if;
  if v_causa not in ('social', 'clima', 'frontera', 'otro') then raise exception 'Elija la causa del bloqueo.'; end if;
  if v_nota is not null and length(v_nota) > 500 then raise exception 'La nota puede tener hasta 500 caracteres.'; end if;
  begin
    v_inicio := coalesce(nullif(p_datos ->> 'inicio', '')::timestamptz, now());
  exception when others then
    raise exception 'La hora de inicio no es válida.';
  end;
  if v_inicio > now() + interval '10 minutes' then raise exception 'La hora de inicio no puede ser futura.'; end if;
  if v_inicio < now() - interval '7 days' then raise exception 'La hora de inicio no puede ser de hace más de 7 días.'; end if;

  if nullif(p_datos ->> 'ubicacion_id', '') is not null then
    select id, lat, lon into v_ubic, v_lat, v_lon from public.ubicaciones where id = (p_datos ->> 'ubicacion_id')::uuid;
    if v_ubic is null then raise exception 'No existe esa ubicación.'; end if;
  elsif nullif(p_datos ->> 'desde_asignacion', '') is not null then
    select ultima_lat, ultima_lon into v_lat, v_lon from public.asignaciones where id = (p_datos ->> 'desde_asignacion')::uuid;
    if v_lat is null then raise exception 'Ese camión todavía no tiene ubicación.'; end if;
  else
    begin
      v_lat := (p_datos ->> 'lat')::double precision;
      v_lon := (p_datos ->> 'lon')::double precision;
    exception when others then
      raise exception 'Las coordenadas no son válidas.';
    end;
    if v_lat is null or v_lon is null or v_lat not between -90 and 90 or v_lon not between -180 and 180 then
      raise exception 'Indique dónde es el bloqueo: una ubicación, un camión o las coordenadas.';
    end if;
  end if;

  insert into public.bloqueos (lugar, causa, nota, ubicacion_id, lat, lon, inicio)
  values (v_lugar, v_causa, v_nota, v_ubic, v_lat, v_lon, v_inicio)
  returning id into v_id;

  select coalesce(array_agg(x::uuid), '{}') into v_camiones
    from jsonb_array_elements_text(coalesce(p_datos -> 'asignaciones', '[]'::jsonb)) x;
  if cardinality(v_camiones) > 0 then
    perform public.bloqueo_agregar_camiones(v_id, v_camiones, v_inicio);
  end if;
  return v_id;
end $$;
revoke all on function public.registrar_bloqueo(jsonb) from public, anon;
grant execute on function public.registrar_bloqueo(jsonb) to authenticated;

-- ── Liberar un camión (interna): cierra su tramo en el bloqueo y deja nota ────────────────
create or replace function public.bloqueo_liberar(p_asignacion uuid, p_hasta timestamptz, p_quitado_por uuid, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  bc public.bloqueo_camiones;
  b public.bloqueos;
begin
  update public.bloqueo_camiones
     set hasta = greatest(desde, least(p_hasta, now())), quitado_por = p_quitado_por, nota = left(p_nota, 300)
   where asignacion_id = p_asignacion and hasta is null
  returning * into bc;
  update public.asignaciones set bloqueo_id = null where id = p_asignacion and bloqueo_id is not null;
  if bc.id is null then return; end if;
  select * into b from public.bloqueos where id = bc.bloqueo_id;
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle, registrado_por)
  values (p_asignacion, 'nota', (case when p_quitado_por is null then 'sistema' else 'despacho' end)::public.origen_evento, bc.hasta,
          jsonb_build_object('motivo', 'bloqueo_fin', 'bloqueo_id', b.id, 'lugar', b.lugar,
                             'horas', round(extract(epoch from bc.hasta - bc.desde) / 3600.0, 1),
                             'nota', p_nota),
          p_quitado_por);
end $$;
revoke all on function public.bloqueo_liberar(uuid, timestamptz, uuid, text) from public, anon, authenticated;

create or replace function public.bloqueo_quitar_camion(p_bloqueo uuid, p_asignacion uuid, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran bloqueos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.bloqueo_camiones where bloqueo_id = p_bloqueo and asignacion_id = p_asignacion and hasta is null) then
    raise exception 'Ese camión no está en este bloqueo.';
  end if;
  if length(coalesce(p_nota, '')) > 300 then raise exception 'La nota puede tener hasta 300 caracteres.'; end if;
  perform public.bloqueo_liberar(p_asignacion, now(), auth.uid(), coalesce(nullif(btrim(p_nota), ''), 'Despacho lo quitó del bloqueo'));
end $$;
revoke all on function public.bloqueo_quitar_camion(uuid, uuid, text) from public, anon;
grant execute on function public.bloqueo_quitar_camion(uuid, uuid, text) to authenticated;

-- ── Cerrar el bloqueo: libera todos sus camiones con la hora de fin ───────────────────────
create or replace function public.cerrar_bloqueo(p_bloqueo uuid, p_fin timestamptz default null, p_nota text default null)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  b public.bloqueos;
  v_fin timestamptz := coalesce(p_fin, now());
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
  r record;
  n integer := 0;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística registran bloqueos.' using errcode = '42501';
  end if;
  select * into b from public.bloqueos where id = p_bloqueo for update;
  if b.id is null then raise exception 'No existe ese bloqueo.'; end if;
  if b.fin is not null then raise exception 'Ese bloqueo ya está cerrado.'; end if;
  if v_fin > now() + interval '10 minutes' then raise exception 'La hora de fin no puede ser futura.'; end if;
  if v_fin < b.inicio then raise exception 'La hora de fin no puede ser anterior al inicio del bloqueo.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota puede tener hasta 300 caracteres.'; end if;
  v_fin := least(v_fin, now());
  update public.bloqueos set fin = v_fin, cerrado_por = auth.uid(), cierre_nota = v_nota where id = b.id;
  for r in select asignacion_id from public.bloqueo_camiones where bloqueo_id = b.id and hasta is null loop
    perform public.bloqueo_liberar(r.asignacion_id, v_fin, auth.uid(), coalesce(v_nota, 'Bloqueo cerrado'));
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.cerrar_bloqueo(uuid, timestamptz, text) from public, anon;
grant execute on function public.cerrar_bloqueo(uuid, timestamptz, text) to authenticated;

-- ── Si el viaje se entrega o se cancela, el camión sale solo del bloqueo ──────────────────
create or replace function public.trg_bloqueo_fin_viaje()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.bloqueo_id is not null and new.etapa in ('entregado', 'cancelado') and old.etapa is distinct from new.etapa then
    perform public.bloqueo_liberar(new.id, now(), null, 'El viaje pasó a «' || new.etapa::text || '»');
  end if;
  return null;
end $$;
revoke all on function public.trg_bloqueo_fin_viaje() from public, anon, authenticated;
drop trigger if exists asignaciones_bloqueo_fin_viaje on public.asignaciones;
create trigger asignaciones_bloqueo_fin_viaje after update of etapa on public.asignaciones
  for each row execute function public.trg_bloqueo_fin_viaje();

-- ── Sin alarma de «sin contacto» para camiones en bloqueo ─────────────────────────────────
create or replace function public.revisar_sin_contacto()
returns integer language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_min integer := public.config_entero('sin_contacto_alerta_min', 240);
  n integer;
begin
  with candidatos as (
    select a.id, greatest(a.ultima_senal, a.tel_estado_en) as contacto
      from public.asignaciones a
     where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
       and a.bloqueo_id is null   -- M3c: en bloqueo registrado, sin alerta
       and greatest(a.ultima_senal, a.tel_estado_en) is not null
       and greatest(a.ultima_senal, a.tel_estado_en) < now() - make_interval(mins => v_min)
  ), nuevos as (
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    select c.id, 'incidencia', 'sistema', now(),
           jsonb_build_object('motivo', 'sin_contacto', 'desde', c.contacto,
                              'minutos', round(extract(epoch from now() - c.contacto) / 60))
      from candidatos c
     where not exists (select 1 from public.eventos e
                        where e.asignacion_id = c.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'sin_contacto' and e.ocurrido_en >= c.contacto)
    returning 1
  )
  select count(*) into n from nuevos;
  return n;
end $$;
revoke all on function public.revisar_sin_contacto() from public, anon, authenticated;

-- ── Sin alerta de detención ni de desvío para camiones en bloqueo ─────────────────────────
create or replace function public.trg_alerta_desvio()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
declare
  a record;
  v_inicio timestamptz;
  v_res jsonb;
  v_prev record;
  v_res_prev jsonb;
  v_lejos timestamptz;
  v_parado timestamptz;
begin
  if new.simulada or coalesce(new.precision_m, 0) > 2000 then return null; end if;
  select x.id, x.etapa, x.desvio_desde, x.demora_desde, x.demora_hasta, x.bloqueo_id into a from public.asignaciones x where x.id = new.asignacion_id;
  if a.id is null or a.etapa not in ('en_ruta', 'en_frontera', 'cruzo_frontera') then return null; end if;
  -- Solo la ubicación más reciente (las que llegan tarde por falta de señal no avisan).
  if exists (select 1 from public.posiciones p
              where p.asignacion_id = new.asignacion_id and not p.simulada and p.capturado_en > new.capturado_en) then
    return null;
  end if;
  v_inicio := coalesce(public.inicio_viaje(a.id), '-infinity');
  if new.capturado_en < v_inicio then return null; end if;

  -- Desvío del corredor.
  v_res := public.fuera_de_corredor(a.id, new.punto);
  if v_res is not null and not (v_res ->> 'fuera')::boolean and a.desvio_desde is not null then
    update public.asignaciones set desvio_desde = null where id = a.id;
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
            jsonb_build_object('motivo', 'volvio_a_ruta', 'desde', a.desvio_desde));
  -- M3c: un camión detenido en un bloqueo registrado no avisa desvío (suele esperar o rodear el bloqueo).
  elsif v_res is not null and (v_res ->> 'fuera')::boolean and a.desvio_desde is null and a.bloqueo_id is null then
    select p.capturado_en, p.punto into v_prev
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and coalesce(p.precision_m, 0) <= 2000
       and p.capturado_en < new.capturado_en and p.capturado_en >= v_inicio
     order by p.capturado_en desc limit 1;
    if v_prev.capturado_en is not null then
      v_res_prev := public.fuera_de_corredor(a.id, v_prev.punto);
      if v_res_prev is not null and (v_res_prev ->> 'fuera')::boolean then
        update public.asignaciones set desvio_desde = v_prev.capturado_en where id = a.id;
        insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
        values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
                jsonb_build_object('motivo', 'desvio_ruta', 'km', v_res -> 'km', 'base', v_res ->> 'base',
                                   'ruta', v_res ->> 'ruta', 'corredor_km', public.config_entero('desvio_corredor_m', 10000) / 1000.0));
      end if;
    end if;
  end if;

  -- Detención larga fuera de un lugar conocido (no en frontera).
  -- M3c: mientras el camión está en un bloqueo registrado por despacho no hay alerta de detención (sin límite de horas).
  if a.etapa <> 'en_frontera' and a.bloqueo_id is null
     and not exists (select 1 from public.ubicaciones u where u.activo and st_dwithin(u.punto, new.punto, u.radio_m + 500)) then
    select max(p.capturado_en) into v_lejos
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and p.capturado_en < new.capturado_en
       and not st_dwithin(p.punto, new.punto, 300);
    select min(p.capturado_en) into v_parado
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada
       and p.capturado_en > coalesce(v_lejos, '-infinity') and p.capturado_en >= v_inicio and p.capturado_en <= new.capturado_en;
    if v_parado is not null
       and new.capturado_en - v_parado >= make_interval(mins => public.config_entero('detencion_larga_min', 180))
       -- A2: el chofer avisó una demora en esta parada y la pausa sigue vigente (2 h, renovable una vez).
       and not (a.demora_hasta is not null and a.demora_hasta > new.capturado_en and a.demora_desde >= v_parado)
       and not exists (select 1 from public.eventos e
                        where e.asignacion_id = a.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'detencion_larga' and e.ocurrido_en >= v_parado) then
      insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
      values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
              jsonb_build_object('motivo', 'detencion_larga', 'desde', v_parado,
                                 'minutos', round(extract(epoch from new.capturado_en - v_parado) / 60)));
    end if;
  end if;
  return null;
end $$;

-- ── Centro de alarmas ─────────────────────────────────────────────────────────────────────
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('bloqueo_reportado', 'El chofer avisó un bloqueo', 'decidir', 'misiones', '{logistica}', 'origen', null, true, 135),
  ('bloqueo_largo',     'Bloqueo de ruta de más de 24 horas', 'decidir', 'misiones', '{gerencia}', 'origen', null, true, 136)
on conflict (tipo) do nothing;

-- alarmas_fuentes() pasa a ser un filtro: las fuentes de siempre quedan en alarmas_fuentes_base().
alter function public.alarmas_fuentes(boolean) rename to alarmas_fuentes_base;

create function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado.
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
revoke all on function public.alarmas_fuentes_base(boolean) from public, anon, authenticated;
