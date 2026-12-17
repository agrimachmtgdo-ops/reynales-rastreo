-- Jefe de turno · J1: Personal, equipos de turno y costo por hora (procedimiento v2 y diseño aprobados por Ronald,
-- 17-dic-2026: https://claude.ai/artifact/SwcrASLYUnpeBZZm6BSjXn).
--
--  * trabajadores: el personal de la empresa (nombre, carnet, teléfono, área, línea habitual, puesto, categoría de
--    costo, tipo de contrato, fecha de ingreso, activo). Puede enlazarse a su usuario del panel, a su jefe de turno
--    (el que firma con PIN) y a su ficha de tercero del ERP cuando haya pagos. Los sueldos NO van aquí.
--  * equipos_turno + equipos_turno_integrantes: cada línea tiene sus equipos (Soya Equipo A, B, C…) con un jefe fijo
--    y sus operadores. Un trabajador está en un solo equipo. El equipo rota de horario (J2 lo elige al abrir).
--  * costos_hora_categoria: costo mensual de cada categoría (jefe de turno, operario…) con fecha de vigencia; el
--    costo por hora = costo mensual ÷ horas del mes. Un costo nuevo no cambia los meses anteriores.
--    costo_hora_vigente(categoría, fecha) lo usa J4 (horas-hombre y costo de mano de obra por tonelada).
--
-- Permisos: leen y editan el personal y los equipos el administrador, gerencia y producción (puede_editar_planta).
-- El costo por hora lo leen y cargan solo administrador y gerencia (puede_ver_costo_planta). Todo se escribe con
-- funciones; la tabla no acepta INSERT/UPDATE/DELETE directos.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20280324000100_personal_equipos_turno.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------------------------------------------
-- Trabajadores
-- ---------------------------------------------------------------------------------------------------------------
create table public.trabajadores (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null check (length(btrim(nombre)) between 2 and 120),
  documento       text check (documento is null or length(btrim(documento)) between 4 and 20),
  documento_norm  text generated always as (public.documento_normalizado(documento)) stored,
  telefono        text check (telefono is null or length(btrim(telefono)) between 6 and 20),
  area            text not null default 'planta' check (area in ('planta', 'almacen', 'oficina', 'otro')),
  linea_id        uuid references public.lineas_planta (id) on delete set null,
  puesto          text check (puesto is null or length(btrim(puesto)) between 2 and 60),
  categoria       text not null default 'operario' check (categoria in ('jefe_turno', 'operario', 'supervisor', 'otro')),
  contrato        text not null default 'planta' check (contrato in ('planta', 'eventual')),
  fecha_ingreso   date,
  activo          boolean not null default true,
  usuario_id      uuid unique references public.usuarios (id) on delete set null,
  jefe_turno_id   uuid unique references public.jefes_turno (id) on delete set null,
  tercero_id      uuid references public.terceros (id) on delete set null,
  notas           text check (notas is null or length(notas) <= 300),
  creado_en       timestamptz not null default now(),
  creado_por      uuid references public.usuarios (id) on delete set null default auth.uid(),
  actualizado_en  timestamptz not null default now()
);
create unique index trabajadores_documento_idx on public.trabajadores (documento_norm) where documento_norm is not null;
create index trabajadores_linea_idx on public.trabajadores (linea_id);
comment on table public.trabajadores is
  'Personal de la empresa (J1, 17-dic-2026). Base para turnos, horas-hombre y futuros módulos (planillas, asistencia). '
  'Sin sueldos: el costo va por categoría en costos_hora_categoria. Se escribe con guardar_trabajador.';

alter table public.trabajadores enable row level security;
create policy trabajadores_leer on public.trabajadores for select to authenticated using (public.puede_editar_planta());
revoke all on public.trabajadores from anon;
revoke insert, update, delete, truncate on public.trabajadores from authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Equipos de turno
-- ---------------------------------------------------------------------------------------------------------------
create table public.equipos_turno (
  id         uuid primary key default gen_random_uuid(),
  linea_id   uuid not null references public.lineas_planta (id) on delete restrict,
  nombre     text not null check (length(btrim(nombre)) between 2 and 40),
  jefe_id    uuid not null references public.trabajadores (id) on delete restrict,
  activo     boolean not null default true,
  creado_en  timestamptz not null default now()
);
create unique index equipos_turno_nombre_idx on public.equipos_turno (linea_id, lower(btrim(nombre)));
create unique index equipos_turno_jefe_idx on public.equipos_turno (jefe_id) where activo;
comment on table public.equipos_turno is
  'Equipo de turno de una línea (J1): jefe fijo y operadores; rota de horario. Se escribe con guardar_equipo_turno.';

create table public.equipos_turno_integrantes (
  equipo_id     uuid not null references public.equipos_turno (id) on delete cascade,
  trabajador_id uuid not null unique references public.trabajadores (id) on delete cascade,
  primary key (equipo_id, trabajador_id)
);
comment on table public.equipos_turno_integrantes is 'Operadores de cada equipo de turno (sin el jefe). Un trabajador, un equipo.';

alter table public.equipos_turno enable row level security;
alter table public.equipos_turno_integrantes enable row level security;
create policy equipos_turno_leer on public.equipos_turno for select to authenticated using (public.puede_editar_planta());
create policy equipos_turno_integrantes_leer on public.equipos_turno_integrantes for select to authenticated using (public.puede_editar_planta());
revoke all on public.equipos_turno, public.equipos_turno_integrantes from anon;
revoke insert, update, delete, truncate on public.equipos_turno, public.equipos_turno_integrantes from authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Costo por hora por categoría (con vigencia)
-- ---------------------------------------------------------------------------------------------------------------
create table public.costos_hora_categoria (
  id              uuid primary key default gen_random_uuid(),
  categoria       text not null check (categoria in ('jefe_turno', 'operario', 'supervisor', 'otro')),
  vigente_desde   date not null,
  costo_mensual   numeric(12, 2) not null check (costo_mensual > 0 and costo_mensual <= 1000000),
  horas_mes       numeric(6, 1) not null check (horas_mes >= 40 and horas_mes <= 400),
  costo_hora      numeric(12, 2) generated always as (round(costo_mensual / horas_mes, 2)) stored,
  nota            text check (nota is null or length(nota) <= 200),
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  unique (categoria, vigente_desde)
);
comment on table public.costos_hora_categoria is
  'Costo de mano de obra por categoría (J1): costo mensual (sueldo, aportes, aguinaldo, indemnización y beneficios) '
  '÷ horas del mes, desde una fecha. Solo administrador y gerencia. Se escribe con guardar_costo_hora.';

alter table public.costos_hora_categoria enable row level security;
create policy costos_hora_categoria_leer on public.costos_hora_categoria for select to authenticated using (public.puede_ver_costo_planta());
revoke all on public.costos_hora_categoria from anon;
revoke insert, update, delete, truncate on public.costos_hora_categoria from authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Funciones
-- ---------------------------------------------------------------------------------------------------------------

-- Crea (p_id null) o corrige un trabajador. Devuelve su id.
create or replace function public.guardar_trabajador(
  p_id uuid, p_nombre text, p_documento text, p_telefono text, p_area text, p_linea uuid, p_puesto text,
  p_categoria text, p_contrato text, p_fecha_ingreso date, p_activo boolean,
  p_usuario uuid, p_jefe_turno uuid, p_notas text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_doc text := nullif(btrim(coalesce(p_documento, '')), '');
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan el personal.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nombre)), 0) < 2 then
    raise exception 'Escriba el nombre del trabajador.';
  end if;
  if coalesce(p_categoria, '') not in ('jefe_turno', 'operario', 'supervisor', 'otro') then
    raise exception 'Elija una categoría válida.';
  end if;
  if coalesce(p_area, '') not in ('planta', 'almacen', 'oficina', 'otro') then
    raise exception 'Elija un área válida.';
  end if;
  if coalesce(p_contrato, '') not in ('planta', 'eventual') then
    raise exception 'Elija el tipo de contrato.';
  end if;
  if p_categoria = 'jefe_turno' and p_linea is null then
    raise exception 'Un jefe de turno necesita su línea.';
  end if;
  if p_linea is not null and not exists (select 1 from public.lineas_planta where id = p_linea) then
    raise exception 'No existe esa línea.';
  end if;
  if p_fecha_ingreso is not null and p_fecha_ingreso > current_date then
    raise exception 'La fecha de ingreso no puede ser futura.';
  end if;
  if v_doc is not null and exists (select 1 from public.trabajadores
                                     where documento_norm = public.documento_normalizado(v_doc)
                                       and id is distinct from p_id) then
    raise exception 'Ya hay un trabajador con ese carnet.';
  end if;
  if p_usuario is not null then
    if not exists (select 1 from public.usuarios where id = p_usuario) then
      raise exception 'No existe ese usuario.';
    end if;
    if exists (select 1 from public.trabajadores where usuario_id = p_usuario and id is distinct from p_id) then
      raise exception 'Ese usuario ya está enlazado a otro trabajador.';
    end if;
  end if;
  if p_jefe_turno is not null then
    if not exists (select 1 from public.jefes_turno where id = p_jefe_turno) then
      raise exception 'No existe ese jefe de turno.';
    end if;
    if exists (select 1 from public.trabajadores where jefe_turno_id = p_jefe_turno and id is distinct from p_id) then
      raise exception 'Ese PIN de jefe de turno ya está enlazado a otro trabajador.';
    end if;
  end if;
  -- Un jefe de un equipo activo no puede dejar de ser jefe de turno ni cambiar de línea ni darse de baja.
  if p_id is not null and exists (select 1 from public.equipos_turno e where e.jefe_id = p_id and e.activo
                                    and (p_categoria <> 'jefe_turno' or p_linea is distinct from e.linea_id or not p_activo)) then
    raise exception 'Es jefe de un equipo de turno activo: primero cambie el jefe de ese equipo.';
  end if;

  if p_id is null then
    insert into public.trabajadores (nombre, documento, telefono, area, linea_id, puesto, categoria, contrato,
                                     fecha_ingreso, activo, usuario_id, jefe_turno_id, notas)
    values (btrim(p_nombre), v_doc, nullif(btrim(coalesce(p_telefono, '')), ''), p_area, p_linea,
            nullif(btrim(coalesce(p_puesto, '')), ''), p_categoria, p_contrato, p_fecha_ingreso, coalesce(p_activo, true),
            p_usuario, p_jefe_turno, nullif(btrim(coalesce(p_notas, '')), ''))
    returning id into v_id;
  else
    update public.trabajadores
       set nombre = btrim(p_nombre), documento = v_doc, telefono = nullif(btrim(coalesce(p_telefono, '')), ''),
           area = p_area, linea_id = p_linea, puesto = nullif(btrim(coalesce(p_puesto, '')), ''), categoria = p_categoria,
           contrato = p_contrato, fecha_ingreso = p_fecha_ingreso, activo = coalesce(p_activo, true),
           usuario_id = p_usuario, jefe_turno_id = p_jefe_turno, notas = nullif(btrim(coalesce(p_notas, '')), ''),
           actualizado_en = now()
     where id = p_id
    returning id into v_id;
    if v_id is null then
      raise exception 'No existe ese trabajador.';
    end if;
    -- Dado de baja: sale de su equipo.
    if not coalesce(p_activo, true) then
      delete from public.equipos_turno_integrantes where trabajador_id = v_id;
    end if;
  end if;
  return v_id;
end $$;

-- Crea (p_id null) o corrige un equipo de turno con su jefe y sus operadores (lista completa: reemplaza la anterior).
create or replace function public.guardar_equipo_turno(
  p_id uuid, p_linea uuid, p_nombre text, p_jefe uuid, p_integrantes uuid[], p_activo boolean default true)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_lista uuid[] := coalesce((select array_agg(distinct x) from unnest(coalesce(p_integrantes, '{}')) x where x is not null), '{}');
  v_mal text;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los equipos de turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nombre)), 0) < 2 then
    raise exception 'Escriba el nombre del equipo (por ejemplo «Equipo A»).';
  end if;
  if p_linea is null or not exists (select 1 from public.lineas_planta where id = p_linea) then
    raise exception 'Elija la línea del equipo.';
  end if;
  if not exists (select 1 from public.trabajadores where id = p_jefe and activo and categoria = 'jefe_turno' and linea_id = p_linea) then
    raise exception 'El jefe debe ser un trabajador activo, de categoría jefe de turno y de la misma línea.';
  end if;
  if p_jefe = any(v_lista) then
    raise exception 'El jefe ya cuenta en el equipo: no lo agregue también como operador.';
  end if;
  if cardinality(v_lista) > 20 then
    raise exception 'Un equipo tiene como máximo 20 operadores.';
  end if;
  select t.nombre into v_mal from unnest(v_lista) x left join public.trabajadores t on t.id = x
   where t.id is null or not t.activo limit 1;
  if found then
    raise exception 'Los operadores deben ser trabajadores activos%.', coalesce(' (' || v_mal || ' está de baja)', '');
  end if;
  select t.nombre into v_mal from public.equipos_turno_integrantes i join public.trabajadores t on t.id = i.trabajador_id
   where i.trabajador_id = any(v_lista) and i.equipo_id is distinct from p_id limit 1;
  if found then
    raise exception '% ya está en otro equipo: quítelo de ese equipo primero.', v_mal;
  end if;
  if exists (select 1 from public.equipos_turno where jefe_id = any(v_lista) and activo and id is distinct from p_id) then
    raise exception 'Un operador elegido es jefe de otro equipo activo.';
  end if;
  if coalesce(p_activo, true) and exists (select 1 from public.equipos_turno
                                            where jefe_id = p_jefe and activo and id is distinct from p_id) then
    raise exception 'Ese jefe ya tiene otro equipo activo.';
  end if;
  if exists (select 1 from public.equipos_turno where linea_id = p_linea and lower(btrim(nombre)) = lower(btrim(p_nombre))
                                                  and id is distinct from p_id) then
    raise exception 'Ya hay un equipo con ese nombre en la línea.';
  end if;

  if p_id is null then
    insert into public.equipos_turno (linea_id, nombre, jefe_id, activo)
    values (p_linea, btrim(p_nombre), p_jefe, coalesce(p_activo, true))
    returning id into v_id;
  else
    update public.equipos_turno set linea_id = p_linea, nombre = btrim(p_nombre), jefe_id = p_jefe, activo = coalesce(p_activo, true)
     where id = p_id returning id into v_id;
    if v_id is null then
      raise exception 'No existe ese equipo.';
    end if;
  end if;
  delete from public.equipos_turno_integrantes where equipo_id = v_id and not (trabajador_id = any(v_lista));
  -- Un equipo dado de baja suelta a sus operadores.
  if coalesce(p_activo, true) then
    insert into public.equipos_turno_integrantes (equipo_id, trabajador_id)
    select v_id, x from unnest(v_lista) x on conflict do nothing;
  else
    delete from public.equipos_turno_integrantes where equipo_id = v_id;
  end if;
  return v_id;
end $$;

-- Agrega o corrige el costo de una categoría desde una fecha (misma categoría y fecha = corrige).
create or replace function public.guardar_costo_hora(
  p_categoria text, p_vigente_desde date, p_costo_mensual numeric, p_horas_mes numeric, p_nota text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.puede_ver_costo_planta() then
    raise exception 'Solo el administrador o gerencia cargan el costo por hora.' using errcode = '42501';
  end if;
  if coalesce(p_categoria, '') not in ('jefe_turno', 'operario', 'supervisor', 'otro') then
    raise exception 'Elija una categoría válida.';
  end if;
  if p_vigente_desde is null then
    raise exception 'Indique desde qué fecha vale el costo.';
  end if;
  if p_costo_mensual is null or p_costo_mensual <= 0 or p_costo_mensual > 1000000 then
    raise exception 'Escriba el costo mensual en Bs (mayor que cero).';
  end if;
  if p_horas_mes is null or p_horas_mes < 40 or p_horas_mes > 400 then
    raise exception 'Las horas del mes van de 40 a 400.';
  end if;
  insert into public.costos_hora_categoria (categoria, vigente_desde, costo_mensual, horas_mes, nota)
  values (p_categoria, p_vigente_desde, round(p_costo_mensual, 2), round(p_horas_mes, 1), nullif(btrim(coalesce(p_nota, '')), ''))
  on conflict (categoria, vigente_desde) do update
    set costo_mensual = excluded.costo_mensual, horas_mes = excluded.horas_mes, nota = excluded.nota,
        registrado_por = auth.uid(), registrado_en = now()
  returning id into v_id;
  return v_id;
end $$;

-- Costo por hora vigente de una categoría en una fecha (null si no hay). Interna: la usa J4.
create or replace function public.costo_hora_vigente(p_categoria text, p_fecha date)
returns numeric language sql stable security definer
set search_path = public as $$
  select c.costo_hora from public.costos_hora_categoria c
   where c.categoria = p_categoria and c.vigente_desde <= p_fecha
   order by c.vigente_desde desc limit 1
$$;

revoke execute on function
  public.guardar_trabajador(uuid, text, text, text, text, uuid, text, text, text, date, boolean, uuid, uuid, text),
  public.guardar_equipo_turno(uuid, uuid, text, uuid, uuid[], boolean),
  public.guardar_costo_hora(text, date, numeric, numeric, text),
  public.costo_hora_vigente(text, date)
  from public, anon, authenticated;
grant execute on function
  public.guardar_trabajador(uuid, text, text, text, text, uuid, text, text, text, date, boolean, uuid, uuid, text),
  public.guardar_equipo_turno(uuid, uuid, text, uuid, uuid[], boolean),
  public.guardar_costo_hora(text, date, numeric, numeric, text)
  to authenticated;
