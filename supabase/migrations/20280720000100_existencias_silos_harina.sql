-- Existencias en silos de harina · consulta de gerencia, separada del registro de envasado (que sigue a ciegas).
--   1. ve_existencias_silos(): quién consulta. Administrador y gerencia; producción y planta no, porque son quienes envasan y cuentan.
--   2. existencias_silos_harina(): por silo de harina, el saldo registrado, sus lotes por estado de Calidad, el último control
--      físico y el balance desde ese control (o desde el inicio): inicial + producción + transferencias − envasados ± ajustes.
--      Con p_corte, los saldos a esa fecha y hora (sin lotes: su Calidad de entonces no se puede afirmar).
--   3. conteo_silos(): a quien puede contar, un silo de harina sin contar en la semana le llega sin el saldo del sistema.
-- La capacidad se informa como provisional: todavía no hay una medición que la compruebe.
-- No cambia saldos, lotes, turnos, envasados, conteos, capacidades ni controles, y no reparte el exceso de un silo en otro.
-- Con un conteo físico abierto, quien puede contar no recibe los saldos (tampoco el administrador).
-- Reversión: supabase/revertir/20280720000100_existencias_silos_harina.sql

create function public.ve_existencias_silos()
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;
comment on function public.ve_existencias_silos() is 'Consulta gerencial de existencias en silos de harina: administrador y gerencia.';

-- Movimientos de un silo, cada uno a la hora en que ocurrió (no a la que se cargó), con su clase dentro del balance y
-- los kilos que ya habían ocurrido a la hora p_en (un turno a medias entra por partes).
create function public.existencias_silo__movimientos(p_silo uuid, p_en timestamptz)
returns table (id uuid, ocurrido_en timestamptz, desde timestamptz, registrado_en timestamptz, clase text, kg numeric, evento_id uuid, turno_id uuid, envasado_id uuid, anulado boolean, hasta_en numeric)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with mov as (
    select m.* from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.silo_id = p_silo
  ), ventanas as materialized (
    select t.turno_id, v.desde, v.hasta
      from (select distinct e.turno_id from mov join public.eventos_turno e on e.id = mov.evento_turno_id where e.tipo = 'llenado' and e.asiento_estimado) t
      cross join lateral public.horas_llenado_turno(t.turno_id) v
  ), q as (
  select m.id, case when e.id is not null then coalesce(w.hasta, m.creado_en)
              when v.id is not null then v.envasado_en
              when k.id is not null then public.hora_cierre_silo(k)
              else coalesce(least(c.medido_en, m.creado_en), m.creado_en) end as ocurrido_en,
         w.desde, m.creado_en as registrado_en,
         case when m.tipo = 'inventario_inicial' then 'inicial'
              when e.tipo = 'llenado' then 'produccion'
              when e.tipo = 'transferencia' then case when m.kg >= 0 then 'transferencia_recibida' else 'transferencia_realizada' end
              when v.id is not null and m.tipo <> 'ajuste' then 'envasado'
              when e.id is null and v.id is null and m.tipo = 'produccion' then 'produccion'
              else 'ajuste' end as clase,
         m.kg, e.id as evento_id, e.turno_id, v.id as envasado_id, e.anulado_en is not null or v.anulado_en is not null as anulado
    from mov m
    left join public.eventos_turno e on e.id = m.evento_turno_id
    left join ventanas w on w.turno_id = e.turno_id and e.tipo = 'llenado' and e.asiento_estimado
    left join public.envasados_silo v on v.id = m.envasado_silo_id and e.id is null
    left join public.cierres_lote_silo k on k.id = m.cierre_lote_id and e.id is null and v.id is null
    left join public.conteos_silo c on c.id = m.conteo_silo_id and e.id is null and v.id is null and k.id is null
  ), medio as (  -- Turnos que a esa hora estaban llenando el silo: cuánto habían puesto, igual que en saldo_silo_a_la_hora.
    select x.turno_id, x.total, public.saldo_silo_a_la_hora(p_silo, p_en) - public.saldo_silo_a_la_hora(p_silo, p_en, x.turno_id) as previo
      from (select q.turno_id, sum(q.kg) as total from q where q.clase = 'produccion' and q.desde < p_en and q.ocurrido_en > p_en group by 1) x
  )
  select q.*, case when p_en is null then 0 when q.ocurrido_en <= p_en then q.kg when z.total <> 0 then q.kg * z.previo / z.total else 0 end
    from q left join medio z on z.turno_id = q.turno_id and q.clase = 'produccion'
$$;

create function public.existencias_silos_harina(p_corte timestamptz default null)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  s record;
  c record;
  b record;
  v_silos jsonb := '[]';
  v_conteo timestamptz;
  v_saldo numeric;
  v_libros numeric;
  v_comprobado boolean;
  v_prox jsonb;
  v_en timestamptz := coalesce(p_corte, now());
  v_lleno jsonb;
begin
  if not public.ve_existencias_silos() then
    raise exception 'Las existencias en silos las consultan gerencia y el administrador.' using errcode = '42501';
  end if;
  if p_corte > now() then raise exception 'La fecha y hora de la consulta no puede ser futura.'; end if;
  -- Conteo a ciegas: mientras hay un conteo físico abierto, quien puede contar no recibe saldos.
  select k.corte into v_conteo from public.conteos_corte k where k.estado = 'abierto';
  if v_conteo is not null and public.opera_planta() then
    return jsonb_build_object('calculado_en', now(), 'conteo_abierto', v_conteo, 'silos', null);
  end if;

  for s in select x.id, x.codigo, x.nombre, x.capacidad_kg, (select p.nombre from public.productos p where p.id = x.producto_id) as producto from public.silos x where x.activo and public.es_silo_harina(x.id) order by x.codigo loop
    v_saldo := round(case when p_corte is null then public.saldo_silo(s.id) else public.saldo_silo_a_la_hora(s.id, p_corte) end, 1);
    select f.momento, f.tipo, f.fisico_kg into c from public.controles_fisicos_silo(s.id) f where f.momento <= v_en order by f.momento desc limit 1;
    -- Un silo «declarado vacío» al envasar no es un vacío comprobado: solo lo es con su comprobación física.
    v_comprobado := c.tipo = 'conteo';
    if c.tipo = 'cierre' then
      select public.hora_cierre_silo(k), to_jsonb(k) ->> 'comprobacion' is not null into c.momento, v_comprobado from public.cierres_lote_silo k where k.silo_id = s.id and k.anulado_en is null and k.hasta <= v_en order by k.hasta desc limit 1;
    end if;
    v_libros := case when c.momento is not null then round(public.saldo_silo_a_la_hora(s.id, c.momento), 1) end;

    -- Balance entre el último control físico (o el inicio) y la hora de la consulta. «suma_kg» viene de los movimientos y
    -- «saldo_kg» de los lotes: son dos cuentas distintas y tienen que coincidir.
    with p as (
      select f.clase, f.kg, f.anulado, coalesce(i.hasta_en, 0) as antes, (case when p_corte is null then f.kg else f.hasta_en end) as hasta
        from public.existencias_silo__movimientos(s.id, p_corte) f
        left join public.existencias_silo__movimientos(s.id, c.momento) i on i.id = f.id
    )
    select round(coalesce(sum(antes) filter (where clase <> 'inicial'), 0) + coalesce(sum(hasta) filter (where clase = 'inicial'), 0), 1) as inicial,
           round(coalesce(sum(hasta - antes) filter (where clase = 'produccion'), 0), 1) as produccion,
           round(coalesce(sum(hasta - antes) filter (where clase = 'transferencia_recibida'), 0), 1) as recibidas,
           round(coalesce(-sum(hasta - antes) filter (where clase = 'envasado'), 0), 1) as envasados,
           round(coalesce(-sum(hasta - antes) filter (where clase = 'transferencia_realizada'), 0), 1) as realizadas,
           round(coalesce(sum(hasta - antes) filter (where clase = 'ajuste'), 0), 1) as ajustes,
           round(coalesce(sum(hasta), 0), 1) as suma, count(*) as movimientos,
           count(*) filter (where abs(hasta - antes) > 0.05 and not anulado) as posteriores
      into b from p;

    select jsonb_build_object('abierto', x ->> 'abierto' = 'true', 'texto', x ->> 'texto') into v_prox from public.turno_pendiente_silo(s.id, v_en) x where x is not null;

    v_silos := v_silos || jsonb_build_object(
      'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'producto', s.producto, 'capacidad_kg', s.capacidad_kg, 'capacidad_tipo', 'provisional', 'saldo_kg', v_saldo, 'movimientos', b.movimientos,
      'control', case when c.momento is not null then jsonb_build_object('en', c.momento, 'tipo', c.tipo, 'comprobado', v_comprobado, 'fisico_kg', round(c.fisico_kg, 1), 'libros_kg', v_libros,
                                                                         'posteriores', b.posteriores, 'tolerancia_pct', public.tolerancia_conteo_silo(s.id)) end,
      'conteo_por_aprobar', (select jsonb_build_object('en', coalesce(q.medido_en, q.contado_en), 'contado_kg', q.kg_contado, 'sistema_kg', q.kg_sistema)
                               from public.conteos_silo q where q.silo_id = s.id and q.estado = 'por_aprobar' and q.contado_en <= v_en and (c.momento is null or q.contado_en > c.momento) order by q.contado_en desc limit 1),
      'balance', jsonb_build_object('desde', c.momento, 'inicial_kg', b.inicial, 'produccion_kg', b.produccion, 'recibidas_kg', b.recibidas, 'envasados_kg', b.envasados,
                                    'realizadas_kg', b.realizadas, 'ajustes_kg', b.ajustes, 'suma_kg', b.suma),
      'turno_pendiente', v_prox,
      'lotes', case when p_corte is null then coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion, 'estado', l.estado, 'saldo_kg', l.saldo_kg,
                                   'sin_control_kg', case when l.estado = 'liberado' and public.lote_controles_por_repetir(l.id) is not null
                                                          then least(l.saldo_kg, (select g.kg from public.lote_agregado_tras_liberar(l.id) g)) else 0 end)
                                 order by l.fecha_produccion, l.creado_en, l.codigo)
                           from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]') end,
      'ultimo_ingreso', (select jsonb_build_object('en', q.ocurrido_en, 'registrado_en', q.registrado_en, 'kg', q.kg, 'turno_id', q.turno_id)
                           from public.existencias_silo__movimientos(s.id, null) q where q.ocurrido_en <= v_en and q.clase in ('produccion', 'transferencia_recibida') and q.kg > 0 and not q.anulado
                          order by q.ocurrido_en desc, q.registrado_en desc limit 1),
      'ultimo_envasado', (select jsonb_build_object('en', v.envasado_en, 'registrado_en', v.registrado_en, 'kg', v.kg, 'unidades', v.unidades, 'presentacion', v.presentacion)
                            from public.envasados_silo v where v.silo_id = s.id and v.anulado_en is null and v.envasado_en <= v_en order by v.envasado_en desc limit 1),
      'detalle', coalesce((select jsonb_agg(to_jsonb(d) order by d.en desc, d.registrado_en desc) from (
                    select q.ocurrido_en as en, max(q.registrado_en) as registrado_en, q.clase, round(sum(q.kg), 1) as kg, q.turno_id, q.envasado_id
                      from public.existencias_silo__movimientos(s.id, null) q where not q.anulado and q.ocurrido_en <= v_en
                     group by q.ocurrido_en, q.clase, q.turno_id, q.envasado_id, case when q.turno_id is null and q.envasado_id is null then q.registrado_en end
                    having abs(sum(q.kg)) >= 0.05 order by 1 desc, 2 desc limit 40) d), '[]'));
  end loop;
  -- Turno en marcha: la harina entra al primer silo con lugar, en el orden físico de los códigos.
  if p_corte is null then
    select jsonb_build_object('turno_id', t.id, 'desde', t.abierto_en,
                              'silo_id', (select x ->> 'id' from jsonb_array_elements(v_silos) x
                                           where (x ->> 'capacidad_kg')::numeric is null or (x ->> 'saldo_kg')::numeric < (x ->> 'capacidad_kg')::numeric order by x ->> 'codigo' limit 1)) into v_lleno
      from public.turnos_planta t join public.lineas_planta li on li.id = t.linea_id and li.registro_produccion = 'estimado'
     where t.estado = 'abierto' order by t.abierto_en desc limit 1;
  end if;
  return jsonb_build_object('calculado_en', v_en, 'corte', p_corte, 'conteo_abierto', v_conteo, 'produccion_en_curso', v_lleno, 'silos', v_silos);
end $$;
comment on function public.existencias_silos_harina(timestamptz) is 'Consulta gerencial de los silos de harina. Solo lectura; con un conteo abierto no entrega saldos a quien puede contar.';

-- Conteo semanal: a ciegas también desde el servidor -------------------------------------------------------------------
create function public.conteo_silo_a_ciegas(p_silo uuid, p_lunes date)
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.opera_planta() and public.es_silo_harina(p_silo)
     and not exists (select 1 from public.conteos_silo c where c.silo_id = p_silo and c.semana = p_lunes and c.estado <> 'recontar' and not public.conteo_silo_superado(c))
$$;
comment on function public.conteo_silo_a_ciegas(uuid, date) is 'Silo de harina sin contar en la semana, visto por quien puede contarlo (también el administrador): el saldo se muestra después de registrar el conteo.';
do $do$
declare v text := pg_get_functiondef('public.conteo_silos(date)'::regprocedure); r text[];
begin
  foreach r slice 1 in array array[
    array[$a$'saldo_kg', public.saldo_silo(s.id),$a$, $a$'a_ciegas', public.conteo_silo_a_ciegas(s.id, v_lunes), 'saldo_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then public.saldo_silo(s.id) end,$a$],
    array[$a$'saldo_kg', l.saldo_kg, 'estado', l.estado)$a$, $a$'saldo_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then l.saldo_kg end, 'estado', l.estado)$a$],
    array[$a$'desde_cierre', public.resumen_cierre_lote(s.id),$a$, $a$'desde_cierre', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then public.resumen_cierre_lote(s.id) end,$a$],
    array[$a$jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema,$a$, $a$jsonb_build_object('id', c.id, 'kg_sistema', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.kg_sistema end,$a$],
    array[$a$'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,$a$, $a$'diferencia_kg', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.diferencia_kg end, 'diferencia_pct', case when not public.conteo_silo_a_ciegas(s.id, v_lunes) then c.diferencia_pct end, 'estado', c.estado,$a$]] loop
    if (length(v) - length(replace(v, r[1], ''))) <> length(r[1]) then raise exception 'conteo_silos no es la de la migración 20280528000100: no se encontró %', r[1]; end if;
    v := replace(v, r[1], r[2]);
  end loop;
  execute v;
end $do$;

revoke all on function public.ve_existencias_silos(), public.existencias_silo__movimientos(uuid, timestamptz), public.existencias_silos_harina(timestamptz),
  public.conteo_silo_a_ciegas(uuid, date) from public, anon, authenticated;
grant execute on function public.ve_existencias_silos(), public.existencias_silos_harina(timestamptz) to authenticated;
