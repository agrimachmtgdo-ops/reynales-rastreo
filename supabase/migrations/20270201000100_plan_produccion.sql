-- Plan de producción P1: parámetros de planificación por producto y paradas de planta.
-- Aprobado por Ronald 2026-12-02: capacidad, días hasta liberar y stock de seguridad editables por producto
-- (145 / 150 t/día son solo valores iniciales); la planta trabaja todos los días salvo las paradas marcadas
-- (algunos domingos, feriados, mantenimiento).
-- Reversión: supabase/revertir/20270201000100_plan_produccion.sql

alter table public.productos
  add column if not exists se_planifica boolean not null default false,
  add column if not exists capacidad_kg_dia numeric(12,1) check (capacidad_kg_dia is null or capacidad_kg_dia > 0),
  add column if not exists dias_liberacion smallint not null default 0 check (dias_liberacion between 0 and 30),
  add column if not exists stock_seguridad_kg numeric(12,1) not null default 0 check (stock_seguridad_kg >= 0);

comment on column public.productos.se_planifica is 'Aparece en el Plan de producción.';
comment on column public.productos.capacidad_kg_dia is 'Lo máximo que la planta produce de este producto en un día (kg). NULL = sin límite.';
comment on column public.productos.dias_liberacion is 'Días desde que se produce hasta que el lote se puede cargar (análisis y liberación).';
comment on column public.productos.stock_seguridad_kg is 'Lo mínimo que debe quedar liberado (kg). El plan sugiere producir para no bajar de aquí.';

-- Valores iniciales del plan aprobado (se cambian en Catálogos → Productos).
update public.productos
   set se_planifica = true, capacidad_kg_dia = 145000, dias_liberacion = 3, stock_seguridad_kg = 29000
 where nombre = 'Harina Integral' and producto_base_id is null and not se_planifica;
update public.productos
   set se_planifica = true, capacidad_kg_dia = 150000, dias_liberacion = 1, stock_seguridad_kg = 29000
 where nombre = 'Soya en grano' and producto_base_id is null and not se_planifica;

-- Días sin producción. El plan no sugiere producir en ellos.
create table if not exists public.paradas_planta (
  id          uuid primary key default gen_random_uuid(),
  fecha       date not null unique,
  motivo      text not null check (length(trim(motivo)) between 1 and 120),
  creado_por  uuid references public.usuarios(id) on delete set null default auth.uid(),
  creado_en   timestamptz not null default now()
);
comment on table public.paradas_planta is 'Días en que la planta no produce (algunos domingos, feriados, mantenimiento).';

alter table public.paradas_planta enable row level security;
drop policy if exists paradas_planta_leer on public.paradas_planta;
drop policy if exists paradas_planta_crear on public.paradas_planta;
drop policy if exists paradas_planta_borrar on public.paradas_planta;
create policy paradas_planta_leer on public.paradas_planta for select to authenticated using (public.es_personal());
create policy paradas_planta_crear on public.paradas_planta for insert to authenticated
  with check (public.puede_registrar_lotes() or public.es_administrador());
create policy paradas_planta_borrar on public.paradas_planta for delete to authenticated
  using (public.puede_registrar_lotes() or public.es_administrador());

revoke all on public.paradas_planta from anon;
grant select, insert, delete on public.paradas_planta to authenticated;
