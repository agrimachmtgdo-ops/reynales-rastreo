-- Control de producción · T3c: arreglos pendientes del plan T3 (aprobado 2026-12-04).
--
--  1. Se quita etapas_planta.tolerancia_pct: sin uso desde T1a (la tolerancia es por línea) y ya fuera de
--     Catálogos desde T2c. Sus valores se guardan antes en respaldo_tolerancia_etapas para poder volver atrás.
--  2. Al anular un envasado que entró al lote retenido después de una limpieza de alérgeno (T2b), se descuentan
--     sus sacos de unidades_retenidas; si era la última limpieza de la línea, vuelve a juntar sacos hasta completar.
--  3. Aviso en el turno cuando a su jefe le desbloquearon el PIN en las últimas 24 horas (quién y cuándo).
--
-- Reversible: revertir/20270504000100_arreglos_t3c.sql (vuelve la columna con sus valores).

-- 1 ---------------------------------------------------------------------------
create table public.respaldo_tolerancia_etapas (
  etapa_id       uuid primary key,
  tolerancia_pct numeric(5, 2),
  guardado_en    timestamptz not null default now()
);
comment on table public.respaldo_tolerancia_etapas is 'T3c: valores de etapas_planta.tolerancia_pct antes de quitar la columna (para la reversión).';
alter table public.respaldo_tolerancia_etapas enable row level security;
revoke all on public.respaldo_tolerancia_etapas from anon, authenticated;
insert into public.respaldo_tolerancia_etapas (etapa_id, tolerancia_pct)
select id, tolerancia_pct from public.etapas_planta where tolerancia_pct is not null
on conflict (etapa_id) do update set tolerancia_pct = excluded.tolerancia_pct;
alter table public.etapas_planta drop column tolerancia_pct;

-- 2 ---------------------------------------------------------------------------
create or replace function public.trg_retenido_al_anular()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  lim public.limpiezas_alergeno;
begin
  if new.tipo <> 'envasado' or new.anulado_en is null or old.anulado_en is not null or new.lote_id is null then
    return null;
  end if;
  select * into lim from public.limpiezas_alergeno where lote_retenido_id = new.lote_id for update;
  if lim.id is null then return null; end if;
  update public.limpiezas_alergeno
     set unidades_retenidas = greatest(unidades_retenidas - coalesce(new.unidades, 0), 0),
         -- Solo la última limpieza de la línea vuelve a juntar sacos; una anterior ya quedó cerrada por otra.
         completa = case
           when exists (select 1 from public.limpiezas_alergeno x
                         where x.linea_id = lim.linea_id and x.registrado_en > lim.registrado_en) then true
           when (select presentacion from public.lotes_producidos where id = new.lote_id) = 'granel' then completa
           else greatest(unidades_retenidas - coalesce(new.unidades, 0), 0) >= sacos_retenidos end
   where id = lim.id;
  return null;
end $$;
create trigger eventos_turno_retenido_al_anular after update of anulado_en on public.eventos_turno
  for each row execute function public.trg_retenido_al_anular();
revoke execute on function public.trg_retenido_al_anular() from public, anon, authenticated;

-- 3 ---------------------------------------------------------------------------
create or replace function public.pin_desbloqueado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r jsonb;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select jsonb_build_object('jefe', j.nombre, 'por', u.nombre, 'en', j.pin_desbloqueado_en)
    into r
    from public.turnos_planta t
    join public.jefes_turno j on j.id in (t.jefe_apertura_id, t.jefe_cierre_id)
    left join public.usuarios u on u.id = j.pin_desbloqueado_por
   where t.id = p_turno and j.pin_desbloqueado_en > now() - interval '24 hours'
   order by j.pin_desbloqueado_en desc
   limit 1;
  return r;
end $$;
revoke execute on function public.pin_desbloqueado_turno(uuid) from public, anon;
grant execute on function public.pin_desbloqueado_turno(uuid) to authenticated;
