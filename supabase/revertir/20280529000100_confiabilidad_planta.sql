-- Vuelve atrás la migración 20280529000100. No borra información: con conteos registrados se detiene.
do $$ begin
  if exists (select 1 from public.conteos_corte) then raise exception 'Hay conteos físicos registrados: guarde una copia antes de revertir.'; end if;
end $$;
drop function public.confiabilidad_planta();
drop function public.conteo_corte_ver(uuid);
drop function public.conteo_corte_terminar(uuid, text);
drop function public.conteo_corte_anotar(uuid, jsonb);
drop function public.conteo_corte_abrir(timestamptz, text);
create or replace function public.controles_fisicos_silo(p_silo uuid)
 returns table(momento timestamp with time zone, tipo text, fisico_kg numeric)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $function$
  select k.hasta, 'cierre', 0::numeric from public.cierres_lote_silo k where k.silo_id = p_silo and k.anulado_en is null
  union all
  select c.contado_en, 'conteo', c.kg_contado from public.conteos_silo c
   where c.silo_id = p_silo and c.estado in ('ok', 'aprobado')
     and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
$function$;
create or replace function public.turno_origen_produccion(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_silos jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    return jsonb_build_object('aplica', false);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', x ->> 'id', 'nombre', x ->> 'nombre', 'horas', x -> 'marcha_h', 'arranque', x -> 'arranque', 'parada', x -> 'parada',
           'categoria', public.categoria_horas(x ->> 'fuente', (x ->> 'arranque')::timestamptz, public.iot_medicion_oficial((x ->> 'id')::uuid, t.abierto_en)),
           'motivo', h.motivo_sin_reloj) order by x ->> 'nombre'), '[]')
    into v_horas
    from jsonb_array_elements(public.horas_equipos_turno(t.id) -> 'equipos') x
    left join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = (x ->> 'id')::uuid
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  -- Lo que el turno sumó a cada silo y si después hubo un cierre en cero o un conteo.
  select coalesce(jsonb_agg(jsonb_build_object('silo', q.codigo, 'kg', q.kg, 'control', (
           select jsonb_build_object('tipo', c.tipo, 'fecha', c.momento) from public.controles_fisicos_silo(q.silo_id) c
            where c.momento > q.ultimo order by c.momento limit 1)) order by q.codigo), '[]')
    into v_silos
    from (select e.silo_id, s.codigo, sum(e.kg) as kg, max(e.registrado_en) as ultimo
            from public.eventos_turno e join public.silos s on s.id = e.silo_id
           where e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null group by 1, 2) q;
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'silos', v_silos,
    'calculada_kg', (select coalesce(sum((x ->> 'kg')::numeric), 0) from jsonb_array_elements(v_silos) x),
    'exige_reloj', public.control_activo('exigir_arranque_parada'),
    'rechazados', (select coalesce(jsonb_agg(jsonb_build_object('fecha', r.creado_en, 'mensaje', r.mensaje, 'horas', r.horas, 'marcha_desde', r.marcha_desde,
                             'jefe', j.nombre, 'usuario', u.nombre) order by r.creado_en), '[]')
                     from public.cierres_rechazados_turno r left join public.jefes_turno j on j.id = r.jefe_id left join public.usuarios u on u.id = r.registrado_por
                    where r.turno_id = t.id));
end $$;

create or replace function public.produccion_calculada_comprobada()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (
    with sil as (
      select s.id, s.codigo, s.capacidad_kg, round(public.saldo_silo(s.id), 1) as saldo,
             u.momento as b, u.tipo as b_tipo, coalesce(u.fisico_kg, 0) as b_kg, a.momento as a, coalesce(a.fisico_kg, 0) as a_kg
        from public.silos s join public.lineas_planta l on l.id = s.linea_id and l.registro_produccion = 'estimado'
        left join lateral (select * from public.controles_fisicos_silo(s.id) c order by c.momento desc limit 1) u on true
        left join lateral (select * from public.controles_fisicos_silo(s.id) c where c.momento < u.momento order by c.momento desc limit 1) a on true
       where s.activo
    ), mov as (
      select l.silo_id, m.creado_en, m.kg,
             case when m.tipo = 'produccion' or (m.tipo = 'anulacion_envasado' and e.tipo = 'llenado') then 'calculada'
                  when m.tipo in ('consumo', 'anulacion_consumo') then 'envasada'
                  when m.tipo in ('ajuste', 'correccion') then 'libros' else 'otras' end as g
        from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.eventos_turno e on e.id = m.evento_turno_id
       where l.silo_id in (select id from sil)
    ), sumas as (
      select s.id,
             coalesce(sum(m.kg) filter (where g = 'calculada' and (s.b is null or m.creado_en > s.b)), 0) as calc_ab,
             - coalesce(sum(m.kg) filter (where g = 'envasada' and (s.b is null or m.creado_en > s.b)), 0) as env_ab,
             coalesce(sum(m.kg) filter (where g = 'calculada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as calc_c,
             - coalesce(sum(m.kg) filter (where g = 'envasada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as env_c,
             coalesce(sum(m.kg) filter (where g = 'otras' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as otras_c,
             max(m.creado_en) filter (where g = 'envasada' and m.kg < 0) as ult_env
        from sil s left join mov m on m.silo_id = s.id group by s.id
    )
    select coalesce(jsonb_agg(jsonb_build_object('silo_id', s.id, 'silo', s.codigo, 'capacidad_kg', s.capacidad_kg, 'saldo_kg', s.saldo,
             'exceso_kg', case when s.capacidad_kg > 0 and s.saldo > s.capacidad_kg then round(s.saldo - s.capacidad_kg, 1) end,
             'ultimo_envasado', x.ult_env,
             'sin_comprobar', jsonb_build_object('desde', s.b, 'calculada_kg', round(x.calc_ab, 1), 'envasada_kg', round(x.env_ab, 1)),
             'comprobado', case when s.b is not null then jsonb_build_object('desde', s.a, 'hasta', s.b, 'control', s.b_tipo, 'fisico_kg', s.b_kg,
                 'calculada_kg', round(x.calc_c, 1), 'comprobada_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c, 1),
                 'diferencia_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c - x.calc_c, 1)) end) order by s.codigo), '[]')
      from sil s join sumas x on x.id = s.id);
end $$;
drop function public.evidencia_produccion_silo(uuid, timestamptz, timestamptz);
drop function public.saldo_libros_al(uuid, uuid, timestamptz);
drop table public.conteos_corte_partidas;
drop table public.conteos_corte;
