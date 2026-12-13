-- Turnos de planta · E3b: harina integral asentada por receta y silos de producto.
--
-- Plan v3 aprobado por Ronald (2026-12-12), diseño D3 aprobado; decisión del 13-dic: la materia prima de la harina
-- se estima por receta (no se pesa). E3a solo mostraba el estimado; E3b lo asienta en el stock:
--  * Silos de producto de la línea (silos.linea_id): se crean EX-01 a EX-04 de 17 t para Harina integral
--    (nombres y capacidad se corrigen en Catálogos → Planta → Silos).
--  * Al cerrar el turno de una línea «estimada», la producción estimada entra al silo que se está llenando
--    (lineas_planta.silo_llenado_id) como lote a granel «en producción» (un lote por llenado: el lote con saldo
--    del silo, o uno nuevo si el silo está vacío). Queda un registro «Llenado» en el turno.
--  * La materia prima por receta (estimado − aditivos pesados, ÷ rendimiento teórico, menos lo que el turno ya
--    registró a mano) se descuenta del stock: primero HIS-EXT (silos de los motivos HIS-EXT) y el resto soya del
--    silo de la línea (lineas_planta.silo_materia_prima_id), por orden de llegada. Lo que no alcanza queda
--    anotado como «faltante»; no frena el cierre.
--  * Si el turno se corrige después de cerrado (paradas o aditivos), el asiento se recalcula solo.
--  * El envasado de esa línea sale de un silo de producto: baja el lote a granel. Si se envasa más de lo
--    estimado, la diferencia entra como ajuste «envasado mayor que lo estimado».
--  * estimado_real_silo: estimado al llenar frente a envasado real desde el último cierre de lote, con el
--    factor de capacidad que resultaría (lo aprueba producción en el corte quincenal, E4).
--
-- Reversible: revertir/20271212000100_harina_silos_e3b.sql (se detiene si ya hay llenados o lotes en silos de
-- producto).

-- ---------------------------------------------------------------------------
-- Columnas
-- ---------------------------------------------------------------------------
alter table public.silos
  add column linea_id uuid references public.lineas_planta (id) on delete set null;
comment on column public.silos.linea_id is
  'E3b: silo de producto de esa línea (harina integral): recibe la producción estimada y de él sale el envasado.';

alter table public.lineas_planta
  add column silo_llenado_id uuid references public.silos (id) on delete set null,
  add column silo_materia_prima_id uuid references public.silos (id) on delete set null;
comment on column public.lineas_planta.silo_llenado_id is 'E3b: silo de producto que se está llenando (recibe el estimado al cerrar cada turno).';
comment on column public.lineas_planta.silo_materia_prima_id is 'E3b: silo de soya que se descuenta por receta después del HIS-EXT.';

alter table public.eventos_turno
  add column asiento_estimado boolean not null default false;
comment on column public.eventos_turno.asiento_estimado is
  'E3b: registro que calcula el sistema al cerrar un turno de línea estimada (llenado del silo y materia prima por receta).';

alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota', 'envasado', 'transferencia', 'muestra', 'llenado'));
alter table public.eventos_turno add constraint eventos_turno_llenado
  check (tipo <> 'llenado' or (producto_id is not null and silo_id is not null and kg is not null and lote_id is not null and asiento_estimado));

create index eventos_turno_asiento_idx on public.eventos_turno (turno_id) where asiento_estimado and anulado_en is null;

-- ---------------------------------------------------------------------------
-- Silos de producto de Harina integral (si la línea existe y los códigos están libres)
-- ---------------------------------------------------------------------------
do $$
declare
  v_linea uuid;
  v_producto uuid;
  i integer;
begin
  select id, producto_id into v_linea, v_producto from public.lineas_planta where codigo = 'harina';
  if v_linea is null then return; end if;
  for i in 1..4 loop
    insert into public.silos (codigo, nombre, tipo, capacidad_kg, producto_id, linea_id)
    values ('EX-0' || i, 'Silo harina ' || i, 'silo', 17000, v_producto, v_linea)
    on conflict (codigo) do nothing;
  end loop;
  update public.lineas_planta
     set silo_llenado_id = (select id from public.silos where codigo = 'EX-01' and linea_id = v_linea)
   where id = v_linea and silo_llenado_id is null;
  update public.lineas_planta
     set silo_materia_prima_id = (select id from public.silos where codigo = 'SI-02' and activo)
   where id = v_linea and silo_materia_prima_id is null;
end $$;

-- ---------------------------------------------------------------------------
-- Estimado del turno: cálculo interno (sin permiso) y la vista con lo asentado.
-- consumo_registrado_kg y aditivos_kg no cuentan lo que asienta el sistema.
-- ---------------------------------------------------------------------------
create or replace function public.calcular_estimado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz;
  v_fin timestamptz;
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
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  v_fin := public.fin_turno_planta(t);
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
           at time zone 'America/La_Paz';
  if t.estado = 'abierto' and now() < v_fin then v_fin := greatest(now(), v_ini); end if;
  v_turno_h := round(greatest(0, extract(epoch from v_fin - v_ini) / 3600)::numeric, 2);

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), ex as (
    select q.id, q.nombre, q.capacidad_kg_h as cap,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
     where q.linea_id = l.id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', ex.id, 'nombre', ex.nombre, 'capacidad_kg_h', ex.cap, 'turno_h', v_turno_h, 'paradas_min', ex.paradas_min,
           'marcha_h', round(greatest(0, v_turno_h - ex.paradas_min / 60.0), 2),
           'kg', round(greatest(0, v_turno_h - ex.paradas_min / 60.0) * ex.cap * l.factor_capacidad, 1))
         order by ex.nombre), '[]')
    into v_ext from ex;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', v_ini, 'hasta', v_fin, 'turno_h', v_turno_h,
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $$;

create or replace function public.estimado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r jsonb;
  t public.turnos_planta;
  ll public.eventos_turno;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso para ver el turno.' using errcode = '42501';
  end if;
  r := public.calcular_estimado_turno(p_turno);
  if not (r ->> 'aplica')::boolean then return r; end if;
  select * into t from public.turnos_planta where id = p_turno;
  select * into ll from public.eventos_turno
   where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null
   order by registrado_en desc limit 1;
  return r || jsonb_build_object(
    'estado_turno', t.estado,
    'silo_llenado', (select jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre)
                       from public.lineas_planta l join public.silos s on s.id = l.silo_llenado_id where l.id = t.linea_id),
    'asiento', case when ll.id is null and not exists (select 1 from public.eventos_turno
                                                        where turno_id = p_turno and asiento_estimado and anulado_en is null) then null
      else jsonb_build_object(
        'llenado_kg', ll.kg,
        'silo', (select codigo from public.silos where id = ll.silo_id),
        'lote', (select codigo from public.lotes_producidos where id = ll.lote_id),
        'faltante_kg', coalesce((ll.detalle -> 0 ->> 'faltante_kg')::numeric, 0),
        'consumos', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'clase', e.clase, 'kg', e.kg) order by e.registrado_en), '[]')
                       from public.eventos_turno e join public.silos s on s.id = e.silo_id
                      where e.turno_id = p_turno and e.tipo = 'consumo' and e.asiento_estimado and e.anulado_en is null))
    end);
end $$;

-- ---------------------------------------------------------------------------
-- Descontar de un silo por receta (interno): lo que haya, por orden de llegada. Devuelve los kg descontados.
-- ---------------------------------------------------------------------------
create or replace function public.consumo_por_receta(p_turno uuid, p_silo uuid, p_clase text, p_kg numeric)
returns numeric language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_disp numeric;
  v_kg numeric;
  v_falta numeric;
  v_sale numeric;
  v_id uuid;
  v_detalle jsonb := '[]';
  l record;
begin
  if p_silo is null or coalesce(p_kg, 0) <= 0 then return 0; end if;
  select * into t from public.turnos_planta where id = p_turno;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = p_clase and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  v_kg := round(least(v_disp, p_kg), 1);
  if v_kg <= 0 then return 0; end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, estimada, asiento_estimado, nota)
  values (t.id, gen_random_uuid(), 'consumo', v_kg, p_silo, p_clase, true, true, 'Estimado por receta')
  returning id into v_id;
  v_falta := v_kg;
  for l in select id, codigo, saldo_kg from public.lotes_producidos
            where silo_id = p_silo and clase = p_clase and estado = 'liberado' and saldo_kg > 0
            order by fecha_produccion, creado_en, codigo
            for update loop
    exit when v_falta <= 0;
    v_sale := least(l.saldo_kg, v_falta);
    insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
    values (l.id, 'consumo', -v_sale, v_id, 'Receta (estimado) turno ' || t.fecha);
    v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
    v_falta := v_falta - v_sale;
  end loop;
  update public.eventos_turno set detalle = v_detalle where id = v_id;
  return v_kg;
end $$;

-- ---------------------------------------------------------------------------
-- Asentar el estimado del turno (interno). Se llama al cerrar y cuando el turno cerrado se corrige.
-- Si nada cambió no hace nada; si cambió, deshace el asiento anterior y lo vuelve a hacer.
-- ---------------------------------------------------------------------------
create or replace function public.asentar_estimado_turno(p_turno uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  li public.lineas_planta;
  e jsonb;
  v_total numeric;
  v_mp numeric;
  v_resta numeric;
  v_his numeric := 0;
  v_soya numeric := 0;
  v_tomado numeric;
  v_old_llen numeric;
  v_old_mp numeric;
  v_old_silo uuid;
  v_old_falta numeric;
  v_old_lote uuid;
  v_hay boolean;
  v_silo uuid;
  v_silo_codigo text;
  v_cap numeric;
  v_prod uuid;
  v_evento uuid;
  v_motivo text := 'Recalculado: cambió el estimado del turno';
  lt public.lotes_producidos;
  ev record;
  m record;
  s record;
begin
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then return jsonb_build_object('aplica', false); end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  if li.registro_produccion <> 'estimado' or t.estado = 'abierto' then
    return jsonb_build_object('aplica', false);
  end if;

  e := public.calcular_estimado_turno(t.id);
  v_total := round(coalesce((e ->> 'total_kg')::numeric, 0), 1);
  v_mp := case when e ->> 'materia_prima_kg' is null then 0
               else round(greatest(0, (e ->> 'materia_prima_kg')::numeric - coalesce((e ->> 'consumo_registrado_kg')::numeric, 0)), 1) end;

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         (array_agg(silo_id) filter (where tipo = 'llenado'))[1], (array_agg(lote_id) filter (where tipo = 'llenado'))[1],
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_silo, v_old_lote, v_old_falta
    from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null;
  v_silo := coalesce(v_old_silo, li.silo_llenado_id);

  -- Mismo llenado y misma materia prima por receta (descontada + faltante): no se toca.
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp) < 0.05) or (not v_hay and v_total <= 0) then
    return jsonb_build_object('aplica', true, 'cambio', false);
  end if;

  -- Deshacer el asiento anterior.
  for ev in select * from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null for update loop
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
  if v_silo is null then
    -- Sin silo elegido: no se asienta (se avisa en el turno). Se asienta al elegirlo.
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0, 'falta_silo', true);
  end if;
  v_prod := li.producto_id;
  if v_prod is null then
    raise exception 'La línea % no tiene producto: asígnelo en Catálogos → Planta → Líneas.', li.nombre;
  end if;

  -- Llenado: el mismo lote del asiento anterior, o el lote del silo con saldo (el llenado en curso), o uno nuevo.
  select codigo, capacidad_kg into v_silo_codigo, v_cap from public.silos where id = v_silo for update;
  select * into lt from public.lotes_producidos where id = v_old_lote and silo_id = v_silo for update;
  if lt.id is null then
    select * into lt from public.lotes_producidos
     where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
     order by creado_en desc limit 1
     for update;
  end if;
  if lt.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id)
    values (v_prod, public.codigo_lote_planta(v_prod, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion', 'terminado',
            v_total, v_silo)
    returning * into lt;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + v_total where id = lt.id returning * into lt;
  end if;
  insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, nota, detalle)
  values (t.id, gen_random_uuid(), 'llenado', v_total, v_silo, lt.id, v_prod, true, true, 'Estimado por horas de extrusora',
          jsonb_build_array(jsonb_build_object('lote_id', lt.id, 'codigo', lt.codigo, 'kg', v_total, 'silo', v_silo_codigo,
                             'producto', (select nombre from public.productos where id = v_prod),
                             'factor', e -> 'factor', 'base_kg', e -> 'base_kg',
                             'marcha_h', (select coalesce(sum((x ->> 'marcha_h')::numeric), 0) from jsonb_array_elements(e -> 'extrusoras') x),
                             'extrusoras', e -> 'extrusoras')))
  returning id into v_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (lt.id, 'produccion', v_total, v_evento, 'Llenado estimado turno ' || t.fecha);

  -- Materia prima por receta: primero HIS-EXT, luego soya.
  v_resta := v_mp;
  for s in select distinct silo_id from public.motivos_planta
            where destino = 'his_ext' and silo_id is not null and activo order by silo_id loop
    exit when v_resta <= 0;
    v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'subproducto', v_resta);
    v_his := v_his + v_tomado;
    v_resta := v_resta - v_tomado;
  end loop;
  if v_resta > 0 then
    v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);
    v_soya := v_tomado;
    v_resta := v_resta - v_tomado;
  end if;
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_evento;

  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_silo_codigo, 'lote', lt.codigo,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'sobre_capacidad', v_cap is not null and public.saldo_silo(v_silo) > v_cap);
end $$;

-- Asentar a pedido (producción, la tableta o el administrador): tras elegir el silo de un turno ya cerrado.
create or replace function public.asentar_estimado(p_turno uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador asientan el estimado.' using errcode = '42501';
  end if;
  return public.asentar_estimado_turno(p_turno);
end $$;

-- Un turno cerrado que se corrige (paradas o aditivos) vuelve a asentar su estimado.
create or replace function public.eventos_turno_reasentar()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_estado text;
  v_registro text;
begin
  select t.estado, l.registro_produccion into v_estado, v_registro
    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = new.turno_id;
  if v_registro = 'estimado' and v_estado <> 'abierto' then
    perform public.asentar_estimado_turno(new.turno_id);
  end if;
  return null;
end $$;
create trigger eventos_turno_reasentar
  after insert or update of anulado_en, parada_inicio, parada_fin, minutos on public.eventos_turno
  for each row when (not new.asiento_estimado and new.tipo in ('parada', 'consumo'))
  execute function public.eventos_turno_reasentar();

-- ---------------------------------------------------------------------------
-- Cerrar turno: igual que antes y, en una línea estimada, asienta el estimado.
-- ---------------------------------------------------------------------------
create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                               p_uid uuid default null, p_en_proceso jsonb default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_pin jsonb;
  v_asiento jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- C5: el mismo envío llegó dos veces (se perdió la respuesta y la tableta reintentó).
  if p_uid is not null and t.cierre_uid = p_uid then
    return jsonb_build_object('estado', 'ok', 'turno_id', t.id, 'repetido', true);
  end if;
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if length(coalesce(p_novedades, '')) > 1000 then
    raise exception 'Las novedades van hasta 1.000 letras.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno que cierra.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lo que queda dentro de la línea pasa como «en proceso al abrir» del turno siguiente (T1b).
  if p_en_proceso is not null then
    perform public.guardar_en_proceso(t.id, 'cierre', p_en_proceso);
  end if;
  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), ''),
         cierre_uid = p_uid
   where id = t.id;
  -- E3b: harina integral (línea estimada): la producción entra al silo y la materia prima baja por receta.
  v_asiento := public.asentar_estimado_turno(t.id);
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id)
         || case when (v_asiento ->> 'aplica')::boolean then jsonb_build_object('asiento', v_asiento) else '{}'::jsonb end;
end $$;

-- ---------------------------------------------------------------------------
-- Anular un evento: lo que asienta el sistema no se anula a mano; el envasado desde un silo de producto
-- devuelve la harina al silo.
-- ---------------------------------------------------------------------------
create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  l public.lotes_producidos;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  if e.asiento_estimado then
    raise exception 'Este registro lo calcula el sistema con las horas de marcha: corrija las paradas o los aditivos y se recalcula solo.';
  end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if public.turno_rechaza_eventos(t, true) is not null then
    raise exception '%', public.turno_rechaza_eventos(t, true);
  end if;

  -- M2: una merma que entró a un silo (HIS-EXT o descarte) también descuenta su lote.
  if e.tipo in ('envasado', 'transferencia') or (e.tipo = 'merma' and e.lote_id is not null) then
    select * into l from public.lotes_producidos where id = e.lote_id for update;
    if l.saldo_kg < e.kg or (e.unidades is not null and coalesce(l.saldo_unidades, 0) < e.unidades) then
      raise exception 'El lote % ya no tiene lo que entró con este registro (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
    values (l.id, 'anulacion_envasado', -e.unidades, -e.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    -- Lo producido del lote baja siempre, también hasta cero (sin kg fantasma).
    update public.lotes_producidos
       set kg_producidos = greatest(kg_producidos - e.kg, 0),
           unidades_producidas = case when e.unidades is null or unidades_producidas is null then unidades_producidas
                                      else greatest(unidades_producidas - e.unidades, 0) end
     where id = l.id;
    -- E3b: envasado desde un silo de producto: la harina vuelve al lote a granel (y se quita el ajuste
    -- «envasado mayor que lo estimado» que hizo lugar para él).
    if e.tipo = 'envasado' then
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
        insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
      end loop;
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'ajuste' loop
        insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'ajuste', 'otro', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
      end loop;
    end if;
  else
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    end loop;
  end if;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;

-- ---------------------------------------------------------------------------
-- Envasar: en una línea con silos de producto, el envasado sale de uno de ellos.
-- ---------------------------------------------------------------------------
create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
  v_balanza numeric;
  v_origen text;
  v_silo uuid;
  v_silo_codigo text;
  v_con_silos boolean;
  v_disp numeric;
  v_falta numeric;
  v_sale numeric;
  v_origenes jsonb := '[]';
  lg record;
  lu public.lotes_producidos;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
      -- T1b: peso de balanza del big bag (opcional; sin él queda «nominal»).
      v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    end if;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
    v_origen := 'nominal';
    if v_pres = 'big_bag_1200' and v_balanza is not null then
      if v_balanza < v_unid * public.kg_por_unidad(v_pres) * 0.7 or v_balanza > v_unid * public.kg_por_unidad(v_pres) * 1.3 then
        raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
          case when v_unid = 1 then '' else 's' end, replace(to_char(v_unid * public.kg_por_unidad(v_pres), 'FM999,999,990'), ',', '.');
      end if;
      v_kg := v_balanza;
      v_origen := 'pesado';
    end if;
  end if;
  if v_pres = 'granel' then v_origen := 'pesado'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  -- E3b: línea estimada con silos de producto: se elige de qué silo sale.
  v_con_silos := exists (select 1 from public.lineas_planta li where li.id = t.linea_id and li.registro_produccion = 'estimado')
             and exists (select 1 from public.silos s where s.linea_id = t.linea_id and s.activo);
  if v_con_silos then
    select codigo into v_silo_codigo from public.silos where id = v_silo and linea_id = t.linea_id and activo for update;
    if v_silo_codigo is null then raise exception 'Elija el silo de producto del que sale lo envasado.'; end if;
  else
    v_silo := null;
  end if;

  -- T2a: firma vigente (30 minutos) o PIN.
  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
     and estado in ('en_produccion', 'en_analisis')
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    select vida_util_dias into v_vida from public.productos where id = v_producto;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                         unidades_producidas, kg_producidos, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
            'produccion', 'terminado', v_unid, v_kg, t.id)
    returning * into l;
  else
    update public.lotes_producidos
       set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
           kg_producidos = kg_producidos + v_kg
     where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen, silo_id)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen, v_silo)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);

  if v_con_silos then
    -- Sale del silo por orden de llenado. Si el silo tiene menos que lo envasado, lo estimado se quedó corto:
    -- la diferencia entra como ajuste al lote en curso (o a uno nuevo) y se ve en el cierre de lote.
    select coalesce(sum(q.saldo_kg), 0) into v_disp
      from (select saldo_kg from public.lotes_producidos
             where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             order by id for update) q;
    if v_disp < v_kg then
      select * into lu from public.lotes_producidos
       where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel'
       order by creado_en desc limit 1 for update;
      if lu.id is null or (lu.saldo_kg = 0 and exists (select 1 from public.cierres_lote_silo
                                                         where silo_id = v_silo and anulado_en is null and hasta > lu.creado_en)) then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion',
                'terminado', 0, v_silo)
        returning * into lu;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, evento_turno_id, motivo)
      values (lu.id, 'ajuste', 'otro', round(v_kg - v_disp, 1), v_id,
              left(format('Envasado mayor que lo estimado en %s (turno %s)', v_silo_codigo, to_char(t.fecha, 'DD/MM')), 300));
    end if;
    v_falta := v_kg;
    for lg in select id, codigo, saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
               order by creado_en, codigo
               for update loop
      exit when v_falta <= 0;
      v_sale := least(lg.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lg.id, 'consumo', -v_sale, v_id, 'Envasado turno ' || t.fecha || ' (lote ' || l.codigo || ')');
      v_origenes := v_origenes || jsonb_build_object('lote_id', lg.id, 'codigo', lg.codigo, 'kg', v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    update public.eventos_turno
       set detalle = jsonb_set(jsonb_set(detalle, '{0,silo}', to_jsonb(v_silo_codigo)), '{0,origen}', v_origenes)
     where id = v_id;
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $$;

-- ---------------------------------------------------------------------------
-- Opciones del envasado: más los silos de producto de la línea (E3b).
-- ---------------------------------------------------------------------------
create or replace function public.opciones_envasado(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object(
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'codigo', p.codigo,
                    'clase_tamano', p.clase_tamano) order by p.clase_tamano nulls first, p.nombre), '[]')
                    from public.productos_envasado_linea(t.linea_id) p),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'producto_id', l.producto_id,
                'presentacion', l.presentacion, 'estado', l.estado, 'clase', l.clase, 'silo_id', l.silo_id,
                'unidades', l.saldo_unidades, 'kg', l.saldo_kg) order by l.creado_en), '[]')
                from public.lotes_producidos l where l.turno_id = t.id),
    'subproductos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.codigo), '[]')
                       from public.productos p where p.activo and p.tipo_material = 'subproducto'),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
                'subproducto_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                                    where l.silo_id = s.id and l.clase = 'subproducto'),
                'otro_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                             where l.silo_id = s.id and l.clase <> 'subproducto')) order by s.codigo), '[]')
                from public.silos s where s.activo),
    'silos_producto', case when exists (select 1 from public.lineas_planta li where li.id = t.linea_id and li.registro_produccion = 'estimado')
      then (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
              'saldo_kg', public.saldo_silo(s.id),
              'lote', (select l.codigo from public.lotes_producidos l
                        where l.silo_id = s.id and l.clase = 'terminado' and l.presentacion = 'granel' and l.saldo_kg > 0
                        order by l.creado_en limit 1)) order by s.codigo), '[]')
              from public.silos s where s.linea_id = t.linea_id and s.activo)
      else '[]'::jsonb end);
end $$;

-- ---------------------------------------------------------------------------
-- Silos de producto de una línea: saldo, lote en curso, si se está llenando y lo envasado.
-- ---------------------------------------------------------------------------
create or replace function public.silos_producto_linea(p_linea uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'capacidad_kg', s.capacidad_kg,
             'en_uso', s.id = li.silo_llenado_id,
             'saldo_kg', public.saldo_silo(s.id),
             'lotes', (select coalesce(jsonb_agg(jsonb_build_object('codigo', l.codigo, 'saldo_kg', l.saldo_kg) order by l.creado_en), '[]')
                         from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0),
             'envasado_24h_kg', (select coalesce(-sum(m.kg), 0) from public.movimientos_lote m
                                   join public.lotes_producidos l on l.id = m.lote_id
                                  where l.silo_id = s.id and m.tipo in ('consumo', 'anulacion_consumo')
                                    and m.creado_en > now() - interval '24 hours'))
           order by s.codigo), '[]')
      from public.silos s join public.lineas_planta li on li.id = p_linea
     where s.linea_id = p_linea and s.activo);
end $$;

-- Elegir el silo que se está llenando (la tableta, producción o el administrador).
create or replace function public.cambiar_silo_llenado(p_linea uuid, p_silo uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cambian el silo que se llena.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.silos where id = p_silo and linea_id = p_linea and activo) then
    raise exception 'Elija un silo de producto activo de esta línea.';
  end if;
  update public.lineas_planta set silo_llenado_id = p_silo where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;

-- Silo de soya de la receta (producción o el administrador, en Catálogos → Planta).
create or replace function public.guardar_silo_receta(p_linea uuid, p_silo uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la receta de la línea.' using errcode = '42501';
  end if;
  if p_silo is not null and not exists (select 1 from public.silos where id = p_silo and activo) then
    raise exception 'Elija un silo activo.';
  end if;
  update public.lineas_planta set silo_materia_prima_id = p_silo where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;

-- ---------------------------------------------------------------------------
-- Estimado frente a real de un silo de producto: desde el último cierre de lote hasta ahora, o el período de
-- un cierre dado. Real = lo envasado desde el silo. Factor resultante = real ÷ lo que darían las horas a la
-- capacidad nominal.
-- ---------------------------------------------------------------------------
create or replace function public.estimado_real_silo(p_silo uuid, p_cierre uuid default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  k public.cierres_lote_silo;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_estimado numeric;
  v_real numeric;
  v_base numeric;
  v_horas numeric;
  v_llenados integer;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  if p_cierre is not null then
    select * into k from public.cierres_lote_silo where id = p_cierre and silo_id = p_silo;
    if k.id is null then raise exception 'El cierre de lote no es de ese silo.'; end if;
    v_desde := k.desde;
    v_hasta := k.hasta;
  else
    select max(hasta) into v_desde from public.cierres_lote_silo where silo_id = p_silo and anulado_en is null;
    v_hasta := now();
  end if;

  select coalesce(sum(m.kg) filter (where m.tipo = 'produccion' or (m.tipo = 'anulacion_envasado' and e.tipo = 'llenado')), 0),
         - coalesce(sum(m.kg) filter (where m.tipo in ('consumo', 'anulacion_consumo')), 0)
    into v_estimado, v_real
    from public.movimientos_lote m
    join public.lotes_producidos l on l.id = m.lote_id
    left join public.eventos_turno e on e.id = m.evento_turno_id
   where l.silo_id = p_silo and (v_desde is null or m.creado_en > v_desde) and m.creado_en <= v_hasta;

  select coalesce(sum((e.detalle -> 0 ->> 'base_kg')::numeric), 0), coalesce(sum((e.detalle -> 0 ->> 'marcha_h')::numeric), 0), count(*)
    into v_base, v_horas, v_llenados
    from public.eventos_turno e
   where e.silo_id = p_silo and e.tipo = 'llenado' and e.anulado_en is null
     and (v_desde is null or e.registrado_en > v_desde) and e.registrado_en <= v_hasta;

  return jsonb_build_object(
    'desde', v_desde, 'hasta', case when p_cierre is not null then v_hasta end,
    'llenados', v_llenados, 'horas_extrusora', round(v_horas, 2),
    'estimado_kg', round(v_estimado, 1), 'real_kg', round(v_real, 1),
    'diferencia_kg', round(v_real - v_estimado, 1),
    'diferencia_pct', case when v_estimado > 0 then round((v_real - v_estimado) / v_estimado * 100, 1) end,
    'kg_por_hora', case when v_horas > 0 then round(v_real / v_horas, 1) end,
    'factor_propuesto', case when v_base > 0 and v_real > 0 then round(v_real / v_base, 2) end);
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.calcular_estimado_turno(uuid), public.consumo_por_receta(uuid, uuid, text, numeric),
  public.asentar_estimado_turno(uuid), public.eventos_turno_reasentar() from public, anon, authenticated;
revoke execute on function public.estimado_turno(uuid), public.asentar_estimado(uuid), public.silos_producto_linea(uuid),
  public.cambiar_silo_llenado(uuid, uuid), public.guardar_silo_receta(uuid, uuid), public.estimado_real_silo(uuid, uuid),
  public.opciones_envasado(uuid), public.envasar_turno(uuid, jsonb), public.anular_evento_turno(uuid, text),
  public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) from public, anon;
grant execute on function public.estimado_turno(uuid), public.asentar_estimado(uuid), public.silos_producto_linea(uuid),
  public.cambiar_silo_llenado(uuid, uuid), public.guardar_silo_receta(uuid, uuid), public.estimado_real_silo(uuid, uuid),
  public.opciones_envasado(uuid), public.envasar_turno(uuid, jsonb), public.anular_evento_turno(uuid, text),
  public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) to authenticated;
