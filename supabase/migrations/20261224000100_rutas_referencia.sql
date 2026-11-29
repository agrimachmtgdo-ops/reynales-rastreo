-- =============================================================================
-- M1: rutas de referencia (propuesta «mejor ruta y camiones en vivo», aprobada
-- por Ronald el 2026-11-28).
--
--  * Una ruta es el camino recomendado entre dos ubicaciones del catálogo
--    (por ejemplo Fábrica → El Alto), con puntos de paso opcionales.
--  * La calcula OpenRouteService (perfil camión pesado) desde la función de
--    Supabase «calcular-ruta»; aquí solo se guarda y se aprueba.
--  * Estados: borrador (recién calculada) → aprobada (la que vale para ese
--    trayecto) → reemplazada (cuando se aprueba otra para el mismo trayecto).
--  * Solo puede haber UNA ruta aprobada y activa por trayecto (origen, destino).
--  * Esta entrega no crea alertas de desvío (eso es la entrega 4 de la Ola 2)
--    ni dibuja rutas en el tablero (eso es M2).
--
-- No borra ni modifica datos existentes. Reversión:
-- supabase/revertir/20261224000100_rutas_referencia.sql
-- =============================================================================
set search_path = public, extensions;

create table public.rutas (
  id             uuid primary key default gen_random_uuid(),
  nombre         text not null check (length(btrim(nombre)) between 1 and 120),
  origen_id      uuid not null references public.ubicaciones (id) on delete restrict,
  destino_id     uuid not null references public.ubicaciones (id) on delete restrict,
  -- Ubicaciones del catálogo por las que debe pasar, en orden.
  puntos_paso    uuid[] not null default '{}' check (cardinality(puntos_paso) <= 5),
  trazado        extensions.geography(LineString, 4326) not null,
  distancia_km   numeric(8, 1) not null check (distancia_km > 0),
  duracion_min   integer not null check (duracion_min > 0),
  estado         text not null default 'borrador' check (estado in ('borrador', 'aprobada', 'reemplazada')),
  activo         boolean not null default true,
  fuente         text not null default 'openrouteservice',
  perfil         text not null default 'driving-hgv',
  notas          text check (notas is null or length(notas) <= 500),
  creado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  aprobada_por   uuid references public.usuarios (id) on delete set null,
  aprobada_en    timestamptz,
  actualizado_en timestamptz not null default now(),
  check (origen_id <> destino_id)
);
comment on table public.rutas is
  'Rutas de referencia por trayecto (origen → destino). La aprobada y activa es la que se usa en el mapa.';
comment on column public.rutas.puntos_paso is 'Ubicaciones del catálogo por las que pasa la ruta, en orden.';
comment on column public.rutas.trazado is 'Línea de la ruta tal como la devolvió el servicio de ruteo.';
create unique index rutas_una_aprobada_por_trayecto
  on public.rutas (origen_id, destino_id) where estado = 'aprobada' and activo;
create index rutas_trayecto_idx on public.rutas (origen_id, destino_id);
create index rutas_trazado_idx on public.rutas using gist (trazado);
create trigger rutas_actualizado before update on public.rutas
  for each row execute function public.tocar_actualizado_en();

alter table public.rutas enable row level security;
-- Todo el personal ve las rutas; solo administrador y logística las cambian,
-- y siempre a través de las funciones de abajo (no hay escritura directa).
create policy rutas_leer on public.rutas for select to authenticated using (public.es_personal());
revoke all on public.rutas from anon;
revoke insert, update, delete on public.rutas from authenticated;

-- ---------------------------------------------------------------------------
-- Guardar una ruta calculada (queda como borrador).
-- p_coordenadas: arreglo GeoJSON [[lon, lat], [lon, lat], ...].
-- ---------------------------------------------------------------------------
create or replace function public.guardar_ruta(
  p_nombre text,
  p_origen uuid,
  p_destino uuid,
  p_puntos_paso uuid[],
  p_coordenadas jsonb,
  p_distancia_m numeric,
  p_duracion_s numeric,
  p_perfil text default 'driving-hgv'
) returns uuid language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_id uuid;
  v_linea extensions.geometry;
  v_paso uuid;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden guardar rutas.' using errcode = '42501';
  end if;
  if p_origen is null or p_destino is null or p_origen = p_destino then
    raise exception 'Elija un origen y un destino distintos.' using errcode = '23514';
  end if;
  if not exists (select 1 from public.ubicaciones where id = p_origen)
     or not exists (select 1 from public.ubicaciones where id = p_destino) then
    raise exception 'El origen o el destino no existe en el catálogo.' using errcode = '23503';
  end if;
  foreach v_paso in array coalesce(p_puntos_paso, '{}') loop
    if not exists (select 1 from public.ubicaciones where id = v_paso) then
      raise exception 'Un punto de paso no existe en el catálogo.' using errcode = '23503';
    end if;
  end loop;
  if jsonb_typeof(p_coordenadas) <> 'array' or jsonb_array_length(p_coordenadas) < 2 then
    raise exception 'La ruta no tiene suficientes puntos.' using errcode = '23514';
  end if;
  if jsonb_array_length(p_coordenadas) > 50000 then
    raise exception 'La ruta tiene demasiados puntos.' using errcode = '23514';
  end if;

  begin
    select st_setsrid(st_makeline(array_agg(st_makepoint((c ->> 0)::float8, (c ->> 1)::float8) order by n)), 4326)
      into v_linea
      from jsonb_array_elements(p_coordenadas) with ordinality as t(c, n);
  exception when others then
    raise exception 'Las coordenadas de la ruta no tienen el formato esperado.' using errcode = '23514';
  end;
  -- Coordenadas dentro de Sudamérica (evita guardar una línea con lat/lon invertidos).
  if v_linea is null or not st_within(v_linea, st_makeenvelope(-82, -56, -34, 13, 4326)) then
    raise exception 'Las coordenadas de la ruta están fuera de la región esperada.' using errcode = '23514';
  end if;
  if p_distancia_m is null or p_distancia_m <= 0 or p_duracion_s is null or p_duracion_s <= 0 then
    raise exception 'La ruta no trae distancia o duración.' using errcode = '23514';
  end if;

  insert into public.rutas (nombre, origen_id, destino_id, puntos_paso, trazado, distancia_km, duracion_min, perfil)
  values (
    btrim(p_nombre), p_origen, p_destino, coalesce(p_puntos_paso, '{}'),
    v_linea::extensions.geography,
    greatest(round(p_distancia_m / 1000.0, 1), 0.1),
    greatest(round(p_duracion_s / 60.0)::integer, 1),
    coalesce(nullif(btrim(p_perfil), ''), 'driving-hgv')
  )
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Aprobar una ruta: pasa a ser LA ruta del trayecto; la anterior queda
-- «reemplazada» (no se borra, para conservar el historial).
-- ---------------------------------------------------------------------------
create or replace function public.aprobar_ruta(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare r public.rutas;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden aprobar rutas.' using errcode = '42501';
  end if;
  select * into r from public.rutas where id = p_id for update;
  if r.id is null then raise exception 'La ruta no existe.' using errcode = 'P0002'; end if;
  if not r.activo then raise exception 'La ruta está desactivada; actívela antes de aprobarla.' using errcode = '23514'; end if;
  if r.estado = 'aprobada' then return; end if;
  update public.rutas set estado = 'reemplazada'
   where origen_id = r.origen_id and destino_id = r.destino_id and estado = 'aprobada' and activo and id <> r.id;
  update public.rutas set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now() where id = r.id;
end $$;

-- ---------------------------------------------------------------------------
-- Activar o desactivar una ruta (una ruta usada no se borra).
-- Al activar una aprobada que choca con otra aprobada del mismo trayecto,
-- vuelve como «reemplazada» para no tener dos vigentes.
-- ---------------------------------------------------------------------------
create or replace function public.activar_ruta(p_id uuid, p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare r public.rutas;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden cambiar rutas.' using errcode = '42501';
  end if;
  select * into r from public.rutas where id = p_id for update;
  if r.id is null then raise exception 'La ruta no existe.' using errcode = 'P0002'; end if;
  if p_activo and not r.activo and r.estado = 'aprobada' and exists (
       select 1 from public.rutas o
        where o.origen_id = r.origen_id and o.destino_id = r.destino_id
          and o.estado = 'aprobada' and o.activo and o.id <> r.id) then
    update public.rutas set activo = true, estado = 'reemplazada' where id = r.id;
  else
    update public.rutas set activo = p_activo where id = r.id;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Borrar una ruta: solo borradores (las aprobadas o reemplazadas se desactivan).
-- ---------------------------------------------------------------------------
create or replace function public.borrar_ruta(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare v_estado text;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden borrar rutas.' using errcode = '42501';
  end if;
  select estado into v_estado from public.rutas where id = p_id for update;
  if v_estado is null then raise exception 'La ruta no existe.' using errcode = 'P0002'; end if;
  if v_estado <> 'borrador' then
    raise exception 'Solo se borran rutas en borrador; las aprobadas se desactivan.' using errcode = '23514';
  end if;
  delete from public.rutas where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- Rutas para la pantalla: datos + línea simplificada (GeoJSON [[lon, lat]...])
-- para dibujar en el mapa sin descargar miles de puntos.
-- ---------------------------------------------------------------------------
create or replace function public.rutas_para_mapa(p_tolerancia_m numeric default 60)
returns table (
  id uuid, nombre text, origen_id uuid, origen text, destino_id uuid, destino text,
  puntos_paso uuid[], distancia_km numeric, duracion_min integer, estado text, activo boolean,
  notas text, creado_en timestamptz, aprobada_en timestamptz, aprobada_por text, coordenadas json
) language sql stable security definer
set search_path = public, extensions as $$
  select r.id, r.nombre, r.origen_id, o.nombre, r.destino_id, d.nombre,
         r.puntos_paso, r.distancia_km, r.duracion_min, r.estado, r.activo,
         r.notas, r.creado_en, r.aprobada_en, u.nombre,
         (st_asgeojson(
            st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
            5)::json -> 'coordinates')
    from public.rutas r
    join public.ubicaciones o on o.id = r.origen_id
    join public.ubicaciones d on d.id = r.destino_id
    left join public.usuarios u on u.id = r.aprobada_por
   where public.es_personal()
   order by o.nombre, d.nombre, (r.estado = 'aprobada') desc, r.activo desc, r.creado_en desc
$$;

revoke execute on function
  public.guardar_ruta(text, uuid, uuid, uuid[], jsonb, numeric, numeric, text),
  public.aprobar_ruta(uuid), public.activar_ruta(uuid, boolean), public.borrar_ruta(uuid),
  public.rutas_para_mapa(numeric)
  from public, anon;
grant execute on function
  public.guardar_ruta(text, uuid, uuid, uuid[], jsonb, numeric, numeric, text),
  public.aprobar_ruta(uuid), public.activar_ruta(uuid, boolean), public.borrar_ruta(uuid),
  public.rutas_para_mapa(numeric)
  to authenticated;
