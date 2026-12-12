-- =============================================================================
-- Fase 1 · Parte B · Acopio de maní en la Planta Monteagudo: análisis de calidad, microlotes y aflatoxina
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 2).
-- Se apoya en la Parte A (20271006000100_acopio_productores_boleta.sql) y, como ella, va detrás del módulo «acopio»:
-- con el módulo apagado (Yacuiba) las tablas no muestran filas y todas las funciones se niegan (exigir_acopio()).
--
--  1 · Configuración (acopio_configuracion, solo el administrador, con guardar_configuracion_calidad_acopio()):
--      · aflatoxina_obligatoria: si cada microlote espera el resultado de laboratorio antes de quedar liberado.
--        Viene PRENDIDA (lo más seguro): nada se libera sin un resultado hasta que el administrador decida otra cosa.
--      · calibres_tolerancia_pct: cuánto puede apartarse de 100 % la suma de la distribución por calibre (0 = exacto).
--  2 · Qué se mide: los rubros y los calibres son los del catálogo de la Fase 0 para el producto que se acopia
--      (rubros_recepcion y clases_producto: Catálogos → Planta → Materias primas → «Editar muestra»), sin nada
--      escrito en el código. La aflatoxina no va en la muestra: se registra por microlote con su resultado de
--      laboratorio (rubro «aflatoxina» del catálogo, si existe, no se pide en la muestra).
--  3 · Destinos y límites de aflatoxina (acopio_destinos, solo el administrador): destino, límite en ppb y qué
--      corresponde hacer con un microlote fuera de límite (retener, rechazar, otro destino o precio distinto). Nada
--      viene cargado: los límites los entrega Ronald.
--  4 · Análisis de calidad (analisis_calidad_acopio + valores + calibres): por boleta o por microlote, con quién y
--      cuándo. Uno vigente por boleta (o por microlote); uno nuevo reemplaza al anterior, que queda guardado.
--  5 · Microlotes (microlotes_acopio): cada boleta (o parte de ella) se divide en uno o más microlotes con código
--      propio (ML-001001-1), kg (redondeados a 0,01 kg en la base), calibre, ubicación, destino y estado.
--      Trazabilidad en los dos sentidos: microlote → boleta → productor (proveedor_id copiado de la boleta) y
--      productor → microlotes. La suma de los microlotes no pasa el neto de la boleta.
--  6 · Aflatoxina por microlote: estado pendiente_laboratorio → (resultado ≤ límite del destino) liberado o
--      (resultado > límite) retenido. Un retenido solo sale por decisión de gerencia (liberar con motivo, rechazar o
--      cambiar de destino), y no se libera sin resultado (también lo exige la tabla). Cada paso queda en
--      microlotes_acopio_eventos con motivo, usuario y hora.
--  7 · anular_boleta_acopio() (de la Parte A) ahora se niega si la boleta tiene microlotes sin anular.
--
-- Permisos: leen administrador, gerencia, almacén y producción (ve_acopio()). Registran calidad, microlotes y
-- resultados de laboratorio: almacén, producción o el administrador (puede_registrar_recepcion()). Retener a la
-- espera de laboratorio: además gerencia. Deciden sobre un retenido y anulan microlotes: gerencia o el administrador.
-- Configuran: solo el administrador. Logística, comercial y tesorería no ven nada.
-- Precios y liquidación llegan en la Parte C (solo se liquida un microlote liberado).
-- Reversión: supabase/revertir/20271007000100_acopio_calidad_microlote.sql (se detiene si hay análisis o microlotes).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Configuración de la calidad del acopio
-- ---------------------------------------------------------------------------
alter table public.acopio_configuracion
  add column aflatoxina_obligatoria boolean not null default true,
  add column calibres_tolerancia_pct numeric(4, 2) not null default 0
    check (calibres_tolerancia_pct between 0 and 5);
comment on column public.acopio_configuracion.aflatoxina_obligatoria is
  'true = cada microlote nuevo queda «pendiente de laboratorio» hasta registrar su resultado de aflatoxina. Viene prendido.';
comment on column public.acopio_configuracion.calibres_tolerancia_pct is
  'Cuántos puntos puede apartarse de 100 % la suma de la distribución por calibre de una muestra (0 = debe sumar 100,00 %).';

-- p_datos: {aflatoxina_obligatoria?, calibres_tolerancia_pct?} (solo cambia lo que llega).
create or replace function public.guardar_configuracion_calidad_acopio(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_afla boolean;
  v_tol numeric;
  c public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador'),
    'Solo el administrador cambia la configuración del acopio.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into c from public.acopio_configuracion where id for update;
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
  update public.acopio_configuracion
     set aflatoxina_obligatoria = c.aflatoxina_obligatoria, calibres_tolerancia_pct = c.calibres_tolerancia_pct,
         actualizado_en = now(), actualizado_por = auth.uid()
   where id;
end $$;
revoke all on function public.guardar_configuracion_calidad_acopio(jsonb) from public, anon;
grant execute on function public.guardar_configuracion_calidad_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Qué se mide: rubros y calibres del catálogo de la Fase 0 (ayudas internas)
-- ---------------------------------------------------------------------------
-- Rubros de la muestra del acopio: los del producto en rubros_recepcion (activos) o, si no tiene ninguno, los de omisión
-- de su tipo (igual que rubros_de_recepcion), sin la aflatoxina (que va por microlote, con su laboratorio).
create or replace function public.acopio_rubros(p_producto uuid)
returns table (rubro text, nombre text, unidad text, minimo numeric, maximo numeric, obligatorio boolean, orden integer)
language sql stable
set search_path = public as $$
  select r.rubro, r.nombre, r.unidad, r.minimo, r.maximo, r.obligatorio, r.orden
    from public.rubros_recepcion r
   where r.producto_id = p_producto and r.activo and r.rubro <> 'aflatoxina'
  union all
  select d.rubro, d.nombre, d.unidad, d.minimo, d.maximo, d.obligatorio, d.orden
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
  accion          text not null check (accion in ('retener', 'rechazar', 'otro_destino', 'precio_distinto')),
  activo          boolean not null default true,
  orden           integer not null default 0,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.acopio_destinos is
  'Destinos del maní acopiado con su límite de aflatoxina (ppb) y qué corresponde con un microlote fuera de límite (accion: retener, rechazar, otro_destino o precio_distinto). Fuera de límite el microlote queda siempre retenido; la acción es la que gerencia aplica al decidir. Se cambia con guardar_destino_aflatoxina().';
create unique index acopio_destinos_nombre_idx on public.acopio_destinos (lower(btrim(nombre)));
alter table public.acopio_destinos enable row level security;
create policy acopio_destinos_leer on public.acopio_destinos for select to authenticated using (public.ve_acopio());
revoke all on public.acopio_destinos from anon;
revoke insert, update, delete, truncate on public.acopio_destinos from authenticated;

-- p_id null = nuevo. p_datos: {nombre, limite_ppb, accion, activo?, orden?}. No se borran: se desactivan.
create or replace function public.guardar_destino_aflatoxina(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_nombre text;
  v_limite numeric;
  v_accion text;
  v_activo boolean;
  v_orden numeric;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador'),
    'Solo el administrador cambia los límites de aflatoxina.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  v_nombre := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'nombre', ''), '\s+', ' ', 'g')), '');
  if v_nombre is null or length(v_nombre) not between 2 and 60 then
    raise exception 'Escriba el destino (2 a 60 caracteres), por ejemplo el mercado o el cliente.';
  end if;
  v_limite := public.acopio_numero(p_datos ->> 'limite_ppb', 'El límite de aflatoxina debe ser un número (ppb).');
  if v_limite is null or v_limite <= 0 or v_limite > 1000 then
    raise exception 'El límite de aflatoxina va de más de 0 a 1.000 ppb.';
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
  if exists (select 1 from public.acopio_destinos d where lower(btrim(d.nombre)) = lower(v_nombre) and d.id is distinct from p_id) then
    raise exception 'Ya hay un destino «%».', v_nombre;
  end if;

  if p_id is null then
    insert into public.acopio_destinos (nombre, limite_ppb, accion, activo, orden, actualizado_por)
    values (v_nombre, round(v_limite, 2), v_accion, v_activo,
            coalesce(v_orden::integer, (select coalesce(max(orden), 0) + 1 from public.acopio_destinos)), auth.uid())
    returning id into v_id;
  else
    update public.acopio_destinos
       set nombre = v_nombre, limite_ppb = round(v_limite, 2), accion = v_accion, activo = v_activo,
           orden = coalesce(v_orden::integer, orden), actualizado_en = now(), actualizado_por = auth.uid()
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'El destino ya no existe.'; end if;
  end if;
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
  aflatoxina_ppb       numeric(10, 2) check (aflatoxina_ppb is null or aflatoxina_ppb between 0 and 10000),
  aflatoxina_limite_ppb numeric(8, 2),
  aflatoxina_dictamen  text check (aflatoxina_dictamen is null or aflatoxina_dictamen in ('dentro_limite', 'fuera_limite')),
  aflatoxina_metodo    text check (aflatoxina_metodo is null or length(btrim(aflatoxina_metodo)) between 2 and 60),
  aflatoxina_laboratorio text check (aflatoxina_laboratorio is null or length(btrim(aflatoxina_laboratorio)) between 2 and 80),
  aflatoxina_certificado text check (aflatoxina_certificado is null or length(btrim(aflatoxina_certificado)) between 1 and 60),
  aflatoxina_fecha     date,
  aflatoxina_por       uuid references public.usuarios (id) on delete set null,
  aflatoxina_en        timestamptz,
  decision_motivo      text check (decision_motivo is null or length(decision_motivo) between 5 and 300),
  decision_por         uuid references public.usuarios (id) on delete set null,
  decision_en          timestamptz,
  creado_por           uuid references public.usuarios (id) on delete set null,
  creado_en            timestamptz not null default now(),
  anulado_en           timestamptz,
  anulado_por          uuid references public.usuarios (id) on delete set null,
  anulado_motivo       text check (anulado_motivo is null or length(anulado_motivo) between 5 and 300),
  unique (boleta_id, numero),
  -- Un microlote que espera laboratorio no queda liberado sin su resultado, y un retenido siempre tiene resultado.
  constraint microlotes_acopio_liberado check (estado <> 'liberado' or not requiere_laboratorio or aflatoxina_ppb is not null),
  constraint microlotes_acopio_retenido check (estado <> 'retenido' or (aflatoxina_ppb is not null and aflatoxina_dictamen is not null)),
  constraint microlotes_acopio_resultado check ((aflatoxina_ppb is null) = (aflatoxina_dictamen is null) and (aflatoxina_ppb is null) = (aflatoxina_limite_ppb is null)),
  constraint microlotes_acopio_anulado check ((estado = 'anulado') = (anulado_en is not null) and (anulado_en is null) = (anulado_motivo is null))
);
comment on table public.microlotes_acopio is
  'Microlote de acopio: una boleta (o parte de ella) con código propio, kg (0,01 kg), calibre, ubicación, destino y estado. proveedor_id es el productor de la boleta (trazabilidad en los dos sentidos). estado: pendiente_laboratorio (espera el resultado de aflatoxina), liberado, retenido (fuera de límite: decide gerencia), rechazado o anulado. Solo un liberado se consume o liquida. Se crean con crear_microlotes_acopio().';
create index microlotes_acopio_boleta_idx on public.microlotes_acopio (boleta_id);
create index microlotes_acopio_proveedor_idx on public.microlotes_acopio (proveedor_id, creado_en desc);
create index microlotes_acopio_estado_idx on public.microlotes_acopio (estado) where estado in ('pendiente_laboratorio', 'retenido');

create table public.microlotes_acopio_eventos (
  id           bigint generated always as identity primary key,
  microlote_id uuid not null references public.microlotes_acopio (id) on delete cascade,
  evento       text not null check (evento in ('creado', 'laboratorio', 'retenido', 'liberado', 'rechazado', 'destino', 'anulado')),
  estado       text not null,
  motivo       text,
  detalle      jsonb not null default '{}' check (jsonb_typeof(detalle) = 'object'),
  usuario      uuid references public.usuarios (id) on delete set null,
  en           timestamptz not null default now()
);
comment on table public.microlotes_acopio_eventos is 'Historia de cada microlote: creación, resultados de laboratorio, retenciones y decisiones de gerencia, con motivo, usuario y hora.';
create index microlotes_acopio_eventos_idx on public.microlotes_acopio_eventos (microlote_id, en);

-- ---------------------------------------------------------------------------
-- 4 · Análisis de calidad (por boleta o por microlote)
-- ---------------------------------------------------------------------------
create table public.analisis_calidad_acopio (
  id              uuid primary key default gen_random_uuid(),
  boleta_id       uuid not null references public.boletas_acopio (id) on delete restrict,
  microlote_id    uuid references public.microlotes_acopio (id) on delete restrict,
  observaciones   text check (observaciones is null or length(observaciones) <= 300),
  registrado_por  uuid references public.usuarios (id) on delete set null,
  registrado_en   timestamptz not null default now(),
  reemplazado_en  timestamptz,
  reemplazado_por uuid references public.analisis_calidad_acopio (id) on delete set null
);
comment on table public.analisis_calidad_acopio is
  'Análisis de calidad de la muestra de una boleta de acopio (microlote_id vacío) o de un microlote. Vigente = reemplazado_en vacío; uno nuevo reemplaza al anterior, que se conserva. Se registra con registrar_calidad_acopio().';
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
alter table public.analisis_calidad_acopio enable row level security;
alter table public.valores_calidad_acopio enable row level security;
alter table public.calibres_calidad_acopio enable row level security;
create policy microlotes_acopio_leer on public.microlotes_acopio for select to authenticated using (public.ve_acopio());
create policy microlotes_acopio_eventos_leer on public.microlotes_acopio_eventos for select to authenticated using (public.ve_acopio());
create policy analisis_calidad_acopio_leer on public.analisis_calidad_acopio for select to authenticated using (public.ve_acopio());
create policy valores_calidad_acopio_leer on public.valores_calidad_acopio for select to authenticated using (public.ve_acopio());
create policy calibres_calidad_acopio_leer on public.calibres_calidad_acopio for select to authenticated using (public.ve_acopio());
revoke all on public.microlotes_acopio, public.microlotes_acopio_eventos, public.analisis_calidad_acopio,
  public.valores_calidad_acopio, public.calibres_calidad_acopio from anon;
revoke insert, update, delete, truncate on public.microlotes_acopio, public.microlotes_acopio_eventos, public.analisis_calidad_acopio,
  public.valores_calidad_acopio, public.calibres_calidad_acopio from authenticated;

-- p_datos: {id? (lo arma la pantalla; si llega dos veces se devuelve el mismo análisis), boleta_id? (o microlote_id),
--   microlote_id?, valores: {rubro: valor}, calibres: [{clase_id, pct}], observaciones?}
-- Los valores llegan tal como se escribieron: se redondean aquí (rubros a 0,001; calibres a 0,01 %).
-- Devuelve {id} (y repetido: true si ya estaba registrado).
create or replace function public.registrar_calidad_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_boleta uuid;
  v_micro uuid;
  b public.boletas_acopio;
  m public.microlotes_acopio;
  c public.acopio_configuracion;
  v_valores jsonb := coalesce(p_datos -> 'valores', '{}');
  v_calibres jsonb := coalesce(p_datos -> 'calibres', '[]');
  v_obs text;
  v_previo uuid;
  v_n integer := 0;
  v_hay_clases boolean;
  v_suma numeric := 0;
  v_vistas uuid[] := '{}';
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
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'La calidad del acopio la registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del análisis.'; end if;
  if jsonb_typeof(v_valores) <> 'object' then raise exception 'Los resultados de la muestra no son válidos.'; end if;
  if jsonb_typeof(v_calibres) <> 'array' then raise exception 'La distribución por calibre no es válida.'; end if;
  v_id := public.acopio_uuid(p_datos ->> 'id', 'El identificador del análisis no es válido.');
  v_boleta := public.acopio_uuid(p_datos ->> 'boleta_id', 'La boleta no es válida.');
  v_micro := public.acopio_uuid(p_datos ->> 'microlote_id', 'El microlote no es válido.');

  if v_micro is not null then
    select * into m from public.microlotes_acopio where id = v_micro;
    if m.id is null then raise exception 'El microlote no existe.'; end if;
    if v_boleta is not null and v_boleta <> m.boleta_id then raise exception 'El microlote no es de esa boleta.'; end if;
    v_boleta := m.boleta_id;
  end if;
  if v_boleta is null then raise exception 'Elija la boleta.'; end if;
  -- Un análisis a la vez por boleta (el vigente se reemplaza sin choques).
  select * into b from public.boletas_acopio where id = v_boleta for update;
  if b.id is null then raise exception 'La boleta no existe.'; end if;

  -- Ya registrado (doble toque o reintento): se mira después del bloqueo.
  if v_id is not null and exists (select 1 from public.analisis_calidad_acopio where id = v_id) then
    return jsonb_build_object('id', v_id, 'repetido', true);
  end if;
  if b.anulada_en is not null then raise exception 'La boleta está anulada: no se registra su calidad.'; end if;
  if v_micro is not null and m.estado = 'anulado' then raise exception 'El microlote está anulado: no se registra su calidad.'; end if;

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
  select a.id into v_previo from public.analisis_calidad_acopio a
   where a.boleta_id = v_boleta and a.reemplazado_en is null and a.microlote_id is not distinct from v_micro;
  if v_previo is not null then
    update public.analisis_calidad_acopio set reemplazado_en = now() where id = v_previo;
  end if;
  insert into public.analisis_calidad_acopio (id, boleta_id, microlote_id, observaciones, registrado_por)
  values (v_id, v_boleta, v_micro, v_obs, auth.uid());
  if v_previo is not null then
    update public.analisis_calidad_acopio set reemplazado_por = v_id where id = v_previo;
  end if;
  insert into public.valores_calidad_acopio (analisis_id, rubro, nombre, unidad, valor, orden)
  select v_id, x ->> 'rubro', x ->> 'nombre', x ->> 'unidad', (x ->> 'valor')::numeric, (x ->> 'orden')::integer
    from jsonb_array_elements(v_filas_valor) x;
  insert into public.calibres_calidad_acopio (analisis_id, clase_id, codigo, pct, orden)
  select v_id, (x ->> 'clase_id')::uuid, x ->> 'codigo', (x ->> 'pct')::numeric, (x ->> 'orden')::integer
    from jsonb_array_elements(v_filas_calibre) x;
  return jsonb_build_object('id', v_id);
end $$;
revoke all on function public.registrar_calidad_acopio(jsonb) from public, anon;
grant execute on function public.registrar_calidad_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Crear microlotes de una boleta
-- p_datos: {boleta_id, partes: [{id?, kg?, clase_id?, ubicacion?, destino_id?}]}
-- kg tal como se escribió (se redondea aquí a 0,01 kg, hacia arriba desde ,005). Una parte puede ir sin kg: lleva
-- lo que queda de la boleta. La suma no pasa el neto de la boleta menos los microlotes que ya tiene (sin anular).
-- Si la primera parte trae un id que ya existe (doble toque), devuelve los microlotes ya creados y no crea otros.
-- Devuelve {microlotes: [{id, codigo, kg, estado}]}.
-- ---------------------------------------------------------------------------
create or replace function public.crear_microlotes_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  b public.boletas_acopio;
  c public.acopio_configuracion;
  v_boleta uuid;
  v_partes jsonb := p_datos -> 'partes';
  v_disponible numeric;
  v_suma numeric := 0;
  v_blancos integer := 0;
  v_hay_clases boolean;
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

  -- Doble toque o reintento: la primera parte ya existe → se devuelven los de esa misma tanda.
  if jsonb_typeof(v_partes -> 0) = 'object' then
    v_primero := public.acopio_uuid(v_partes -> 0 ->> 'id', 'El identificador del microlote no es válido.');
    if v_primero is not null and exists (select 1 from public.microlotes_acopio where id = v_primero) then
      select coalesce(jsonb_agg(jsonb_build_object('id', ml.id, 'codigo', ml.codigo, 'kg', ml.kg, 'estado', ml.estado) order by ml.numero), '[]')
        into v_salida
        from public.microlotes_acopio ml
       where ml.id in (select public.acopio_uuid(p ->> 'id', 'El identificador del microlote no es válido.') from jsonb_array_elements(v_partes) p);
      return jsonb_build_object('microlotes', v_salida, 'repetido', true);
    end if;
  end if;
  if b.anulada_en is not null then raise exception 'La boleta está anulada: no se arman microlotes.'; end if;

  select * into c from public.acopio_configuracion where id;
  select exists (select 1 from public.acopio_clases(b.producto_id)) into v_hay_clases;
  v_disponible := b.neto_kg - coalesce((select sum(ml.kg) from public.microlotes_acopio ml where ml.boleta_id = b.id and ml.estado <> 'anulado'), 0);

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
    v_ubic := nullif(btrim(regexp_replace(coalesce(e ->> 'ubicacion', ''), '\s+', ' ', 'g')), '');
    if v_ubic is not null and length(v_ubic) not between 2 and 60 then
      raise exception 'Microlote %: la ubicación (almacén o pila) va de 2 a 60 caracteres.', k;
    end if;
    v_filas := v_filas || jsonb_build_object('id', v_id, 'kg', v_kg, 'clase_id', v_clase, 'destino_id', v_destino, 'ubicacion', v_ubic);
  end loop;

  if v_disponible <= 0 then
    raise exception 'La boleta ya está dividida en microlotes por todo su neto (% kg).', public.acopio_texto_numero(b.neto_kg);
  end if;
  if v_suma > v_disponible or (v_blancos = 1 and v_suma >= v_disponible) then
    raise exception 'Los microlotes suman más que lo que queda de la boleta: quedan % kg de % kg de neto.',
      public.acopio_texto_numero(v_disponible), public.acopio_texto_numero(b.neto_kg);
  end if;

  v_estado := case when c.aflatoxina_obligatoria then 'pendiente_laboratorio' else 'liberado' end;
  v_n := coalesce((select max(ml.numero) from public.microlotes_acopio ml where ml.boleta_id = b.id), 0);
  for x in select value from jsonb_array_elements(v_filas) loop
    v_n := v_n + 1;
    if v_n > 999 then raise exception 'Una boleta lleva hasta 999 microlotes.'; end if;
    v_codigo := 'ML-' || lpad(b.numero::text, greatest(6, length(b.numero::text)), '0') || '-' || v_n;
    v_kg := coalesce((x ->> 'kg')::numeric, v_disponible - v_suma);
    insert into public.microlotes_acopio (id, codigo, boleta_id, numero, proveedor_id, kg, clase_id, ubicacion, destino_id, estado,
                                          requiere_laboratorio, creado_por)
    values (coalesce((x ->> 'id')::uuid, gen_random_uuid()), v_codigo, b.id, v_n, b.proveedor_id, v_kg, (x ->> 'clase_id')::uuid,
            x ->> 'ubicacion', (x ->> 'destino_id')::uuid, v_estado, c.aflatoxina_obligatoria, auth.uid())
    returning id into v_id;
    insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, detalle, usuario)
    values (v_id, 'creado', v_estado, jsonb_build_object('kg', v_kg, 'ubicacion', x ->> 'ubicacion'), auth.uid());
    v_salida := v_salida || jsonb_build_object('id', v_id, 'codigo', v_codigo, 'kg', v_kg, 'estado', v_estado);
  end loop;
  return jsonb_build_object('microlotes', v_salida);
end $$;
revoke all on function public.crear_microlotes_acopio(jsonb) from public, anon;
grant execute on function public.crear_microlotes_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Aflatoxina: resultado de laboratorio, retención y decisión de gerencia
-- ---------------------------------------------------------------------------
-- p_datos: {microlote_id, ppb, destino_id? (vacío = el del microlote), metodo, laboratorio?, certificado?, fecha?}
-- Resultado ≤ límite del destino: liberado. Mayor: retenido (decide gerencia). Un retenido sigue retenido aunque
-- llegue otro resultado: solo gerencia lo saca. Devuelve {estado, dictamen, limite_ppb}.
create or replace function public.registrar_aflatoxina_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  m public.microlotes_acopio;
  d public.acopio_destinos;
  v_id uuid;
  v_destino uuid;
  v_ppb numeric;
  v_metodo text;
  v_lab text;
  v_cert text;
  v_fecha date;
  v_dictamen text;
  v_estado text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'Los resultados de laboratorio los registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del resultado.'; end if;
  v_id := public.acopio_uuid(p_datos ->> 'microlote_id', 'El microlote no es válido.');
  select * into m from public.microlotes_acopio where id = v_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado in ('anulado', 'rechazado') then raise exception 'El microlote está %: no se registra su resultado.', m.estado; end if;

  v_destino := coalesce(public.acopio_uuid(p_datos ->> 'destino_id', 'Elija el destino del microlote.'), m.destino_id);
  if v_destino is null then raise exception 'Elija el destino del microlote: su límite de aflatoxina decide si queda liberado.'; end if;
  select * into d from public.acopio_destinos where id = v_destino;
  if d.id is null or (not d.activo and v_destino is distinct from m.destino_id) then
    raise exception 'El destino no existe o está inactivo (Acopio → Configuración).';
  end if;

  v_ppb := public.acopio_numero(p_datos ->> 'ppb', 'El resultado de aflatoxina debe ser un número (ppb).');
  if v_ppb is null then raise exception 'Escriba el resultado de aflatoxina (ppb).'; end if;
  v_ppb := round(v_ppb, 2);
  if v_ppb < 0 or v_ppb > 10000 then raise exception 'El resultado de aflatoxina va de 0 a 10.000 ppb.'; end if;
  v_metodo := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'metodo', ''), '\s+', ' ', 'g')), '');
  if v_metodo is null or length(v_metodo) not between 2 and 60 then
    raise exception 'Escriba el método del análisis (2 a 60 caracteres), por ejemplo HPLC o tira rápida.';
  end if;
  v_lab := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'laboratorio', ''), '\s+', ' ', 'g')), '');
  if v_lab is not null and length(v_lab) not between 2 and 80 then raise exception 'El laboratorio va de 2 a 80 caracteres.'; end if;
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

  v_dictamen := case when v_ppb <= d.limite_ppb then 'dentro_limite' else 'fuera_limite' end;
  v_estado := case when m.estado = 'retenido' then 'retenido'
                   when v_dictamen = 'dentro_limite' then 'liberado' else 'retenido' end;
  update public.microlotes_acopio
     set destino_id = v_destino, aflatoxina_ppb = v_ppb, aflatoxina_limite_ppb = d.limite_ppb, aflatoxina_dictamen = v_dictamen,
         aflatoxina_metodo = v_metodo, aflatoxina_laboratorio = v_lab, aflatoxina_certificado = v_cert, aflatoxina_fecha = v_fecha,
         aflatoxina_por = auth.uid(), aflatoxina_en = now(), estado = v_estado
   where id = m.id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, detalle, usuario)
  values (m.id, 'laboratorio', v_estado, jsonb_build_object('ppb', v_ppb, 'limite_ppb', d.limite_ppb, 'destino', d.nombre,
          'dictamen', v_dictamen, 'metodo', v_metodo, 'laboratorio', v_lab, 'certificado', v_cert, 'fecha', v_fecha,
          'estado_antes', m.estado), auth.uid());
  return jsonb_build_object('estado', v_estado, 'dictamen', v_dictamen, 'limite_ppb', d.limite_ppb);
end $$;
revoke all on function public.registrar_aflatoxina_acopio(jsonb) from public, anon;
grant execute on function public.registrar_aflatoxina_acopio(jsonb) to authenticated;

-- Retener a la espera de laboratorio (por ejemplo, ante una sospecha): un liberado vuelve a «pendiente de laboratorio»
-- y solo sale con un resultado nuevo. El resultado anterior queda en la historia.
create or replace function public.retener_microlote_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion() or public.tiene_perfil('gerencia'),
    'Retienen un microlote recepción (almacén), producción, gerencia o el administrador.');
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la retención (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado <> 'liberado' then
    raise exception 'Solo se retiene un microlote liberado (este está %).', replace(m.estado, '_', ' ');
  end if;
  update public.microlotes_acopio
     set estado = 'pendiente_laboratorio', requiere_laboratorio = true,
         aflatoxina_ppb = null, aflatoxina_limite_ppb = null, aflatoxina_dictamen = null, aflatoxina_metodo = null,
         aflatoxina_laboratorio = null, aflatoxina_certificado = null, aflatoxina_fecha = null, aflatoxina_por = null, aflatoxina_en = null
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'retenido', 'pendiente_laboratorio', v_motivo,
          jsonb_build_object('ppb_anterior', m.aflatoxina_ppb, 'metodo_anterior', m.aflatoxina_metodo), auth.uid());
end $$;
revoke all on function public.retener_microlote_acopio(uuid, text) from public, anon;
grant execute on function public.retener_microlote_acopio(uuid, text) to authenticated;

-- Decisión de gerencia (o del administrador), con motivo:
--  · liberar: un retenido (tiene resultado) queda liberado aunque esté fuera de límite.
--  · rechazar: un retenido o pendiente de laboratorio queda rechazado (no se consume ni se liquida).
--  · cambiar_destino: un retenido pasa a otro destino; con su resultado dentro del límite nuevo queda liberado.
create or replace function public.decidir_microlote_acopio(p_id uuid, p_decision text, p_motivo text, p_destino uuid default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
  m public.microlotes_acopio;
  d public.acopio_destinos;
  v_estado text;
  v_dictamen text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia'),
    'Solo gerencia o el administrador deciden sobre un microlote retenido.');
  if p_decision is null or p_decision not in ('liberar', 'rechazar', 'cambiar_destino') then
    raise exception 'Elija la decisión: liberar, rechazar o cambiar de destino.';
  end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la decisión (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;

  if p_decision = 'rechazar' then
    if m.estado not in ('retenido', 'pendiente_laboratorio') then
      raise exception 'Solo se rechaza un microlote retenido o pendiente de laboratorio.';
    end if;
    v_estado := 'rechazado';
    v_dictamen := m.aflatoxina_dictamen;
  elsif m.estado <> 'retenido' then
    raise exception 'Solo se % un microlote retenido (con su resultado de laboratorio).',
      case p_decision when 'liberar' then 'libera' else 'cambia de destino' end;
  elsif p_decision = 'liberar' then
    if m.aflatoxina_ppb is null then raise exception 'No se libera un microlote sin su resultado de aflatoxina.'; end if;
    v_estado := 'liberado';
    v_dictamen := m.aflatoxina_dictamen;
  else
    select * into d from public.acopio_destinos where id = p_destino and activo;
    if d.id is null then raise exception 'Elija un destino activo.'; end if;
    if d.id = m.destino_id then raise exception 'El microlote ya tiene ese destino.'; end if;
    v_dictamen := case when m.aflatoxina_ppb <= d.limite_ppb then 'dentro_limite' else 'fuera_limite' end;
    v_estado := case when v_dictamen = 'dentro_limite' then 'liberado' else 'retenido' end;
  end if;

  update public.microlotes_acopio
     set estado = v_estado, aflatoxina_dictamen = v_dictamen,
         destino_id = coalesce(d.id, destino_id), aflatoxina_limite_ppb = coalesce(d.limite_ppb, aflatoxina_limite_ppb),
         decision_motivo = v_motivo, decision_por = auth.uid(), decision_en = now()
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, case p_decision when 'liberar' then 'liberado' when 'rechazar' then 'rechazado' else 'destino' end, v_estado, v_motivo,
          jsonb_build_object('estado_antes', m.estado, 'destino', d.nombre, 'limite_ppb', d.limite_ppb, 'dictamen', v_dictamen), auth.uid());
  return jsonb_build_object('estado', v_estado, 'dictamen', v_dictamen);
end $$;
revoke all on function public.decidir_microlote_acopio(uuid, text, text, uuid) from public, anon;
grant execute on function public.decidir_microlote_acopio(uuid, text, text, uuid) to authenticated;

-- Anular un microlote con motivo (gerencia o administrador): sus kg vuelven a quedar libres en la boleta; el código
-- no se reutiliza.
create or replace function public.anular_microlote_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
  m public.microlotes_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia'),
    'Solo gerencia o el administrador anulan un microlote.');
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  select * into m from public.microlotes_acopio where id = p_id for update;
  if m.id is null then raise exception 'El microlote no existe.'; end if;
  if m.estado = 'anulado' then raise exception 'El microlote ya está anulado.'; end if;
  update public.microlotes_acopio
     set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = v_motivo
   where id = p_id;
  insert into public.microlotes_acopio_eventos (microlote_id, evento, estado, motivo, detalle, usuario)
  values (p_id, 'anulado', 'anulado', v_motivo, jsonb_build_object('estado_antes', m.estado), auth.uid());
end $$;
revoke all on function public.anular_microlote_acopio(uuid, text) from public, anon;
grant execute on function public.anular_microlote_acopio(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · Anular una boleta: ahora se niega si tiene microlotes sin anular (copia de 20271006000100 con esa regla).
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
