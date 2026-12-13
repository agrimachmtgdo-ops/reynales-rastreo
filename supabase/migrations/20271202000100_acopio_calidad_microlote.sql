-- =============================================================================
-- Fase 1 · Parte B · Acopio de maní en la Planta Monteagudo: análisis de calidad, microlotes y aflatoxina
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 2).
-- Se apoya en la Parte A (20271201000100_acopio_productores_boleta.sql) y, como ella, va detrás del módulo «acopio»:
-- con el módulo apagado (Yacuiba) las tablas no muestran filas y todas las funciones se niegan (exigir_acopio()).
--
--  1 · Configuración (acopio_configuracion, solo el administrador, con guardar_configuracion_calidad_acopio()):
--      · aflatoxina_obligatoria: si cada microlote espera el resultado de laboratorio antes de quedar liberado.
--        Viene PRENDIDA (lo más seguro). Apagarla (y todo cambio de la configuración) pide motivo y queda en
--        acopio_calidad_cambios (antes, después, motivo, quién y cuándo), igual que cada cambio de un destino.
--      · calibres_tolerancia_pct: cuánto puede apartarse de 100 % la suma de la distribución por calibre (0 = exacto).
--  2 · Qué se mide: los rubros y los calibres son los del catálogo de la Fase 0 para el producto que se acopia
--      (rubros_recepcion y clases_producto: Catálogos → Planta → Materias primas → «Editar muestra»), con su tope de
--      alerta y su máximo para aceptar, sin nada escrito en el código. La aflatoxina no va en la muestra: se registra
--      por microlote con su resultado de laboratorio.
--  3 · Destinos y límites de aflatoxina (acopio_destinos, solo el administrador): destino, límite de aflatoxinas
--      totales en ppb, límite de B1 (opcional) y qué corresponde con un microlote fuera de límite (retener, rechazar,
--      otro destino o precio distinto). Nada viene cargado: los límites los entrega Ronald.
--  4 · Análisis de calidad (analisis_calidad_acopio + valores + calibres): por boleta o por microlote, con quién y
--      cuándo. Uno vigente por boleta (o por microlote); uno nuevo reemplaza al anterior, que queda guardado. Si un
--      rubro pasa su «máximo para aceptar», el análisis queda fuera_aceptacion y los microlotes de esa boleta nacen
--      «pendiente de laboratorio» aunque la aflatoxina no sea obligatoria. Corregir la calidad cuando ya hay un
--      microlote liberado lo hacen solo gerencia o el administrador.
--  5 · Microlotes (microlotes_acopio): cada boleta (o parte de ella) se divide en uno o más microlotes con código
--      propio (ML-001001-1), kg (redondeados a 0,01 kg en la base), calibre, ubicación, destino y estado.
--      Trazabilidad en los dos sentidos: microlote → boleta → productor (proveedor_id copiado de la boleta) y
--      productor → microlotes. La suma de los microlotes no pasa el neto de la boleta. Un microlote que espera
--      laboratorio lleva destino y ubicación; uno retenido, ubicación.
--  6 · Aflatoxina por microlote: cada resultado de laboratorio queda en resultados_aflatoxina_acopio (quién, cuándo,
--      ppb, B1, método, código de muestra, certificado). El microlote muestra siempre el PEOR resultado de su muestra
--      vigente, comparado con el límite de SU destino (el resultado no cambia el destino: eso lo decide gerencia o el
--      administrador, con motivo). pendiente_laboratorio → (dentro del límite) liberado o (fuera) retenido. Un
--      resultado nuevo nunca mejora a un retenido: solo cuenta una muestra nueva que gerencia o el administrador
--      ordenan con motivo («remuestrear»). Liberar un retenido respeta lo que el destino manda fuera de límite:
--      «rechazar» u «otro destino» no se liberan; «retener» o «precio distinto» los libera solo el administrador, con
--      motivo. Cada paso queda en microlotes_acopio_eventos con motivo, usuario y hora.
--  7 · anular_boleta_acopio() (de la Parte A) ahora se niega si la boleta tiene microlotes sin anular. Un microlote se
--      anula solo si espera laboratorio o está liberado y no tiene ningún resultado (nunca un retenido o rechazado).
--
-- Permisos: leen administrador, gerencia, almacén y producción (ve_acopio()). Registran calidad, microlotes y
-- resultados de laboratorio: almacén, producción o el administrador (puede_registrar_recepcion()). Retener a la
-- espera de laboratorio: además gerencia. Deciden sobre un microlote (destino, remuestreo, rechazo, liberación) y
-- anulan microlotes: gerencia o el administrador. Configuran: solo el administrador. Logística, comercial y tesorería
-- no ven nada.
-- Precios y liquidación llegan en la Parte C (solo se liquida un microlote liberado).
-- Reversión: supabase/revertir/20271202000100_acopio_calidad_microlote.sql (se detiene si hay análisis o microlotes).
-- =============================================================================

-- Quién decide sobre un microlote (gerencia o el administrador) y quién configura (el administrador).
create or replace function public.acopio_decide()
returns boolean language sql stable
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;
revoke all on function public.acopio_decide() from public, anon, authenticated;

create or replace function public.acopio_es_admin()
returns boolean language sql stable
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
$$;
revoke all on function public.acopio_es_admin() from public, anon, authenticated;

-- Motivo de 5 a 300 caracteres (null si no llegó).
create or replace function public.acopio_motivo(p text, p_mensaje text)
returns text language plpgsql immutable
set search_path = public as $$
declare
  v text := nullif(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')), '');
begin
  if v is null then return null; end if;
  if length(v) < 5 then raise exception '%', p_mensaje; end if;
  if length(v) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  return v;
end $$;
revoke all on function public.acopio_motivo(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Configuración de la calidad del acopio (y la historia de sus cambios)
-- ---------------------------------------------------------------------------
alter table public.acopio_configuracion
  add column aflatoxina_obligatoria boolean not null default true,
  add column calibres_tolerancia_pct numeric(4, 2) not null default 0
    check (calibres_tolerancia_pct between 0 and 5);
comment on column public.acopio_configuracion.aflatoxina_obligatoria is
  'true = cada microlote nuevo queda «pendiente de laboratorio» hasta registrar su resultado de aflatoxina. Viene prendido; apagarlo pide motivo (acopio_calidad_cambios).';
comment on column public.acopio_configuracion.calibres_tolerancia_pct is
  'Cuántos puntos puede apartarse de 100 % la suma de la distribución por calibre de una muestra (0 = debe sumar 100,00 %).';

create table public.acopio_calidad_cambios (
  id         bigint generated always as identity primary key,
  tipo       text not null check (tipo in ('configuracion', 'destino')),
  referencia uuid,
  antes      jsonb,
  despues    jsonb not null,
  motivo     text check (motivo is null or length(motivo) between 5 and 300),
  usuario    uuid references public.usuarios (id) on delete set null,
  en         timestamptz not null default now(),
  -- La configuración de la calidad no cambia sin motivo.
  constraint acopio_calidad_cambios_motivo check (tipo <> 'configuracion' or motivo is not null)
);
comment on table public.acopio_calidad_cambios is
  'Historia de los cambios de la configuración de la calidad del acopio (aflatoxina obligatoria, tolerancia de calibres; siempre con motivo) y de los destinos con sus límites de aflatoxina: antes, después, motivo, quién y cuándo.';
create index acopio_calidad_cambios_idx on public.acopio_calidad_cambios (tipo, en desc);
alter table public.acopio_calidad_cambios enable row level security;
create policy acopio_calidad_cambios_leer on public.acopio_calidad_cambios for select to authenticated using (public.ve_acopio());
revoke all on public.acopio_calidad_cambios from anon, authenticated;
grant select on public.acopio_calidad_cambios to authenticated;

-- p_datos: {aflatoxina_obligatoria?, calibres_tolerancia_pct?, motivo} (solo cambia lo que llega; el motivo es
-- obligatorio si algo cambia). Devuelve true si cambió algo.
create or replace function public.guardar_configuracion_calidad_acopio(p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_afla boolean;
  v_tol numeric;
  v_motivo text;
  c public.acopio_configuracion;
  antes public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_es_admin(), 'Solo el administrador cambia la configuración del acopio.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into c from public.acopio_configuracion where id for update;
  antes := c;
  if p_datos ? 'aflatoxina_obligatoria' then
    v_afla := case when jsonb_typeof(p_datos -> 'aflatoxina_obligatoria') = 'boolean' then (p_datos ->> 'aflatoxina_obligatoria')::boolean
                   when p_datos ->> 'aflatoxina_obligatoria' in ('true', 'false') then (p_datos ->> 'aflatoxina_obligatoria')::boolean end;
    if v_afla is null then raise exception 'Indique si el análisis de aflatoxina es obligatorio (sí o no).'; end if;
    c.aflatoxina_obligatoria := v_afla;
  end if;
  if p_datos ? 'calibres_tolerancia_pct' then
    v_tol := public.acopio_numero(p_datos ->> 'calibres_tolerancia_pct', 'La tolerancia de la suma de calibres debe ser un número.');
    if v_tol is null or v_tol < 0 or v_tol > 5 then
      raise exception 'La tolerancia de la suma de calibres va de 0 a 5 puntos.';
    end if;
    c.calibres_tolerancia_pct := round(v_tol, 2);
  end if;
  if c.aflatoxina_obligatoria = antes.aflatoxina_obligatoria and c.calibres_tolerancia_pct = antes.calibres_tolerancia_pct then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then
    raise exception '%', case when antes.aflatoxina_obligatoria and not c.aflatoxina_obligatoria
      then 'Escriba el motivo para dejar el análisis de aflatoxina sin obligación (queda en la historia).'
      else 'Escriba el motivo del cambio (queda en la historia).' end;
  end if;
  update public.acopio_configuracion
     set aflatoxina_obligatoria = c.aflatoxina_obligatoria, calibres_tolerancia_pct = c.calibres_tolerancia_pct,
         actualizado_en = now(), actualizado_por = auth.uid()
   where id;
  insert into public.acopio_calidad_cambios (tipo, antes, despues, motivo, usuario)
  values ('configuracion',
          jsonb_build_object('aflatoxina_obligatoria', antes.aflatoxina_obligatoria, 'calibres_tolerancia_pct', antes.calibres_tolerancia_pct),
          jsonb_build_object('aflatoxina_obligatoria', c.aflatoxina_obligatoria, 'calibres_tolerancia_pct', c.calibres_tolerancia_pct),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_configuracion_calidad_acopio(jsonb) from public, anon;
grant execute on function public.guardar_configuracion_calidad_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Qué se mide: rubros y calibres del catálogo de la Fase 0 (ayudas internas)
-- ---------------------------------------------------------------------------
-- Rubros de la muestra del acopio: los del producto en rubros_recepcion (activos) o, si no tiene ninguno, los de omisión
-- de su tipo (igual que rubros_de_recepcion), sin la aflatoxina (que va por microlote, con su laboratorio). Con su tope
-- de alerta (solo avisa) y su máximo para aceptar (sobre él, el análisis queda fuera de aceptación).
create or replace function public.acopio_rubros(p_producto uuid)
returns table (rubro text, nombre text, unidad text, minimo numeric, maximo numeric, obligatorio boolean, orden integer,
               tope_alerta numeric, maximo_aceptar numeric)
language sql stable
set search_path = public as $$
  select r.rubro, r.nombre, r.unidad, r.minimo, r.maximo, r.obligatorio, r.orden, r.tope_alerta, r.maximo_aceptar
    from public.rubros_recepcion r
   where r.producto_id = p_producto and r.activo and r.rubro <> 'aflatoxina'
  union all
  select d.rubro, d.nombre, d.unidad, d.minimo, d.maximo, d.obligatorio, d.orden, d.tope_alerta, null::numeric
    from public.productos p
    cross join lateral public.rubros_por_omision(case p.tipo_material when 'aditivo' then 'aditivo' else 'materia_prima' end,
                                                 p.recepcion_humedad_tope, p.recepcion_impurezas_tope) d
   where p.id = p_producto and p.tipo_material in ('materia_prima', 'aditivo')
     and not exists (select 1 from public.rubros_recepcion r where r.producto_id = p.id)
$$;
revoke all on function public.acopio_rubros(uuid) from public, anon, authenticated;

-- Calibres del producto: los suyos o los de su producto base (activos), solo de catálogos de materia prima o aditivo
-- (igual que la recepción configurable).
create or replace function public.acopio_clases(p_producto uuid)
returns table (id uuid, codigo text, orden integer)
language sql stable
set search_path = public as $$
  select cp.id, cp.codigo, cp.orden
    from public.productos p
    join public.clases_producto cp on cp.producto_id in (p.id, p.producto_base_id) and cp.activo
    join public.productos o on o.id = cp.producto_id and o.tipo_material in ('materia_prima', 'aditivo')
   where p.id = p_producto
$$;
revoke all on function public.acopio_clases(uuid) from public, anon, authenticated;

-- Números para mensajes: «12,5».
create or replace function public.acopio_texto_numero(p numeric)
returns text language sql immutable
set search_path = public as $$
  select replace(trim_scale(p)::text, '.', ',')
$$;
revoke all on function public.acopio_texto_numero(numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Destinos y límites de aflatoxina (sin valores inventados: los carga el administrador)
-- ---------------------------------------------------------------------------
create table public.acopio_destinos (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null check (length(btrim(nombre)) between 2 and 60),
  limite_ppb      numeric(8, 2) not null check (limite_ppb > 0 and limite_ppb <= 1000),
  limite_b1_ppb   numeric(8, 2) check (limite_b1_ppb is null or (limite_b1_ppb > 0 and limite_b1_ppb <= limite_ppb)),
  accion          text not null check (accion in ('retener', 'rechazar', 'otro_destino', 'precio_distinto')),
  activo          boolean not null default true,
  orden           integer not null default 0,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.acopio_destinos is
  'Destinos del maní acopiado con su límite de aflatoxinas totales (ppb), su límite de B1 (opcional, no mayor que el total) y qué corresponde con un microlote fuera de límite (accion): retener o precio_distinto (lo libera solo el administrador, con motivo), rechazar (se rechaza o se cambia de destino) u otro_destino (se cambia de destino). Fuera de límite el microlote queda siempre retenido. Se cambia con guardar_destino_aflatoxina() (queda en acopio_calidad_cambios).';
create unique index acopio_destinos_nombre_idx on public.acopio_destinos (lower(btrim(nombre)));
alter table public.acopio_destinos enable row level security;
create policy acopio_destinos_leer on public.acopio_destinos for select to authenticated using (public.ve_acopio());
revoke all on public.acopio_destinos from anon, authenticated;
grant select on public.acopio_destinos to authenticated;

-- Dictamen de un resultado contra los límites de un destino: fuera si las aflatoxinas totales pasan su límite o si la
-- B1 pasa el suyo. Sin B1 en el resultado y con límite de B1 en el destino, se compara el total (la B1 es parte del
-- total: si el total no pasa el límite de B1, la B1 tampoco; si lo pasa, no se puede asegurar y queda fuera).
create or replace function public.acopio_dictamen(p_ppb numeric, p_b1 numeric, p_limite numeric, p_limite_b1 numeric)
returns text language sql immutable
set search_path = public as $$
  select case when p_ppb > p_limite
                or (p_limite_b1 is not null and coalesce(p_b1, p_ppb) > p_limite_b1) then 'fuera_limite'
              else 'dentro_limite' end
$$;
revoke all on function public.acopio_dictamen(numeric, numeric, numeric, numeric) from public, anon, authenticated;

-- p_id null = nuevo. p_datos: {nombre, limite_ppb, limite_b1_ppb?, accion, activo?, orden?, motivo?}. No se borran:
-- se desactivan. Cada cambio queda en acopio_calidad_cambios (con el motivo, si llega).
create or replace function public.guardar_destino_aflatoxina(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_nombre text;
  v_limite numeric;
  v_b1 numeric;
  v_accion text;
  v_activo boolean;
  v_orden numeric;
  v_motivo text;
  antes public.acopio_destinos;
  despues public.acopio_destinos;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_es_admin(), 'Solo el administrador cambia los límites de aflatoxina.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  v_nombre := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'nombre', ''), '\s+', ' ', 'g')), '');
  if v_nombre is null or length(v_nombre) not between 2 and 60 then
    raise exception 'Escriba el destino (2 a 60 caracteres), por ejemplo el mercado o el cliente.';
  end if;
  v_limite := public.acopio_numero(p_datos ->> 'limite_ppb', 'El límite de aflatoxina debe ser un número (ppb).');
  if v_limite is null or v_limite <= 0 or v_limite > 1000 then
    raise exception 'El límite de aflatoxina va de más de 0 a 1.000 ppb.';
  end if;
  v_limite := round(v_limite, 2);
  v_b1 := public.acopio_numero(p_datos ->> 'limite_b1_ppb', 'El límite de aflatoxina B1 debe ser un número (ppb).');
  if v_b1 is not null then
    v_b1 := round(v_b1, 2);
    if v_b1 <= 0 or v_b1 > v_limite then
      raise exception 'El límite de B1 va de más de 0 hasta el límite de aflatoxinas totales (% ppb).', public.acopio_texto_numero(v_limite);
    end if;
  end if;
  v_accion := nullif(btrim(p_datos ->> 'accion'), '');
  if v_accion is null or v_accion not in ('retener', 'rechazar', 'otro_destino', 'precio_distinto') then
    raise exception 'Elija qué corresponde con un microlote fuera de límite: retener, rechazar, otro destino o precio distinto.';
  end if;
  v_activo := coalesce(case when jsonb_typeof(p_datos -> 'activo') = 'boolean' then (p_datos ->> 'activo')::boolean
                            when p_datos ->> 'activo' in ('true', 'false') then (p_datos ->> 'activo')::boolean end, true);
  v_orden := public.acopio_numero(p_datos ->> 'orden', 'El orden debe ser un número entero.');
  if v_orden is not null and (v_orden <> trunc(v_orden) or abs(v_orden) > 10000) then
    raise exception 'El orden debe ser un número entero.';
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'El motivo del cambio va de 5 a 300 caracteres.');
  if exists (select 1 from public.acopio_destinos d where lower(btrim(d.nombre)) = lower(v_nombre) and d.id is distinct from p_id) then
    raise exception 'Ya hay un destino «%».', v_nombre;
  end if;

  if p_id is null then
    insert into public.acopio_destinos (nombre, limite_ppb, limite_b1_ppb, accion, activo, orden, actualizado_por)
    values (v_nombre, v_limite, v_b1, v_accion, v_activo,
            coalesce(v_orden::integer, (select coalesce(max(orden), 0) + 1 from public.acopio_destinos)), auth.uid())
    returning * into despues;
  else
    select * into antes from public.acopio_destinos where id = p_id for update;
    if antes.id is null then raise exception 'El destino ya no existe.'; end if;
    update public.acopio_destinos
       set nombre = v_nombre, limite_ppb = v_limite, limite_b1_ppb = v_b1, accion = v_accion, activo = v_activo,
           orden = coalesce(v_orden::integer, orden), actualizado_en = now(), actualizado_por = auth.uid()
     where id = p_id
    returning * into despues;
  end if;
  v_id := despues.id;
  insert into public.acopio_calidad_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('destino', v_id,
          case when antes.id is null then null else jsonb_build_object('nombre', antes.nombre, 'limite_ppb', antes.limite_ppb,
            'limite_b1_ppb', antes.limite_b1_ppb, 'accion', antes.accion, 'activo', antes.activo) end,
          jsonb_build_object('nombre', despues.nombre, 'limite_ppb', despues.limite_ppb, 'limite_b1_ppb', despues.limite_b1_ppb,
            'accion', despues.accion, 'activo', despues.activo),
          v_motivo, auth.uid());
  return v_id;
end $$;
revoke all on function public.guardar_destino_aflatoxina(uuid, jsonb) from public, anon;
grant execute on function public.guardar_destino_aflatoxina(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Microlotes
-- ---------------------------------------------------------------------------
create table public.microlotes_acopio (
  id                   uuid primary key default gen_random_uuid(),
  codigo               text not null unique check (codigo ~ '^ML-[0-9]{6,8}-[0-9]{1,3}$'),
  boleta_id            uuid not null references public.boletas_acopio (id) on delete restrict,
  numero               smallint not null check (numero between 1 and 999),
  proveedor_id         uuid not null references public.proveedores (id) on delete restrict,
  kg                   numeric(10, 2) not null check (kg > 0 and kg <= 75000),
  clase_id             uuid references public.clases_producto (id) on delete restrict,
  ubicacion            text check (ubicacion is null or length(btrim(ubicacion)) between 2 and 60),
  destino_id           uuid references public.acopio_destinos (id) on delete restrict,
  estado               text not null check (estado in ('pendiente_laboratorio', 'liberado', 'retenido', 'rechazado', 'anulado')),
  requiere_laboratorio boolean not null,
  -- Muestra vigente: 1 al crear; sube con cada retención o remuestreo (los resultados de antes quedan guardados).
  muestra              smallint not null default 1 check (muestra between 1 and 99),
  -- El resultado que manda (el peor de la muestra vigente) y su dictamen contra los límites del destino.
  aflatoxina_resultado_id uuid,
  aflatoxina_ppb       numeric(10, 2) check (aflatoxina_ppb is null or aflatoxina_ppb between 0 and 10000),
  aflatoxina_b1_ppb    numeric(10, 2) check (aflatoxina_b1_ppb is null or aflatoxina_b1_ppb between 0 and 10000),
  aflatoxina_limite_ppb numeric(8, 2),
  aflatoxina_limite_b1_ppb numeric(8, 2),
  aflatoxina_dictamen  text check (aflatoxina_dictamen is null or aflatoxina_dictamen in ('dentro_limite', 'fuera_limite')),
  decision_motivo      text check (decision_motivo is null or length(decision_motivo) between 5 and 300),
  decision_por         uuid references public.usuarios (id) on delete set null,
  decision_en          timestamptz,
  creado_por           uuid references public.usuarios (id) on delete set null,
  creado_en            timestamptz not null default now(),
  anulado_en           timestamptz,
  anulado_por          uuid references public.usuarios (id) on delete set null,
  anulado_motivo       text check (anulado_motivo is null or length(anulado_motivo) between 5 and 300),
  unique (boleta_id, numero),
  -- Un microlote que espera laboratorio no queda liberado sin su resultado ni sin su destino, y un retenido siempre
  -- tiene resultado.
  constraint microlotes_acopio_liberado check (estado <> 'liberado' or not requiere_laboratorio
                                               or (aflatoxina_ppb is not null and destino_id is not null)),
  constraint microlotes_acopio_retenido check (estado <> 'retenido' or (aflatoxina_ppb is not null and aflatoxina_dictamen is not null)),
  constraint microlotes_acopio_pendiente check (estado <> 'pendiente_laboratorio' or requiere_laboratorio),
  -- Lo que espera laboratorio o está retenido tiene dónde encontrarse.
  constraint microlotes_acopio_ubicacion check (estado not in ('pendiente_laboratorio', 'retenido') or ubicacion is not null),
  constraint microlotes_acopio_resultado check ((aflatoxina_ppb is null) = (aflatoxina_dictamen is null)
                                                and (aflatoxina_ppb is null) = (aflatoxina_limite_ppb is null)
                                                and (aflatoxina_ppb is null) = (aflatoxina_resultado_id is null)
                                                and (aflatoxina_b1_ppb is null or aflatoxina_ppb is not null)
                                                and (aflatoxina_limite_b1_ppb is null or aflatoxina_ppb is not null)),
  constraint microlotes_acopio_anulado check ((estado = 'anulado') = (anulado_en is not null) and (anulado_en is null) = (anulado_motivo is null))
);
comment on table public.microlotes_acopio is
  'Microlote de acopio: una boleta (o parte de ella) con código propio, kg (0,01 kg), calibre, ubicación, destino y estado. proveedor_id es el productor de la boleta (trazabilidad en los dos sentidos). estado: pendiente_laboratorio (espera el resultado de aflatoxina), liberado, retenido (fuera de límite: decide gerencia), rechazado o anulado. requiere_laboratorio = false: nació sin análisis de aflatoxina obligatorio. aflatoxina_*: el peor resultado de la muestra vigente (resultados_aflatoxina_acopio) contra los límites del destino. Solo un liberado se consume o liquida. Se crean con crear_microlotes_acopio().';
create index microlotes_acopio_boleta_idx on public.microlotes_acopio (boleta_id);
create index microlotes_acopio_proveedor_idx on public.microlotes_acopio (proveedor_id, creado_en desc);
create index microlotes_acopio_estado_idx on public.microlotes_acopio (estado) where estado in ('pendiente_laboratorio', 'retenido');

create table public.microlotes_acopio_eventos (
  id           bigint generated always as identity primary key,
  microlote_id uuid not null references public.microlotes_acopio (id) on delete cascade,
  evento       text not null check (evento in ('creado', 'laboratorio', 'retenido', 'remuestreo', 'liberado', 'rechazado', 'destino', 'anulado')),
  estado       text not null,
  motivo       text,
  detalle      jsonb not null default '{}' check (jsonb_typeof(detalle) = 'object'),
  usuario      uuid references public.usuarios (id) on delete set null,
  en           timestamptz not null default now()
);
comment on table public.microlotes_acopio_eventos is 'Historia de cada microlote: creación (detalle.sin_analisis = nació sin análisis de aflatoxina obligatorio), resultados de laboratorio, retenciones, remuestreos y decisiones de gerencia, con motivo, usuario y hora.';
create index microlotes_acopio_eventos_idx on public.microlotes_acopio_eventos (microlote_id, en);

-- Cada resultado de laboratorio de aflatoxina, tal como llegó (ninguno se borra ni se cambia).
create table public.resultados_aflatoxina_acopio (
  id              uuid primary key default gen_random_uuid(),
  microlote_id    uuid not null references public.microlotes_acopio (id) on delete cascade,
  muestra         smallint not null check (muestra between 1 and 99),
  ppb             numeric(10, 2) not null check (ppb between 0 and 10000),
  b1_ppb          numeric(10, 2) check (b1_ppb is null or (b1_ppb >= 0 and b1_ppb <= ppb)),
  metodo          text not null check (length(btrim(metodo)) between 2 and 60),
  laboratorio     text check (laboratorio is null or length(btrim(laboratorio)) between 2 and 80),
  codigo_muestra  text check (codigo_muestra is null or length(btrim(codigo_muestra)) between 1 and 40),
  certificado     text check (certificado is null or length(btrim(certificado)) between 1 and 60),
  fecha           date not null,
  destino_id      uuid not null references public.acopio_destinos (id) on delete restrict,
  limite_ppb      numeric(8, 2) not null,
  limite_b1_ppb   numeric(8, 2),
  dictamen        text not null check (dictamen in ('dentro_limite', 'fuera_limite')),
  -- true si al registrarlo pasó a ser el resultado que manda en el microlote (el peor de su muestra).
  cuenta          boolean not null,
  registrado_por  uuid references public.usuarios (id) on delete set null,
  registrado_en   timestamptz not null default now()
);
comment on table public.resultados_aflatoxina_acopio is
  'Resultados de laboratorio de aflatoxina de cada microlote: quién y cuándo, ppb totales, B1 (si llegó), método, laboratorio, código de muestra, certificado, el destino y sus límites al registrarlo, y el dictamen. muestra = la muestra del microlote a la que pertenece (sube con cada retención o remuestreo). Se registran con registrar_aflatoxina_acopio().';
create index resultados_aflatoxina_acopio_idx on public.resultados_aflatoxina_acopio (microlote_id, muestra, registrado_en);
alter table public.microlotes_acopio
  add constraint microlotes_acopio_resultado_fk foreign key (aflatoxina_resultado_id)
    references public.resultados_aflatoxina_acopio (id) on delete set null;

-- ---------------------------------------------------------------------------
-- 4 · Análisis de calidad (por boleta o por microlote)
-- ---------------------------------------------------------------------------
create table public.analisis_calidad_acopio (
  id               uuid primary key default gen_random_uuid(),
  boleta_id        uuid not null references public.boletas_acopio (id) on delete restrict,
  microlote_id     uuid references public.microlotes_acopio (id) on delete restrict,
  observaciones    text check (observaciones is null or length(observaciones) <= 300),
  -- Algún rubro pasa su «máximo para aceptar» del catálogo (los rubros, en rubros_fuera).
  fuera_aceptacion boolean not null default false,
  rubros_fuera     text[] not null default '{}',
  registrado_por   uuid references public.usuarios (id) on delete set null,
  registrado_en    timestamptz not null default now(),
  reemplazado_en   timestamptz,
  reemplazado_por  uuid references public.analisis_calidad_acopio (id) on delete set null,
  constraint analisis_calidad_acopio_fuera check (fuera_aceptacion = (cardinality(rubros_fuera) > 0))
);
comment on table public.analisis_calidad_acopio is
  'Análisis de calidad de la muestra de una boleta de acopio (microlote_id vacío) o de un microlote. Vigente = reemplazado_en vacío; uno nuevo reemplaza al anterior, que se conserva. fuera_aceptacion: algún rubro pasa su máximo para aceptar (los microlotes de la boleta nacen pendientes de laboratorio). Se registra con registrar_calidad_acopio().';
-- Uno vigente por boleta y uno vigente por microlote.
create unique index analisis_calidad_acopio_vigente_boleta on public.analisis_calidad_acopio (boleta_id)
  where reemplazado_en is null and microlote_id is null;
create unique index analisis_calidad_acopio_vigente_microlote on public.analisis_calidad_acopio (microlote_id)
  where reemplazado_en is null and microlote_id is not null;

create table public.valores_calidad_acopio (
  analisis_id uuid not null references public.analisis_calidad_acopio (id) on delete cascade,
  rubro       text not null,
  nombre      text not null,
  unidad      text not null,
  valor       numeric(10, 3) not null,
  orden       integer not null default 0,
  primary key (analisis_id, rubro)
);
comment on table public.valores_calidad_acopio is 'Resultado de cada rubro de la muestra (nombre y unidad copiados del catálogo al registrar).';

create table public.calibres_calidad_acopio (
  analisis_id uuid not null references public.analisis_calidad_acopio (id) on delete cascade,
  clase_id    uuid not null references public.clases_producto (id) on delete restrict,
  codigo      text not null,
  pct         numeric(5, 2) not null check (pct between 0 and 100),
  orden       integer not null default 0,
  primary key (analisis_id, clase_id)
);
comment on table public.calibres_calidad_acopio is 'Distribución por calibre de la muestra, en % (código del calibre copiado del catálogo al registrar).';

alter table public.microlotes_acopio enable row level security;
alter table public.microlotes_acopio_eventos enable row level security;
alter table public.resultados_aflatoxina_acopio enable row level security;
alter table public.analisis_calidad_acopio enable row level security;
alter table public.valores_calidad_acopio enable row level security;
alter table public.calibres_calidad_acopio enable row level security;
create policy microlotes_acopio_leer on public.microlotes_acopio for select to authenticated using (public.ve_acopio());
create policy microlotes_acopio_eventos_leer on public.microlotes_acopio_eventos for select to authenticated using (public.ve_acopio());
create policy resultados_aflatoxina_acopio_leer on public.resultados_aflatoxina_acopio for select to authenticated using (public.ve_acopio());
create policy analisis_calidad_acopio_leer on public.analisis_calidad_acopio for select to authenticated using (public.ve_acopio());
create policy valores_calidad_acopio_leer on public.valores_calidad_acopio for select to authenticated using (public.ve_acopio());
create policy calibres_calidad_acopio_leer on public.calibres_calidad_acopio for select to authenticated using (public.ve_acopio());
revoke all on public.microlotes_acopio, public.microlotes_acopio_eventos, public.resultados_aflatoxina_acopio,
  public.analisis_calidad_acopio, public.valores_calidad_acopio, public.calibres_calidad_acopio from anon, authenticated;
grant select on public.microlotes_acopio, public.microlotes_acopio_eventos, public.resultados_aflatoxina_acopio,
  public.analisis_calidad_acopio, public.valores_calidad_acopio, public.calibres_calidad_acopio to authenticated;

-- p_datos: {id? (lo arma la pantalla; si llega dos veces se devuelve el mismo análisis), boleta_id? (o microlote_id),
--   microlote_id?, valores: {rubro: valor}, calibres: [{clase_id, pct}], observaciones?}
-- Los valores llegan tal como se escribieron: se redondean aquí (rubros a 0,001; calibres a 0,01 %).
-- Un rubro sobre su «máximo para aceptar» del catálogo deja el análisis fuera_aceptacion (no lo impide).
-- Corregir (reemplazar) la calidad cuando ya hay un microlote liberado que depende de ella: solo gerencia o el
-- administrador. Devuelve {id, fuera_aceptacion, rubros_fuera} (y repetido: true si ya estaba registrado).
create or replace function public.registrar_calidad_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_boleta uuid;
  v_micro uuid;
  v_boleta_micro uuid;
  b public.boletas_acopio;
  m public.microlotes_acopio;
  c public.acopio_configuracion;
  a public.analisis_calidad_acopio;
  v_valores jsonb := coalesce(p_datos -> 'valores', '{}');
  v_calibres jsonb := coalesce(p_datos -> 'calibres', '[]');
  v_obs text;
  v_previo uuid;
  v_tras_liberado boolean;
  v_n integer := 0;
  v_hay_clases boolean;
  v_suma numeric := 0;
  v_vistas uuid[] := '{}';
  v_fuera text[] := '{}';
  v_clase uuid;
  v_pct numeric;
  v_v numeric;
  v_clave text;
  r record;
  e jsonb;
  k bigint;
  v_filas_valor jsonb := '[]';
  v_filas_calibre jsonb := '[]';
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion() or public.acopio_decide(),
    'La calidad del acopio la registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del análisis.'; end if;
  if jsonb_typeof(v_valores) <> 'object' then raise exception 'Los resultados de la muestra no son válidos.'; end if;
  if jsonb_typeof(v_calibres) <> 'array' then raise exception 'La distribución por calibre no es válida.'; end if;
  v_id := public.acopio_uuid(p_datos ->> 'id', 'El identificador del análisis no es válido.');
  v_boleta := public.acopio_uuid(p_datos ->> 'boleta_id', 'La boleta no es válida.');
  v_micro := public.acopio_uuid(p_datos ->> 'microlote_id', 'El microlote no es válido.');

  if v_micro is not null then
    select ml.boleta_id into v_boleta_micro from public.microlotes_acopio ml where ml.id = v_micro;
    if v_boleta_micro is null then raise exception 'El microlote no existe.'; end if;
    if v_boleta is not null and v_boleta <> v_boleta_micro then raise exception 'El microlote no es de esa boleta.'; end if;
    v_boleta := v_boleta_micro;
  end if;
  if v_boleta is null then raise exception 'Elija la boleta.'; end if;
  -- Un análisis a la vez por boleta (el vigente se reemplaza sin choques); después, el microlote (mismo orden que
  -- crear_microlotes_acopio y anular_boleta_acopio: primero la boleta).
  select * into b from public.boletas_acopio where id = v_boleta for update;
  if b.id is null then raise exception 'La boleta no existe.'; end if;
  if v_micro is not null then
    select * into m from public.microlotes_acopio where id = v_micro for update;
    if m.id is null or m.boleta_id <> v_boleta then raise exception 'El microlote no es de esa boleta.'; end if;
  end if;

  -- Ya registrado (doble toque o reintento): se mira después del bloqueo, y solo vale para la misma boleta y microlote.
  if v_id is not null then
    select * into a from public.analisis_calidad_acopio where id = v_id;
    if a.id is not null then
      if a.boleta_id <> v_boleta or a.microlote_id is distinct from v_micro then
        raise exception 'El identificador del análisis ya se usó en otra boleta o microlote. Recargue la página.';
      end if;
      return jsonb_build_object('id', v_id, 'repetido', true, 'fuera_aceptacion', a.fuera_aceptacion, 'rubros_fuera', to_jsonb(a.rubros_fuera));
    end if;
  end if;
  if b.anulada_en is not null then raise exception 'La boleta está anulada: no se registra su calidad.'; end if;
  if v_micro is not null and m.estado = 'anulado' then raise exception 'El microlote está anulado: no se registra su calidad.'; end if;

  -- Corregir la calidad de la que ya depende un microlote liberado: solo gerencia o el administrador.
  select a2.id into v_previo from public.analisis_calidad_acopio a2
   where a2.boleta_id = v_boleta and a2.reemplazado_en is null and a2.microlote_id is not distinct from v_micro;
  v_tras_liberado := v_previo is not null and (
    (v_micro is not null and m.estado = 'liberado')
    or (v_micro is null and exists (select 1 from public.microlotes_acopio ml where ml.boleta_id = v_boleta and ml.estado = 'liberado')));
  if v_tras_liberado then
    perform public.exigir_permiso(public.acopio_decide(),
      'Ya hay un microlote liberado con esta calidad: la corrigen solo gerencia o el administrador.');
  else
    perform public.exigir_permiso(public.puede_registrar_recepcion(),
      'La calidad del acopio la registran recepción (almacén), producción o el administrador.');
  end if;

  select * into c from public.acopio_configuracion where id;

  -- Rubros del producto de la boleta (catálogo de la Fase 0, sin la aflatoxina).
  for v_clave in select jsonb_object_keys(v_valores) loop
    if not exists (select 1 from public.acopio_rubros(b.producto_id) x where x.rubro = v_clave) then
      raise exception 'El rubro «%» no es de la muestra de este producto.', v_clave;
    end if;
  end loop;
  for r in select * from public.acopio_rubros(b.producto_id) x order by x.orden, x.rubro loop
    v_v := public.acopio_numero(v_valores ->> r.rubro, format('«%s» debe ser un número.', r.nombre));
    if v_v is null then
      if r.obligatorio then raise exception 'Escriba «%» (es obligatorio).', r.nombre; end if;
      continue;
    end if;
    v_v := round(v_v, 3);
    if v_v < r.minimo or v_v > r.maximo then
      raise exception '«%» va de % a % %.', r.nombre, public.acopio_texto_numero(r.minimo), public.acopio_texto_numero(r.maximo), r.unidad;
    end if;
    if r.maximo_aceptar is not null and v_v > r.maximo_aceptar then
      v_fuera := v_fuera || r.rubro;
    end if;
    v_n := v_n + 1;
    v_filas_valor := v_filas_valor || jsonb_build_object('rubro', r.rubro, 'nombre', r.nombre, 'unidad', r.unidad, 'valor', v_v, 'orden', r.orden);
  end loop;

  -- Distribución por calibre (en % de la muestra): obligatoria si el producto tiene calibres.
  select exists (select 1 from public.acopio_clases(b.producto_id)) into v_hay_clases;
  if jsonb_array_length(v_calibres) > 50 then raise exception 'Son demasiados calibres (hasta 50).'; end if;
  for e, k in select x, n from jsonb_array_elements(v_calibres) with ordinality as t(x, n) loop
    if jsonb_typeof(e) <> 'object' then raise exception 'El calibre % no es válido.', k; end if;
    v_clase := public.acopio_uuid(e ->> 'clase_id', 'Elija un calibre del producto.');
    select x.* into r from public.acopio_clases(b.producto_id) x where x.id = v_clase;
    if v_clase is null or r.id is null then raise exception 'Elija un calibre del producto (fila %).', k; end if;
    if v_clase = any (v_vistas) then raise exception 'El calibre % está dos veces.', r.codigo; end if;
    v_vistas := v_vistas || v_clase;
    v_pct := public.acopio_numero(e ->> 'pct', format('Calibre %s: el porcentaje debe ser un número.', r.codigo));
    if v_pct is null then continue; end if;
    v_pct := round(v_pct, 2);
    if v_pct < 0 or v_pct > 100 then raise exception 'Calibre %: el porcentaje va de 0 a 100 %%.', r.codigo; end if;
    v_suma := v_suma + v_pct;
    v_filas_calibre := v_filas_calibre || jsonb_build_object('clase_id', v_clase, 'codigo', r.codigo, 'pct', v_pct, 'orden', r.orden);
  end loop;
  if jsonb_array_length(v_filas_calibre) > 0 and not v_hay_clases then
    raise exception 'El producto no tiene calibres en el catálogo.';
  end if;
  if v_hay_clases then
    if jsonb_array_length(v_filas_calibre) = 0 then
      raise exception 'Escriba la distribución por calibre (en %% de la muestra).';
    end if;
    if abs(v_suma - 100) > c.calibres_tolerancia_pct then
      raise exception 'La distribución por calibre suma % %%: debe sumar 100 %%%.', public.acopio_texto_numero(v_suma),
        case when c.calibres_tolerancia_pct > 0 then format(' (± %s puntos)', public.acopio_texto_numero(c.calibres_tolerancia_pct)) else '' end;
    end if;
  end if;
  if v_n = 0 and jsonb_array_length(v_filas_calibre) = 0 then raise exception 'Escriba al menos un resultado de la muestra.'; end if;

  v_obs := nullif(btrim(p_datos ->> 'observaciones'), '');
  if length(v_obs) > 300 then raise exception 'Las observaciones van hasta 300 caracteres.'; end if;

  -- El vigente anterior (de la boleta o del microlote) queda reemplazado.
  v_id := coalesce(v_id, gen_random_uuid());
  if v_previo is not null then
    update public.analisis_calidad_acopio set reemplazado_en = now() where id = v_previo;
  end if;
  insert into public.analisis_calidad_acopio (id, boleta_id, microlote_id, observaciones, fuera_aceptacion, rubros_fuera, registrado_por)
  values (v_id, v_boleta, v_micro, v_obs, cardinality(v_fuera) > 0, v_fuera, auth.uid());
  if v_previo is not null then
    update public.analisis_calidad_acopio set reemplazado_por = v_id where id = v_previo;
  end if;
  insert into public.valores_calidad_acopio (analisis_id, rubro, nombre, unidad, valor, orden)
  select v_id, x ->> 'rubro', x ->> 'nombre', x ->> 'unidad', (x ->> 'valor')::numeric, (x ->> 'orden')::integer
    from jsonb_array_elements(v_filas_valor) x;
  insert into public.calibres_calidad_acopio (analisis_id, clase_id, codigo, pct, orden)
  select v_id, (x ->> 'clase_id')::uuid, x ->> 'codigo', (x ->> 'pct')::numeric, (x ->> 'orden')::integer
    from jsonb_array_elements(v_filas_calibre) x;
  return jsonb_build_object('id', v_id, 'fuera_aceptacion', cardinality(v_fuera) > 0, 'rubros_fuera', to_jsonb(v_fuera));
end $$;
revoke all on function public.registrar_calidad_acopio(jsonb) from public, anon;
grant execute on function public.registrar_calidad_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Crear microlotes de una boleta
-- p_datos: {boleta_id, partes: [{id?, kg?, clase_id?, ubicacion?, destino_id?}]}
-- kg tal como se escribió (se redondea aquí a 0,01 kg, hacia arriba desde ,005). Una parte puede ir sin kg: lleva
-- lo que queda de la boleta. La suma no pasa el neto de la boleta menos los microlotes que ya tiene (sin anular).
-- Nacen «pendiente de laboratorio» si la aflatoxina es obligatoria o si la calidad vigente de la boleta está fuera de
-- aceptación (aunque la aflatoxina no sea obligatoria); entonces cada uno lleva destino y ubicación. Si no, nacen
-- liberados y su historia lo dice (sin_analisis).
-- Si la primera parte trae un id que ya existe en esta boleta (doble toque), devuelve los microlotes ya creados y no
-- crea otros.
-- Devuelve {microlotes: [{id, codigo, kg, estado}], fuera_aceptacion}.
-- ---------------------------------------------------------------------------
create or replace function public.crear_microlotes_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  b public.boletas_acopio;
  c public.acopio_configuracion;
  an public.analisis_calidad_acopio;
  v_boleta uuid;
  v_partes jsonb := p_datos -> 'partes';
  v_disponible numeric;
  v_suma numeric := 0;
  v_blancos integer := 0;
  v_hay_clases boolean;
  v_requiere boolean;
  v_fuera boolean;
  v_kg numeric;
  v_clase uuid;
  v_destino uuid;
  v_ubic text;
  v_id uuid;
  v_n integer;
  v_codigo text;
  v_estado text;
  v_salida jsonb := '[]';
  v_filas jsonb := '[]';
  v_primero uuid;
  e jsonb;
  k bigint;
  x jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'Los microlotes los arman recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos de los microlotes.'; end if;
  v_boleta := public.acopio_uuid(p_datos ->> 'boleta_id', 'La boleta no es válida.');
  if v_boleta is null then raise exception 'Elija la boleta.'; end if;
  select * into b from public.boletas_acopio where id = v_boleta for update;
  if b.id is null then raise exception 'La boleta no existe.'; end if;
  if v_partes is null or jsonb_typeof(v_partes) <> 'array' or jsonb_array_length(v_partes) = 0 then
    raise exception 'Indique al menos un microlote.';
  end if;
  if jsonb_array_length(v_partes) > 50 then raise exception 'Se arman hasta 50 microlotes a la vez.'; end if;

  -- Doble toque o reintento: la primera parte ya existe en esta boleta → se devuelven los de esa misma tanda.
  if jsonb_typeof(v_partes -> 0) = 'object' then
    v_primero := public.acopio_uuid(v_partes -> 0 ->> 'id', 'El identificador del microlote no es válido.');
    if v_primero is not null and exists (select 1 from public.microlotes_acopio where id = v_primero) then
      if not exists (select 1 from public.microlotes_acopio where id = v_primero and boleta_id = b.id) then
        raise exception 'El identificador del microlote ya se usó en otra boleta. Recargue la página.';
      end if;
      select coalesce(jsonb_agg(jsonb_build_object('id', ml.id, 'codigo', ml.codigo, 'kg', ml.kg, 'estado', ml.estado) order by ml.numero), '[]')
        into v_salida
        from public.microlotes_acopio ml
       where ml.boleta_id = b.id
         and ml.id in (select public.acopio_uuid(p ->> 'id', 'El identificador del microlote no es válido.') from jsonb_array_elements(v_partes) p);
      return jsonb_build_object('microlotes', v_salida, 'repetido', true);
    end if;
  end if;
  if b.anulada_en is not null then raise exception 'La boleta está anulada: no se arman microlotes.'; end if;

  select * into c from public.acopio_configuracion where id;
  -- La calidad que manda al crear: la vigente de la boleta.
  select * into an from public.analisis_calidad_acopio a
   where a.boleta_id = b.id and a.microlote_id is null and a.reemplazado_en is null;
  v_fuera := coalesce(an.fuera_aceptacion, false);
  v_requiere := c.aflatoxina_obligatoria or v_fuera;
  select exists (select 1 from public.acopio_clases(b.producto_id)) into v_hay_clases;
  v_disponible := b.neto_kg - coalesce((select sum(ml.kg) from public.microlotes_acopio ml where ml.boleta_id = b.id and ml.estado <> 'anulado'), 0);
  if v_disponible <= 0 then
    raise exception 'La boleta ya está dividida en microlotes por todo su neto (% kg).', public.acopio_texto_numero(b.neto_kg);
  end if;

  for e, k in select p, n from jsonb_array_elements(v_partes) with ordinality as t(p, n) loop
    if jsonb_typeof(e) <> 'object' then raise exception 'El microlote % no es válido.', k; end if;
    v_id := public.acopio_uuid(e ->> 'id', 'El identificador del microlote no es válido.');
    v_kg := public.acopio_numero(e ->> 'kg', format('Microlote %s: los kg deben ser un número.', k));
    if v_kg is null then
      v_blancos := v_blancos + 1;
      if v_blancos > 1 then raise exception 'Solo un microlote puede ir sin kg (lleva lo que queda de la boleta).'; end if;
    else
      v_kg := round(v_kg, 2);
      if v_kg <= 0 or v_kg > 75000 then raise exception 'Microlote %: los kg van de más de 0 a 75.000.', k; end if;
      v_suma := v_suma + v_kg;
    end if;
    v_clase := public.acopio_uuid(e ->> 'clase_id', format('Microlote %s: elija un calibre del producto.', k));
    if v_hay_clases and v_clase is null then raise exception 'Microlote %: elija el calibre.', k; end if;
    if v_clase is not null and not exists (select 1 from public.acopio_clases(b.producto_id) x where x.id = v_clase) then
      raise exception 'Microlote %: elija un calibre del producto.', k;
    end if;
    v_destino := public.acopio_uuid(e ->> 'destino_id', format('Microlote %s: elija un destino.', k));
    if v_destino is not null and not exists (select 1 from public.acopio_destinos where id = v_destino and activo) then
      raise exception 'Microlote %: el destino no existe o está inactivo.', k;
    end if;
    if v_destino is null and v_requiere then
      raise exception 'Microlote %: elija el destino (su límite de aflatoxina decide si queda liberado).', k;
    end if;
    v_ubic := nullif(btrim(regexp_replace(coalesce(e ->> 'ubicacion', ''), '\s+', ' ', 'g')), '');
    if v_ubic is not null and length(v_ubic) not between 2 and 60 then
      raise exception 'Microlote %: la ubicación (almacén o pila) va de 2 a 60 caracteres.', k;
    end if;
    if v_ubic is null and v_requiere then
      raise exception 'Microlote %: escriba la ubicación (almacén o pila): queda pendiente de laboratorio.', k;
    end if;
    v_filas := v_filas || jsonb_build_object('id', v_id, 'kg', v_kg, 'clase_id', v_clase, 'destino_id', v_destino, 'ubicacion', v_ubic);
  end loop;

  if v_suma > v_disponible or (v_blancos = 1 and v_suma >= v_disponible) then
    raise exception 'Los microlotes suman más que lo que queda de la boleta: quedan % kg de % kg de neto.',
      public.acopio_texto_numero(v_disponible), public.acopio_texto_numero(b.neto_kg);
  end if;

  v_estado := case when v_requiere then 'pendiente_laboratorio' else 'liberado' end;
  v_n := coalesce((select max(ml.numero) from public.microlotes_acopio ml where ml.boleta_id = b.id), 0);
  for x in select value from jsonb_array_elements(v_filas) loop
    v_n := v_n + 1;
    if v_n > 999 then raise exception 'Una boleta lleva hasta 999 microlotes.'; end if;
    v_codigo := 'ML-' || lpad(b.numero::text, greatest(6, length(b.numero::text)), '0') || '-' || v_n;
    v_kg := coalesce((x ->> 'kg')::numeric, v_disponible - v_suma);
    insert into public.microlotes_acopio (id, codigo, boleta_id, numero, proveedor_id, kg, clase_id, ubicacion, destino_id, estado,
                                          requiere_laboratorio, creado_por)
    values (coalesce((x ->> 'id')::uuid, gen_random_uuid()), v_codigo, b.id, v_n, b.proveedor_id, v_kg, (x ->> 'clase_id')::uuid,
            x ->> 'ubicacion', (x ->> 'destino_id')::uuid, v_estado, v_requiere, auth.uid())
    returning id into v_id;
    insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, detalle, usuario)
    values (v_id, 'creado', v_estado,
            jsonb_build_object('kg', v_kg, 'ubicacion', x ->> 'ubicacion', 'sin_analisis', not v_requiere,
                               'fuera_aceptacion', v_fuera, 'analisis_id', an.id, 'rubros_fuera', to_jsonb(coalesce(an.rubros_fuera, '{}'))),
            auth.uid());
    v_salida := v_salida || jsonb_build_object('id', v_id, 'codigo', v_codigo, 'kg', v_kg, 'estado', v_estado);
  end loop;
  return jsonb_build_object('microlotes', v_salida, 'fuera_aceptacion', v_fuera);
end $$;
revoke all on function public.crear_microlotes_acopio(jsonb) from public, anon;
grant execute on function public.crear_microlotes_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Aflatoxina: resultados de laboratorio, retención y decisiones de gerencia
-- ---------------------------------------------------------------------------
-- El resultado que manda en un microlote: el peor de su muestra vigente contra los límites de un destino (fuera de
-- límite antes que dentro; después el total más alto y la B1 más alta). Ninguno si la muestra no tiene resultados.
create or replace function public.acopio_peor_resultado(p_microlote uuid, p_muestra smallint, p_limite numeric, p_limite_b1 numeric)
returns table (id uuid, ppb numeric, b1_ppb numeric, dictamen text)
language sql stable
set search_path = public as $$
  select r.id, r.ppb, r.b1_ppb, public.acopio_dictamen(r.ppb, r.b1_ppb, p_limite, p_limite_b1)
    from public.resultados_aflatoxina_acopio r
   where r.microlote_id = p_microlote and r.muestra = p_muestra
   order by public.acopio_dictamen(r.ppb, r.b1_ppb, p_limite, p_limite_b1) = 'fuera_limite' desc, r.ppb desc,
            r.b1_ppb desc nulls last, r.registrado_en
   limit 1
$$;
revoke all on function public.acopio_peor_resultado(uuid, smallint, numeric, numeric) from public, anon, authenticated;

-- p_datos: {id? (lo arma la pantalla: si llega dos veces no se duplica), microlote_id, ppb, b1_ppb?, metodo,
--   laboratorio?, codigo_muestra?, certificado?, fecha?, ubicacion? (si el microlote no tiene y queda retenido)}
-- Se compara SIEMPRE con el destino del microlote (no se elige aquí: el destino lo cambian gerencia o el
-- administrador con decidir_microlote_acopio). Cada resultado se guarda; en el microlote manda el peor de la muestra
-- vigente, así que un resultado nuevo nunca mejora a un retenido (solo una muestra nueva ordenada por gerencia).
--  · pendiente de laboratorio: dentro del límite → liberado; fuera → retenido.
--  · liberado: si este resultado está fuera del límite → retenido; si no, sigue liberado.
--  · retenido: sigue retenido.
-- Devuelve {id, estado, dictamen (el que manda), dictamen_resultado (el de este resultado), cuenta, limite_ppb, limite_b1_ppb}.
create or replace function public.registrar_aflatoxina_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  m public.microlotes_acopio;
  d public.acopio_destinos;
  ra public.resultados_aflatoxina_acopio;
  peor record;
  v_res uuid;
  v_id uuid;
  v_ppb numeric;
  v_b1 numeric;
  v_metodo text;
  v_lab text;
  v_codigo text;
  v_cert text;
  v_fecha date;
  v_ubic text;
  v_dictamen text;
  v_estado text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'Los resultados de laboratorio los registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del resultado.'; end if;
  if nullif(btrim(p_datos ->> 'destino_id'), '') is not null then
    raise exception 'El destino no se cambia al registrar un resultado: lo cambian gerencia o el administrador, con motivo.';
  end if;
  v_res := public.acopio_uuid(p_datos ->> 'id', 'El identificador del resultado no es válido.');
  v_id := public.acopio_uuid(p_datos ->> 'microlote_id', 'El microlote no es válido.');
  select * into m from public.microlotes_acopio where id = v_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;

  -- Ya registrado (doble toque o reintento): mismo microlote, mismo resultado.
  if v_res is not null then
    select * into ra from public.resultados_aflatoxina_acopio where id = v_res;
    if ra.id is not null then
      if ra.microlote_id <> m.id then raise exception 'El identificador del resultado ya se usó en otro microlote. Recargue la página.'; end if;
      return jsonb_build_object('id', ra.id, 'repetido', true, 'estado', m.estado, 'dictamen', m.aflatoxina_dictamen,
        'dictamen_resultado', ra.dictamen, 'cuenta', ra.cuenta, 'limite_ppb', ra.limite_ppb, 'limite_b1_ppb', ra.limite_b1_ppb);
    end if;
  end if;
  if m.estado in ('anulado', 'rechazado') then raise exception 'El microlote está %: no se registra su resultado.', m.estado; end if;
  if m.destino_id is null then
    raise exception 'El microlote no tiene destino: gerencia o el administrador se lo asignan (decisión «cambiar de destino») antes de registrar el resultado.';
  end if;
  select * into d from public.acopio_destinos where id = m.destino_id;

  v_ppb := public.acopio_numero(p_datos ->> 'ppb', 'El resultado de aflatoxina debe ser un número (ppb).');
  if v_ppb is null then raise exception 'Escriba el resultado de aflatoxinas totales (ppb).'; end if;
  v_ppb := round(v_ppb, 2);
  if v_ppb < 0 or v_ppb > 10000 then raise exception 'El resultado de aflatoxina va de 0 a 10.000 ppb.'; end if;
  v_b1 := public.acopio_numero(p_datos ->> 'b1_ppb', 'El resultado de aflatoxina B1 debe ser un número (ppb).');
  if v_b1 is not null then
    v_b1 := round(v_b1, 2);
    if v_b1 < 0 or v_b1 > v_ppb then raise exception 'La aflatoxina B1 va de 0 hasta el total (% ppb).', public.acopio_texto_numero(v_ppb); end if;
  end if;
  v_metodo := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'metodo', ''), '\s+', ' ', 'g')), '');
  if v_metodo is null or length(v_metodo) not between 2 and 60 then
    raise exception 'Escriba el método del análisis (2 a 60 caracteres), por ejemplo HPLC o tira rápida.';
  end if;
  v_lab := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'laboratorio', ''), '\s+', ' ', 'g')), '');
  if v_lab is not null and length(v_lab) not between 2 and 80 then raise exception 'El laboratorio va de 2 a 80 caracteres.'; end if;
  v_codigo := nullif(btrim(p_datos ->> 'codigo_muestra'), '');
  if v_codigo is not null and length(v_codigo) > 40 then raise exception 'El código de la muestra va hasta 40 caracteres.'; end if;
  v_cert := nullif(btrim(p_datos ->> 'certificado'), '');
  if v_cert is not null and length(v_cert) > 60 then raise exception 'El número de certificado va hasta 60 caracteres.'; end if;
  begin
    v_fecha := coalesce(nullif(btrim(p_datos ->> 'fecha'), '')::date, v_hoy);
  exception when others then
    raise exception 'La fecha del resultado no es válida.';
  end;
  if v_fecha > v_hoy then raise exception 'La fecha del resultado no puede ser posterior a hoy.'; end if;
  if v_fecha < (select fecha from public.boletas_acopio where id = m.boleta_id) then
    raise exception 'La fecha del resultado no puede ser anterior a la boleta.';
  end if;

  v_dictamen := public.acopio_dictamen(v_ppb, v_b1, d.limite_ppb, d.limite_b1_ppb);
  v_estado := case when m.estado = 'retenido' then 'retenido'
                   when m.estado = 'liberado' then case when v_dictamen = 'fuera_limite' then 'retenido' else 'liberado' end
                   when v_dictamen = 'dentro_limite' then 'liberado' else 'retenido' end;
  -- Lo que queda retenido tiene dónde encontrarse.
  v_ubic := m.ubicacion;
  if v_estado = 'retenido' and v_ubic is null then
    v_ubic := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'ubicacion', ''), '\s+', ' ', 'g')), '');
    if v_ubic is null then raise exception 'Escriba la ubicación (almacén o pila) del microlote: queda retenido.'; end if;
    if length(v_ubic) not between 2 and 60 then raise exception 'La ubicación (almacén o pila) va de 2 a 60 caracteres.'; end if;
  end if;

  insert into public.resultados_aflatoxina_acopio (id, microlote_id, muestra, ppb, b1_ppb, metodo, laboratorio, codigo_muestra, certificado,
                                                    fecha, destino_id, limite_ppb, limite_b1_ppb, dictamen, cuenta, registrado_por)
  values (coalesce(v_res, gen_random_uuid()), m.id, m.muestra, v_ppb, v_b1, v_metodo, v_lab, v_codigo, v_cert,
          v_fecha, d.id, d.limite_ppb, d.limite_b1_ppb, v_dictamen, false, auth.uid())
  returning * into ra;
  select * into peor from public.acopio_peor_resultado(m.id, m.muestra, d.limite_ppb, d.limite_b1_ppb);
  update public.resultados_aflatoxina_acopio set cuenta = (peor.id = ra.id) where id = ra.id returning * into ra;
  update public.microlotes_acopio
     set aflatoxina_resultado_id = peor.id, aflatoxina_ppb = peor.ppb, aflatoxina_b1_ppb = peor.b1_ppb,
         aflatoxina_limite_ppb = d.limite_ppb, aflatoxina_limite_b1_ppb = d.limite_b1_ppb, aflatoxina_dictamen = peor.dictamen,
         estado = v_estado, ubicacion = v_ubic
   where id = m.id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, detalle, usuario)
  values (m.id, 'laboratorio', v_estado, jsonb_build_object('resultado_id', ra.id, 'muestra', m.muestra, 'ppb', v_ppb, 'b1_ppb', v_b1,
          'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb, 'destino', d.nombre, 'dictamen', v_dictamen,
          'cuenta', ra.cuenta, 'dictamen_microlote', peor.dictamen, 'metodo', v_metodo, 'laboratorio', v_lab,
          'codigo_muestra', v_codigo, 'certificado', v_cert, 'fecha', v_fecha, 'estado_antes', m.estado), auth.uid());
  return jsonb_build_object('id', ra.id, 'estado', v_estado, 'dictamen', peor.dictamen, 'dictamen_resultado', v_dictamen,
    'cuenta', ra.cuenta, 'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb);
end $$;
revoke all on function public.registrar_aflatoxina_acopio(jsonb) from public, anon;
grant execute on function public.registrar_aflatoxina_acopio(jsonb) to authenticated;

-- Retener a la espera de laboratorio (por ejemplo, ante una sospecha): un liberado vuelve a «pendiente de laboratorio»
-- con una muestra nueva y solo sale con un resultado de ella. Los resultados anteriores quedan guardados.
-- p_ubicacion: dónde está, si el microlote todavía no la tiene (lo que espera laboratorio la necesita).
create or replace function public.retener_microlote_acopio(p_id uuid, p_motivo text, p_ubicacion text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_ubic text;
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion() or public.tiene_perfil('gerencia'),
    'Retienen un microlote recepción (almacén), producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la retención (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la retención (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado <> 'liberado' then
    raise exception 'Solo se retiene un microlote liberado (este está %).', replace(m.estado, '_', ' ');
  end if;
  v_ubic := coalesce(m.ubicacion, nullif(btrim(regexp_replace(coalesce(p_ubicacion, ''), '\s+', ' ', 'g')), ''));
  if v_ubic is null then raise exception 'Escriba la ubicación (almacén o pila) del microlote: queda pendiente de laboratorio.'; end if;
  if length(v_ubic) not between 2 and 60 then raise exception 'La ubicación (almacén o pila) va de 2 a 60 caracteres.'; end if;
  if m.muestra >= 99 then raise exception 'El microlote ya tiene 99 muestras.'; end if;
  update public.microlotes_acopio
     set estado = 'pendiente_laboratorio', requiere_laboratorio = true, muestra = m.muestra + 1, ubicacion = v_ubic,
         aflatoxina_resultado_id = null, aflatoxina_ppb = null, aflatoxina_b1_ppb = null, aflatoxina_limite_ppb = null,
         aflatoxina_limite_b1_ppb = null, aflatoxina_dictamen = null
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'retenido', 'pendiente_laboratorio', v_motivo,
          jsonb_build_object('ppb_anterior', m.aflatoxina_ppb, 'resultado_anterior', m.aflatoxina_resultado_id, 'muestra', m.muestra + 1),
          auth.uid());
end $$;
revoke all on function public.retener_microlote_acopio(uuid, text, text) from public, anon;
grant execute on function public.retener_microlote_acopio(uuid, text, text) to authenticated;

-- Decisión de gerencia (o del administrador), siempre con motivo:
--  · liberar: un retenido. Si está fuera de límite manda la acción de su destino: «rechazar» y «otro destino» no se
--    liberan (se rechaza o se cambia de destino); «retener» y «precio distinto» los libera solo el administrador.
--  · rechazar: un retenido, pendiente de laboratorio o liberado queda rechazado (no se consume ni se liquida).
--  · cambiar_destino: un pendiente de laboratorio, retenido o liberado pasa a otro destino (activo). Con resultado,
--    el peor de la muestra vigente se compara con los límites nuevos: dentro → liberado, fuera → retenido.
--  · remuestrear: un retenido vuelve a «pendiente de laboratorio» con una muestra nueva; solo así un resultado nuevo
--    puede dejarlo dentro del límite. Los resultados anteriores quedan guardados.
create or replace function public.decidir_microlote_acopio(p_id uuid, p_decision text, p_motivo text, p_destino uuid default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  m public.microlotes_acopio;
  d public.acopio_destinos;
  actual public.acopio_destinos;
  peor record;
  v_estado text;
  v_evento text;
  v_detalle jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Solo gerencia o el administrador deciden sobre un microlote.');
  if p_decision is null or p_decision not in ('liberar', 'rechazar', 'cambiar_destino', 'remuestrear') then
    raise exception 'Elija la decisión: liberar, rechazar, cambiar de destino o tomar otra muestra.';
  end if;
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la decisión (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la decisión (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  select * into actual from public.acopio_destinos where id = m.destino_id;
  v_detalle := jsonb_build_object('estado_antes', m.estado, 'ppb', m.aflatoxina_ppb, 'b1_ppb', m.aflatoxina_b1_ppb,
                                  'dictamen_antes', m.aflatoxina_dictamen, 'destino_antes', actual.nombre);

  if p_decision = 'rechazar' then
    if m.estado not in ('retenido', 'pendiente_laboratorio', 'liberado') then
      raise exception 'El microlote ya está %: no se rechaza.', m.estado;
    end if;
    update public.microlotes_acopio
       set estado = 'rechazado', decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'rechazado';
    v_evento := 'rechazado';

  elsif p_decision = 'remuestrear' then
    if m.estado <> 'retenido' then raise exception 'Solo se toma otra muestra de un microlote retenido.'; end if;
    if m.muestra >= 99 then raise exception 'El microlote ya tiene 99 muestras.'; end if;
    update public.microlotes_acopio
       set estado = 'pendiente_laboratorio', requiere_laboratorio = true, muestra = m.muestra + 1,
           aflatoxina_resultado_id = null, aflatoxina_ppb = null, aflatoxina_b1_ppb = null, aflatoxina_limite_ppb = null,
           aflatoxina_limite_b1_ppb = null, aflatoxina_dictamen = null,
           decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'pendiente_laboratorio';
    v_evento := 'remuestreo';
    v_detalle := v_detalle || jsonb_build_object('muestra', m.muestra + 1, 'resultado_anterior', m.aflatoxina_resultado_id);

  elsif p_decision = 'liberar' then
    if m.estado <> 'retenido' then raise exception 'Solo se libera un microlote retenido (con su resultado de laboratorio).'; end if;
    if m.aflatoxina_ppb is null then raise exception 'No se libera un microlote sin su resultado de aflatoxina.'; end if;
    if m.aflatoxina_dictamen = 'fuera_limite' then
      if actual.accion = 'rechazar' then
        raise exception 'Con el destino «%», fuera de límite corresponde rechazar: se rechaza o se cambia de destino (no se libera).', actual.nombre;
      elsif actual.accion = 'otro_destino' then
        raise exception 'Con el destino «%», fuera de límite corresponde pasarlo a otro destino: cambie el destino (no se libera).', actual.nombre;
      end if;
      perform public.exigir_permiso(public.acopio_es_admin(),
        'Un microlote fuera de límite lo libera solo el administrador, con motivo (o gerencia cambia el destino, toma otra muestra o lo rechaza).');
    end if;
    update public.microlotes_acopio
       set estado = 'liberado', decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
     where id = p_id;
    v_estado := 'liberado';
    v_evento := 'liberado';
    v_detalle := v_detalle || jsonb_build_object('accion_destino', actual.accion);

  else -- cambiar_destino
    if m.estado not in ('pendiente_laboratorio', 'retenido', 'liberado') then
      raise exception 'Solo se cambia el destino de un microlote pendiente de laboratorio, retenido o liberado.';
    end if;
    select * into d from public.acopio_destinos where id = p_destino and activo;
    if d.id is null then raise exception 'Elija un destino activo.'; end if;
    if d.id = m.destino_id then raise exception 'El microlote ya tiene ese destino.'; end if;
    v_estado := m.estado;
    if m.aflatoxina_ppb is not null then
      select * into peor from public.acopio_peor_resultado(m.id, m.muestra, d.limite_ppb, d.limite_b1_ppb);
      v_estado := case when peor.dictamen = 'dentro_limite' then 'liberado' else 'retenido' end;
      if v_estado = 'retenido' and m.ubicacion is null then
        raise exception 'Con el destino nuevo queda retenido: primero escriba su ubicación (almacén o pila).';
      end if;
      update public.microlotes_acopio
         set destino_id = d.id, estado = v_estado, aflatoxina_resultado_id = peor.id, aflatoxina_ppb = peor.ppb,
             aflatoxina_b1_ppb = peor.b1_ppb, aflatoxina_limite_ppb = d.limite_ppb, aflatoxina_limite_b1_ppb = d.limite_b1_ppb,
             aflatoxina_dictamen = peor.dictamen, decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
       where id = p_id;
      v_detalle := v_detalle || jsonb_build_object('dictamen', peor.dictamen);
    else
      update public.microlotes_acopio
         set destino_id = d.id, decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
       where id = p_id;
    end if;
    v_evento := 'destino';
    v_detalle := v_detalle || jsonb_build_object('destino', d.nombre, 'limite_ppb', d.limite_ppb, 'limite_b1_ppb', d.limite_b1_ppb);
  end if;

  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, v_evento, v_estado, v_motivo, v_detalle, auth.uid());
  return jsonb_build_object('estado', v_estado, 'dictamen', (select aflatoxina_dictamen from public.microlotes_acopio where id = p_id));
end $$;
revoke all on function public.decidir_microlote_acopio(uuid, text, text, uuid) from public, anon;
grant execute on function public.decidir_microlote_acopio(uuid, text, text, uuid) to authenticated;

-- Anular un microlote con motivo (gerencia o administrador): solo si espera laboratorio o está liberado y NO tiene
-- ningún resultado de laboratorio (un retenido, un rechazado o uno con resultados quedan en la historia). Sus kg
-- vuelven a quedar libres en la boleta; el código no se reutiliza.
create or replace function public.anular_microlote_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Solo gerencia o el administrador anulan un microlote.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado = 'anulado' then raise exception 'El microlote ya está anulado.'; end if;
  if m.estado not in ('pendiente_laboratorio', 'liberado') then
    raise exception 'Un microlote % no se anula: queda en la historia.', m.estado;
  end if;
  if exists (select 1 from public.resultados_aflatoxina_acopio r where r.microlote_id = p_id) then
    raise exception 'El microlote tiene resultados de laboratorio: no se anula (gerencia lo rechaza o decide).';
  end if;
  update public.microlotes_acopio
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = v_motivo
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'anulado', 'anulado', v_motivo, jsonb_build_object('estado_antes', m.estado), auth.uid());
end $$;
revoke all on function public.anular_microlote_acopio(uuid, text) from public, anon;
grant execute on function public.anular_microlote_acopio(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · Anular una boleta: ahora se niega si tiene microlotes sin anular (copia de 20271201000100 con esa regla).
-- ---------------------------------------------------------------------------
create or replace function public.anular_boleta_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia'),
    'Solo gerencia o el administrador anulan una boleta de acopio.');
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  -- Con la boleta bloqueada, nadie arma un microlote mientras se revisa.
  perform 1 from public.boletas_acopio where id = p_id for update;
  if exists (select 1 from public.microlotes_acopio where boleta_id = p_id and estado <> 'anulado') then
    raise exception 'La boleta tiene microlotes sin anular: anúlelos primero (Acopio → Microlotes).';
  end if;
  update public.boletas_acopio
     set anulada_en = now(), anulada_por = auth.uid(), anulada_motivo = v_motivo
   where id = p_id and anulada_en is null;
  if not found then
    if exists (select 1 from public.boletas_acopio where id = p_id) then
      raise exception 'La boleta ya está anulada.';
    end if;
    raise exception 'La boleta no existe.';
  end if;
end $$;
revoke all on function public.anular_boleta_acopio(uuid, text) from public, anon;
grant execute on function public.anular_boleta_acopio(uuid, text) to authenticated;
