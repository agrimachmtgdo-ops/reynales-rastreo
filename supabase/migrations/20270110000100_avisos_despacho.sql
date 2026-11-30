-- =============================================================================
-- App de choferes · Entrega A4: avisos de despacho al chofer
-- (plan «Mejoras de la app de choferes» v2, aprobado por Ronald el 2026-11-29)
--
--  * avisos_chofer: logística o el administrador escriben un aviso de hasta 200 caracteres
--    (o eligen uno rápido) desde la misión. Si cambian el destino de la misión o el lugar
--    del transbordo, el aviso sale solo a los camiones que van hacia ese punto.
--  * El aviso viaja en la respuesta de registrar_posiciones_v2 (con el siguiente envío de
--    ubicaciones) y se repite hasta que el teléfono confirma que lo recibió.
--  * marcar_avisos(...): el teléfono confirma «recibido» y «Entendido» (este último puede
--    llegar tarde, guardado sin señal). Sin «Entendido» en 15 min, el panel pide llamar.
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270110000100_avisos_despacho.sql
-- =============================================================================
set search_path = public, extensions;

create table public.avisos_chofer (
  id            uuid primary key default gen_random_uuid(),
  asignacion_id uuid not null references public.asignaciones (id) on delete cascade,
  texto         text not null check (length(btrim(texto)) between 1 and 200),
  origen        text not null default 'despacho' check (origen in ('despacho', 'sistema')),
  creado_por    uuid references public.usuarios (id) on delete set null,
  creado_en     timestamptz not null default now(),
  recibido_en   timestamptz,
  entendido_en  timestamptz
);
create index avisos_chofer_asignacion_idx on public.avisos_chofer (asignacion_id, creado_en desc);
create index avisos_chofer_pendientes_idx on public.avisos_chofer (asignacion_id) where recibido_en is null;
comment on table public.avisos_chofer is 'Avisos de despacho a la app del chofer (entrega A4). Se escriben solo con enviar_aviso_chofer, el disparador de cambios de destino o transbordo y marcar_avisos.';

alter table public.avisos_chofer enable row level security;
create policy avisos_chofer_leer on public.avisos_chofer for select to authenticated using (public.es_personal());
grant select on public.avisos_chofer to authenticated;

-- ---------------------------------------------------------------------------
-- Panel: enviar un aviso (logística y administrador).
-- ---------------------------------------------------------------------------
create or replace function public.enviar_aviso_chofer(p_asignacion uuid, p_texto text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_texto text := btrim(coalesce(p_texto, ''));
  v_id uuid;
begin
  if not public.puede_editar() then
    raise exception 'Solo logística o el administrador envían avisos al chofer.' using errcode = '42501';
  end if;
  if length(v_texto) = 0 then raise exception 'Escriba el aviso.'; end if;
  if length(v_texto) > 200 then raise exception 'El aviso puede tener hasta 200 caracteres.'; end if;
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then raise exception 'No existe ese camión.'; end if;
  if a.etapa in ('entregado', 'cancelado') then raise exception 'Este viaje ya está cerrado.'; end if;
  insert into public.avisos_chofer (asignacion_id, texto, origen, creado_por)
  values (p_asignacion, v_texto, 'despacho', auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Teléfono: confirma lo recibido y lo «Entendido».
-- ---------------------------------------------------------------------------
create or replace function public.marcar_avisos(p_asignacion uuid, p_recibidos uuid[] default '{}', p_entendidos uuid[] default '{}')
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n integer;
begin
  if (public.invitacion_de_sesion(p_asignacion)).id is null then
    raise exception 'Sin acceso a este viaje' using errcode = '42501';
  end if;
  update public.avisos_chofer
     set recibido_en = coalesce(recibido_en, now()),
         entendido_en = case when id = any (coalesce(p_entendidos, '{}')) then coalesce(entendido_en, now()) else entendido_en end
   where asignacion_id = p_asignacion
     and (id = any (coalesce(p_recibidos, '{}')) or id = any (coalesce(p_entendidos, '{}')));
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- Avisos automáticos: cambio de destino de la misión o del lugar del transbordo.
-- ---------------------------------------------------------------------------
create or replace function public.trg_aviso_cambio_destino()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_nombre text;
begin
  if new.destino_id is not distinct from old.destino_id then return null; end if;
  select nombre || coalesce(' (' || ciudad || ')', '') into v_nombre from public.ubicaciones where id = new.destino_id;
  insert into public.avisos_chofer (asignacion_id, texto, origen, creado_por)
  select a.id, left('Despacho cambió el destino: ' || coalesce(v_nombre, 'consulte a despacho') || '. Revise «Cómo llegar».', 200), 'sistema', auth.uid()
    from public.asignaciones a
   where a.mision_id = new.id and a.tramo = public.ultimo_tramo(new.id)
     and a.etapa not in ('entregado', 'cancelado');
  return null;
end $$;

create trigger misiones_aviso_destino after update of destino_id on public.misiones
  for each row execute function public.trg_aviso_cambio_destino();

create or replace function public.trg_aviso_cambio_transbordo()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_lugar text;
begin
  if new.lugar_inicio is not distinct from old.lugar_inicio and new.ubicacion_id is not distinct from old.ubicacion_id then
    return null;
  end if;
  v_lugar := coalesce(nullif(btrim(new.lugar_inicio), ''), (select nombre from public.ubicaciones where id = new.ubicacion_id), 'consulte a despacho');
  insert into public.avisos_chofer (asignacion_id, texto, origen, creado_por)
  select a.id, left('Cambió el punto de transbordo: ' || v_lugar || '.', 200), 'sistema', auth.uid()
    from public.asignaciones a
   where a.mision_id = new.mision_id and a.tramo = new.numero - 1
     and a.etapa not in ('entregado', 'cancelado');
  return null;
end $$;

create trigger tramos_aviso_transbordo after update of lugar_inicio, ubicacion_id on public.tramos
  for each row execute function public.trg_aviso_cambio_transbordo();

-- ---------------------------------------------------------------------------
-- Entrega de los avisos: junto a la respuesta del envío de ubicaciones.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_posiciones_v2(p_asignacion uuid, p_lote jsonb, p_meta jsonb default null)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  respuesta jsonb;
  version text;
  bateria numeric;
begin
  -- Mismas reglas de acceso, privacidad y validación que la función original.
  respuesta := public.registrar_posiciones(p_asignacion, p_lote);

  -- Estado del teléfono: solo del teléfono vigente del viaje y mientras el viaje sigue abierto.
  if jsonb_typeof(p_meta) = 'object' and (respuesta ->> 'rastrear')::boolean
     and (public.invitacion_de_sesion(p_asignacion)).id is not null then
    version := left(nullif(btrim(p_meta ->> 'v'), ''), 40);
    bateria := case when jsonb_typeof(p_meta -> 'bat') = 'number' then (p_meta ->> 'bat')::numeric end;
    update public.asignaciones
       set tel_version = coalesce(version, tel_version),
           tel_bateria = case when bateria between 0 and 100 then round(bateria)::smallint else tel_bateria end,
           tel_cargando = case when jsonb_typeof(p_meta -> 'carga') = 'boolean' then (p_meta ->> 'carga')::boolean else tel_cargando end,
           tel_gps = case when jsonb_typeof(p_meta -> 'gps') = 'boolean' then (p_meta ->> 'gps')::boolean else tel_gps end,
           tel_permiso = case when jsonb_typeof(p_meta -> 'perm') = 'boolean' then (p_meta ->> 'perm')::boolean else tel_permiso end,
           tel_estado_en = now()
     where id = p_asignacion;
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
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.enviar_aviso_chofer(uuid, text), public.marcar_avisos(uuid, uuid[], uuid[]),
  public.trg_aviso_cambio_destino(), public.trg_aviso_cambio_transbordo() from public, anon;
grant execute on function public.enviar_aviso_chofer(uuid, text), public.marcar_avisos(uuid, uuid[], uuid[]) to authenticated;
