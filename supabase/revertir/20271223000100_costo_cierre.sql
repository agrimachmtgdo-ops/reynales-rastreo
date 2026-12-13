-- Revierte 20271223000100_costo_cierre: quita la tabla de costos de cierre y sus funciones, y devuelve
-- capacidad_medida_lineas() a la versión de 20271220000100 (sin fuente ni corte). Se detiene si ya hay costos
-- aprobados, para no perder un costo con respaldo por error.
do $$ begin
  if exists (select 1 from public.costos_cierre where estado in ('aprobado', 'reemplazado')) then
    raise exception 'Hay costos de cierre aprobados: la reversión los borraría. Guárdelos antes de revertir.';
  end if;
end $$;
drop function if exists public.datos_mes_costo(uuid, uuid, date);
drop function if exists public.piso_frente_costo();
drop function if exists public.costo_cierre_vigente(uuid, uuid);
drop function if exists public.aprobar_costo_cierre(uuid, boolean, text);
drop function if exists public.conciliar_costo_cierre(uuid, boolean, text);
drop function if exists public.cargar_costo_cierre(date, uuid, uuid, numeric, numeric, numeric, numeric, numeric, numeric, numeric, numeric, text);
drop function if exists public.es_admin_costo();
drop table if exists public.costos_cierre;

-- capacidad_medida_lineas() como en 20271220000100_capacidad_medida.sql.
drop function if exists public.capacidad_medida_lineas();
create or replace function public.capacidad_medida_lineas()
returns table (
  linea_id        uuid,
  linea           text,
  producto_id     uuid,
  turnos          integer,
  kg_producidos   numeric,
  horas_efectivas numeric,
  kg_h_medido     numeric,
  capacidad_kg_h  numeric,
  medida          boolean
)
language plpgsql stable security definer set search_path = public
as $$
#variable_conflict use_column
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
  with ult as (
    select x.* from (
      select t.id, t.linea_id, t.cerrado_en,
             coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin,
             row_number() over (partition by t.linea_id
                                order by t.fecha desc, coalesce(t.hora_inicio, tp.hora_inicio) desc nulls last, t.abierto_en desc) as n
        from public.turnos_planta t
        left join public.turnos_plantilla tp on tp.id = t.turno_id
       where t.estado = 'aprobado'
    ) x where x.n <= 10
  ),
  por_turno as (
    select u.id, u.linea_id,
           case when u.ini is not null and u.fin is not null
                then extract(epoch from (u.fin - u.ini + case when u.fin <= u.ini then interval '24 hours' else interval '0' end)) / 3600
                else 0 end as h_prog,
           (select coalesce(sum(coalesce(e.minutos,
                     ceil(extract(epoch from (coalesce(e.parada_fin, u.cerrado_en) - e.parada_inicio)) / 60)::integer)), 0)
              from public.eventos_turno e
             where e.turno_id = u.id and e.tipo = 'parada' and e.anulado_en is null) as min_par,
           (select coalesce(sum(e.kg), 0)
              from public.eventos_turno e
             where e.turno_id = u.id and e.tipo in ('envasado', 'transferencia') and e.anulado_en is null) as kg
      from ult u
  ),
  tot as (
    select p.linea_id, count(*)::integer as n, sum(p.kg) as kg,
           sum(p.h_prog) as h_prog, sum(p.min_par) as min_par
      from por_turno p
     group by p.linea_id
  )
  select l.id, l.nombre, l.producto_id,
         coalesce(t.n, 0),
         coalesce(t.kg, 0),
         round(greatest(coalesce(t.h_prog, 0) - coalesce(t.min_par, 0) / 60.0, 0), 2),
         case when coalesce(t.h_prog, 0) - coalesce(t.min_par, 0) / 60.0 > 0
              then round(t.kg / (t.h_prog - t.min_par / 60.0), 1) end,
         l.capacidad_kg_h,
         coalesce(t.n, 0) >= 10
    from public.lineas_planta l
    left join tot t on t.linea_id = l.id
   where l.activo
   order by l.orden, l.nombre;
end $$;

comment on function public.capacidad_medida_lineas() is
  'Etapa 3: kg/h medidos de los últimos 10 turnos aprobados por línea activa (envasado + transferencia ÷ horas efectivas) frente a la capacidad cargada. Sin costos ni personas.';

revoke execute on function public.capacidad_medida_lineas() from public, anon;
grant execute on function public.capacidad_medida_lineas() to authenticated;
