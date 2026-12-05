-- =============================================================================
-- Control de producción · Fase 3b: parte diario (plan y diseño aprobados por
-- Ronald el 2026-12-04)
--
--  * partes_diarios: un parte por día, solo cuando producción lo aprueba. Guarda
--    las tres novedades del día y una copia de las cifras (balance por línea y
--    meta del plan) tal como estaban al aprobar.
--  * aprobar_parte_diario: producción o el administrador. No se aprueba con un
--    turno abierto; aprueba de una vez los turnos cerrados que falten.
--  * reabrir_parte_diario: solo el administrador, con motivo. La copia anterior
--    queda en el historial.
--
-- No modifica datos existentes. Reversión: supabase/revertir/20270327000100_parte_diario.sql
-- =============================================================================
set search_path = public, extensions;

create table public.partes_diarios (
  fecha        date primary key,
  estado       text not null default 'aprobado' check (estado in ('aprobado', 'reabierto')),
  novedades    text[] not null default '{}' check (cardinality(novedades) <= 3),
  copia        jsonb not null,
  aprobado_por uuid references public.usuarios (id) on delete set null,
  aprobado_en  timestamptz not null default now(),
  historial    jsonb not null default '[]'
);
comment on table public.partes_diarios is
  'Parte diario de planta aprobado por producción (F3b). Se escribe solo con aprobar_parte_diario y reabrir_parte_diario.';

alter table public.partes_diarios enable row level security;
create policy partes_diarios_leer on public.partes_diarios for select to authenticated using (public.es_personal());
revoke all on public.partes_diarios from anon;
revoke insert, update, delete on public.partes_diarios from authenticated;

-- p_novedades: hasta 3 textos (los vacíos se descartan). p_metas: {linea_id: kg} del plan, informativo.
create or replace function public.aprobar_parte_diario(p_fecha date, p_novedades text[], p_metas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_nov text[];
  v_abiertos integer;
  v_turnos integer;
  v_aprobados integer;
  p public.partes_diarios;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el parte diario.' using errcode = '42501';
  end if;
  select coalesce(array_agg(btrim(x) order by o), '{}') into v_nov
    from unnest(coalesce(p_novedades, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '';
  if cardinality(v_nov) > 3 then raise exception 'Son hasta tres novedades.'; end if;
  if exists (select 1 from unnest(v_nov) x where length(x) > 300) then
    raise exception 'Cada novedad va hasta 300 letras.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is not null and p.estado = 'aprobado' then raise exception 'El parte de ese día ya está aprobado.'; end if;
  select count(*), count(*) filter (where estado = 'abierto') into v_turnos, v_abiertos
    from public.turnos_planta where fecha = p_fecha;
  if v_turnos = 0 then raise exception 'No hay turnos ese día.'; end if;
  if v_abiertos > 0 then
    raise exception 'Hay % turno% abierto%: ciérrelo% en la tableta antes de aprobar el día.',
      v_abiertos, case when v_abiertos = 1 then '' else 's' end, case when v_abiertos = 1 then '' else 's' end,
      case when v_abiertos = 1 then '' else 's' end;
  end if;

  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now()
   where fecha = p_fecha and estado = 'cerrado';
  get diagnostics v_aprobados = row_count;

  insert into public.partes_diarios (fecha, estado, novedades, copia, aprobado_por, aprobado_en)
  values (p_fecha, 'aprobado', v_nov,
          jsonb_build_object('lineas', public.balance_dia(p_fecha), 'metas', coalesce(p_metas, '{}'), 'turnos', v_turnos),
          auth.uid(), now())
  on conflict (fecha) do update
    set estado = 'aprobado', novedades = excluded.novedades, copia = excluded.copia,
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en;
  return jsonb_build_object('turnos_aprobados', v_aprobados);
end $$;

-- Solo el administrador, con motivo. La copia y la aprobación anteriores pasan al historial.
create or replace function public.reabrir_parte_diario(p_fecha date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.partes_diarios;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador reabre el parte diario.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se reabre el parte.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is null or p.estado <> 'aprobado' then raise exception 'El parte de ese día no está aprobado.'; end if;
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', p.aprobado_en, 'aprobado_por', p.aprobado_por,
                        'novedades', to_jsonb(p.novedades), 'copia', p.copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(), 'motivo', btrim(p_motivo))
   where fecha = p_fecha;
end $$;

revoke execute on function public.aprobar_parte_diario(date, text[], jsonb), public.reabrir_parte_diario(date, text) from public, anon;
grant execute on function public.aprobar_parte_diario(date, text[], jsonb), public.reabrir_parte_diario(date, text) to authenticated;
