-- =============================================================================
-- Ficha técnica de la soya · Fase 3 (entrega 1): número del Certificado de análisis (COA)
-- (diseño «Certificado de análisis (COA) - v1 lote», aprobado por Ronald el 2026-12-03)
--
--  * coa_lotes: un número correlativo por año (COA-2026-0001) por lote, asignado la
--    primera vez que el lote queda liberado. Si después se retiene y se vuelve a liberar,
--    conserva su número. El contenido del COA se arma en el panel con los análisis del lote.
--  * Los lotes ya liberados por calidad reciben su número en el orden en que se liberaron.
--    El inventario inicial (entró liberado, sin análisis) no recibe número.
--
-- No cambia ni borra datos existentes. Reversión: supabase/revertir/20270218000100_coa_lote.sql
-- =============================================================================
set search_path = public, extensions;

create table public.coa_lotes (
  lote_id     uuid primary key references public.lotes_producidos (id) on delete cascade,
  anio        integer not null check (anio between 2024 and 2100),
  correlativo integer not null check (correlativo > 0),
  numero      text generated always as ('COA-' || anio::text || '-' || lpad(correlativo::text, 4, '0')) stored,
  emitido_en  timestamptz not null default now(),
  emitido_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  unique (anio, correlativo)
);
comment on table public.coa_lotes is 'Número del Certificado de análisis de cada lote liberado (correlativo por año).';

alter table public.coa_lotes enable row level security;
create policy coa_lotes_leer on public.coa_lotes for select to authenticated using (public.es_personal());
revoke all on public.coa_lotes from anon;
revoke insert, update, delete on public.coa_lotes from authenticated;

-- Asigna el número (si el lote aún no tiene). El año es el de La Paz en el momento de liberar.
create or replace function public.asignar_coa(p_lote uuid, p_en timestamptz default now(), p_por uuid default auth.uid())
returns text language plpgsql security definer
set search_path = public as $$
declare
  v_anio integer := extract(year from p_en at time zone 'America/La_Paz')::integer;
  v_numero text;
begin
  select numero into v_numero from public.coa_lotes where lote_id = p_lote;
  if v_numero is not null then return v_numero; end if;
  -- Un número a la vez por año: evita dos lotes con el mismo correlativo.
  perform pg_advisory_xact_lock(hashtext('coa_lotes'), v_anio);
  insert into public.coa_lotes (lote_id, anio, correlativo, emitido_en, emitido_por)
  values (p_lote, v_anio,
          coalesce((select max(correlativo) from public.coa_lotes where anio = v_anio), 0) + 1,
          p_en, p_por)
  on conflict (lote_id) do nothing;
  select numero into v_numero from public.coa_lotes where lote_id = p_lote;
  return v_numero;
end $$;
revoke execute on function public.asignar_coa(uuid, timestamptz, uuid) from public, anon, authenticated;

-- Al liberar (cualquier cambio de estado a «liberado»).
create or replace function public.coa_al_liberar()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.estado_nuevo = 'liberado' then
    perform public.asignar_coa(new.lote_id, new.creado_en, new.registrado_por);
  end if;
  return new;
end $$;
revoke execute on function public.coa_al_liberar() from public, anon, authenticated;

create trigger cambios_estado_lote_coa
  after insert on public.cambios_estado_lote
  for each row execute function public.coa_al_liberar();

-- Lotes ya liberados por calidad: número en el orden de su primera liberación.
do $$
declare r record;
begin
  for r in
    select * from (
      select distinct on (c.lote_id) c.lote_id, c.creado_en, c.registrado_por
        from public.cambios_estado_lote c
        join public.lotes_producidos l on l.id = c.lote_id and l.estado = 'liberado'
       where c.estado_nuevo = 'liberado'
       order by c.lote_id, c.creado_en) x
     order by x.creado_en
  loop
    perform public.asignar_coa(r.lote_id, r.creado_en, r.registrado_por);
  end loop;
end $$;
