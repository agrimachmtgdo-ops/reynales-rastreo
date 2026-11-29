-- =============================================================================
-- Ola 2 · Entrega 3: tiempos y esperas.
--   - Llegada a destino automática: la primera ubicación del camión del último tramo a 2 km
--     o menos del destino (decisión 4 del plan). El chofer no toca nada nuevo.
--   - Logística puede anotarla a mano si el camión llegó sin señal.
--   - Se completa la llegada de los viajes anteriores con las ubicaciones ya guardadas
--     (solo la columna nueva; no se cambia ningún dato existente).
-- No agrega valores a enums. Reversión: supabase/revertir/20261225000100_llegada_destino.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.asignaciones add column llegada_destino timestamptz;
comment on column public.asignaciones.llegada_destino is
  'Llegada al destino final (camión del último tramo): primera ubicación a 2 km o menos, o anotada por logística.';

-- Radio de llegada (metros). Configurable sin cambiar el código.
insert into public.configuracion (clave, valor) values ('llegada_destino_radio_m', '2000'::jsonb)
on conflict (clave) do nothing;

create or replace function public.radio_llegada_destino_m()
returns integer language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::integer from public.configuracion where clave = 'llegada_destino_radio_m'), 2000)
$$;

-- ¿Este camión lleva la carga al destino final (último tramo de su misión)?
create or replace function public.es_ultimo_tramo(p_asignacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce(a.tramo, 1) >= greatest(1, coalesce((select max(t.numero) from public.tramos t where t.mision_id = a.mision_id), 1))
    from public.asignaciones a where a.id = p_asignacion
$$;

-- Hora en que el camión inició el viaje (primer avance fuera de «programado»).
create or replace function public.inicio_viaje(p_asignacion uuid)
returns timestamptz language sql stable security definer
set search_path = public as $$
  select min(e.ocurrido_en) from public.eventos e
   where e.asignacion_id = p_asignacion and e.tipo = 'cambio_etapa'
     and e.etapa_nueva in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')
$$;

-- Al guardar una ubicación: si el camión del último tramo está a 2 km del destino, se anota la llegada.
-- Si las ubicaciones llegan desordenadas (sin señal), queda la más temprana.
create or replace function public.trg_llegada_destino()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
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
end $$;

create trigger posiciones_llegada_destino after insert on public.posiciones
  for each row execute function public.trg_llegada_destino();

-- Logística anota (o corrige) la llegada a destino, por ejemplo si el camión llegó sin señal.
create or replace function public.registrar_llegada_destino(p_asignacion uuid, p_momento timestamptz)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.asignaciones;
  v_momento timestamptz := least(coalesce(p_momento, now()), now());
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
  update public.asignaciones set llegada_destino = v_momento where id = a.id;
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (a.id, 'nota', 'despacho', v_momento,
          jsonb_build_object('motivo', 'llegada_destino', 'automatica', false, 'anterior', a.llegada_destino));
end $$;

-- Viajes anteriores: llegada con las ubicaciones ya guardadas (solo la columna nueva).
update public.asignaciones x
   set llegada_destino = s.llegada
  from (
    select a.id, (select min(p.capturado_en)
                    from public.posiciones p
                    join public.misiones m on m.id = a.mision_id
                    join public.ubicaciones u on u.id = m.destino_id
                   where p.asignacion_id = a.id and not p.simulada
                     and p.capturado_en >= coalesce(public.inicio_viaje(a.id), '-infinity')
                     and extensions.st_dwithin(p.punto, u.punto, 2000)) as llegada
      from public.asignaciones a
     where a.etapa not in ('programado', 'cancelado') and public.es_ultimo_tramo(a.id)
  ) s
 where s.id = x.id and s.llegada is not null and x.llegada_destino is null;

-- Permisos
revoke execute on function public.trg_llegada_destino(), public.es_ultimo_tramo(uuid), public.radio_llegada_destino_m(),
  public.inicio_viaje(uuid)
  from public, anon, authenticated;
revoke execute on function public.registrar_llegada_destino(uuid, timestamptz) from public, anon;
grant execute on function public.registrar_llegada_destino(uuid, timestamptz) to authenticated;
