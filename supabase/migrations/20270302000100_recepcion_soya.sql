-- =============================================================================
-- Control de producción · Fase 1b: recepción de soya
--   * lotes_producidos.clase (terminado por defecto: los lotes actuales no cambian),
--     lotes_producidos.silo_id y origen «recepcion».
--   * movimientos_lote: tipos «recepcion» y «anulacion».
--   * Un lote que no es producto terminado nunca se carga a un camión.
--   * recepciones_planta: un camión = una recepción = un lote RS-DDMM-NN.
--     El saldo es el neto físico (bruto − tara); el descuento comercial
--     (humedad e impurezas sobre la base) se guarda aparte, solo informativo.
--   * registrar_recepcion() (administrador, producción, almacén) y
--     anular_recepcion() (administrador, gerencia).
--   * Producto «Soya en grano recibida» (materia prima, prefijo RS).
-- Reversión: supabase/revertir/20270302000100_recepcion_soya.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Lotes: clase, silo y origen «recepcion»
-- ---------------------------------------------------------------------------
alter table public.lotes_producidos
  add column clase text not null default 'terminado'
    check (clase in ('terminado', 'materia_prima', 'aditivo', 'en_proceso', 'subproducto')),
  add column silo_id uuid references public.silos (id) on delete set null;
alter table public.lotes_producidos drop constraint lotes_producidos_origen_check;
alter table public.lotes_producidos add constraint lotes_producidos_origen_check
  check (origen in ('produccion', 'inventario_inicial', 'recepcion'));
create index lotes_producidos_clase_idx on public.lotes_producidos (clase, producto_id) where saldo_kg > 0;
comment on column public.lotes_producidos.clase is
  'terminado = producto que se vende (Lotes, Almacén, COA, plan). Las demás clases son de planta y no se cargan a camiones.';

alter table public.movimientos_lote drop constraint movimientos_lote_tipo_check;
alter table public.movimientos_lote add constraint movimientos_lote_tipo_check
  check (tipo in ('produccion', 'inventario_inicial', 'ajuste', 'carga', 'devolucion', 'recepcion', 'anulacion'));

-- La clase de un lote no cambia.
create or replace function public.trg_lote_clase_fija()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.clase is distinct from old.clase then
    raise exception 'La clase de un lote no se cambia.';
  end if;
  return new;
end $$;
create trigger lotes_producidos_clase_fija before update of clase on public.lotes_producidos
  for each row execute function public.trg_lote_clase_fija();

-- Solo producto terminado va a un camión.
create or replace function public.trg_carga_solo_terminado()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.lote_producido_id is not null
     and exists (select 1 from public.lotes_producidos where id = new.lote_producido_id and clase <> 'terminado') then
    raise exception 'Ese lote es de planta (materia prima o aditivo): no se carga a un camión.';
  end if;
  return new;
end $$;
create trigger cargas_lote_solo_terminado before insert or update of lote_producido_id on public.cargas_lote
  for each row execute function public.trg_carga_solo_terminado();

-- ---------------------------------------------------------------------------
-- Bases del descuento comercial (ajustables en Configuración)
-- ---------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values
  ('recepcion_humedad_base', '13'),
  ('recepcion_impurezas_base', '1')
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Recepciones
-- ---------------------------------------------------------------------------
create table public.recepciones_planta (
  id               uuid primary key default gen_random_uuid(),
  tipo             text not null default 'soya' check (tipo in ('soya', 'aditivo')),
  fecha            timestamptz not null,
  productor_id     uuid references public.productores (id) on delete restrict,
  proveedor        text check (proveedor is null or length(btrim(proveedor)) between 2 and 120),
  producto_id      uuid not null references public.productos (id) on delete restrict,
  guia             text check (guia is null or length(btrim(guia)) between 1 and 30),
  placa            text not null check (length(btrim(placa)) between 3 and 15),
  chofer           text check (chofer is null or length(btrim(chofer)) between 2 and 80),
  bruto_kg         numeric(10, 1) not null check (bruto_kg between 1000 and 60000),
  tara_kg          numeric(10, 1) not null check (tara_kg > 0),
  neto_kg          numeric(10, 1) generated always as (bruto_kg - tara_kg) stored,
  humedad_pct      numeric(4, 1) not null check (humedad_pct between 5 and 30),
  impurezas_pct    numeric(4, 1) not null check (impurezas_pct between 0 and 20),
  danado_pct       numeric(4, 1) check (danado_pct is null or danado_pct between 0 and 100),
  humedad_base     numeric(4, 1) not null,
  impurezas_base   numeric(4, 1) not null,
  descuento_kg     numeric(10, 1) not null default 0 check (descuento_kg >= 0),
  silo_id          uuid not null references public.silos (id) on delete restrict,
  lote_id          uuid not null unique references public.lotes_producidos (id) on delete restrict,
  observaciones    text check (observaciones is null or length(observaciones) <= 500),
  anulada_en       timestamptz,
  anulada_por      uuid references public.usuarios (id) on delete set null,
  motivo_anulacion text check (motivo_anulacion is null or length(btrim(motivo_anulacion)) between 3 and 300),
  registrado_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en        timestamptz not null default now(),
  constraint recepciones_planta_tara check (tara_kg < bruto_kg),
  constraint recepciones_planta_origen check ((tipo = 'soya') = (productor_id is not null)),
  constraint recepciones_planta_anulada check ((anulada_en is null) = (motivo_anulacion is null))
);
create index recepciones_planta_fecha_idx on public.recepciones_planta (fecha desc);
create index recepciones_planta_productor_idx on public.recepciones_planta (productor_id, fecha desc);
comment on table public.recepciones_planta is
  'Camiones de soya (y aditivos) recibidos en planta. Se escriben solo con registrar_recepcion y anular_recepcion.';

alter table public.recepciones_planta enable row level security;
create policy recepciones_planta_leer on public.recepciones_planta for select to authenticated using (public.es_personal());
revoke all on public.recepciones_planta from anon;
revoke insert, update, delete on public.recepciones_planta from authenticated;

-- ---------------------------------------------------------------------------
-- Descuento comercial: Neto × (H − Hb)/(100 − Hb) + Neto × (I − Ib)/100,
-- cada término solo si supera su base. No toca el saldo del lote.
-- ---------------------------------------------------------------------------
create or replace function public.descuento_recepcion(p_neto numeric, p_humedad numeric, p_impurezas numeric,
                                                       p_hb numeric, p_ib numeric)
returns numeric language sql immutable
set search_path = public as $$
  select round(
    case when p_humedad > p_hb then p_neto * (p_humedad - p_hb) / (100 - p_hb) else 0 end
  + case when p_impurezas > p_ib then p_neto * (p_impurezas - p_ib) / 100 else 0 end, 1)
$$;

create or replace function public.puede_registrar_recepcion()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
      or public.tiene_perfil('produccion') or public.tiene_perfil('almacen')
$$;

-- ---------------------------------------------------------------------------
-- Registrar una recepción de soya: crea el lote con el neto físico.
-- p_datos: {productor_id, producto_id, fecha?, guia?, placa, chofer?, bruto_kg, tara_kg,
--           humedad_pct, impurezas_pct, danado_pct?, silo_id, codigo?, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_productor uuid := (p_datos ->> 'productor_id')::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := (p_datos ->> 'bruto_kg')::numeric;
  v_tara numeric := (p_datos ->> 'tara_kg')::numeric;
  v_humedad numeric := (p_datos ->> 'humedad_pct')::numeric;
  v_impurezas numeric := (p_datos ->> 'impurezas_pct')::numeric;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  p record;
  s record;
  v_lote uuid;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if coalesce(p_datos ->> 'tipo', 'soya') <> 'soya' then
    raise exception 'Por ahora solo se registran recepciones de soya.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
  end if;
  if not exists (select 1 from public.productores where id = v_productor and activo) then
    raise exception 'Elija un productor activo.';
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> 'materia_prima' then
    raise exception 'Elija un producto de materia prima activo.';
  end if;
  select * into s from public.silos where id = v_silo;
  if not found or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  if s.producto_id is not null and s.producto_id <> v_producto then
    raise exception 'El silo % es para otro producto.', s.codigo;
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    raise exception 'El silo % no admite productos con alérgeno.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < 1000 or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre 1.000 y 60.000 kg.';
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < 5 or v_humedad > 30 then
    raise exception 'La humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_impurezas is null or v_impurezas < 0 or v_impurezas > 20 then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  v_codigo := coalesce(v_codigo, public.sugerir_codigo_lote(v_producto, v_dia));
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', 'liberado', 'recepcion',
          v_bruto - v_tara, 'materia_prima', v_silo, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_bruto - v_tara);

  insert into public.recepciones_planta (tipo, fecha, productor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values ('soya', v_fecha, v_productor, v_producto, nullif(btrim(p_datos ->> 'guia'), ''),
          upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib),
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Anular una recepción con motivo: su lote queda en 0 (si no se consumió).
-- ---------------------------------------------------------------------------
create or replace function public.anular_recepcion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
  l record;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia anulan recepciones.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba el motivo de la anulación.';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if not found then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción ya está anulada.'; end if;
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.saldo_kg <> r.neto_kg then
    raise exception 'El lote % ya se usó: corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

revoke execute on function public.registrar_recepcion(jsonb), public.anular_recepcion(uuid, text),
  public.puede_registrar_recepcion(), public.descuento_recepcion(numeric, numeric, numeric, numeric, numeric) from public, anon;
grant execute on function public.registrar_recepcion(jsonb), public.anular_recepcion(uuid, text),
  public.puede_registrar_recepcion(), public.descuento_recepcion(numeric, numeric, numeric, numeric, numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- Producto de materia prima (no se ofrece en pedidos: solo terminados)
-- ---------------------------------------------------------------------------
insert into public.productos (nombre, codigo, presentacion, prefijo_lote, tipo_material)
select 'Soya en grano recibida', 'SOYA-MP', 'Granel', 'RS', 'materia_prima'
 where not exists (select 1 from public.productos where codigo = 'SOYA-MP');
