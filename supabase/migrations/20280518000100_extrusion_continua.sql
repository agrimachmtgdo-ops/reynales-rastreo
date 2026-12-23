-- Extrusión continua: fórmulas por línea, incorporación de ingredientes y soya estimada (Gerencia, 23-dic-2026).
-- Dos extrusoras en paralelo reciben la misma mezcla. Los ingredientes se incorporan a mano, con peso conocido, y se
-- descuentan una sola vez para toda la línea en el momento de registrarlos. La soya industrial no se pesa: se ESTIMA como
--     soya = producción ÷ rendimiento de la mezcla + variación del producto en proceso − ingredientes incorporados.
-- HIS-EXT deja de consumirse solo: sale únicamente lo registrado.
-- NADA cambia al aplicar esta migración: cada línea sigue con el cálculo anterior hasta que Gerencia la active
-- (linea_ingredientes_activar), y solo para turnos abiertos desde entonces. No recalcula ni toca turnos anteriores.

-- 1. Línea: desde cuándo usa el registro de ingredientes y de qué silos puede salir la soya industrial.
alter table public.lineas_planta
  add column ingredientes_desde timestamptz,
  add column silos_materia_prima uuid[] not null default '{}';
comment on column public.lineas_planta.ingredientes_desde is
  'Turnos abiertos desde esta fecha: ingredientes por incorporación registrada y soya estimada con el rendimiento de la mezcla. Vacío: cálculo anterior.';

create table public.linea_ingredientes_historial (
  id uuid primary key default gen_random_uuid(),
  linea_id uuid not null references public.lineas_planta(id),
  activo boolean not null,
  desde timestamptz not null,
  silos uuid[] not null default '{}',
  motivo text not null check (length(btrim(motivo)) between 5 and 500),
  por uuid default auth.uid() references public.usuarios(id),
  en timestamptz not null default now()
);

-- 2. Rendimiento de la mezcla completa, con versiones: nunca se cambia uno aprobado, se aprueba otro.
create table public.rendimientos_mezcla (
  id uuid primary key default gen_random_uuid(),
  linea_id uuid not null references public.lineas_planta(id),
  version integer not null,
  rendimiento_pct numeric(5,2) not null check (rendimiento_pct between 50 and 110),
  humedad_mezcla_pct numeric(4,2) check (humedad_mezcla_pct between 2 and 30),
  humedad_producto_pct numeric(4,2) check (humedad_producto_pct between 1 and 20),
  respaldo text not null check (length(btrim(respaldo)) between 10 and 1000),
  vigente_desde timestamptz,
  estado text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado')),
  propuesto_por uuid default auth.uid() references public.usuarios(id),
  propuesto_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios(id),
  decidido_en timestamptz,
  motivo_decision text,
  unique (linea_id, version),
  check ((estado = 'propuesto') = (decidido_en is null)),
  check (estado <> 'aprobado' or vigente_desde is not null)
);

-- 3. Presentaciones habituales de cada ingrediente (botones rápidos). Un balde vale solo con su peso verificado.
create table public.presentaciones_ingrediente (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos(id),
  tipo text not null check (tipo in ('saco', 'balde', 'big_bag')),
  nombre text not null check (length(btrim(nombre)) between 2 and 60),
  kg_unidad numeric(8,2) not null check (kg_unidad between 0.1 and 2000),
  rapidas integer[] not null default '{1}' check (cardinality(rapidas) between 1 and 6),
  verificado_en date,
  verificado_por uuid references public.usuarios(id),
  activo boolean not null default true,
  creado_en timestamptz not null default now(),
  creado_por uuid default auth.uid() references public.usuarios(id),
  check (tipo <> 'balde' or verificado_en is not null)
);

-- 4. Fórmulas por línea con versiones. Una versión aprobada no se edita: se crea otra.
create table public.formulaciones (
  id uuid primary key default gen_random_uuid(),
  linea_id uuid not null references public.lineas_planta(id),
  producto_id uuid not null references public.productos(id),
  codigo text not null unique check (codigo ~ '^[A-Z0-9][A-Z0-9-]{1,19}$'),
  nombre text not null check (length(btrim(nombre)) between 3 and 120),
  activo boolean not null default true,
  creado_en timestamptz not null default now(),
  creado_por uuid default auth.uid() references public.usuarios(id)
);
create table public.formulacion_versiones (
  id uuid primary key default gen_random_uuid(),
  formulacion_id uuid not null references public.formulaciones(id),
  version integer not null,
  cantidad_objetivo_kg numeric(10,1) check (cantidad_objetivo_kg > 0),
  tolerancia_pts numeric(4,2) not null default 3 check (tolerancia_pts between 0.1 and 20),
  objetivos jsonb not null default '{}',
  nota text check (length(nota) <= 1000),
  estado text not null default 'borrador' check (estado in ('borrador', 'aprobada', 'rechazada', 'retirada')),
  vigente_desde date,
  creado_en timestamptz not null default now(),
  creado_por uuid default auth.uid() references public.usuarios(id),
  decidido_por uuid references public.usuarios(id),
  decidido_en timestamptz,
  motivo_decision text,
  unique (formulacion_id, version),
  check (estado not in ('aprobada', 'retirada') or vigente_desde is not null)
);
create table public.formulacion_ingredientes (
  version_id uuid not null references public.formulacion_versiones(id),
  producto_id uuid not null references public.productos(id),
  pct numeric(5,2) not null check (pct > 0 and pct <= 100),
  estimado boolean not null default false,
  primary key (version_id, producto_id)
);
comment on column public.formulacion_ingredientes.estimado is 'La soya industrial: no se pesa, su consumo se estima.';

-- 5. En el turno: qué fórmula y qué silo de soya rigen, desde y hasta cuándo.
create table public.turno_formulas (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id),
  version_id uuid not null references public.formulacion_versiones(id),
  desde timestamptz not null,
  hasta timestamptz check (hasta > desde),
  motivo text,
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now()
);
create unique index turno_formulas_vigente on public.turno_formulas (turno_id) where hasta is null;
create table public.turno_silos_soya (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id),
  silo_id uuid not null references public.silos(id),
  desde timestamptz not null,
  hasta timestamptz check (hasta > desde),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now()
);
create unique index turno_silos_soya_vigente on public.turno_silos_soya (turno_id) where hasta is null;
-- Silo donde entra la harina, por tramo del turno: lo producido antes del cambio queda en el silo anterior.
create table public.turno_silos_destino (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id),
  silo_id uuid not null references public.silos(id),
  desde timestamptz not null,
  hasta timestamptz check (hasta > desde),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now()
);
create unique index turno_silos_destino_vigente on public.turno_silos_destino (turno_id) where hasta is null;
create table public.turno_ingrediente_sin_uso (
  turno_id uuid not null references public.turnos_planta(id),
  producto_id uuid not null references public.productos(id),
  motivo text not null check (length(btrim(motivo)) between 3 and 300),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now(),
  primary key (turno_id, producto_id)
);

-- 6. HIS-01 es virtual: el producto está en big bags. Cada bolsa apunta al lote que ya está en existencias; no crea otra.
create table public.big_bags_subproducto (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  lote_id uuid not null references public.lotes_producidos(id),
  contenido text not null check (contenido in ('grano_partido', 'rechazo_electronico', 'mezcla')),
  kg_neto numeric(8,1) not null check (kg_neto between 1 and 2000),
  generado_en date not null,
  ubicacion text check (length(ubicacion) <= 80),
  aptitud text not null default 'pendiente' check (aptitud in ('pendiente', 'apto', 'no_apto')),
  aptitud_nota text,
  aptitud_por uuid references public.usuarios(id),
  aptitud_en timestamptz,
  creado_por uuid default auth.uid() references public.usuarios(id),
  creado_en timestamptz not null default now(),
  anulado_en timestamptz,
  anulado_por uuid references public.usuarios(id),
  motivo_anulacion text,
  check ((aptitud = 'pendiente') = (aptitud_en is null))
);
create index big_bags_subproducto_lote on public.big_bags_subproducto (lote_id);

-- 7. Detalle de cada incorporación. El movimiento de existencias es UNO: el consumo del turno (eventos_turno); aquí se
-- guarda cómo se midió. Anular el consumo anula la incorporación.
create table public.incorporaciones_ingrediente (
  evento_id uuid primary key references public.eventos_turno(id),
  turno_id uuid not null references public.turnos_planta(id),
  producto_id uuid not null references public.productos(id),
  presentacion_id uuid references public.presentaciones_ingrediente(id),
  presentacion text not null check (presentacion in ('saco', 'balde', 'big_bag', 'kg')),
  kg_unidad numeric(8,2) check (kg_unidad > 0),
  unidades numeric(8,2) check (unidades > 0),
  metodo text not null check (metodo in ('pesado', 'peso_conocido', 'estimado')),
  responsable text not null check (length(btrim(responsable)) between 3 and 80),
  big_bag_id uuid references public.big_bags_subproducto(id),
  corrige_evento_id uuid references public.eventos_turno(id),
  check (presentacion = 'kg' or (kg_unidad is not null and unidades is not null))
);
create index incorporaciones_turno on public.incorporaciones_ingrediente (turno_id);
create index incorporaciones_big_bag on public.incorporaciones_ingrediente (big_bag_id) where big_bag_id is not null;

-- 8. Composición por ingrediente o lote. Laboratorio, proveedor y referencia no se confunden.
create table public.composicion_ingrediente (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos(id),
  lote_id uuid references public.lotes_producidos(id),
  parametro text not null check (length(btrim(parametro)) between 3 and 60),
  valor numeric(10,3) not null check (valor >= 0),
  unidad text not null check (length(btrim(unidad)) between 1 and 20),
  base text not null default 'tal_cual' check (base in ('tal_cual', 'seca')),
  fuente text not null check (fuente in ('laboratorio', 'proveedor', 'referencia')),
  documento text not null check (length(btrim(documento)) between 3 and 200),
  fecha date not null,
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now(),
  anulado_en timestamptz
);
create index composicion_ingrediente_producto on public.composicion_ingrediente (producto_id, parametro);
create table public.alergenos_ingrediente (
  producto_id uuid not null references public.productos(id),
  alergeno text not null check (alergeno in ('soya', 'maní', 'sésamo', 'gluten', 'leche', 'otro')),
  registrado_por uuid default auth.uid() references public.usuarios(id),
  registrado_en timestamptz not null default now(),
  primary key (producto_id, alergeno)
);

-- 9. Valor de cada ingrediente para costear. El de un subproducto interno vale solo si Contabilidad lo valida.
create table public.valoraciones_ingrediente (
  id uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos(id),
  bs_kg numeric(10,4) not null check (bs_kg >= 0),
  metodo text not null check (length(btrim(metodo)) between 5 and 300),
  vigente_desde date not null,
  estado text not null default 'propuesta' check (estado in ('propuesta', 'validada', 'rechazada')),
  propuesto_por uuid default auth.uid() references public.usuarios(id),
  propuesto_en timestamptz not null default now(),
  decidido_por uuid references public.usuarios(id),
  decidido_en timestamptz
);

do $$
declare x text;
begin
  foreach x in array array['linea_ingredientes_historial','rendimientos_mezcla','presentaciones_ingrediente','formulaciones',
    'formulacion_versiones','formulacion_ingredientes','turno_formulas','turno_silos_soya','turno_silos_destino','turno_ingrediente_sin_uso',
    'big_bags_subproducto','incorporaciones_ingrediente','composicion_ingrediente','alergenos_ingrediente','valoraciones_ingrediente'] loop
    execute format('alter table public.%I enable row level security', x);
    execute format('revoke all on public.%I from anon, authenticated', x);
    if x <> 'valoraciones_ingrediente' then
      execute format('grant select on public.%I to authenticated', x);
      execute format('create policy %I on public.%I for select to authenticated using (public.lee_planta())', x || '_leer', x);
    end if;
  end loop;
end $$;

-- Aptitud del rechazo electrónico: mientras el control esté apagado, una bolsa sin evaluar avisa; una «no apta» nunca entra.
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo)
values ('his_ext_aptitud', 'HIS-EXT solo con aptitud evaluada',
        'Encendido: no se incorpora un big bag de HIS-EXT sin evaluación de aptitud. Apagado: avisa. Un big bag no apto no se incorpora nunca.',
        3, null, false);

-- Una versión decidida y sus ingredientes no cambian: lo usado en un turno queda como fue.
create function public.trg_formulacion_inmutable() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_estado text;
begin
  if tg_table_name = 'formulacion_versiones' then
    if old.estado <> 'borrador' and (new.formulacion_id, new.version, new.cantidad_objetivo_kg, new.tolerancia_pts, new.objetivos, new.vigente_desde)
         is distinct from (old.formulacion_id, old.version, old.cantidad_objetivo_kg, old.tolerancia_pts, old.objetivos, old.vigente_desde) then
      raise exception 'La versión % ya se decidió: cree una versión nueva.', old.version;
    end if;
    return new;
  end if;
  select estado into v_estado from public.formulacion_versiones where id = coalesce(new.version_id, old.version_id);
  if v_estado <> 'borrador' then raise exception 'La versión ya se decidió: sus ingredientes no cambian. Cree una versión nueva.'; end if;
  return coalesce(new, old);
end $$;
create trigger formulacion_versiones_inmutable before update on public.formulacion_versiones
  for each row execute function public.trg_formulacion_inmutable();
create trigger formulacion_ingredientes_inmutable before insert or update or delete on public.formulacion_ingredientes
  for each row execute function public.trg_formulacion_inmutable();

-- ───────────── Consultas internas ─────────────
create function public.linea_usa_ingredientes(p_linea uuid, p_momento timestamptz) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select coalesce((select ingredientes_desde <= p_momento from public.lineas_planta where id = p_linea), false)
$$;
create function public.formula_autoriza() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select public.es_administrador() or public.erp_es_gg()
$$;
create function public.formula_edita() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select public.formula_autoriza() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')
$$;
create function public.rendimiento_mezcla_en(p_linea uuid, p_momento timestamptz) returns public.rendimientos_mezcla
language sql stable security definer set search_path to 'public' as $$
  select r from public.rendimientos_mezcla r
   where r.linea_id = p_linea and r.estado = 'aprobado' and r.vigente_desde <= p_momento
   order by r.vigente_desde desc, r.version desc limit 1
$$;
create function public.big_bag_saldo(p_id uuid) returns numeric
language sql stable security definer set search_path to 'public' as $$
  select b.kg_neto - coalesce((select sum(e.kg) from public.incorporaciones_ingrediente i join public.eventos_turno e on e.id = i.evento_id
                                where i.big_bag_id = b.id and e.anulado_en is null), 0)
    from public.big_bags_subproducto b where b.id = p_id
$$;
-- De qué silos salió la soya del turno y qué parte del tiempo de cada uno (sin cambios: el silo de la línea).
create function public.turno_origenes_soya(p_turno uuid) returns table (silo_id uuid, parte numeric, desde timestamptz)
language sql stable security definer set search_path to 'public' as $$
  with d as (select (x ->> 'desde')::timestamptz as ini, greatest((x ->> 'hasta')::timestamptz, (x ->> 'desde')::timestamptz + interval '1 second') as fin
               from public.duracion_turno_interna(p_turno) x),
  p as (select s.silo_id, min(s.desde) as desde,
               sum(greatest(extract(epoch from least(coalesce(s.hasta, d.fin), d.fin) - greatest(s.desde, d.ini)), 0)) as seg
          from public.turno_silos_soya s, d where s.turno_id = p_turno group by s.silo_id)
  select p.silo_id, p.seg::numeric / sum(p.seg) over (), p.desde from p where p.seg > 0
  union all
  select l.silo_materia_prima_id, 1, t.abierto_en
    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
   where t.id = p_turno and l.silo_materia_prima_id is not null and not exists (select 1 from p where p.seg > 0)
$$;

-- Tramos del turno por silo de destino, en orden (solo si se cambió con el turno en marcha).
create function public.turno_destinos(p_turno uuid) returns table (orden integer, silo_id uuid, parte numeric)
language sql stable security definer set search_path to 'public' as $$
  with d as (select (x ->> 'desde')::timestamptz as ini, (x ->> 'hasta')::timestamptz as fin from public.duracion_turno_interna(p_turno) x),
  p as (select s.silo_id, s.desde, greatest(extract(epoch from least(coalesce(s.hasta, d.fin), d.fin) - greatest(s.desde, d.ini)), 0) as seg
          from public.turno_silos_destino s, d where s.turno_id = p_turno)
  select row_number() over (order by p.desde)::integer, p.silo_id, p.seg::numeric / sum(p.seg) over () from p where p.seg > 0
$$;

-- Estimado del turno: con la línea activada, soya = mezcla (producción ÷ rendimiento + variación en proceso) − ingredientes registrados.
create or replace function public.calcular_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  h jsonb;
  v_ini_horario timestamptz;
  v_adit_receta numeric;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_base numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
  v_pct numeric;
  v_ing jsonb;
  v_rm public.rendimientos_mezcla;
  v_mezcla numeric;
  v_ini numeric;
  v_fin numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  -- Fase 1: el factor vigente al abrir el turno (un corte quincenal posterior no cambia este turno).
  l.factor_capacidad := coalesce(t.factor_capacidad, l.factor_capacidad);
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  -- Plan harina: horas de cada extrusora desde el horómetro (si se leyó al cerrar) o horario − paradas.
  h := public.horas_equipos_turno(t.id);
  v_turno_h := (h ->> 'turno_h')::numeric;
  v_ini_horario := (h ->> 'inicio_horario')::timestamptz;
  select coalesce(jsonb_agg(x || jsonb_build_object(
           'kg', round((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric * l.factor_capacidad, 1))
         order by x ->> 'nombre'), '[]')
    into v_ext
    from jsonb_array_elements(h -> 'equipos') x
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  -- Plan harina (Ronald, 13-dic): los aditivos varían de turno a turno: cuentan solo los pesados y registrados.
  -- La receta queda como referencia (aviso si la proporción se aleja más de 3 puntos).
  if l.aditivos_receta_pct is not null then
    v_adit_receta := round(v_total * l.aditivos_receta_pct / 100, 1);
  end if;
  v_pct := case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;
  -- Extrusión continua: el rendimiento es de la mezcla completa y HIS-EXT cuenta solo si se registró.
  if public.linea_usa_ingredientes(l.id, t.abierto_en) then
    v_rm := public.rendimiento_mezcla_en(l.id, t.abierto_en);
    v_ini := public.en_proceso_kg(t.id, 'apertura');
    v_fin := public.en_proceso_kg(t.id, 'cierre');
    v_mezcla := greatest(0, round(v_total / (v_rm.rendimiento_pct / 100) + coalesce(v_fin - v_ini, 0), 1));
    v_mp := greatest(0, v_mezcla - v_aditivos);
    select coalesce(sum(kg), 0) into v_his from public.eventos_turno
     where turno_id = t.id and tipo = 'consumo' and clase = 'subproducto' and anulado_en is null and not asiento_estimado;
    v_ing := jsonb_build_object('activo', true, 'rendimiento_pct', v_rm.rendimiento_pct, 'rendimiento_version', v_rm.version, 'mezcla_kg', v_mezcla,
                                'variacion_proceso_kg', case when v_ini is not null and v_fin is not null then v_fin - v_ini end,
                                'exceso_kg', greatest(0, round(v_aditivos + v_registrado - v_mezcla, 1)));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', h -> 'desde', 'hasta', h -> 'hasta', 'turno_h', v_turno_h,
    'inicio_horario', v_ini_horario, 'abierto_en', t.abierto_en, 'marcha_desde', t.marcha_desde,
    'abierto_tarde', t.abierto_en > v_ini_horario + interval '1 hour',
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'con_horometro', exists (select 1 from jsonb_array_elements(v_ext) x where (x ->> 'horometro')::boolean),
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', v_pct,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'aditivos_receta_kg', v_adit_receta, 'aditivos_por_receta_kg', 0,
    'aditivos_fuera_receta', l.aditivos_receta_pct is not null and v_pct is not null and abs(v_pct - l.aditivos_receta_pct) > 3,
    'silo_aditivos', (select codigo from public.silos where id = l.silo_aditivos_id),
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_ing is not null then greatest(0, v_mp - v_registrado) when v_mp is not null then v_mp - v_his end,
    'ingredientes', v_ing,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $function$;

-- Asiento del turno: con la línea activada, el sistema solo asienta la soya estimada; nunca HIS-EXT ni aditivos.
create or replace function public.asentar_estimado_turno_base(p_turno uuid, p_parcial boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  li public.lineas_planta;
  e jsonb;
  v_total numeric;
  v_mp numeric;
  v_adit numeric;
  v_adit_tomado numeric := 0;
  v_resta numeric;
  v_his numeric := 0;
  v_soya numeric := 0;
  v_tomado numeric;
  v_old_llen numeric;
  v_old_mp numeric;
  v_old_falta numeric;
  v_hay boolean;
  v_prod uuid;
  v_evento uuid;
  v_primero uuid;
  v_motivo text := 'Recalculado: cambió el estimado del turno';
  lt public.lotes_producidos;
  ev record;
  m record;
  s record;
  -- P4 · llenado en cascada: los silos de producto de la línea en su orden (código), con capacidad y saldo.
  v_ids uuid[] := '{}';
  v_cod text[] := '{}';
  v_cap numeric[] := '{}';
  v_sal numeric[] := '{}';      -- saldo del silo SIN lo de este turno, más lo que el reparto nuevo le pone
  v_viejo_kg numeric[] := '{}'; -- lo que el asiento anterior puso en cada silo
  v_viejo_lote uuid[] := '{}';
  v_nuevo numeric[] := '{}';    -- lo que pone el reparto nuevo en cada silo
  v_orden int[] := '{}';        -- orden de llenado: primero los silos del asiento anterior, después los nuevos
  v_n int;
  v_i int;
  v_j int;
  v_act int;
  v_sig int;
  v_falta numeric;
  v_toma numeric;
  v_lugar numeric;
  v_llenos boolean := false;
  v_viejos uuid[];
  v_reparto jsonb := '[]';
  v_llenando int;
  v_ya_envasado numeric := 0;
  v_ing boolean;
  v_pedir numeric;
  v_queda numeric;
  v_dest int[];
  v_dkg numeric[];
  v_k int := 0;
  v_ultimo int;
begin
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then return jsonb_build_object('aplica', false); end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  -- E1 (prueba de punta a punta): con el turno abierto solo se asienta a pedido del envasado (llenado parcial hasta ahora).
  if li.registro_produccion <> 'estimado' or (t.estado = 'abierto' and not coalesce(p_parcial, false)) then
    return jsonb_build_object('aplica', false);
  end if;

  e := public.calcular_estimado_turno(t.id);
  v_total := round(coalesce((e ->> 'total_kg')::numeric, 0), 1);
  -- Ajuste de envasado: lo que este turno produjo y ya salió en sacos por un ajuste de envasado (turno registrado
  -- después del envasado) no entra otra vez al silo. La materia prima sí se descuenta completa.
  v_ya_envasado := public.absorber_ajustes_envasado(t.id, v_total, e);
  v_total := round(greatest(v_total - v_ya_envasado, 0), 1);
  v_mp := case when e ->> 'materia_prima_kg' is null then 0
               else round(greatest(0, (e ->> 'materia_prima_kg')::numeric - coalesce((e ->> 'consumo_registrado_kg')::numeric, 0)), 1) end;
  v_adit := round(coalesce((e ->> 'aditivos_por_receta_kg')::numeric, 0), 1);
  v_ing := e -> 'ingredientes' ->> 'activo' = 'true';

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_falta
    from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null;

  -- Silos de la cascada: los de producto de la línea (activos), el que figura en uso y los del asiento anterior.
  for s in select x.id, x.codigo, x.capacidad_kg from public.silos x
            where (x.linea_id = li.id and x.activo) or x.id = li.silo_llenado_id
               or x.id in (select silo_id from public.eventos_turno
                            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado')
            order by x.codigo for update of x loop
    v_ids := v_ids || s.id; v_cod := v_cod || s.codigo; v_cap := v_cap || s.capacidad_kg;
    v_viejo_kg := v_viejo_kg || 0::numeric; v_viejo_lote := v_viejo_lote || null::uuid; v_nuevo := v_nuevo || 0::numeric;
  end loop;
  v_n := coalesce(array_length(v_ids, 1), 0);
  -- Asiento anterior por silo, en el orden en que se llenó.
  for s in select silo_id, sum(kg) as kg, (array_agg(lote_id order by registrado_en))[1] as lote, min(registrado_en) as desde
             from public.eventos_turno
            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado'
            group by silo_id order by min(registrado_en), min((detalle -> 0 ->> 'orden')::int) loop
    v_i := array_position(v_ids, s.silo_id);
    v_viejo_kg[v_i] := s.kg; v_viejo_lote[v_i] := s.lote;
    v_orden := v_orden || v_i;
  end loop;

  -- Mismo llenado y misma materia prima (descontada + faltante): no se toca; se devuelve el asiento vigente.
  -- Un asiento anterior a la cascada que dejó un silo sobre su capacidad se reparte aunque el estimado no cambie.
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp - v_adit) < 0.05
      -- Si cambió el silo de soya después del asiento, se vuelve a repartir.
      and not (coalesce(v_ing, false) and exists (select 1 from public.turno_silos_soya o where o.turno_id = t.id and o.registrado_en >
                (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null)))
      and not (coalesce(v_ing, false) and exists (select 1 from public.turno_silos_destino o where o.turno_id = t.id and o.registrado_en >
                (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null)))
      and not exists (select 1 from unnest(v_orden) o(i)
                       where v_cap[o.i] is not null and public.saldo_silo(v_ids[o.i]) > v_cap[o.i] + 0.5
                         and public.silo_siguiente_llenado(li.id, v_ids[o.i]) is not null))
     or (not v_hay and v_total <= 0) then
    if v_hay and cardinality(v_orden) > 0 then
      for v_j in 1 .. cardinality(v_orden) loop
        v_i := v_orden[v_j];
        v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', v_viejo_kg[v_i],
                                                     'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_i]));
      end loop;
      v_act := v_orden[cardinality(v_orden)];
      return jsonb_build_object('aplica', true, 'cambio', false, 'llenado_kg', v_old_llen, 'silo', v_cod[v_act],
                                'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_act]),
                                'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                                'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                                'llenando', (select codigo from public.silos where id = li.silo_llenado_id),
                                'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                                'faltante_kg', round(v_old_falta, 1), 'reparto', v_reparto,
                                'todos_llenos', public.silos_llenos_linea(li.id),
                                'sobre_capacidad', public.silos_llenos_linea(li.id));
    end if;
    return jsonb_build_object('aplica', true, 'cambio', false);
  end if;

  v_prod := li.producto_id;
  if v_total > 0 and v_n > 0 and v_prod is null then
    raise exception 'La línea % no tiene producto: asígnelo en Catálogos → Planta → Líneas.', li.nombre;
  end if;

  -- Reparto nuevo. Se respeta lo que ya entró en cada silo (el pasado no cambia de silo).
  for v_i in 1 .. v_n loop
    v_sal := v_sal || (public.saldo_silo(v_ids[v_i]) - v_viejo_kg[v_i]);
  end loop;
  -- Lo que ya entró se respeta hasta la capacidad de cada silo (un asiento anterior que pasó la capacidad, de antes
  -- de la cascada, se reparte ahora: el exceso sigue al siguiente silo).
  v_toma := 0;  -- lo que se conserva del asiento anterior
  foreach v_i in array v_orden loop
    v_lugar := case when v_cap[v_i] is null then v_viejo_kg[v_i] else greatest(v_cap[v_i] - v_sal[v_i], 0) end;
    v_nuevo[v_i] := least(v_viejo_kg[v_i], v_lugar);
    v_sal[v_i] := v_sal[v_i] + v_nuevo[v_i];
    v_toma := v_toma + v_nuevo[v_i];
  end loop;
  if cardinality(v_orden) > 0 and v_total >= v_toma then
    --  · si el estimado sube, lo que falta entra al último silo que se llenaba y sigue en cascada;
    v_falta := v_total - v_toma;
    v_act := v_orden[cardinality(v_orden)];
  elsif cardinality(v_orden) > 0 then
    --  · si baja, sale primero del último silo que se llenó.
    v_falta := 0;
    v_toma := v_toma - v_total;
    for v_j in reverse cardinality(v_orden) .. 1 loop
      v_i := v_orden[v_j];
      v_lugar := least(v_nuevo[v_i], v_toma);
      v_nuevo[v_i] := v_nuevo[v_i] - v_lugar; v_sal[v_i] := v_sal[v_i] - v_lugar;
      v_toma := v_toma - v_lugar;
    end loop;
    v_act := null;
  else
    v_falta := v_total;
    v_act := coalesce(array_position(v_ids, li.silo_llenado_id), case when v_n > 0 then 1 end);
    if v_act is not null then v_orden := v_orden || v_act; end if;
  end if;
  -- Cascada: llena el silo actual hasta su capacidad y pasa al siguiente (el primero vacío en orden; si no hay vacío,
  -- el primero con lugar). El operador no elige. Si los silos están llenos, lo que sobra queda en el último y se avisa.
  -- Silo de destino cambiado con el turno en marcha: cada tramo entra a su silo, por el tiempo (estimado).
  if coalesce(v_ing, false) and v_total > 0 then
    select array_agg(array_position(v_ids, o.silo_id) order by o.orden), array_agg(round(v_total * o.parte, 1) order by o.orden) into v_dest, v_dkg from public.turno_destinos(t.id) o;
    if v_dest is not null then
      v_dkg[cardinality(v_dkg)] := v_total - coalesce((select sum(x) from unnest(v_dkg[1:cardinality(v_dkg) - 1]) x), 0);
      v_orden := '{}';
      for v_i in 1 .. v_n loop v_nuevo[v_i] := 0; v_sal[v_i] := public.saldo_silo(v_ids[v_i]) - v_viejo_kg[v_i]; end loop;
    end if;
  end if;
  loop
  if v_dest is not null then
    v_k := v_k + 1; exit when v_k > cardinality(v_dest);
    v_act := v_dest[v_k]; v_falta := v_dkg[v_k];
    if not v_act = any (v_orden) then v_orden := v_orden || v_act; end if;
  end if;
  while v_falta > 0 and v_act is not null loop
    v_lugar := case when v_cap[v_act] is null then v_falta else greatest(v_cap[v_act] - v_sal[v_act], 0) end;
    v_toma := least(v_lugar, v_falta);
    v_nuevo[v_act] := v_nuevo[v_act] + v_toma; v_sal[v_act] := v_sal[v_act] + v_toma; v_falta := v_falta - v_toma;
    exit when v_falta <= 0;
    v_sig := null;
    for v_i in 1 .. v_n loop
      if not v_i = any (v_orden) and v_sal[v_i] <= 0.5 then v_sig := v_i; exit; end if;
    end loop;
    if v_sig is null then
      for v_i in 1 .. v_n loop
        if not v_i = any (v_orden) and (v_cap[v_i] is null or v_sal[v_i] < v_cap[v_i]) then v_sig := v_i; exit; end if;
      end loop;
    end if;
    if v_sig is null then
      v_llenos := true;
      v_nuevo[v_act] := v_nuevo[v_act] + v_falta; v_sal[v_act] := v_sal[v_act] + v_falta; v_falta := 0;
      exit;
    end if;
    v_orden := v_orden || v_sig;
    v_act := v_sig;
  end loop;
  v_ultimo := v_act;
  exit when v_dest is null;
  end loop;

  -- Lo del asiento anterior se guarda para sacarlo DESPUÉS de que entre el nuevo (E1: lo ya envasado no frena).
  select coalesce(array_agg(id), '{}') into v_viejos from public.eventos_turno
   where turno_id = t.id and asiento_estimado and anulado_en is null;
  perform 1 from public.eventos_turno where id = any (v_viejos) for update;

  if v_total > 0 and v_n = 0 then
    -- Sin silo de producto: no se asienta (se avisa en el turno). Se asienta al marcar los silos.
    v_orden := '{}';
  end if;

  -- Llenados nuevos, uno por silo: el mismo lote del asiento anterior, o el lote a granel del día con saldo, o uno nuevo.
  if cardinality(v_orden) > 0 and v_total > 0 then
    foreach v_i in array v_orden loop
      continue when v_nuevo[v_i] <= 0;
      lt := null;
      select * into lt from public.lotes_producidos where id = v_viejo_lote[v_i] and silo_id = v_ids[v_i] for update;
      if lt.id is null then
        select * into lt from public.lotes_producidos
         where silo_id = v_ids[v_i] and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
           and fecha_produccion = t.fecha  -- E4 (B3): un lote a granel por día de llenado
         order by creado_en desc limit 1
         for update;
      end if;
      if lt.id is null then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_prod, public.codigo_lote_planta(v_prod, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion', 'terminado',
                round(v_nuevo[v_i], 1), v_ids[v_i])
        returning * into lt;
      else
        update public.lotes_producidos set kg_producidos = kg_producidos + round(v_nuevo[v_i], 1) where id = lt.id returning * into lt;
      end if;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, nota, detalle)
      values (t.id, gen_random_uuid(), 'llenado', round(v_nuevo[v_i], 1), v_ids[v_i], lt.id, v_prod, true, true,
              'Estimado por horas de extrusora' || case when cardinality(v_orden) > 1 then ' (llenado en cascada)' else '' end,
              jsonb_build_array(jsonb_build_object('lote_id', lt.id, 'codigo', lt.codigo, 'kg', round(v_nuevo[v_i], 1), 'silo', v_cod[v_i],
                                 'producto', (select nombre from public.productos where id = v_prod),
                                 'factor', e -> 'factor', 'base_kg',
                                   case when v_primero is null then e -> 'base_kg' else '0'::jsonb end,
                                 'marcha_h', case when v_primero is null
                                   then (select coalesce(sum((x ->> 'marcha_h')::numeric), 0) from jsonb_array_elements(e -> 'extrusoras') x) else 0 end,
                                 'extrusoras', case when v_primero is null then e -> 'extrusoras' else '[]'::jsonb end,
                                 'total_turno_kg', v_total, 'ya_envasado_kg', v_ya_envasado, 'orden', jsonb_array_length(v_reparto) + 1,
                                 'parcial', t.estado = 'abierto', 'hasta', e -> 'hasta')))
      returning id into v_evento;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lt.id, 'produccion', round(v_nuevo[v_i], 1), v_evento,
              'Llenado estimado turno ' || t.fecha || case when t.estado = 'abierto' then ' (parcial, al envasar)' else '' end);
      v_primero := coalesce(v_primero, v_evento);
      v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', round(v_nuevo[v_i], 1), 'lote', lt.codigo);
    end loop;
  end if;

  -- Ahora sale el asiento anterior (llenados y consumos de materia prima).
  for ev in select * from public.eventos_turno where id = any (v_viejos) order by registrado_en loop
    if ev.tipo = 'llenado' then
      select * into lt from public.lotes_producidos where id = ev.lote_id for update;
      if lt.saldo_kg < ev.kg then
        raise exception 'El silo % ya envasó parte de la harina estimada de este turno (lote %): el cambio no se puede recalcular. Regístrelo con un cierre de lote del silo.',
          (select codigo from public.silos where id = ev.silo_id), lt.codigo;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lt.id, 'anulacion_envasado', -ev.kg, ev.id, v_motivo);
      update public.lotes_producidos set kg_producidos = greatest(kg_producidos - ev.kg, 0) where id = lt.id;
    else
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = ev.id and tipo = 'consumo' loop
        insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'anulacion_consumo', -m.kg, ev.id, v_motivo);
      end loop;
    end if;
    update public.eventos_turno set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = ev.id;
  end loop;

  if v_total <= 0 then
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0);
  end if;
  if v_primero is null then
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0, 'falta_silo', true);
  end if;

  -- Materia prima por receta: primero HIS-EXT, luego soya (va con el primer llenado del turno).
  -- Con registro de ingredientes, HIS-EXT NO se descuenta solo: ya salió lo incorporado.
  v_resta := v_mp;
  for s in select distinct silo_id from public.motivos_planta
            where destino = 'his_ext' and silo_id is not null and activo and not coalesce(v_ing, false) order by silo_id loop
    exit when v_resta <= 0;
    v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'subproducto', v_resta);
    v_his := v_his + v_tomado;
    v_resta := v_resta - v_tomado;
  end loop;
  if v_resta > 0 and coalesce(v_ing, false) then
    -- La soya sale de los silos usados en el turno, por el tiempo de cada uno. Lo que un silo no tiene queda como faltante.
    v_queda := v_resta;
    for s in select o.silo_id, o.parte, row_number() over (order by o.desde desc) as ultimo from public.turno_origenes_soya(t.id) o order by o.desde loop
      v_pedir := case when s.ultimo = 1 then v_queda else round(v_mp * s.parte, 1) end;
      v_queda := v_queda - v_pedir;
      v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'materia_prima', v_pedir);
      v_soya := v_soya + v_tomado;
      v_resta := v_resta - v_tomado;
    end loop;
  elsif v_resta > 0 then
    v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);
    v_soya := v_tomado;
    v_resta := v_resta - v_tomado;
  end if;
  if v_adit > 0 then
    v_adit_tomado := public.consumo_por_receta(t.id, li.silo_aditivos_id, 'aditivo', v_adit);
    v_resta := greatest(v_resta, 0) + (v_adit - v_adit_tomado);
  end if;
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'aditivos_kg', v_adit_tomado, 'aditivos_receta_kg', v_adit,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_primero;

  -- El silo que se está llenando pasa solo: el último del reparto, o el siguiente si ese quedó lleno.
  v_act := null;
  foreach v_i in array v_orden loop
    if v_nuevo[v_i] > 0 then v_act := v_i; end if;
  end loop;
  if v_dest is not null then v_act := v_ultimo; end if;
  v_llenando := v_act;
  if v_cap[v_act] is not null and public.saldo_silo(v_ids[v_act]) >= v_cap[v_act] then
    v_llenando := coalesce(array_position(v_ids, public.silo_siguiente_llenado(li.id, v_ids[v_act])), v_act);
  end if;
  -- Solo lo mueve el turno más reciente con llenado: recalcular un turno anterior no hace retroceder la cascada.
  if not exists (select 1 from public.eventos_turno e2 join public.turnos_planta t2 on t2.id = e2.turno_id
                  where t2.linea_id = li.id and t2.id <> t.id and t2.abierto_en > t.abierto_en
                    and e2.tipo = 'llenado' and e2.asiento_estimado and e2.anulado_en is null) then
    update public.lineas_planta set silo_llenado_id = v_ids[v_llenando] where id = li.id and silo_llenado_id is distinct from v_ids[v_llenando];
  else
    v_llenando := array_position(v_ids, li.silo_llenado_id);
  end if;

  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_cod[v_act],
                            'lote', v_reparto -> -1 ->> 'lote',
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                            'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                            'llenando', case when v_llenando is not null then v_cod[v_llenando] end,
                            'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                            'reparto', v_reparto,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'aditivos_kg', v_adit_tomado, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'todos_llenos', v_llenos, 'sobre_capacidad', v_llenos,
                            'ya_envasado_kg', v_ya_envasado);
end $function$;

-- La soya de una línea puede salir de más de un silo.
create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid; v_clase text; v_silo uuid; v_lote uuid; v_kg numeric;
  t public.turnos_planta;
  l public.lineas_planta;
  v_disponible numeric;
  v_codigo text;
  v_falta numeric;
  v_r jsonb;
  v_aviso text;
begin
  if not public.opera_planta() or coalesce(p_evento ->> 'tipo', '') <> 'consumo' then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
  exception when data_exception then
    return public.registrar_evento_turno_base(p_turno, p_evento);   -- la base da el mensaje del dato mal escrito
  end;
  -- Envío repetido: lo resuelve la base sin volver a controlar.
  if v_uid is null or v_silo is null or v_kg is null or v_kg <= 0
     or exists (select 1 from public.eventos_turno where uid = v_uid) then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return public.registrar_evento_turno_base(p_turno, p_evento); end if;
  select * into l from public.lineas_planta where id = t.linea_id;

  if v_clase = 'materia_prima' and l.silo_materia_prima_id is not null and v_silo <> l.silo_materia_prima_id and not (v_silo = any (l.silos_materia_prima)) then
    raise exception 'La soya de la línea % sale del silo %: elija ese silo.',
      l.nombre, (select codigo from public.silos where id = l.silo_materia_prima_id);
  end if;
  if v_clase = 'aditivo' and cardinality(l.silos_aditivos) > 0 and not (v_silo = any (l.silos_aditivos)) then
    raise exception 'Los aditivos de la línea % salen de %: elija uno de esos silos.',
      l.nombre, (select string_agg(codigo, ', ' order by codigo) from public.silos where id = any (l.silos_aditivos));
  end if;

  -- Aditivo pesado en planta: su peso real se registra aunque pase el saldo del sistema.
  if v_clase = 'aditivo' and v_lote is null then
    select coalesce(sum(saldo_kg), 0) into v_disponible
      from public.lotes_producidos
     where silo_id = v_silo and clase = 'aditivo' and estado = 'liberado' and saldo_kg > 0;
    if v_kg > v_disponible then
      select codigo into v_codigo from public.silos where id = v_silo;
      if v_disponible <= 0 then
        raise exception 'El silo % no tiene aditivo en el sistema: registre primero la recepción del aditivo y después su peso real.', coalesce(v_codigo, '');
      end if;
      v_r := public.registrar_evento_turno_base(p_turno, jsonb_set(p_evento, '{kg}', to_jsonb(v_disponible)));
      if v_r ->> 'estado' = 'ok' then
        v_falta := v_kg - v_disponible;
        v_aviso := format('El peso real (%s kg) pasa el saldo del sistema en %s (%s kg): faltan %s kg por registrar en la recepción del aditivo.',
          replace(trim_scale(v_kg)::text, '.', ','), v_codigo, replace(trim_scale(v_disponible)::text, '.', ','), replace(trim_scale(v_falta)::text, '.', ','));
        update public.eventos_turno
           set kg = v_kg, nota = left(concat_ws(' · ', nota, v_aviso), 500)
         where id = (v_r ->> 'evento_id')::uuid;
        -- Línea estimada con el turno cerrado: el asiento se recalcula con el peso real.
        if l.registro_produccion = 'estimado' and t.estado <> 'abierto' then
          perform public.asentar_estimado_turno(t.id);
        end if;
        v_r := v_r || jsonb_build_object('aviso', v_aviso, 'faltante_kg', v_falta);
      end if;
      return v_r;
    end if;
  end if;

  return public.registrar_evento_turno_base(p_turno, p_evento);
end $function$;

-- La soya estimada sale de la misma producción: su balance no es una medición independiente y no enciende una alerta.
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  p record;
  v jsonb := '[]';
  v_tol_min numeric := coalesce(public.control_valor('horometro_dentro_turno', 30), 30);
  v_margen numeric := public.control_valor('aprobar_balance_fuera', 2);
  v_horo text;
  o jsonb;
  v_factores text;
  v_entra numeric; v_sale numeric; v_dif numeric; v_tol numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.cerrado_en is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  select * into p from public.periodo_turno_real(t);

  -- Horómetro mayor que la duración (datos imposibles).
  select string_agg(q.nombre || ' ' || public.num_es(h.cierre - h.apertura, 'FM999G990.09') || ' h', ', ' order by q.nombre)
    into v_horo
    from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
   where h.turno_id = t.id and (h.cierre - h.apertura) * 60 > p.minutos + v_tol_min;
  if v_horo is not null then
    v := v || jsonb_build_object('clave', 'aprobar_horometro_imposible', 'nivel', 'rojo',
      'bloquea', public.control_activo('aprobar_horometro_imposible'),
      'texto', 'Horómetro mayor que el turno: ' || v_horo || ' en un turno de ' || public.num_es(round(p.minutos / 60, 2), 'FM990.09')
               || ' h (' || round(p.minutos) || ' min, de ' || to_char(p.inicio at time zone 'America/La_Paz', 'HH24:MI')
               || ' a ' || to_char(p.fin at time zone 'America/La_Paz', 'HH24:MI') || ')');
  end if;

  -- OEE con un factor sobre 100 %.
  o := public.oee_turnos_todos(array[t.id]);
  if o is not null then
    select string_agg(x.nombre || ' ' || public.num_es(x.v, 'FM999G990.0') || ' %', ', ') into v_factores
      from (values ('disponibilidad', (o ->> 'disponibilidad_pct')::numeric), ('desempeño', (o ->> 'desempeno_pct')::numeric),
                   ('calidad', (o ->> 'calidad_pct')::numeric)) x(nombre, v)
     where x.v > 100;
    if v_factores is not null then
      v := v || jsonb_build_object('clave', 'aprobar_oee_imposible', 'nivel', 'rojo',
        'bloquea', public.control_activo('aprobar_oee_imposible'),
        'texto', 'OEE imposible: ' || v_factores || ' (no puede pasar de 100 %; revise horómetro, paradas y capacidad)');
    end if;
  end if;

  -- Balance del turno en rojo (las líneas con cierre del día cuadran con el día).
  if not public.linea_cierre_dia(t.linea_id, t.fecha) and not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
           coalesce(sum(kg) filter (where (tipo = 'envasado' and ln.registro_produccion is distinct from 'estimado')
                                       or (tipo = 'llenado' and ln.registro_produccion = 'estimado')
                                       or tipo = 'transferencia'
                                       or (tipo = 'merma' and coalesce(destino, '') <> 'reproceso')), 0)
      into v_entra, v_sale
      from public.eventos_turno where turno_id = t.id and anulado_en is null;
    v_tol := coalesce(ln.tolerancia_turno_pct, public.config_numero('turnos_tolerancia_pct', 3));
    if v_entra > 0 then
      v_dif := round((v_entra - v_sale) / v_entra * 100, 2);
      if abs(v_dif) > v_tol + v_margen then
        v := v || jsonb_build_object('clave', 'aprobar_balance_fuera', 'nivel', 'rojo',
          'bloquea', public.control_activo('aprobar_balance_fuera'),
          'texto', 'Balance en rojo: diferencia ' || case when v_dif > 0 then '+' else '' end || public.num_es(v_dif, 'FM999G990.0')
                   || ' % (tolerancia ±' || public.num_es(v_tol, 'FM990.09') || ' %, rojo desde ±' || public.num_es(v_tol + v_margen, 'FM990.09') || ' %)');
      end if;
    end if;
  end if;
  return v;
end $function$;

-- Cierre: con la línea activada se pide lo de la fórmula del turno (o la constancia de que no se usó), no todo silo de aditivos.
create or replace function public.faltantes_cierre_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  -- Fase 0: solo quien lee planta (o una función de la base, como cerrar_turno) ve lo que falta.
  if t.id is null or not (public.lee_planta() or public.es_llamada_interna()) or not public.cierre_con_datos_reales(t.linea_id) then
    return jsonb_build_object('aplica', false, 'horas', '[]'::jsonb, 'aditivos', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre) order by q.nombre), '[]')
    into v_horas
    from public.equipos_planta q
   where q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id)
     -- Aprobación excepcional: horas históricas inexistentes, autorizadas por Gerencia para ese turno.
     and not public.turno_sin_horas_historicas(t.id);
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo,
           'producto', coalesce(p.nombre, (select string_agg(distinct pr.nombre, ', ') from public.lotes_producidos lp
                                             join public.productos pr on pr.id = lp.producto_id
                                            where lp.silo_id = s.id and lp.clase = 'aditivo'), s.nombre, s.codigo))
         order by s.codigo), '[]')
    into v_adit
    from public.lineas_planta l
    cross join lateral unnest(l.silos_aditivos) as x(silo_id)
    join public.silos s on s.id = x.silo_id and s.activo
    left join public.productos p on p.id = s.producto_id
   where l.id = t.linea_id
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'aditivo' and e.silo_id = s.id
                        and e.anulado_en is null and not coalesce(e.asiento_estimado, false) and e.kg > 0);
  if public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    select coalesce(jsonb_agg(jsonb_build_object('silo_id', null, 'codigo', 'fórmula', 'producto', q.nombre, 'producto_id', q.id) order by q.nombre), '[]') into v_adit
      from (select distinct p.id, p.nombre
              from public.turno_formulas tf join public.formulacion_ingredientes fi on fi.version_id = tf.version_id and not fi.estimado
              join public.productos p on p.id = fi.producto_id
             where tf.turno_id = t.id
               and not exists (select 1 from public.turno_ingrediente_sin_uso u where u.turno_id = t.id and u.producto_id = p.id)
               and not exists (select 1 from public.incorporaciones_ingrediente i join public.eventos_turno e on e.id = i.evento_id
                                where i.turno_id = t.id and i.producto_id = p.id and e.anulado_en is null)
            union all
            select null, 'Fórmula del turno' where not exists (select 1 from public.turno_formulas where turno_id = t.id)) q;
  end if;
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'aditivos', v_adit);
end $function$;

-- ───────────── Registro en el turno ─────────────
create function public.turno_ingredientes_abierto(p_turno uuid) returns public.turnos_planta
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran en el turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then
    raise exception 'Este turno usa el cálculo anterior: la línea no tenía activado el registro de ingredientes al abrirlo.';
  end if;
  if public.turno_rechaza_eventos(t) is not null then raise exception '%', public.turno_rechaza_eventos(t); end if;
  return t;
end $$;

-- Una incorporación = un consumo del turno (el único movimiento de existencias) + cómo se midió.
create function public.incorporar_ingrediente(p_turno uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  li public.lineas_planta;
  pr public.productos;
  pi public.presentaciones_ingrediente;
  bb public.big_bags_subproducto;
  v_uid uuid; v_prod uuid; v_silo uuid; v_lote uuid; v_pres uuid; v_bb uuid; v_corrige uuid;
  v_tipo text; v_kgu numeric; v_uni numeric; v_kg numeric; v_metodo text; v_resp text; v_nota text;
  v_hora timestamptz; v_clase text; v_r jsonb; v_avisos jsonb := '[]'; v_ev uuid; v_min numeric;
begin
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_prod := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_datos ->> 'lote_id', '')::uuid;
    v_pres := nullif(p_datos ->> 'presentacion_id', '')::uuid;
    v_bb := nullif(p_datos ->> 'big_bag_id', '')::uuid;
    v_corrige := nullif(p_datos ->> 'corrige_evento_id', '')::uuid;
    v_uni := round(nullif(replace(p_datos ->> 'unidades', ',', '.'), '')::numeric, 2);
    v_kg := round(nullif(replace(p_datos ->> 'kg', ',', '.'), '')::numeric, 1);
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  v_metodo := coalesce(nullif(p_datos ->> 'metodo', ''), case when v_pres is null then 'pesado' else 'peso_conocido' end);
  v_resp := nullif(btrim(coalesce(p_datos ->> 'responsable', '')), '');
  v_nota := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  if v_uid is null then raise exception 'Falta el identificador del registro.'; end if;
  -- Reenvío de la tableta (mismo identificador): no se descuenta otra vez.
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_ev from public.eventos_turno where uid = v_uid;
  if v_ev is not null then return jsonb_build_object('estado', 'repetido', 'evento_id', v_ev); end if;

  t := public.turno_ingredientes_abierto(p_turno);
  select * into li from public.lineas_planta where id = t.linea_id;
  select * into pr from public.productos where id = v_prod;
  if pr.id is null then raise exception 'Elija el ingrediente.'; end if;
  if pr.id = li.materia_prima_id or pr.tipo_material = 'materia_prima' then
    raise exception 'La soya industrial no se pesa: su consumo se estima con la producción y el rendimiento.';
  end if;
  v_clase := case pr.tipo_material when 'aditivo' then 'aditivo' when 'subproducto' then 'subproducto' end;
  if v_clase is null then raise exception '% no es un ingrediente de la mezcla.', pr.nombre; end if;
  if v_metodo not in ('pesado', 'peso_conocido', 'estimado') then raise exception 'Elija cómo se midió la cantidad.'; end if;
  if v_resp is null or length(v_resp) < 3 then raise exception 'Escriba quién incorporó el ingrediente.'; end if;

  if v_bb is not null then
    select * into bb from public.big_bags_subproducto where id = v_bb for update;
    if bb.id is null or bb.anulado_en is not null then raise exception 'Ese big bag no existe o está anulado.'; end if;
    if (select producto_id from public.lotes_producidos where id = bb.lote_id) <> pr.id then raise exception 'El big bag % no guarda %.', bb.codigo, pr.nombre; end if;
    if bb.aptitud = 'no_apto' then raise exception 'El big bag % fue evaluado como no apto: no se incorpora.', bb.codigo; end if;
    if bb.aptitud = 'pendiente' then
      if public.control_activo('his_ext_aptitud') then raise exception 'El big bag % no tiene evaluación de aptitud: pídala a Calidad antes de incorporarlo.', bb.codigo; end if;
      v_avisos := v_avisos || to_jsonb(format('El big bag %s no tiene evaluación de aptitud.', bb.codigo));
    end if;
    v_lote := bb.lote_id;
    v_tipo := 'big_bag'; v_kgu := bb.kg_neto;
    if v_kg is null then v_kg := public.big_bag_saldo(bb.id); end if;
    if v_kg > public.big_bag_saldo(bb.id) then
      raise exception 'Al big bag % le quedan % kg: no alcanza para % kg.', bb.codigo, replace(trim_scale(public.big_bag_saldo(bb.id))::text, '.', ','), replace(trim_scale(v_kg)::text, '.', ',');
    end if;
    v_uni := greatest(round(v_kg / bb.kg_neto, 2), 0.01);
  elsif v_pres is not null then
    select * into pi from public.presentaciones_ingrediente where id = v_pres and activo;
    if pi.id is null or pi.producto_id <> pr.id then raise exception 'Esa presentación no es de %.', pr.nombre; end if;
    if v_uni is null or v_uni <= 0 or v_uni > 500 then raise exception 'Escriba cuántas unidades incorporó.'; end if;
    v_tipo := pi.tipo; v_kgu := pi.kg_unidad;
    v_kg := round(v_uni * pi.kg_unidad, 1);
  else
    v_tipo := 'kg';
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kilogramos incorporados.'; end if;
  end if;
  if v_kg <= 0 or v_kg > 20000 then raise exception 'Revise la cantidad: % kg.', v_kg; end if;

  -- Ubicación: la del lote elegido o la única donde la línea guarda ese ingrediente.
  if v_lote is not null then
    select silo_id into v_silo from public.lotes_producidos where id = v_lote and producto_id = pr.id;
    if v_silo is null then raise exception 'Ese lote no es de % o no está en una ubicación.', pr.nombre; end if;
  elsif v_silo is null then
    select silo_id into v_silo from public.lotes_producidos
     where producto_id = pr.id and saldo_kg > 0 and estado = 'liberado' and silo_id is not null and clase = v_clase
     order by fecha_produccion, creado_en limit 1;
    if v_silo is null then raise exception 'No hay existencia liberada de %.', pr.nombre; end if;
  end if;
  -- El silo puede guardar otro ingrediente de la misma clase: se fija el lote más antiguo de ESTE ingrediente.
  if v_lote is null and exists (select 1 from public.lotes_producidos where silo_id = v_silo and clase = v_clase and saldo_kg > 0 and producto_id <> pr.id) then
    select id into v_lote from public.lotes_producidos where silo_id = v_silo and producto_id = pr.id and estado = 'liberado' and saldo_kg > 0
     order by fecha_produccion, creado_en limit 1;
    if v_lote is null then raise exception 'No hay existencia liberada de % en esa ubicación.', pr.nombre; end if;
  end if;

  v_hora := coalesce(public.hora_en_turno(t, coalesce(nullif(p_datos ->> 'hora', ''), to_char(least(now(), coalesce(t.cerrado_en, now())) at time zone 'America/La_Paz', 'HH24:MI'))), now());
  if v_hora < t.abierto_en - interval '1 hour' then raise exception 'La hora es anterior a la apertura del turno.'; end if;
  v_min := public.control_valor('eventos_hora_real', 120);
  if public.control_activo('eventos_hora_real') and now() - v_hora > make_interval(mins => v_min::integer) and coalesce(length(v_nota), 0) < 5 then
    raise exception 'Este registro es tardío (más de % min después de la hora real): escriba en la nota por qué se carga tarde.', v_min::integer;
  end if;

  -- Dos toques seguidos con la misma cantidad: se pide confirmar, no se descuenta dos veces por error.
  if v_corrige is null and not coalesce((p_datos ->> 'confirmar')::boolean, false) and exists (
    select 1 from public.incorporaciones_ingrediente i join public.eventos_turno e on e.id = i.evento_id
     where i.turno_id = t.id and i.producto_id = pr.id and e.anulado_en is null and e.kg = v_kg
       and abs(extract(epoch from e.ocurrido_en - v_hora)) <= 180) then
    return jsonb_build_object('estado', 'posible_duplicado', 'mensaje',
      format('Ya hay %s kg de %s registrados hace menos de 3 minutos. Confirme si es otra incorporación.', replace(trim_scale(v_kg)::text, '.', ','), pr.nombre));
  end if;

  v_r := public.registrar_evento_turno(t.id, jsonb_strip_nulls(jsonb_build_object('uid', v_uid, 'tipo', 'consumo', 'kg', v_kg, 'silo_id', v_silo,
                                       'lote_id', v_lote, 'clase', v_clase, 'nota', v_nota)));
  if v_r ->> 'estado' <> 'ok' then return v_r; end if;
  v_ev := (v_r ->> 'evento_id')::uuid;
  update public.eventos_turno set ocurrido_en = v_hora where id = v_ev;
  insert into public.incorporaciones_ingrediente (evento_id, turno_id, producto_id, presentacion_id, presentacion, kg_unidad, unidades, metodo, responsable, big_bag_id, corrige_evento_id)
  values (v_ev, t.id, pr.id, v_pres, v_tipo, v_kgu, v_uni, v_metodo, v_resp, v_bb, v_corrige);
  delete from public.turno_ingrediente_sin_uso where turno_id = t.id and producto_id = pr.id;
  if v_r ? 'aviso' then v_avisos := v_avisos || (v_r -> 'aviso'); end if;
  return jsonb_build_object('estado', 'ok', 'evento_id', v_ev, 'kg', v_kg, 'ingrediente', pr.nombre,
    'acumulado_kg', (select sum(e.kg) from public.incorporaciones_ingrediente i join public.eventos_turno e on e.id = i.evento_id
                      where i.turno_id = t.id and i.producto_id = pr.id and e.anulado_en is null),
    'avisos', v_avisos);
end $$;

-- Corregir = anular el registro equivocado (con motivo y firma si el control la pide) y registrar el correcto, enlazados.
create function public.corregir_incorporacion(p_evento uuid, p_datos jsonb, p_motivo text, p_jefe uuid default null, p_pin text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare i public.incorporaciones_ingrediente; v_r jsonb; v_previo uuid; v_d jsonb; v_det jsonb;
begin
  select id into v_previo from public.eventos_turno where uid = nullif(p_datos ->> 'uid', '')::uuid;
  if v_previo is not null then return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo); end if;
  select * into i from public.incorporaciones_ingrediente where evento_id = p_evento;
  if i.evento_id is null then raise exception 'Ese registro no es una incorporación de ingrediente.'; end if;
  perform public.turno_ingredientes_abierto(i.turno_id);
  v_r := public.anular_evento_turno(p_evento, p_motivo, p_jefe, p_pin);
  if v_r ->> 'estado' <> 'ok' then return v_r; end if;
  if p_datos is null or p_datos = '{}'::jsonb then return jsonb_build_object('estado', 'ok', 'anulado', true); end if;
  v_d := jsonb_strip_nulls(p_datos);
  -- Se corrige la cantidad: sigue siendo la misma bolsa, el mismo lote y la misma presentación, salvo que se diga otra cosa.
  if coalesce((v_d ->> 'producto_id')::uuid, i.producto_id) = i.producto_id and not v_d ? 'big_bag_id' and not v_d ? 'lote_id' then
    select detalle into v_det from public.eventos_turno where id = p_evento;
    v_d := v_d || jsonb_strip_nulls(jsonb_build_object('big_bag_id', i.big_bag_id, 'lote_id', case when jsonb_array_length(coalesce(v_det, '[]')) = 1 then v_det -> 0 ->> 'lote_id' end));
    if v_d ? 'unidades' and not v_d ? 'kg' and i.big_bag_id is null then v_d := jsonb_strip_nulls(jsonb_build_object('presentacion_id', i.presentacion_id)) || v_d; end if;
  end if;
  return public.incorporar_ingrediente(i.turno_id, jsonb_build_object('producto_id', i.producto_id, 'responsable', i.responsable)
           || v_d || jsonb_build_object('corrige_evento_id', p_evento, 'nota', coalesce(nullif(p_datos ->> 'nota', ''), 'Corrige un registro: ' || left(btrim(p_motivo), 200))));
end $$;

create function public.ingrediente_sin_uso(p_turno uuid, p_producto uuid, p_motivo text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta;
begin
  t := public.turno_ingredientes_abierto(p_turno);
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba por qué no se usó el ingrediente.'; end if;
  if exists (select 1 from public.incorporaciones_ingrediente i join public.eventos_turno e on e.id = i.evento_id
              where i.turno_id = t.id and i.producto_id = p_producto and e.anulado_en is null) then
    raise exception 'El turno ya tiene incorporaciones de ese ingrediente.';
  end if;
  insert into public.turno_ingrediente_sin_uso (turno_id, producto_id, motivo) values (t.id, p_producto, btrim(p_motivo))
  on conflict (turno_id, producto_id) do update set motivo = excluded.motivo, registrado_por = auth.uid(), registrado_en = now();
end $$;

-- Fórmula del turno: elegirla al iniciar o cambiarla con hora. La anterior queda con su hora de fin.
create function public.turno_fijar_formula(p_turno uuid, p_version uuid, p_hora text, p_motivo text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; v public.formulacion_versiones; f public.formulaciones; a public.turno_formulas; v_hora timestamptz; d jsonb;
begin
  t := public.turno_ingredientes_abierto(p_turno);
  select * into v from public.formulacion_versiones where id = p_version;
  select * into f from public.formulaciones where id = v.formulacion_id;
  if v.id is null or f.linea_id <> t.linea_id then raise exception 'Esa fórmula no es de la línea.'; end if;
  if v.estado <> 'aprobada' or not f.activo then raise exception 'La fórmula % v% no está aprobada: no se usa en un turno.', f.codigo, v.version; end if;
  if v.vigente_desde > t.fecha then raise exception 'La fórmula % v% rige desde el %.', f.codigo, v.version, to_char(v.vigente_desde, 'DD/MM/YYYY'); end if;
  d := public.duracion_turno_interna(t.id);
  select * into a from public.turno_formulas where turno_id = t.id and hasta is null for update;
  if a.id is null then
    insert into public.turno_formulas (turno_id, version_id, desde, motivo)
    values (t.id, v.id, (d ->> 'desde')::timestamptz, nullif(btrim(coalesce(p_motivo, '')), ''));
  else
    if a.version_id = v.id then raise exception 'Esa fórmula ya es la vigente en el turno.'; end if;
    if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba por qué cambia la fórmula.'; end if;
    v_hora := public.hora_en_turno(t, p_hora);
    if v_hora <= a.desde then raise exception 'El cambio debe ser posterior a las % (inicio de la fórmula vigente).', to_char(a.desde at time zone 'America/La_Paz', 'HH24:MI'); end if;
    update public.turno_formulas set hasta = v_hora where id = a.id;
    insert into public.turno_formulas (turno_id, version_id, desde, motivo) values (t.id, v.id, v_hora, btrim(p_motivo));
  end if;
  return jsonb_build_object('estado', 'ok', 'formula', f.codigo || ' v' || v.version);
end $$;

create function public.turno_fijar_silo_soya(p_turno uuid, p_silo uuid, p_hora text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; li public.lineas_planta; a public.turno_silos_soya; v_hora timestamptz; v_ini timestamptz;
begin
  t := public.turno_ingredientes_abierto(p_turno);
  select * into li from public.lineas_planta where id = t.linea_id;
  if p_silo is null or not (p_silo = any (li.silos_materia_prima)) then
    raise exception 'La soya de la línea sale de: %.', (select string_agg(codigo, ', ' order by codigo) from public.silos where id = any (li.silos_materia_prima));
  end if;
  v_ini := (public.duracion_turno_interna(t.id) ->> 'desde')::timestamptz;
  select * into a from public.turno_silos_soya where turno_id = t.id and hasta is null for update;
  if a.id is null then
    insert into public.turno_silos_soya (turno_id, silo_id, desde) values (t.id, li.silo_materia_prima_id, v_ini) returning * into a;
  end if;
  if a.silo_id = p_silo then return jsonb_build_object('estado', 'ok', 'cambio', false); end if;
  v_hora := public.hora_en_turno(t, p_hora);
  if v_hora < v_ini then raise exception 'La hora es anterior al inicio del turno.'; end if;
  if v_hora <= a.desde then
    -- Se corrige el silo desde el mismo inicio (se eligió otro al empezar).
    if a.desde > v_ini then raise exception 'El cambio debe ser posterior a las %.', to_char(a.desde at time zone 'America/La_Paz', 'HH24:MI'); end if;
    update public.turno_silos_soya set silo_id = p_silo, registrado_por = auth.uid(), registrado_en = now() where id = a.id;
  else
    update public.turno_silos_soya set hasta = v_hora where id = a.id;
    insert into public.turno_silos_soya (turno_id, silo_id, desde) values (t.id, p_silo, v_hora);
  end if;
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'cambio', true);
end $$;

-- Cambio del silo donde entra la harina con el turno en marcha.
create function public.turno_fijar_silo_destino(p_turno uuid, p_silo uuid, p_hora text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare t public.turnos_planta; li public.lineas_planta; a public.turno_silos_destino; v_hora timestamptz; v_ini timestamptz;
begin
  t := public.turno_ingredientes_abierto(p_turno);
  select * into li from public.lineas_planta where id = t.linea_id for update;
  if not exists (select 1 from public.silos where id = p_silo and linea_id = li.id and activo) then raise exception 'Elija un silo de producto activo de esta línea.'; end if;
  v_ini := (public.duracion_turno_interna(t.id) ->> 'desde')::timestamptz;
  select * into a from public.turno_silos_destino where turno_id = t.id and hasta is null for update;
  if a.id is null and li.silo_llenado_id is not null then
    insert into public.turno_silos_destino (turno_id, silo_id, desde) values (t.id, li.silo_llenado_id, v_ini) returning * into a;
  end if;
  v_hora := public.hora_en_turno(t, p_hora);
  if v_hora < v_ini then raise exception 'La hora es anterior al inicio del turno.'; end if;
  if a.id is null then
    insert into public.turno_silos_destino (turno_id, silo_id, desde) values (t.id, p_silo, v_ini);
  elsif a.silo_id = p_silo then
    return jsonb_build_object('estado', 'ok', 'cambio', false);
  elsif v_hora <= a.desde then
    if a.desde > v_ini then raise exception 'El cambio debe ser posterior a las %.', to_char(a.desde at time zone 'America/La_Paz', 'HH24:MI'); end if;
    update public.turno_silos_destino set silo_id = p_silo, registrado_por = auth.uid(), registrado_en = now() where id = a.id;
  else
    update public.turno_silos_destino set hasta = v_hora where id = a.id;
    insert into public.turno_silos_destino (turno_id, silo_id, desde) values (t.id, p_silo, v_hora);
  end if;
  if t.estado = 'abierto' then update public.lineas_planta set silo_llenado_id = p_silo where id = li.id;
  else perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'cambio', true);
end $$;

-- Lo que incorporó el turno, por período de fórmula. La producción de cada período es ESTIMADA por el tiempo.
create function public.turno_periodos_formula(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta; e jsonb; v_total numeric; v_mezcla numeric; v_ini timestamptz; v_fin timestamptz; v_r jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  e := public.calcular_estimado_turno(t.id);
  v_total := coalesce((e ->> 'total_kg')::numeric, 0);
  v_mezcla := coalesce((e -> 'ingredientes' ->> 'mezcla_kg')::numeric, 0);
  v_ini := (public.duracion_turno_interna(t.id) ->> 'desde')::timestamptz;
  v_fin := (public.duracion_turno_interna(t.id) ->> 'hasta')::timestamptz;
  with p as (
    select tf.*, row_number() over (order by tf.desde) as n, lead(tf.id) over (order by tf.desde) as sig,
           greatest(extract(epoch from least(coalesce(tf.hasta, v_fin), v_fin) - greatest(tf.desde, v_ini)), 0)
           - coalesce((select sum(greatest(extract(epoch from least(coalesce(s.parada_fin, v_fin), coalesce(tf.hasta, v_fin)) - greatest(s.parada_inicio, tf.desde)), 0))
                         from public.eventos_turno s where s.turno_id = t.id and s.tipo = 'parada' and s.equipo_id is null and s.anulado_en is null and s.parada_inicio is not null), 0) as seg
      from public.turno_formulas tf where tf.turno_id = t.id),
  q as (select p.*, case when sum(greatest(seg, 0)) over () > 0 then greatest(seg, 0)::numeric / sum(greatest(seg, 0)) over () else 0 end as parte from p),
  inc as (
    -- Registrado antes del primer período cuenta en el primero; cada incorporación cae en un solo período.
    select e2.id, i.producto_id, e2.kg, (select q.id from q where q.desde <= e2.ocurrido_en or q.n = 1 order by q.desde desc limit 1) as periodo
      from public.incorporaciones_ingrediente i join public.eventos_turno e2 on e2.id = i.evento_id
     where i.turno_id = t.id and e2.anulado_en is null)
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', q.id, 'version_id', q.version_id, 'codigo', f.codigo, 'nombre', f.nombre, 'version', v.version, 'desde', q.desde, 'hasta', q.hasta, 'motivo', q.motivo,
      'registrado_por', (select nombre from public.usuarios where id = q.registrado_por),
      'produccion_estimada_kg', round(v_total * q.parte, 1), 'mezcla_estimada_kg', round(v_mezcla * q.parte, 1),
      'incorporado_kg', coalesce((select sum(kg) from inc where inc.periodo = q.id), 0),
      'soya_estimada_kg', round(greatest(0, v_mezcla * q.parte - coalesce((select sum(kg) from inc where inc.periodo = q.id), 0)), 1),
      'ingredientes', (select jsonb_agg(jsonb_build_object('producto_id', fi.producto_id, 'nombre', pr.nombre, 'pct', fi.pct, 'estimado', fi.estimado,
                                'kg', x.kg, 'pct_ejecutado', case when v_mezcla * q.parte > 0 then round(x.kg / (v_mezcla * q.parte) * 100, 1) end,
                                'fuera', v_mezcla * q.parte > 0 and abs(x.kg / (v_mezcla * q.parte) * 100 - fi.pct) > v.tolerancia_pts) order by fi.estimado desc, fi.pct desc)
                         from public.formulacion_ingredientes fi join public.productos pr on pr.id = fi.producto_id
                         cross join lateral (select case when fi.estimado then greatest(0, v_mezcla * q.parte - coalesce((select sum(kg) from inc where inc.periodo = q.id), 0))
                                                         else coalesce((select sum(kg) from inc where inc.periodo = q.id and inc.producto_id = fi.producto_id), 0) end as kg) x
                        where fi.version_id = q.version_id),
      'fuera_de_formula', (select coalesce(jsonb_agg(jsonb_build_object('nombre', pr.nombre, 'kg', z.kg)), '[]')
                             from (select producto_id, sum(kg) kg from inc where inc.periodo = q.id group by 1) z join public.productos pr on pr.id = z.producto_id
                            where not exists (select 1 from public.formulacion_ingredientes fi where fi.version_id = q.version_id and fi.producto_id = z.producto_id)))
      order by q.desde), '[]') into v_r
    from q join public.formulacion_versiones v on v.id = q.version_id join public.formulaciones f on f.id = v.formulacion_id;
  return v_r;
end $$;

-- Todo lo que la tableta necesita para operar el turno.
create function public.turno_ingredientes_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta; li public.lineas_planta; e jsonb; v_per jsonb; v_act jsonb; v_mezcla numeric; v_inc numeric; v_avisos jsonb := '[]'; r record;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  if not public.linea_usa_ingredientes(li.id, t.abierto_en) then return jsonb_build_object('activo', false); end if;
  e := public.calcular_estimado_turno(t.id);
  v_per := public.turno_periodos_formula(t.id);
  v_act := v_per -> -1;
  v_mezcla := coalesce((e -> 'ingredientes' ->> 'mezcla_kg')::numeric, 0);
  select coalesce(sum(x.kg), 0) into v_inc from public.incorporaciones_ingrediente i join public.eventos_turno x on x.id = i.evento_id where i.turno_id = t.id and x.anulado_en is null;
  if v_act is null then v_avisos := v_avisos || '"Elija la fórmula del turno."'::jsonb; end if;
  if coalesce((e -> 'ingredientes' ->> 'exceso_kg')::numeric, 0) > 0 then
    v_avisos := v_avisos || to_jsonb(format('Los ingredientes registrados pasan la mezcla estimada en %s kg: revise las cantidades o las horas de las extrusoras.', replace(e -> 'ingredientes' ->> 'exceso_kg', '.', ',')));
  end if;
  if t.estado = 'abierto' then
    -- Una sola línea, con la hora: lo incorporado antes de cambiar de fórmula cuenta en la anterior. La soya no se nombra: es lo que resta.
    select string_agg(format('%s va en %s %% y pide %s %%', x ->> 'nombre', replace(x ->> 'pct_ejecutado', '.', ','), replace(trim_scale((x ->> 'pct')::numeric)::text, '.', ',')), '; ') as txt into r
      from jsonb_array_elements(coalesce(v_act -> 'ingredientes', '[]')) x where (x ->> 'fuera')::boolean and not (x ->> 'estimado')::boolean;
    if r.txt is not null then
      v_avisos := v_avisos || to_jsonb(format('Con la fórmula %s, desde las %s: %s.', v_act ->> 'codigo', to_char((v_act ->> 'desde')::timestamptz at time zone 'America/La_Paz', 'HH24:MI'), r.txt));
    end if;
  end if;
  return jsonb_build_object(
    'activo', true, 'estado', t.estado, 'admite', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'rendimiento', e -> 'ingredientes', 'produccion_kg', e -> 'total_kg', 'produccion_estimada', true,
    'extrusoras', e -> 'extrusoras', 'mezcla_kg', v_mezcla, 'incorporado_kg', v_inc,
    'soya', jsonb_build_object('producto_id', li.materia_prima_id, 'nombre', (select nombre from public.productos where id = li.materia_prima_id),
      'kg', e -> 'soya_kg', 'pct', case when v_mezcla > 0 then round((e ->> 'soya_kg')::numeric / v_mezcla * 100, 1) end, 'estimado', true,
      'origenes', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'parte_pct', round(o.parte * 100, 1), 'desde', o.desde) order by o.desde), '[]')
                     from public.turno_origenes_soya(t.id) o join public.silos s on s.id = o.silo_id),
      'opciones', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'saldo_kg', public.saldo_silo(s.id),
                             'actual', s.id = coalesce((select a.silo_id from public.turno_silos_soya a where a.turno_id = t.id and a.hasta is null), li.silo_materia_prima_id)) order by s.codigo), '[]')
                     from public.silos s where s.id = any (li.silos_materia_prima) and s.activo)),
    'destino', jsonb_build_object('actual', (select codigo from public.silos where id = li.silo_llenado_id),
      'tramos', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'desde', o.desde, 'hasta', o.hasta) order by o.desde), '[]') from public.turno_silos_destino o join public.silos s on s.id = o.silo_id where o.turno_id = t.id),
      'opciones', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'saldo_kg', public.saldo_silo(s.id), 'capacidad_kg', s.capacidad_kg, 'actual', s.id = li.silo_llenado_id) order by s.codigo), '[]')
                     from public.silos s where s.linea_id = li.id and s.activo),
      -- Lo que ya había en el silo se mezcla con lo nuevo: queda dicho al trazar.
      'residual', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'lote', l.codigo, 'kg', l.saldo_kg)), '[]')
                     from public.lotes_producidos l join public.silos s on s.id = l.silo_id
                    where s.id = li.silo_llenado_id and l.saldo_kg > 0 and l.fecha_produccion < t.fecha)),
    'formula', v_act, 'periodos', v_per,
    'formulas', (select coalesce(jsonb_agg(jsonb_build_object('version_id', v.id, 'codigo', f.codigo, 'nombre', f.nombre, 'version', v.version) order by f.codigo, v.version desc), '[]')
                   from public.formulaciones f join public.formulacion_versiones v on v.formulacion_id = f.id
                  where f.linea_id = li.id and f.activo and v.estado = 'aprobada' and v.vigente_desde <= t.fecha),
    'ingredientes', (select coalesce(jsonb_agg(jsonb_build_object(
        'producto_id', p.id, 'nombre', p.nombre, 'clase', p.tipo_material,
        'pct', fi.pct, 'en_formula', fi.producto_id is not null,
        'kg', k.kg, 'registros', k.n, 'pct_ejecutado', case when v_mezcla > 0 then round(k.kg / v_mezcla * 100, 1) end,
        'sin_uso', (select u.motivo from public.turno_ingrediente_sin_uso u where u.turno_id = t.id and u.producto_id = p.id),
        'disponible_kg', coalesce((select sum(l.saldo_kg) from public.lotes_producidos l where l.producto_id = p.id and l.estado = 'liberado' and l.silo_id is not null and l.saldo_kg > 0), 0),
        'bloqueado_kg', coalesce((select sum(l.saldo_kg) from public.lotes_producidos l where l.producto_id = p.id and l.estado <> 'liberado' and l.silo_id is not null and l.saldo_kg > 0), 0),
        'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'silo', s.codigo, 'silo_id', s.id, 'saldo_kg', l.saldo_kg) order by l.fecha_produccion, l.creado_en), '[]')
                    from public.lotes_producidos l join public.silos s on s.id = l.silo_id where l.producto_id = p.id and l.estado = 'liberado' and l.saldo_kg > 0),
        'presentaciones', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'tipo', q.tipo, 'nombre', q.nombre, 'kg_unidad', q.kg_unidad, 'rapidas', to_jsonb(q.rapidas)) order by q.tipo, q.kg_unidad), '[]')
                             from public.presentaciones_ingrediente q where q.producto_id = p.id and q.activo),
        'big_bags', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'codigo', b.codigo, 'contenido', b.contenido, 'saldo_kg', public.big_bag_saldo(b.id), 'aptitud', b.aptitud, 'lote', l.codigo) order by b.generado_en, b.codigo), '[]')
                       from public.big_bags_subproducto b join public.lotes_producidos l on l.id = b.lote_id
                      where l.producto_id = p.id and b.anulado_en is null and public.big_bag_saldo(b.id) > 0))
        order by (fi.pct is null), fi.pct desc, p.nombre), '[]')
      from public.productos p
      left join public.formulacion_ingredientes fi on fi.producto_id = p.id and fi.version_id = (v_act ->> 'version_id')::uuid
      cross join lateral (select coalesce(sum(x.kg), 0) kg, count(*) n from public.incorporaciones_ingrediente i join public.eventos_turno x on x.id = i.evento_id
                           where i.turno_id = t.id and i.producto_id = p.id and x.anulado_en is null) k
     where p.tipo_material in ('aditivo', 'subproducto') and not coalesce(fi.estimado, false)
       and (fi.producto_id is not null or k.n > 0
            or exists (select 1 from public.lotes_producidos l where l.producto_id = p.id and l.saldo_kg > 0
                         and (l.silo_id = any (li.silos_aditivos) or l.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo))))),
    'registros', (select coalesce(jsonb_agg(jsonb_build_object('evento_id', x.id, 'hora', x.ocurrido_en, 'registrado_en', x.registrado_en, 'ingrediente', p.nombre, 'producto_id', p.id, 'kg', x.kg,
                      'presentacion', i.presentacion, 'kg_unidad', i.kg_unidad, 'unidades', i.unidades, 'metodo', i.metodo, 'responsable', i.responsable,
                      'ubicacion', s.codigo, 'lotes', (select string_agg(d ->> 'codigo', ', ') from jsonb_array_elements(x.detalle) d),
                      'big_bag', (select codigo from public.big_bags_subproducto where id = i.big_bag_id), 'nota', x.nota,
                      'anulado_en', x.anulado_en, 'motivo_anulacion', x.motivo_anulacion, 'corrige', i.corrige_evento_id) order by x.ocurrido_en desc, x.registrado_en desc), '[]')
                    from public.incorporaciones_ingrediente i join public.eventos_turno x on x.id = i.evento_id join public.productos p on p.id = i.producto_id join public.silos s on s.id = x.silo_id
                   where i.turno_id = t.id),
    'avisos', v_avisos);
end $$;

-- Balance de la línea y el turno. Con soya estimada NO es una comprobación física: la diferencia da cero por cálculo.
create function public.turno_balance_extrusion(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta; e jsonb; v_ini numeric; v_fin numeric; v_soya numeric; v_soya_reg numeric; v_inc numeric; v_his numeric; v_prod numeric; v_merma numeric; v_disp numeric; v_rend numeric; v_agua numeric;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then return jsonb_build_object('activo', false); end if;
  e := public.calcular_estimado_turno(t.id);
  v_ini := public.en_proceso_kg(t.id, 'apertura'); v_fin := public.en_proceso_kg(t.id, 'cierre');
  v_soya := coalesce((e ->> 'soya_kg')::numeric, 0);
  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase = 'subproducto'), 0), coalesce(sum(kg) filter (where clase = 'materia_prima'), 0)
    into v_inc, v_his, v_soya_reg from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and not asiento_estimado and anulado_en is null;
  select coalesce(sum(kg), 0) into v_merma from public.eventos_turno where turno_id = t.id and tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and anulado_en is null;
  v_prod := coalesce((e ->> 'total_kg')::numeric, 0);
  v_rend := (e -> 'ingredientes' ->> 'rendimiento_pct')::numeric;
  v_disp := coalesce(v_ini, 0) + v_soya + v_soya_reg + v_inc + v_his - coalesce(v_fin, coalesce(v_ini, 0));
  -- Pérdida prevista por el rendimiento (agua que se evapora y pérdidas del proceso): no es una merma comprobada.
  v_agua := round(greatest(v_disp - v_prod - v_merma, 0), 1);
  return jsonb_build_object('activo', true,
    'inicial_kg', v_ini, 'final_kg', v_fin,
    'soya_estimada_kg', v_soya, 'soya_registrada_kg', v_soya_reg, 'aditivos_kg', v_inc, 'his_ext_kg', v_his,
    'incorporado_kg', v_soya + v_soya_reg + v_inc + v_his, 'disponible_kg', round(v_disp, 1),
    'produccion_kg', v_prod, 'produccion_estimada', true, 'mermas_kg', v_merma,
    'prevista_por_rendimiento_kg', v_agua, 'rendimiento_pct', v_rend,
    'diferencia_kg', null, 'independiente', false,
    'nota', 'La soya se calcula con la producción y el rendimiento, y la producción con las horas de las extrusoras: ambas son estimadas. Este balance no es una medición física; la diferencia real se conoce con el conteo de los silos.',
    'periodos', public.turno_periodos_formula(t.id));
end $$;

-- De los lotes de materia prima al cliente, por turno.
create function public.turno_trazabilidad_mezcla(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta; v_lotes uuid[];
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select coalesce(array_agg(distinct lote_id), '{}') into v_lotes from public.eventos_turno where turno_id = t.id and tipo = 'llenado' and anulado_en is null;
  return jsonb_build_object(
    'entradas', (select coalesce(jsonb_agg(jsonb_build_object('lote_id', z.id, 'lote', z.codigo, 'producto', z.producto, 'ubicacion', z.silo, 'kg', z.kg, 'estimado', z.estimado,
                         'proveedor', (select pv.nombre from public.recepciones_planta r join public.proveedores pv on pv.id = r.proveedor_id where r.lote_id = z.id and r.anulada_en is null limit 1)) order by z.estimado, z.producto, z.codigo), '[]')
                   from (select l.id, l.codigo, p.nombre producto, s.codigo silo, e.asiento_estimado estimado, -sum(m.kg) kg
                           from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id and m.tipo in ('consumo', 'anulacion_consumo')
                           join public.lotes_producidos l on l.id = m.lote_id join public.productos p on p.id = l.producto_id left join public.silos s on s.id = l.silo_id
                          where e.turno_id = t.id and e.tipo = 'consumo' group by 1, 2, 3, 4, 5 having sum(m.kg) < 0) z),
    'periodos', public.turno_periodos_formula(t.id),
    'extrusoras', (select coalesce(jsonb_agg(jsonb_build_object('nombre', x ->> 'nombre', 'horas', x -> 'marcha_h', 'fuente', x ->> 'fuente')), '[]') from jsonb_array_elements(public.horas_equipos_turno(t.id) -> 'equipos') x),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'lote', l.codigo, 'lote_id', l.id, 'kg', e.kg, 'estimado', true,
                       'residual_kg', greatest(0, round(public.saldo_silo_en(s.id, e.registrado_en - interval '1 millisecond'), 1))) order by e.registrado_en), '[]')
                from public.eventos_turno e join public.silos s on s.id = e.silo_id join public.lotes_producidos l on l.id = e.lote_id
               where e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null),
    'envasados', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'lote_id', l.id, 'desde', o.codigo, 'kg', z.kg)), '[]')
                    from (select o.id origen, y.lote_id, sum(y.kg) kg from unnest(v_lotes) o(id) cross join lateral public.lotes_salida_lote(o.id) y group by 1, 2) z
                    join public.lotes_producidos l on l.id = z.lote_id join public.lotes_producidos o on o.id = z.origen),
    'despachos', (select coalesce(jsonb_agg(d), '[]') from (select distinct d from unnest(v_lotes) o(id) cross join lateral jsonb_array_elements(public.trazabilidad_lote(o.id) -> 'despachos') d) w));
end $$;

-- ───────────── Fórmulas ─────────────
create function public.formulacion_guardar(p_id uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare f public.formulaciones; v public.formulacion_versiones; li public.lineas_planta; x jsonb; v_suma numeric := 0; v_est integer := 0; v_cod text; v_prod uuid; pr public.productos; v_pct numeric;
begin
  if not public.formula_edita() then raise exception 'Solo Producción, Gerencia o el administrador preparan fórmulas.' using errcode = '42501'; end if;
  if p_id is not null then
    select * into v from public.formulacion_versiones where id = p_id for update;
    if v.id is null then raise exception 'La versión no existe.'; end if;
    if v.estado <> 'borrador' then raise exception 'La versión % ya se decidió: cree una versión nueva.', v.version; end if;
    select * into f from public.formulaciones where id = v.formulacion_id;
  elsif nullif(p_datos ->> 'formulacion_id', '') is not null then
    select * into f from public.formulaciones where id = (p_datos ->> 'formulacion_id')::uuid for update;
    if f.id is null then raise exception 'La fórmula no existe.'; end if;
    if exists (select 1 from public.formulacion_versiones where formulacion_id = f.id and estado = 'borrador') then raise exception 'La fórmula % ya tiene una versión en borrador.', f.codigo; end if;
  else
    v_cod := upper(btrim(coalesce(p_datos ->> 'codigo', '')));
    if v_cod !~ '^[A-Z0-9][A-Z0-9-]{1,19}$' then raise exception 'Código: letras, números y guiones (ej. HIS-A).'; end if;
    if exists (select 1 from public.formulaciones where codigo = v_cod) then raise exception 'El código % ya existe.', v_cod; end if;
    select * into li from public.lineas_planta where id = nullif(p_datos ->> 'linea_id', '')::uuid;
    if li.id is null or li.producto_id is null then raise exception 'Elija una línea con producto.'; end if;
    if length(btrim(coalesce(p_datos ->> 'nombre', ''))) < 3 then raise exception 'Escriba el nombre de la fórmula.'; end if;
    insert into public.formulaciones (linea_id, producto_id, codigo, nombre) values (li.id, li.producto_id, v_cod, btrim(p_datos ->> 'nombre')) returning * into f;
  end if;
  select * into li from public.lineas_planta where id = f.linea_id;
  if v.id is null then
    insert into public.formulacion_versiones (formulacion_id, version)
    values (f.id, coalesce((select max(version) from public.formulacion_versiones where formulacion_id = f.id), 0) + 1) returning * into v;
  end if;
  update public.formulacion_versiones
     set cantidad_objetivo_kg = nullif(p_datos ->> 'cantidad_objetivo_kg', '')::numeric, tolerancia_pts = coalesce(nullif(p_datos ->> 'tolerancia_pts', '')::numeric, 3),
         objetivos = coalesce(p_datos -> 'objetivos', '{}'), nota = nullif(btrim(coalesce(p_datos ->> 'nota', '')), '')
   where id = v.id;
  delete from public.formulacion_ingredientes where version_id = v.id;
  for x in select * from jsonb_array_elements(coalesce(p_datos -> 'ingredientes', '[]')) loop
    v_prod := nullif(x ->> 'producto_id', '')::uuid; v_pct := round((x ->> 'pct')::numeric, 2);
    continue when coalesce(v_pct, 0) = 0;
    select * into pr from public.productos where id = v_prod;
    if pr.id is null or pr.tipo_material not in ('materia_prima', 'aditivo', 'subproducto') then raise exception 'Hay un ingrediente que no es materia prima, aditivo ni subproducto.'; end if;
    insert into public.formulacion_ingredientes (version_id, producto_id, pct, estimado) values (v.id, pr.id, v_pct, pr.tipo_material = 'materia_prima');
    v_suma := v_suma + v_pct; v_est := v_est + (pr.tipo_material = 'materia_prima')::int;
  end loop;
  if v_suma <> 100 then raise exception 'Los porcentajes suman % %%: deben sumar 100 %%.', replace(trim_scale(v_suma)::text, '.', ','); end if;
  if v_est <> 1 then raise exception 'La fórmula lleva una sola soya industrial (la que se alimenta sin pesar).'; end if;
  return v.id;
end $$;

-- Composición teórica: promedio ponderado sobre la misma base. Lo que falta se dice; nunca vale cero.
create function public.formulacion_composicion(p_version uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_r jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  with ing as (select fi.producto_id, fi.pct / 100 as w, p.nombre from public.formulacion_ingredientes fi join public.productos p on p.id = fi.producto_id where fi.version_id = p_version),
  mejor as (
    -- Por ingrediente: laboratorio antes que proveedor y que referencia; dentro de eso, lo más reciente.
    select distinct on (c.producto_id, lower(c.parametro)) c.producto_id, lower(c.parametro) as k, c.parametro, c.valor, c.unidad, c.base, c.fuente, c.fecha
      from public.composicion_ingrediente c join ing on ing.producto_id = c.producto_id
     where c.anulado_en is null
     order by c.producto_id, lower(c.parametro), case c.fuente when 'laboratorio' then 1 when 'proveedor' then 2 else 3 end, c.fecha desc, c.registrado_en desc),
  hum as (select producto_id, valor / 100 as h from mejor where k = 'humedad'),
  tc as (select m.*, ing.w, ing.nombre, case when m.base = 'tal_cual' then m.valor when h.h is not null then m.valor * (1 - h.h) end as tal_cual
           from mejor m join ing on ing.producto_id = m.producto_id left join hum h on h.producto_id = m.producto_id),
  ms as (select case when (select count(*) from hum) = (select count(*) from ing) then (select sum(ing.w * (1 - h.h)) from ing join hum h on h.producto_id = ing.producto_id) end as seca),
  par as (select k, min(parametro) parametro, min(unidad) unidad, count(distinct unidad) unidades, sum(w) filter (where tal_cual is not null) cubre, sum(w * tal_cual) valor,
                 bool_and(fuente = 'laboratorio') laboratorio from tc group by k)
  select coalesce(jsonb_agg(jsonb_build_object('parametro', par.parametro, 'unidad', par.unidad,
           'completo', par.cubre >= 0.9999 and par.unidades = 1, 'cubre_pct', round(par.cubre * 100, 1),
           'tal_cual', case when par.cubre >= 0.9999 and par.unidades = 1 then round(par.valor, 3) end,
           'base_seca', case when par.cubre >= 0.9999 and par.unidades = 1 and par.k <> 'humedad' and ms.seca > 0 then round(par.valor / ms.seca, 3) end,
           'solo_laboratorio', par.laboratorio,
           'objetivo', (select o.value from public.formulacion_versiones v, jsonb_each(v.objetivos) o where v.id = p_version and lower(o.key) = par.k),
           'faltan', (select coalesce(jsonb_agg(ing.nombre order by ing.nombre), '[]') from ing where not exists (select 1 from tc where tc.k = par.k and tc.producto_id = ing.producto_id and tc.tal_cual is not null)),
           'detalle', (select jsonb_agg(jsonb_build_object('ingrediente', tc.nombre, 'valor', tc.valor, 'base', tc.base, 'fuente', tc.fuente, 'fecha', tc.fecha) order by tc.nombre) from tc where tc.k = par.k)) order by par.parametro), '[]')
    into v_r from par cross join ms;
  return v_r;
end $$;

create function public.formulacion_revision(p_version uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_r jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select jsonb_build_object(
    'ingredientes', (select jsonb_agg(jsonb_build_object('producto_id', p.id, 'nombre', p.nombre, 'pct', fi.pct, 'estimado', fi.estimado,
        'kg', round(v.cantidad_objetivo_kg * fi.pct / 100, 1),
        'disponible_kg', d.libre, 'bloqueado_kg', d.bloq, 'alcanza', d.libre >= coalesce(v.cantidad_objetivo_kg, 0) * fi.pct / 100,
        'ubicaciones', d.ubic, 'alergenos', (select coalesce(jsonb_agg(a.alergeno order by a.alergeno), '[]') from public.alergenos_ingrediente a where a.producto_id = p.id),
        'con_analisis', exists (select 1 from public.composicion_ingrediente c where c.producto_id = p.id and c.fuente = 'laboratorio' and c.anulado_en is null)) order by fi.estimado desc, fi.pct desc)
      from public.formulacion_ingredientes fi join public.productos p on p.id = fi.producto_id
      cross join lateral (select coalesce(sum(l.saldo_kg) filter (where l.estado = 'liberado'), 0) libre, coalesce(sum(l.saldo_kg) filter (where l.estado <> 'liberado'), 0) bloq,
                                 coalesce(jsonb_agg(distinct s.codigo) filter (where l.saldo_kg > 0), '[]') ubic
                            from public.lotes_producidos l join public.silos s on s.id = l.silo_id where l.producto_id = p.id and l.saldo_kg > 0) d
     where fi.version_id = v.id),
    'alergenos', (select coalesce(jsonb_agg(distinct a.alergeno), '[]') from public.formulacion_ingredientes fi join public.alergenos_ingrediente a on a.producto_id = fi.producto_id where fi.version_id = v.id),
    'sin_alergenos_declarados', (select coalesce(jsonb_agg(p.nombre order by p.nombre), '[]') from public.formulacion_ingredientes fi join public.productos p on p.id = fi.producto_id
        where fi.version_id = v.id and not exists (select 1 from public.alergenos_ingrediente a where a.producto_id = p.id)),
    'composicion', public.formulacion_composicion(v.id),
    'especificacion', (select coalesce(jsonb_agg(jsonb_build_object('nombre', q.nombre, 'unidad', q.unidad, 'minimo', q.minimo, 'maximo', q.maximo) order by q.orden), '[]')
        from public.parametros_analisis q where q.producto_id = f.producto_id and q.activo and q.momento = 'laboratorio'),
    'usos', (select count(distinct turno_id) from public.turno_formulas where version_id = v.id))
    into v_r from public.formulacion_versiones v join public.formulaciones f on f.id = v.formulacion_id where v.id = p_version;
  return v_r;
end $$;

create function public.formulacion_decidir(p_version uuid, p_decision text, p_vigente date, p_motivo text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v public.formulacion_versiones;
begin
  if not public.formula_autoriza() then raise exception 'Solo Gerencia o el administrador autorizan una fórmula.' using errcode = '42501'; end if;
  select * into v from public.formulacion_versiones where id = p_version for update;
  if v.id is null then raise exception 'La versión no existe.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la decisión.'; end if;
  if p_decision = 'retirar' then
    if v.estado <> 'aprobada' then raise exception 'Solo se retira una fórmula aprobada.'; end if;
    update public.formulacion_versiones set estado = 'retirada', motivo_decision = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now() where id = v.id;
    return;
  end if;
  if v.estado <> 'borrador' then raise exception 'La versión ya se decidió.'; end if;
  if p_decision = 'aprobar' then
    if not exists (select 1 from public.formulacion_ingredientes where version_id = v.id) then raise exception 'La versión no tiene ingredientes.'; end if;
    if p_vigente is null or p_vigente < (now() at time zone 'America/La_Paz')::date then raise exception 'La vigencia empieza hoy o después: una fórmula no se aplica hacia atrás.'; end if;
    update public.formulacion_versiones set estado = 'aprobada', vigente_desde = p_vigente, motivo_decision = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now() where id = v.id;
  elsif p_decision = 'rechazar' then
    update public.formulacion_versiones set estado = 'rechazada', motivo_decision = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now() where id = v.id;
  else raise exception 'Decisión no válida.'; end if;
end $$;

-- ───────────── Rendimiento, presentaciones, big bags, composición ─────────────
create function public.rendimiento_mezcla_proponer(p_linea uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid;
begin
  if not public.formula_edita() then raise exception 'Solo Producción, Gerencia o el administrador proponen el rendimiento.' using errcode = '42501'; end if;
  if nullif(p_datos ->> 'rendimiento_pct', '') is null then raise exception 'Escriba el rendimiento de la mezcla.'; end if;
  if coalesce(length(btrim(p_datos ->> 'respaldo')), 0) < 10 then raise exception 'Escriba el respaldo del rendimiento (ensayo, período medido, documento).'; end if;
  insert into public.rendimientos_mezcla (linea_id, version, rendimiento_pct, humedad_mezcla_pct, humedad_producto_pct, respaldo)
  values (p_linea, coalesce((select max(version) from public.rendimientos_mezcla where linea_id = p_linea), 0) + 1, (p_datos ->> 'rendimiento_pct')::numeric,
          nullif(p_datos ->> 'humedad_mezcla_pct', '')::numeric, nullif(p_datos ->> 'humedad_producto_pct', '')::numeric, btrim(p_datos ->> 'respaldo'))
  returning id into v_id;
  return v_id;
end $$;
create function public.rendimiento_mezcla_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.formula_autoriza() then raise exception 'Solo Gerencia o el administrador aprueban el rendimiento.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo de la decisión.'; end if;
  update public.rendimientos_mezcla set estado = case when p_aprobar then 'aprobado' else 'rechazado' end, vigente_desde = case when p_aprobar then now() end,
         decidido_por = auth.uid(), decidido_en = now(), motivo_decision = btrim(p_motivo)
   where id = p_id and estado = 'propuesto';
  if not found then raise exception 'Ese rendimiento no está por decidir.'; end if;
end $$;
create function public.presentacion_guardar(p_id uuid, p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_rap integer[];
begin
  if not public.formula_edita() then raise exception 'Solo Producción, Gerencia o el administrador configuran las presentaciones.' using errcode = '42501'; end if;
  select array_agg(x::integer order by x::integer) into v_rap from jsonb_array_elements_text(coalesce(p_datos -> 'rapidas', '[1]')) x;
  if p_datos ->> 'tipo' = 'balde' and nullif(p_datos ->> 'verificado_en', '') is null then raise exception 'Un balde se usa solo con su peso verificado: escriba la fecha de la verificación.'; end if;
  if p_id is not null then
    -- El peso de una presentación ya usada no cambia (lo registrado quedaría distinto): se desactiva y se crea otra.
    if exists (select 1 from public.incorporaciones_ingrediente where presentacion_id = p_id)
       and (select kg_unidad from public.presentaciones_ingrediente where id = p_id) <> (p_datos ->> 'kg_unidad')::numeric then
      raise exception 'Esta presentación ya se usó: desactívela y cree otra con el peso nuevo.';
    end if;
    update public.presentaciones_ingrediente set nombre = btrim(p_datos ->> 'nombre'), kg_unidad = (p_datos ->> 'kg_unidad')::numeric, rapidas = v_rap,
           verificado_en = nullif(p_datos ->> 'verificado_en', '')::date, activo = coalesce((p_datos ->> 'activo')::boolean, true) where id = p_id returning id into v_id;
  else
    insert into public.presentaciones_ingrediente (producto_id, tipo, nombre, kg_unidad, rapidas, verificado_en, verificado_por)
    values ((p_datos ->> 'producto_id')::uuid, p_datos ->> 'tipo', btrim(p_datos ->> 'nombre'), (p_datos ->> 'kg_unidad')::numeric, v_rap, nullif(p_datos ->> 'verificado_en', '')::date,
            case when nullif(p_datos ->> 'verificado_en', '') is not null then auth.uid() end) returning id into v_id;
  end if;
  return v_id;
end $$;
create function public.big_bag_registrar(p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare l public.lotes_producidos; v_kg numeric; v_en numeric; v_id uuid; v_cod text;
begin
  if not public.opera_planta() then raise exception 'Solo planta, producción o el administrador registran big bags.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = nullif(p_datos ->> 'lote_id', '')::uuid for update;
  if l.id is null or l.clase <> 'subproducto' then raise exception 'Elija el lote de subproducto de donde sale el big bag.'; end if;
  v_kg := round(nullif(replace(p_datos ->> 'kg_neto', ',', '.'), '')::numeric, 1);
  if v_kg is null or v_kg < 1 or v_kg > 2000 then raise exception 'Escriba el peso neto del big bag (1 a 2.000 kg).'; end if;
  select coalesce(sum(public.big_bag_saldo(id)), 0) into v_en from public.big_bags_subproducto where lote_id = l.id and anulado_en is null;
  if v_en + v_kg > l.saldo_kg then
    raise exception 'El lote % tiene % kg y ya hay % kg en big bags: no caben % kg más.', l.codigo, replace(trim_scale(l.saldo_kg)::text, '.', ','), replace(trim_scale(v_en)::text, '.', ','), replace(trim_scale(v_kg)::text, '.', ',');
  end if;
  v_cod := l.codigo || '/' || lpad(((select count(*) from public.big_bags_subproducto where lote_id = l.id) + 1)::text, 2, '0');
  insert into public.big_bags_subproducto (codigo, lote_id, contenido, kg_neto, generado_en, ubicacion)
  values (v_cod, l.id, p_datos ->> 'contenido', v_kg, coalesce(nullif(p_datos ->> 'generado_en', '')::date, l.fecha_produccion), nullif(btrim(coalesce(p_datos ->> 'ubicacion', '')), '')) returning id into v_id;
  return jsonb_build_object('id', v_id, 'codigo', v_cod);
end $$;
create function public.big_bag_evaluar(p_id uuid, p_apto boolean, p_nota text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo Calidad (perfil de Producción) o el administrador evalúan la aptitud.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nota)), 0) < 5 then raise exception 'Escriba en qué se basa la evaluación.'; end if;
  update public.big_bags_subproducto set aptitud = case when p_apto then 'apto' else 'no_apto' end, aptitud_nota = btrim(p_nota), aptitud_por = auth.uid(), aptitud_en = now() where id = p_id and anulado_en is null;
  if not found then raise exception 'El big bag no existe o está anulado.'; end if;
end $$;
create function public.big_bag_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare b public.big_bags_subproducto;
begin
  if not public.opera_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select * into b from public.big_bags_subproducto where id = p_id for update;
  if b.id is null or b.anulado_en is not null then raise exception 'El big bag no existe o ya está anulado.'; end if;
  if public.big_bag_saldo(b.id) <> b.kg_neto then raise exception 'El big bag % ya se usó: no se anula.', b.codigo; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo.'; end if;
  update public.big_bags_subproducto set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo) where id = b.id;
end $$;
create function public.big_bags_ver() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'bolsas', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'codigo', b.codigo, 'lote', l.codigo, 'contenido', b.contenido, 'kg_neto', b.kg_neto, 'saldo_kg', public.big_bag_saldo(b.id),
                         'generado_en', b.generado_en, 'ubicacion', b.ubicacion, 'aptitud', b.aptitud, 'aptitud_nota', b.aptitud_nota, 'estado_lote', l.estado) order by b.generado_en desc, b.codigo), '[]')
                 from public.big_bags_subproducto b join public.lotes_producidos l on l.id = b.lote_id where b.anulado_en is null),
    -- Lo que el sistema tiene en la ubicación virtual y todavía no está identificado en bolsas.
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'silo', s.codigo, 'fecha', l.fecha_produccion, 'saldo_kg', l.saldo_kg,
                         'en_bolsas_kg', coalesce((select sum(public.big_bag_saldo(b.id)) from public.big_bags_subproducto b where b.lote_id = l.id and b.anulado_en is null), 0),
                         'procedencia', (select coalesce(jsonb_agg(jsonb_build_object('motivo', z.nombre, 'kg', z.kg) order by z.nombre), '[]')
                                           from (select m.nombre, sum(e.kg) kg from public.eventos_turno e join public.motivos_planta m on m.id = e.motivo_id
                                                  where e.lote_id = l.id and e.tipo = 'merma' and e.anulado_en is null group by 1) z)) order by l.fecha_produccion), '[]')
                from public.lotes_producidos l join public.silos s on s.id = l.silo_id
               where l.clase = 'subproducto' and l.saldo_kg > 0 and s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null)));
end $$;
create function public.composicion_registrar(p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid; v_prod uuid := (p_datos ->> 'producto_id')::uuid; v_lote uuid := nullif(p_datos ->> 'lote_id', '')::uuid;
begin
  if not public.formula_edita() then raise exception 'Solo Producción (Calidad), Gerencia o el administrador registran análisis.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_datos ->> 'documento')), 0) < 3 then raise exception 'Escriba el informe o documento que respalda el valor.'; end if;
  if v_lote is not null and (select producto_id from public.lotes_producidos where id = v_lote) is distinct from v_prod then raise exception 'El lote no es de ese ingrediente.'; end if;
  insert into public.composicion_ingrediente (producto_id, lote_id, parametro, valor, unidad, base, fuente, documento, fecha)
  values (v_prod, v_lote, btrim(p_datos ->> 'parametro'), (p_datos ->> 'valor')::numeric, btrim(p_datos ->> 'unidad'), coalesce(nullif(p_datos ->> 'base', ''), 'tal_cual'), p_datos ->> 'fuente',
          btrim(p_datos ->> 'documento'), (p_datos ->> 'fecha')::date) returning id into v_id;
  return v_id;
end $$;
create function public.alergenos_guardar(p_producto uuid, p_alergenos text[]) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.formula_edita() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  delete from public.alergenos_ingrediente where producto_id = p_producto and not (alergeno = any (p_alergenos));
  insert into public.alergenos_ingrediente (producto_id, alergeno) select p_producto, x from unnest(p_alergenos) x on conflict do nothing;
end $$;

-- ───────────── Costo estimado de la fórmula ─────────────
create function public.valoracion_guardar(p_datos jsonb) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_id uuid;
begin
  if not public.erp_registra() then raise exception 'Solo cargos financieros valoran ingredientes.' using errcode = '42501'; end if;
  insert into public.valoraciones_ingrediente (producto_id, bs_kg, metodo, vigente_desde)
  values ((p_datos ->> 'producto_id')::uuid, (p_datos ->> 'bs_kg')::numeric, btrim(p_datos ->> 'metodo'), (p_datos ->> 'vigente_desde')::date) returning id into v_id;
  return v_id;
end $$;
create function public.valoraciones_ver() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.erp_registra() then return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'producto_id', producto_id, 'bs_kg', bs_kg, 'metodo', metodo, 'vigente_desde', vigente_desde, 'estado', estado) order by vigente_desde desc, propuesto_en desc), '[]') from public.valoraciones_ingrediente);
end $$;
create function public.valoracion_decidir(p_id uuid, p_validar boolean) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v public.valoraciones_ingrediente;
begin
  if coalesce(public.erp_cargo(), '') not in ('contadora', 'gerente_general') then
    raise exception 'La valoración la validan Contabilidad o Gerencia General.' using errcode = '42501';
  end if;
  select * into v from public.valoraciones_ingrediente where id = p_id for update;
  if v.id is null or v.estado <> 'propuesta' then raise exception 'Esa valoración no está por decidir.'; end if;
  update public.valoraciones_ingrediente set estado = case when p_validar then 'validada' else 'rechazada' end, decidido_por = auth.uid(), decidido_en = now() where id = v.id;
end $$;
create function public.formulacion_costo(p_version uuid, p_fecha date default null) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date); v_rend numeric; v_ing jsonb; v_mezcla numeric; v_ok boolean; v_linea uuid;
begin
  if not public.erp_registra() then raise exception 'El costo lo ven los cargos financieros y Gerencia.' using errcode = '42501'; end if;
  select f.linea_id into v_linea from public.formulacion_versiones v join public.formulaciones f on f.id = v.formulacion_id where v.id = p_version;
  v_rend := (public.rendimiento_mezcla_en(v_linea, now())).rendimiento_pct;
  select jsonb_agg(jsonb_build_object('ingrediente', p.nombre, 'pct', fi.pct, 'subproducto', p.tipo_material = 'subproducto', 'bs_kg', x.bs_kg, 'metodo', x.metodo, 'estado', x.estado,
                                      'aporte_bs_kg', round(x.bs_kg * fi.pct / 100, 4)) order by fi.pct desc), sum(x.bs_kg * fi.pct / 100), bool_and(x.bs_kg is not null)
    into v_ing, v_mezcla, v_ok
    from public.formulacion_ingredientes fi join public.productos p on p.id = fi.producto_id
    -- Un subproducto interno cuenta solo con la valoración validada por Contabilidad.
    left join lateral (select q.* from public.valoraciones_ingrediente q where q.producto_id = p.id and q.vigente_desde <= v_fecha
                          and (q.estado = 'validada' or (q.estado = 'propuesta' and p.tipo_material <> 'subproducto'))
                        order by (q.estado = 'validada') desc, q.vigente_desde desc, q.propuesto_en desc limit 1) x on true
   where fi.version_id = p_version;
  return jsonb_build_object('ingredientes', v_ing, 'completo', v_ok and v_rend is not null, 'rendimiento_pct', v_rend,
    'mezcla_bs_kg', case when v_ok then round(v_mezcla, 4) end,
    'producto_bs_kg', case when v_ok and v_rend > 0 then round(v_mezcla / (v_rend / 100), 4) end,
    'producto_bs_t', case when v_ok and v_rend > 0 then round(v_mezcla / (v_rend / 100) * 1000, 2) end,
    'saco_50_bs', case when v_ok and v_rend > 0 then round(v_mezcla / (v_rend / 100) * 50, 2) end,
    'faltan', jsonb_build_array('energía (sin medición oficial en las extrusoras)', 'mano de obra', 'envases', 'indirectos'),
    'nota', 'Solo materias primas. Los demás componentes salen del costo por lote cuando Contabilidad valide los criterios.');
end $$;

-- ───────────── Conciliación física ─────────────
-- El conteo y el ajuste siguen en Producción → Silos (conteos_silo): aquí se explica de dónde sale el saldo teórico.
create function public.silos_conciliacion(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_ini timestamptz := p_desde::timestamp at time zone 'America/La_Paz'; v_fin timestamptz := (p_hasta + 1)::timestamp at time zone 'America/La_Paz'; v_r jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then raise exception 'La conciliación la ven planta, producción, gerencia y el administrador.' using errcode = '42501'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 92 then raise exception 'Elija un período de hasta 92 días.'; end if;
  with mov as (
    select l.silo_id, m.kg, case
        when m.tipo in ('recepcion', 'inventario_inicial', 'rechazo', 'anulacion') then 'recepciones'
        when m.tipo in ('consumo', 'anulacion_consumo') and coalesce(e.asiento_estimado, false) then 'consumo_estimado'
        when m.tipo in ('consumo', 'anulacion_consumo') then 'consumo_registrado'
        when m.tipo in ('produccion', 'anulacion_envasado') then 'ingresos_internos'
        when m.tipo in ('carga', 'devolucion') then 'despachos'
        else 'ajustes' end as g
      from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.eventos_turno e on e.id = m.evento_turno_id
     where l.silo_id is not null and m.creado_en >= v_ini and m.creado_en < v_fin)
  select coalesce(jsonb_agg(jsonb_build_object('silo_id', s.id, 'silo', s.codigo, 'nombre', s.nombre,
      'producto', coalesce(p.nombre, (select string_agg(distinct pr.nombre, ', ') from public.lotes_producidos l join public.productos pr on pr.id = l.producto_id where l.silo_id = s.id and l.saldo_kg > 0)),
      'virtual', s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null),
      'inicial_kg', round(public.saldo_silo_en(s.id, v_ini - interval '1 microsecond'), 1),
      'recepciones_kg', g.recep, 'ingresos_internos_kg', g.interno, 'consumo_registrado_kg', g.reg, 'consumo_estimado_kg', g.est, 'despachos_kg', g.desp, 'ajustes_kg', g.aju,
      'teorico_kg', round(public.saldo_silo_en(s.id, v_fin - interval '1 microsecond'), 1),
      'conteo', (select jsonb_build_object('fecha', c.contado_en, 'teorico_kg', c.kg_sistema, 'fisico_kg', c.kg_contado, 'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct,
                          'estado', c.estado, 'motivo', coalesce(c.motivo, c.nota), 'responsable', j.nombre, 'aprobado_por', u.nombre, 'aprobado_en', c.aprobado_en)
                   from public.conteos_silo c left join public.jefes_turno j on j.id = c.jefe_id left join public.usuarios u on u.id = c.aprobado_por
                  where c.silo_id = s.id and c.contado_en >= v_ini and c.contado_en < v_fin order by c.contado_en desc limit 1)) order by s.codigo), '[]')
    into v_r
    from public.silos s left join public.productos p on p.id = s.producto_id
    cross join lateral (select coalesce(sum(kg) filter (where g = 'recepciones'), 0) recep, coalesce(sum(kg) filter (where g = 'ingresos_internos'), 0) interno, coalesce(sum(kg) filter (where g = 'consumo_registrado'), 0) reg,
                               coalesce(sum(kg) filter (where g = 'consumo_estimado'), 0) est, coalesce(sum(kg) filter (where g = 'despachos'), 0) desp, coalesce(sum(kg) filter (where g = 'ajustes'), 0) aju
                          from mov where mov.silo_id = s.id) g
   where s.activo;
  return v_r;
end $$;

-- Turnos anteriores: qué se midió, qué se estimó y cuánto HIS-EXT descontó el sistema sin que nadie lo registrara. Solo lee.
create function public.turnos_consumo_historico(p_desde date, p_hasta date) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('turno_id', t.id, 'fecha', t.fecha, 'turno', (select nombre from public.turnos_plantilla where id = t.turno_id), 'estado', t.estado,
      'metodo', case when public.linea_usa_ingredientes(t.linea_id, t.abierto_en) then 'ingredientes' else 'anterior' end,
      'produccion_kg', k.prod, 'aditivos_kg', k.adit, 'his_registrado_kg', k.hisr, 'his_automatico_kg', k.hisa, 'soya_estimada_kg', k.soya, 'soya_registrada_kg', k.soyar,
      'horas', case when public.turno_sin_horas_historicas(t.id) then 'desconocidas' when exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id) then 'manuales' else 'supuestas' end,
      'formula', case when exists (select 1 from public.turno_formulas f where f.turno_id = t.id) then 'registrada' else 'desconocida' end) order by t.fecha, t.abierto_en), '[]')
    from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id and li.registro_produccion = 'estimado'
    cross join lateral (select coalesce(sum(kg) filter (where tipo = 'llenado'), 0) prod, coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'aditivo'), 0) adit,
        coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'subproducto' and not asiento_estimado), 0) hisr, coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'subproducto' and asiento_estimado), 0) hisa,
        coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'materia_prima' and asiento_estimado), 0) soya, coalesce(sum(kg) filter (where tipo = 'consumo' and clase = 'materia_prima' and not asiento_estimado), 0) soyar
        from public.eventos_turno where turno_id = t.id and anulado_en is null) k
   where t.fecha between p_desde and p_hasta);
end $$;

-- ───────────── Activación por Gerencia ─────────────
create function public.linea_ingredientes_activar(p_linea uuid, p_activar boolean, p_silos uuid[], p_motivo text) returns timestamptz
language plpgsql security definer set search_path to 'public' as $$
declare li public.lineas_planta; v_desde timestamptz := now();
begin
  if not public.formula_autoriza() then raise exception 'Solo Gerencia o el administrador activan el registro de ingredientes.' using errcode = '42501'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then raise exception 'Escriba el motivo.'; end if;
  select * into li from public.lineas_planta where id = p_linea for update;
  if li.id is null or li.registro_produccion <> 'estimado' then raise exception 'Solo aplica a la línea de extrusión (producción estimada).'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = li.id and estado = 'abierto') then
    raise exception 'Hay un turno abierto en la línea: hágalo entre un turno y el siguiente.';
  end if;
  if p_activar then
    if li.ingredientes_desde is not null then raise exception 'La línea ya registra ingredientes desde el %.', to_char(li.ingredientes_desde at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI'); end if;
    if (public.rendimiento_mezcla_en(li.id, now())).id is null then raise exception 'Primero apruebe el rendimiento de la mezcla.'; end if;
    if coalesce(cardinality(p_silos), 0) = 0 or exists (select 1 from unnest(p_silos) x where not exists (select 1 from public.silos where id = x and activo)) then raise exception 'Elija los silos de soya industrial.'; end if;
    if not exists (select 1 from public.formulacion_versiones v join public.formulaciones f on f.id = v.formulacion_id where f.linea_id = li.id and f.activo and v.estado = 'aprobada') then raise exception 'Primero apruebe al menos una fórmula.'; end if;
    update public.lineas_planta set ingredientes_desde = v_desde, silos_materia_prima = p_silos,
           silo_materia_prima_id = case when silo_materia_prima_id = any (p_silos) then silo_materia_prima_id else p_silos[1] end where id = li.id;
  else
    if li.ingredientes_desde is null then raise exception 'La línea no tiene activado el registro de ingredientes.'; end if;
    if exists (select 1 from public.turnos_planta where linea_id = li.id and abierto_en >= li.ingredientes_desde) then
      raise exception 'Ya hay turnos registrados con ingredientes: apagarlo cambiaría su cálculo. Coordine la reversión con el administrador.';
    end if;
    update public.lineas_planta set ingredientes_desde = null where id = li.id;
  end if;
  insert into public.linea_ingredientes_historial (linea_id, activo, desde, silos, motivo) values (li.id, p_activar, v_desde, coalesce(p_silos, '{}'), btrim(p_motivo));
  return v_desde;
end $$;

do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace
             and p.proname in ('linea_usa_ingredientes','formula_autoriza','formula_edita','rendimiento_mezcla_en','big_bag_saldo','turno_origenes_soya','turno_destinos','turno_ingredientes_abierto',
               'incorporar_ingrediente','corregir_incorporacion','ingrediente_sin_uso','turno_fijar_formula','turno_fijar_silo_soya','turno_fijar_silo_destino','turno_destinos','turno_periodos_formula','turno_ingredientes_ver',
               'turno_balance_extrusion','turno_trazabilidad_mezcla','formulacion_guardar','formulacion_composicion','formulacion_revision','formulacion_decidir','rendimiento_mezcla_proponer',
               'rendimiento_mezcla_decidir','presentacion_guardar','big_bag_registrar','big_bag_evaluar','big_bag_anular','big_bags_ver','composicion_registrar','alergenos_guardar',
               'valoracion_guardar','valoraciones_ver','valoracion_decidir','formulacion_costo','silos_conciliacion','turnos_consumo_historico','linea_ingredientes_activar','trg_formulacion_inmutable') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    -- Las de uso interno no se llaman desde la pantalla.
    if f.proname not in ('linea_usa_ingredientes','rendimiento_mezcla_en','big_bag_saldo','turno_origenes_soya','turno_ingredientes_abierto','turno_periodos_formula','trg_formulacion_inmutable') then
      execute format('grant execute on function %s to authenticated', f.firma);
    end if;
  end loop;
end $$;
