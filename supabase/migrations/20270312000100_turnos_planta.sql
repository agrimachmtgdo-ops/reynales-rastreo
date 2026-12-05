-- =============================================================================
-- Control de producción · Fase 2a: turno por línea (plan y diseño aprobados por
-- Ronald el 2026-12-04)
--
--  * Perfil nuevo «planta»: la cuenta de la tableta de cada línea. Solo abre y
--    cierra turnos; no ve el resto del sistema (es_personal() la excluye y las
--    tablas de planta que necesita la admiten aparte).
--  * jefes_turno: los jefes de turno con su PIN de 4 a 6 dígitos (cifrado; 5
--    intentos y 15 minutos de bloqueo). No necesitan cuenta ni correo: se cargan
--    en Catálogos → Planta → Jefes de turno.
--  * turnos_planta: línea, fecha, turno de la plantilla, jefe que abre y jefe que
--    cierra, estado abierto → cerrado → aprobado, novedades y quién aprobó.
--    Un solo turno abierto por línea; una línea no repite el mismo turno el mismo día.
--  * lecturas_energia_turno: lectura del medidor de cada equipo al abrir y al cerrar.
--  * abrir_turno, cerrar_turno (firman con PIN), aprobar_turno (producción o
--    administrador), reabrir_turno (solo administrador, con motivo),
--    guardar_jefe_turno.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270312000100_turnos_planta.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Perfil «planta»
-- ---------------------------------------------------------------------------
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  -- Un cliente no queda asignado a alguien que ya no es comercial activo.
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;

-- La tableta de planta no es «personal»: no lee pedidos, misiones, clientes ni costos.
create or replace function public.es_personal()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios
                  where id = auth.uid() and activo and perfiles is distinct from array['planta']::text[])
$$;

-- Quien opera la planta desde la tableta: la tableta, producción o el administrador.
create or replace function public.opera_planta()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
      or public.tiene_perfil('produccion') or public.tiene_perfil('planta')
$$;

create or replace function public.lee_planta()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_personal() or public.tiene_perfil('planta')
$$;

-- La tableta lee los catálogos de planta que usa (líneas, equipos, turnos).
drop policy lineas_planta_leer on public.lineas_planta;
drop policy equipos_planta_leer on public.equipos_planta;
drop policy turnos_plantilla_leer on public.turnos_plantilla;
create policy lineas_planta_leer    on public.lineas_planta    for select to authenticated using (public.lee_planta());
create policy equipos_planta_leer   on public.equipos_planta   for select to authenticated using (public.lee_planta());
create policy turnos_plantilla_leer on public.turnos_plantilla for select to authenticated using (public.lee_planta());

-- ---------------------------------------------------------------------------
-- Jefes de turno con PIN
-- ---------------------------------------------------------------------------
create table public.jefes_turno (
  id                  uuid primary key default gen_random_uuid(),
  nombre              text not null unique check (length(btrim(nombre)) between 2 and 80),
  pin_hash            text not null,
  pin_intentos        smallint not null default 0,
  pin_bloqueado_hasta timestamptz,
  activo              boolean not null default true,
  creado_en           timestamptz not null default now()
);
comment on table public.jefes_turno is
  'Jefes de turno de planta. Firman abrir y cerrar el turno con su PIN (pin_hash con bcrypt; nadie lo lee).';

alter table public.jefes_turno enable row level security;
create policy jefes_turno_leer on public.jefes_turno for select to authenticated using (public.lee_planta());
revoke all on public.jefes_turno from anon, authenticated;
grant select (id, nombre, activo, pin_bloqueado_hasta, creado_en) on public.jefes_turno to authenticated;

-- p_pin: 4 a 6 dígitos; obligatorio al crear, opcional al corregir (vacío = no cambia).
create or replace function public.guardar_jefe_turno(p_id uuid, p_nombre text, p_pin text, p_activo boolean default true)
returns uuid language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_id uuid;
  v_pin text := nullif(btrim(coalesce(p_pin, '')), '');
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los jefes de turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nombre)), 0) < 2 then
    raise exception 'Escriba el nombre del jefe de turno.';
  end if;
  if v_pin is not null and v_pin !~ '^[0-9]{4,6}$' then
    raise exception 'El PIN lleva de 4 a 6 números.';
  end if;
  if p_id is null then
    if v_pin is null then raise exception 'Escriba el PIN del jefe de turno (4 a 6 números).'; end if;
    insert into public.jefes_turno (nombre, pin_hash, activo)
    values (btrim(p_nombre), crypt(v_pin, gen_salt('bf', 8)), coalesce(p_activo, true))
    returning id into v_id;
  else
    update public.jefes_turno
       set nombre = btrim(p_nombre), activo = coalesce(p_activo, activo),
           pin_hash = case when v_pin is null then pin_hash else crypt(v_pin, gen_salt('bf', 8)) end,
           pin_intentos = case when v_pin is null then pin_intentos else 0 end,
           pin_bloqueado_hasta = case when v_pin is null then pin_bloqueado_hasta end
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'El jefe de turno ya no existe.'; end if;
  end if;
  return v_id;
end $$;

-- Revisa el PIN y lleva la cuenta de intentos. No lanza error: devuelve el estado,
-- para que el contador se guarde aunque el PIN esté mal.
create or replace function public.verificar_pin_jefe(p_jefe uuid, p_pin text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  j public.jefes_turno;
begin
  select * into j from public.jefes_turno where id = p_jefe for update;
  if j.id is null or not j.activo then
    return jsonb_build_object('estado', 'jefe_inactivo');
  end if;
  if j.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', j.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' or crypt(p_pin, j.pin_hash) <> j.pin_hash then
    update public.jefes_turno
       set pin_intentos = case when pin_intentos + 1 >= 5 then 0 else pin_intentos + 1 end,
           pin_bloqueado_hasta = case when pin_intentos + 1 >= 5 then now() + interval '15 minutes' end
     where id = j.id
    returning * into j;
    if j.pin_bloqueado_hasta > now() then
      return jsonb_build_object('estado', 'bloqueado', 'hasta', j.pin_bloqueado_hasta);
    end if;
    return jsonb_build_object('estado', 'pin_incorrecto', 'restantes', 5 - j.pin_intentos);
  end if;
  update public.jefes_turno set pin_intentos = 0 where id = j.id and pin_intentos <> 0;
  return jsonb_build_object('estado', 'ok');
end $$;

-- ---------------------------------------------------------------------------
-- Turnos
-- ---------------------------------------------------------------------------
create table public.turnos_planta (
  id               uuid primary key default gen_random_uuid(),
  linea_id         uuid not null references public.lineas_planta (id) on delete restrict,
  fecha            date not null,
  turno_id         uuid not null references public.turnos_plantilla (id) on delete restrict,
  estado           text not null default 'abierto' check (estado in ('abierto', 'cerrado', 'aprobado')),
  jefe_apertura_id uuid not null references public.jefes_turno (id) on delete restrict,
  abierto_en       timestamptz not null default now(),
  abierto_por      uuid references public.usuarios (id) on delete set null default auth.uid(),
  jefe_cierre_id   uuid references public.jefes_turno (id) on delete restrict,
  cerrado_en       timestamptz,
  novedades        text check (novedades is null or length(novedades) <= 1000),
  aprobado_por     uuid references public.usuarios (id) on delete set null,
  aprobado_en      timestamptz,
  reabierto_en     timestamptz,
  reabierto_por    uuid references public.usuarios (id) on delete set null,
  motivo_reapertura text check (motivo_reapertura is null or length(btrim(motivo_reapertura)) between 5 and 300),
  unique (linea_id, fecha, turno_id),
  constraint turnos_planta_cierre check ((estado = 'abierto') = (cerrado_en is null) and (cerrado_en is null) = (jefe_cierre_id is null)),
  constraint turnos_planta_aprobado check ((estado = 'aprobado') = (aprobado_en is not null))
);
create unique index turnos_planta_uno_abierto on public.turnos_planta (linea_id) where estado = 'abierto';
create index turnos_planta_fecha_idx on public.turnos_planta (fecha desc, linea_id);
comment on table public.turnos_planta is
  'Turno de una línea de planta: abierto → cerrado → aprobado. Se escribe solo con abrir_turno, cerrar_turno, aprobar_turno y reabrir_turno.';

create table public.lecturas_energia_turno (
  turno_id  uuid not null references public.turnos_planta (id) on delete cascade,
  equipo_id uuid not null references public.equipos_planta (id) on delete restrict,
  momento   text not null check (momento in ('apertura', 'cierre')),
  lectura   numeric(12, 1) not null check (lectura >= 0 and lectura < 100000000),
  primary key (turno_id, equipo_id, momento)
);

alter table public.turnos_planta enable row level security;
alter table public.lecturas_energia_turno enable row level security;
create policy turnos_planta_leer on public.turnos_planta for select to authenticated using (public.lee_planta());
create policy lecturas_energia_turno_leer on public.lecturas_energia_turno for select to authenticated using (public.lee_planta());
revoke all on public.turnos_planta, public.lecturas_energia_turno from anon;
revoke insert, update, delete on public.turnos_planta, public.lecturas_energia_turno from authenticated;

-- Guarda las lecturas de un momento: [{equipo_id, lectura}]. Exige una por cada
-- equipo activo con medidor de la línea; al cerrar, no menor que la de apertura.
create or replace function public.guardar_lecturas_turno(p_turno uuid, p_linea uuid, p_momento text, p_lecturas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e record;
  v numeric;
  inicio numeric;
begin
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and medidor_energia order by nombre loop
    v := (select (x ->> 'lectura')::numeric from jsonb_array_elements(coalesce(p_lecturas, '[]')) x
           where x ->> 'equipo_id' = e.id::text limit 1);
    if v is null then
      raise exception 'Falta la lectura de energía de %.', e.nombre;
    end if;
    if v < 0 then
      raise exception 'La lectura de % no puede ser negativa.', e.nombre;
    end if;
    if p_momento = 'cierre' then
      select lectura into inicio from public.lecturas_energia_turno where turno_id = p_turno and equipo_id = e.id and momento = 'apertura';
      if inicio is not null and v < inicio then
        raise exception 'La lectura final de % (%) es menor que la de inicio (%).', e.nombre, v, inicio;
      end if;
    end if;
    insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura)
    values (p_turno, e.id, p_momento, v)
    on conflict (turno_id, equipo_id, momento) do update set lectura = excluded.lectura;
  end loop;
end $$;

-- Abre el turno de una línea. Devuelve {estado: ok, turno_id} o el estado del PIN
-- (pin_incorrecto, bloqueado, jefe_inactivo). Los datos mal puestos lanzan error.
create or replace function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  v_pin jsonb;
  v_id uuid;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador abren turnos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.lineas_planta where id = p_linea and activo) then
    raise exception 'Elija una línea activa.';
  end if;
  if not exists (select 1 from public.turnos_plantilla where id = p_turno and activo) then
    raise exception 'Elija el turno (mañana, tarde o noche).';
  end if;
  if v_fecha > hoy or v_fecha < hoy - 1 then
    raise exception 'El turno es de hoy o de ayer (turno de noche).';
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and estado = 'abierto') then
    raise exception 'Esta línea ya tiene un turno abierto. Ciérrelo antes de abrir otro.';
  end if;
  if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then
    raise exception 'Ese turno ya se registró en esta línea y fecha.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id)
  values (p_linea, v_fecha, p_turno, p_jefe)
  returning id into v_id;
  perform public.guardar_lecturas_turno(v_id, p_linea, 'apertura', p_lecturas);
  return jsonb_build_object('estado', 'ok', 'turno_id', v_id);
end $$;

-- Cierra y entrega el turno: lecturas finales, novedades y firma del jefe que cierra.
create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_pin jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if length(coalesce(p_novedades, '')) > 1000 then
    raise exception 'Las novedades van hasta 1.000 letras.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno que cierra.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), '')
   where id = t.id;
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id);
end $$;

create or replace function public.aprobar_turno(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero en la tableta.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now() where id = t.id;
end $$;

-- Solo el administrador, con motivo. Vuelve a «abierto» (sin aprobación ni cierre).
create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador reabre turnos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se reabre el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno ya está abierto.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = t.linea_id and estado = 'abierto') then
    raise exception 'La línea tiene otro turno abierto. Ciérrelo antes de reabrir este.';
  end if;
  update public.turnos_planta
     set estado = 'abierto', cerrado_en = null, jefe_cierre_id = null, aprobado_en = null, aprobado_por = null,
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = btrim(p_motivo)
   where id = t.id;
  delete from public.lecturas_energia_turno where turno_id = t.id and momento = 'cierre';
end $$;

revoke execute on function public.opera_planta(), public.lee_planta(), public.guardar_jefe_turno(uuid, text, text, boolean),
  public.verificar_pin_jefe(uuid, text), public.guardar_lecturas_turno(uuid, uuid, text, jsonb),
  public.abrir_turno(uuid, uuid, date, uuid, text, jsonb), public.cerrar_turno(uuid, uuid, text, text, jsonb),
  public.aprobar_turno(uuid), public.reabrir_turno(uuid, text) from public, anon;
grant execute on function public.opera_planta(), public.lee_planta(), public.guardar_jefe_turno(uuid, text, text, boolean),
  public.abrir_turno(uuid, uuid, date, uuid, text, jsonb), public.cerrar_turno(uuid, uuid, text, text, jsonb),
  public.aprobar_turno(uuid), public.reabrir_turno(uuid, text) to authenticated;
-- verificar_pin_jefe y guardar_lecturas_turno solo se llaman desde las funciones de arriba.
revoke execute on function public.verificar_pin_jefe(uuid, text), public.guardar_lecturas_turno(uuid, uuid, text, jsonb) from authenticated;
