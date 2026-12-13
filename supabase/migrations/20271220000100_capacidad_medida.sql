-- Etapa 3 · Capacidad medida por línea (toneladas libres a 30 días).
--
-- capacidad_medida_lineas(): por cada línea activa, los últimos 10 turnos APROBADOS, los kg producidos
-- (envasado + transferencia al silo, sin lo anulado), las horas efectivas con la misma regla de
-- datos_costo_turnos (20271210000100: horas programadas del turno menos los minutos de parada) y los kg/h
-- medidos junto a la capacidad cargada. medida = true solo con 10 turnos aprobados.
-- No expone costos, consumos por silo ni nombres de personas. La lee quien lee la planta (lee_planta()),
-- también comercial: solo kg, horas y kg/h.
--
-- Solo lectura: no cambia datos. Reversible: revertir/20271220000100_capacidad_medida.sql.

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
