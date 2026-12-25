-- Existencias en silos de harina · consulta de gerencia, separada del registro de envasado (que sigue a ciegas).
--   1. ve_existencias_silos(): quién consulta. Administrador y gerencia; producción y planta no, porque son quienes envasan y cuentan.
--   2. existencias_silos_harina(): por silo de harina, el saldo registrado, sus lotes por estado de Calidad, el último control
--      físico y el balance desde ese control (o desde el inicio): inicial + producción + transferencias − envasados ± ajustes.
-- Solo lectura: no cambia saldos, lotes, turnos, envasados, conteos ni controles, y no reparte el exceso de un silo en otro.
-- Con un conteo físico abierto, quien puede contar no recibe los saldos (tampoco el administrador).
-- Reversión: supabase/revertir/20280720000100_existencias_silos_harina.sql

create function public.ve_existencias_silos()
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;
comment on function public.ve_existencias_silos() is 'Consulta gerencial de existencias en silos de harina: administrador y gerencia.';

-- Movimientos de un silo, cada uno a la hora en que ocurrió (no a la que se cargó) y con su clase dentro del balance.
create function public.existencias_silo__movimientos(p_silo uuid)
returns table (ocurrido_en timestamptz, desde timestamptz, registrado_en timestamptz, clase text, kg numeric, evento_id uuid, turno_id uuid, envasado_id uuid, anulado boolean)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with mov as (
    select m.* from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.silo_id = p_silo
  ), ventanas as materialized (
    select t.turno_id, v.desde, v.hasta
      from (select distinct e.turno_id from mov join public.eventos_turno e on e.id = mov.evento_turno_id where e.tipo = 'llenado' and e.asiento_estimado) t
      cross join lateral public.horas_llenado_turno(t.turno_id) v
  )
  select case when e.id is not null then coalesce(w.hasta, m.creado_en)
              when v.id is not null then v.envasado_en
              when k.id is not null then public.hora_cierre_silo(k)
              else coalesce(least(c.medido_en, m.creado_en), m.creado_en) end,
         w.desde, m.creado_en,
         case when m.tipo = 'inventario_inicial' then 'inicial'
              when e.tipo = 'llenado' then 'produccion'
              when e.tipo = 'transferencia' then case when m.kg >= 0 then 'transferencia_recibida' else 'transferencia_realizada' end
              when v.id is not null and m.tipo <> 'ajuste' then 'envasado'
              when e.id is null and v.id is null and m.tipo = 'produccion' then 'produccion'
              else 'ajuste' end,
         m.kg, e.id, e.turno_id, v.id, e.anulado_en is not null or v.anulado_en is not null
    from mov m
    left join public.eventos_turno e on e.id = m.evento_turno_id
    left join ventanas w on w.turno_id = e.turno_id and e.tipo = 'llenado' and e.asiento_estimado
    left join public.envasados_silo v on v.id = m.envasado_silo_id and e.id is null
    left join public.cierres_lote_silo k on k.id = m.cierre_lote_id and e.id is null and v.id is null
    left join public.conteos_silo c on c.id = m.conteo_silo_id and e.id is null and v.id is null and k.id is null
$$;

create function public.existencias_silos_harina()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  s record;
  c record;
  b record;
  v_silos jsonb := '[]';
  v_conteo timestamptz;
  v_saldo numeric;
  v_libros numeric;
  v_prox jsonb;
begin
  if not public.ve_existencias_silos() then
    raise exception 'Las existencias en silos las consultan gerencia y el administrador.' using errcode = '42501';
  end if;
  -- Conteo a ciegas: mientras hay un conteo físico abierto, quien puede contar no recibe saldos.
  select k.corte into v_conteo from public.conteos_corte k where k.estado = 'abierto';
  if v_conteo is not null and public.opera_planta() then
    return jsonb_build_object('calculado_en', now(), 'conteo_abierto', v_conteo, 'silos', null);
  end if;

  for s in select x.id, x.codigo, x.nombre, x.capacidad_kg from public.silos x where x.activo and public.es_silo_harina(x.id) order by x.codigo loop
    v_saldo := round(public.saldo_silo(s.id), 1);
    select f.momento, f.tipo, f.fisico_kg into c from public.controles_fisicos_silo(s.id) f order by f.momento desc limit 1;
    if c.tipo = 'cierre' then
      select public.hora_cierre_silo(k) into c.momento from public.cierres_lote_silo k where k.silo_id = s.id and k.anulado_en is null order by k.hasta desc limit 1;
    end if;
    v_libros := case when c.momento is not null then round(public.saldo_silo_a_la_hora(s.id, c.momento), 1) end;

    -- Balance desde el último control físico. Un turno que estaba llenando el silo a esa hora se cuenta por partes,
    -- igual que en saldo_silo_a_la_hora. «cuadra» compara los movimientos con el saldo de los lotes: son dos cuentas distintas.
    with m as materialized (select * from public.existencias_silo__movimientos(s.id)),
    p as (
      select q.*, case when c.momento is null then 1
                       when q.ocurrido_en <= c.momento then 0
                       when q.desde < c.momento and t.previo is not null and t.total <> 0 then 1 - t.previo / t.total
                       else 1 end as parte
        from m q
        left join lateral (
          select public.saldo_silo_a_la_hora(s.id, c.momento) - public.saldo_silo_a_la_hora(s.id, c.momento, q.turno_id) as previo,
                 (select sum(z.kg) from m z where z.turno_id = q.turno_id and z.clase = 'produccion') as total
           where q.clase = 'produccion' and q.desde < c.momento and q.ocurrido_en > c.momento) t on true
    )
    select round(coalesce(sum(kg * (1 - parte)) filter (where clase <> 'inicial'), 0) + coalesce(sum(kg) filter (where clase = 'inicial'), 0), 1) as inicial,
           round(coalesce(sum(kg * parte) filter (where clase = 'produccion'), 0), 1) as produccion,
           round(coalesce(sum(kg * parte) filter (where clase = 'transferencia_recibida'), 0), 1) as recibidas,
           round(coalesce(-sum(kg * parte) filter (where clase = 'envasado'), 0), 1) as envasados,
           round(coalesce(-sum(kg * parte) filter (where clase = 'transferencia_realizada'), 0), 1) as realizadas,
           round(coalesce(sum(kg * parte) filter (where clase = 'ajuste'), 0), 1) as ajustes,
           round(coalesce(sum(kg), 0), 1) as suma, count(*) as movimientos,
           count(*) filter (where parte > 0 and not anulado) as posteriores
      into b from p;

    select jsonb_build_object('abierto', x ->> 'abierto' = 'true', 'texto', x ->> 'texto') into v_prox from public.turno_pendiente_silo(s.id, now()) x where x is not null;

    v_silos := v_silos || jsonb_build_object(
      'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'capacidad_kg', s.capacidad_kg, 'saldo_kg', v_saldo, 'movimientos', b.movimientos,
      'control', case when c.momento is not null then jsonb_build_object('en', c.momento, 'tipo', c.tipo, 'fisico_kg', round(c.fisico_kg, 1), 'libros_kg', v_libros,
                                                                         'posteriores', b.posteriores, 'tolerancia_pct', public.tolerancia_conteo_silo(s.id)) end,
      'conteo_por_aprobar', (select jsonb_build_object('en', coalesce(q.medido_en, q.contado_en), 'contado_kg', q.kg_contado, 'sistema_kg', q.kg_sistema)
                               from public.conteos_silo q where q.silo_id = s.id and q.estado = 'por_aprobar' and (c.momento is null or q.contado_en > c.momento) order by q.contado_en desc limit 1),
      'balance', jsonb_build_object('desde', c.momento, 'inicial_kg', b.inicial, 'produccion_kg', b.produccion, 'recibidas_kg', b.recibidas, 'envasados_kg', b.envasados,
                                    'realizadas_kg', b.realizadas, 'ajustes_kg', b.ajustes, 'suma_kg', b.suma),
      'turno_pendiente', v_prox,
      'lotes', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion, 'estado', l.estado, 'saldo_kg', l.saldo_kg,
                                   'sin_control_kg', case when l.estado = 'liberado' and public.lote_controles_por_repetir(l.id) is not null
                                                          then least(l.saldo_kg, (select g.kg from public.lote_agregado_tras_liberar(l.id) g)) else 0 end)
                                 order by l.fecha_produccion, l.creado_en, l.codigo)
                           from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
      'ultimo_ingreso', (select jsonb_build_object('en', q.ocurrido_en, 'registrado_en', q.registrado_en, 'kg', q.kg, 'turno_id', q.turno_id)
                           from public.existencias_silo__movimientos(s.id) q where q.clase in ('produccion', 'transferencia_recibida') and q.kg > 0 and not q.anulado
                          order by q.ocurrido_en desc, q.registrado_en desc limit 1),
      'ultimo_envasado', (select jsonb_build_object('en', v.envasado_en, 'registrado_en', v.registrado_en, 'kg', v.kg, 'unidades', v.unidades, 'presentacion', v.presentacion)
                            from public.envasados_silo v where v.silo_id = s.id and v.anulado_en is null order by v.envasado_en desc limit 1),
      'detalle', coalesce((select jsonb_agg(to_jsonb(d) order by d.en desc, d.registrado_en desc) from (
                    select q.ocurrido_en as en, max(q.registrado_en) as registrado_en, q.clase, round(sum(q.kg), 1) as kg, q.turno_id, q.envasado_id
                      from public.existencias_silo__movimientos(s.id) q where not q.anulado
                     group by q.ocurrido_en, q.clase, q.turno_id, q.envasado_id, case when q.turno_id is null and q.envasado_id is null then q.registrado_en end
                    having abs(sum(q.kg)) >= 0.05 order by 1 desc, 2 desc limit 40) d), '[]'));
  end loop;
  return jsonb_build_object('calculado_en', now(), 'conteo_abierto', v_conteo, 'silos', v_silos);
end $$;
comment on function public.existencias_silos_harina() is 'Consulta gerencial de los silos de harina. Solo lectura; con un conteo abierto no entrega saldos a quien puede contar.';

revoke all on function public.ve_existencias_silos(), public.existencias_silo__movimientos(uuid), public.existencias_silos_harina() from public, anon, authenticated;
grant execute on function public.ve_existencias_silos(), public.existencias_silos_harina() to authenticated;
