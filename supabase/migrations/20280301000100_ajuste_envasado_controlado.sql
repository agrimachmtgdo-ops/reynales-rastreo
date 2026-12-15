-- Producción · ajuste de envasado controlado (pedido de Ronald, 2026-12-15, auditoría del cárdex de harina integral).
--
-- Antes: al envasar desde un silo con menos harina en el sistema que la envasada, el programa creaba en silencio un
-- ajuste por la diferencia. El 14-dic eso sumó 47.889 kg sin turno en Yacuiba: (a) 17.000 kg quedaron en EX-03, que
-- nunca se envasó, porque la cascada había puesto en EX-03 harina que en realidad estaba en EX-02; (b) la producción de
-- turnos que aún no se habían registrado entró como ajuste y, al registrarse el turno después, se contó otra vez.
-- Ahora, con el interruptor «envasado_ajuste_controlado» encendido:
--   1. envasar_desde_silo asienta antes el turno abierto de la línea (llene el silo que llene) y, si el silo no alcanza,
--      toma primero lo que la línea tiene a granel en sus otros silos (lote más antiguo primero). Solo lo que falta en
--      toda la línea queda como ajuste, con el motivo «pendiente del turno que falta o de un conteo», y se anota en
--      ajustes_envasado.
--   2. asentar_estimado_turno: un turno que se registra después de ese envasado descuenta del llenado la parte de su
--      producción que ya salió en sacos por el ajuste (la de las horas del turno antes del envasado, hasta el saldo
--      del ajuste). La materia prima se descuenta completa. Lo descontado queda en ajustes_envasado_absorcion y se
--      recalcula sin duplicar en cada recálculo del turno.
-- Con el interruptor apagado (como nace) todo funciona igual que antes; los ajustes ya hechos no se tocan.
-- Reversión: supabase/revertir/20280301000100_ajuste_envasado_controlado.sql

-- 1. Interruptor (nace apagado) ------------------------------------------------------------------------------------
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('envasado_ajuste_controlado', 'Ajuste de envasado controlado',
  'Si al envasar desde un silo el sistema tiene menos harina que la envasada, primero se toma lo que la línea tiene en sus otros silos y solo lo que falta queda como ajuste pendiente. El turno que se registre después de ese envasado no vuelve a sumar lo que ya salió en sacos. Nace apagado.',
  3, 'auditoría cárdex harina 15-dic', false, null, null)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'envasado_ajuste_controlado', false, null, 'Nace apagado: lo enciende producción cuando lo decida.'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'envasado_ajuste_controlado');

-- 2. Ajustes de envasado pendientes y lo que cada turno registrado tarde descontó ----------------------------------
create table if not exists public.ajustes_envasado (
  id               uuid primary key default gen_random_uuid(),
  envasado_silo_id uuid not null unique references public.envasados_silo (id) on delete cascade,
  movimiento_id    uuid references public.movimientos_lote (id) on delete set null,
  linea_id         uuid not null references public.lineas_planta (id) on delete restrict,
  silo_id          uuid not null references public.silos (id) on delete restrict,
  lote_id          uuid references public.lotes_producidos (id) on delete set null,
  kg               numeric(12, 1) not null check (kg > 0),
  envasado_en      timestamptz not null,
  turnos_previos   uuid[] not null default '{}',  -- turnos de la línea que ya tenían su llenado al hacerse el ajuste
  creado_en        timestamptz not null default now()
);
create index if not exists ajustes_envasado_linea_idx on public.ajustes_envasado (linea_id, envasado_en);
alter table public.ajustes_envasado enable row level security;
revoke all on public.ajustes_envasado from anon, authenticated;
comment on table public.ajustes_envasado is
  'Ajuste controlado: lo envasado de más sobre lo registrado en la línea. Lo descuenta el turno que se registre después; lo que quede pide un conteo. Solo por funciones.';

create table if not exists public.ajustes_envasado_absorcion (
  ajuste_id      uuid not null references public.ajustes_envasado (id) on delete cascade,
  turno_id       uuid not null references public.turnos_planta (id) on delete cascade,
  kg             numeric(12, 1) not null check (kg >= 0),
  actualizado_en timestamptz not null default now(),
  primary key (ajuste_id, turno_id)
);
create index if not exists ajustes_envasado_absorcion_turno_idx on public.ajustes_envasado_absorcion (turno_id);
alter table public.ajustes_envasado_absorcion enable row level security;
revoke all on public.ajustes_envasado_absorcion from anon, authenticated;
comment on table public.ajustes_envasado_absorcion is
  'Kilos de un ajuste de envasado que un turno registrado después ya no suma al silo (los produjo antes del envasado). Solo por funciones.';

-- 3. Lo que un turno no vuelve a sumar ----------------------------------------------------------------------------
-- Para cada ajuste controlado de la línea cuyo envasado cayó después del inicio del turno (y hasta 24 h después de su
-- fin), si el turno no tenía ningún llenado registrado cuando se hizo el ajuste: descuenta lo que el turno produjo antes
-- del envasado (proporcional a sus horas), hasta lo que le queda al ajuste. Se recalcula entero en cada asiento.
create or replace function public.absorber_ajustes_envasado(p_turno uuid, p_total numeric, p_est jsonb)
returns numeric language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_desde timestamptz;
  v_hasta timestamptz;
  a public.ajustes_envasado;
  v_antes numeric;
  v_resto numeric;
  v_toma numeric;
  v_suma numeric := 0;
  v_ids uuid[] := '{}';
begin
  select * into t from public.turnos_planta where id = p_turno;
  begin
    v_desde := (p_est ->> 'desde')::timestamptz;
    v_hasta := (p_est ->> 'hasta')::timestamptz;
  exception when others then
    v_desde := null;
  end;
  if t.id is not null and v_desde is not null and v_hasta is not null and v_hasta > v_desde and coalesce(p_total, 0) > 0 then
    for a in select x.* from public.ajustes_envasado x
              where x.linea_id = t.linea_id
                and x.envasado_en > v_desde and x.envasado_en < v_hasta + interval '24 hours'
                and not exists (select 1 from public.envasados_silo v where v.id = x.envasado_silo_id and v.anulado_en is not null)
                and not (t.id = any (x.turnos_previos))
              order by x.envasado_en, x.creado_en
              for update of x loop
      v_antes := round(p_total * least(1, extract(epoch from a.envasado_en - v_desde) / extract(epoch from v_hasta - v_desde)), 1);
      select a.kg - coalesce(sum(b.kg), 0) into v_resto
        from public.ajustes_envasado_absorcion b where b.ajuste_id = a.id and b.turno_id <> t.id;
      v_toma := round(greatest(0, least(v_antes - v_suma, v_resto)), 1);
      insert into public.ajustes_envasado_absorcion (ajuste_id, turno_id, kg)
      values (a.id, t.id, v_toma)
      on conflict (ajuste_id, turno_id) do update set kg = excluded.kg, actualizado_en = now()
       where ajustes_envasado_absorcion.kg is distinct from excluded.kg;
      v_ids := v_ids || a.id;
      v_suma := v_suma + v_toma;
    end loop;
  end if;
  delete from public.ajustes_envasado_absorcion where turno_id = p_turno and not (ajuste_id = any (v_ids));
  return round(least(v_suma, greatest(coalesce(p_total, 0), 0)), 1);
end $$;
revoke execute on function public.absorber_ajustes_envasado(uuid, numeric, jsonb) from public, anon, authenticated;

-- 4. Envasado desde silo (reemplaza la versión de 20280218000100_produccion_envasado_lotes) --------------------------
CREATE OR REPLACE FUNCTION public.envasar_desde_silo(p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid;
  v_silo uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_balanza numeric;
  v_kg numeric;
  v_kgu numeric;
  v_origen text := 'nominal';
  v_en timestamptz;
  v_destino text := nullif(btrim(coalesce(p_datos ->> 'destino', '')), '');
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_jefe uuid;
  v_pin jsonb;
  s public.silos;
  li public.lineas_planta;
  t public.turnos_planta;
  v_previo public.envasados_silo;
  v_id uuid;
  v_disp numeric;
  lu public.lotes_producidos;
  lg record;
  l public.lotes_producidos;
  v_falta numeric;
  v_sale numeric;
  v_acum numeric := 0;
  v_u_antes integer := 0;
  v_u integer;
  v_vida integer;
  v_partes jsonb := '[]';
  v_ajuste numeric := 0;
  v_saldo numeric;
  v_nave text := nullif(btrim(coalesce(p_datos ->> 'nave', '')), '');
  v_pt boolean := public.control_activo('envasado_codigo_pt');
  v_tol numeric := coalesce(public.control_valor('envasado_tope_silo', 2), 2);
  v_tope numeric;
  c public.conteos_silo;
  v_ctl boolean := public.control_activo('envasado_ajuste_controlado');
  v_mov uuid;
  v_otros numeric := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
    v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    v_en := coalesce(nullif(p_datos ->> 'envasado_en', '')::timestamptz, now());
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número, fecha o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del envasado. Recargue la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('envasado_silo:' || v_uid::text, 0));
  select * into v_previo from public.envasados_silo where uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'id', v_previo.id, 'detalle', v_previo.detalle);
  end if;

  select * into s from public.silos where id = v_silo and activo for update;
  if s.id is null then raise exception 'Elija el silo del que sale lo envasado.'; end if;
  select * into li from public.lineas_planta where id = s.linea_id;
  if li.id is null or li.registro_produccion <> 'estimado' then
    raise exception 'El envasado desde silo es para los silos de producto de una línea con producción estimada.';
  end if;
  if not exists (select 1 from public.productos_envasado_linea(li.id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') then raise exception 'Elija la presentación.'; end if;
  if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
  if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
  v_kgu := public.kg_por_unidad(v_pres);
  v_kg := v_unid * v_kgu;
  if v_pres = 'big_bag_1200' and v_balanza is not null then
    if v_balanza < v_kg * 0.7 or v_balanza > v_kg * 1.3 then
      raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
        case when v_unid = 1 then '' else 's' end, replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
    end if;
    v_kg := v_balanza;
    v_origen := 'pesado';
  end if;
  if v_en > now() + interval '10 minutes' then raise exception 'La fecha y hora del envasado no puede ser futura.'; end if;
  if v_en < now() - interval '7 days' then raise exception 'La fecha del envasado es de hace más de 7 días: pídale al administrador que lo registre.'; end if;
  if length(coalesce(v_destino, '')) > 120 then raise exception 'El destino va hasta 120 letras.'; end if;
  if length(coalesce(v_nota, '')) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
  if length(coalesce(v_nave, '')) > 40 then raise exception 'La nave va hasta 40 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el encargado que firma.'; end if;

  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Con un turno abierto que está llenando este silo, lo producido hasta ahora entra al silo antes de envasar (E1).
  select * into t from public.turnos_planta where linea_id = li.id and estado = 'abierto' order by abierto_en desc limit 1;
  -- Ajuste controlado: con el interruptor encendido el turno abierto se asienta siempre (llene el silo que llene),
  -- para que lo producido hasta ahora en la línea esté en el sistema antes de calcular un ajuste.
  if t.id is not null and (v_ctl or s.id = li.silo_llenado_id
      or exists (select 1 from public.eventos_turno where turno_id = t.id and tipo = 'llenado' and asiento_estimado
                  and anulado_en is null and silo_id = s.id)) then
    perform public.asentar_estimado_turno(t.id, true);
  end if;

  -- Obs. 48: tope. No se envasa más que el saldo a granel del silo + la tolerancia, salvo con un conteo firmado del silo
  -- (posterior al último envasado, de las últimas 48 h) que muestre al menos lo que se envasa.
  if public.control_activo('envasado_tope_silo') then
    select coalesce(sum(saldo_kg), 0) into v_disp from public.lotes_producidos
     where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0;
    v_tope := round(v_disp * (1 + v_tol / 100), 1);
    if v_kg > v_tope then
      select * into c from public.conteos_silo
       where silo_id = s.id and estado in ('ok', 'por_aprobar', 'aprobado') and contado_en >= now() - interval '48 hours'
         and contado_en > coalesce((select max(registrado_en) from public.envasados_silo where silo_id = s.id and anulado_en is null), '-infinity')
       order by contado_en desc limit 1;
      if c.id is null or v_kg > round(c.kg_contado * (1 + v_tol / 100), 1) then
        raise exception 'El silo % tiene % kg en el sistema: con la tolerancia de % %% se envasan hasta % kg (% %). Para envasar % kg registre primero el conteo del silo con firma (Producción › Conteo de silos).',
          s.codigo, replace(to_char(v_disp, 'FM999,999,990'), ',', '.'), replace(trim_scale(v_tol)::text, '.', ','),
          replace(to_char(v_tope, 'FM999,999,990'), ',', '.'),
          floor(v_tope / v_kgu)::integer, case when v_pres = 'big_bag_1200' then 'big bags' else 'sacos' end,
          replace(to_char(v_kg, 'FM999,999,990'), ',', '.')
          using errcode = 'P0001', hint = 'tope_silo';
      end if;
    end if;
  end if;

  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en,
                                     destino, nota, jefe_id, nave)
  values (v_uid, s.id, li.id, v_producto, v_pres, v_unid, v_kg, v_origen, v_en, v_destino, v_nota, v_jefe, v_nave)
  returning id into v_id;

  -- Si el silo tiene menos de lo envasado, lo estimado se quedó corto: la diferencia entra como ajuste al lote más
  -- nuevo del silo y se ve en el cierre de lote y en el corte quincenal.
  -- Ajuste controlado: si el silo no alcanza, antes de crear un ajuste se toma lo que la línea tiene a granel en sus
  -- otros silos (el reparto en cascada pudo poner la harina en otro silo). El total de la línea no cambia.
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             and (silo_id = s.id
                  or (v_ctl and producto_id = li.producto_id
                      and silo_id in (select x.id from public.silos x where x.linea_id = li.id and x.id <> s.id)))
           order by id for update) q;
  if v_disp < v_kg then
    select * into lu from public.lotes_producidos
     where silo_id = s.id and clase = 'terminado' and presentacion = 'granel'
     order by creado_en desc limit 1 for update;
    if lu.id is null or (lu.saldo_kg = 0 and exists (select 1 from public.cierres_lote_silo
                                                       where silo_id = s.id and anulado_en is null and hasta > lu.creado_en)) then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
      values (li.producto_id, public.codigo_lote_planta(li.producto_id, (v_en at time zone 'America/La_Paz')::date),
              (v_en at time zone 'America/La_Paz')::date, 'granel', 'en_produccion', 'produccion', 'terminado', 0, s.id)
      returning * into lu;
    end if;
    v_ajuste := round(v_kg - v_disp, 1);
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, envasado_silo_id, motivo)
    values (lu.id, 'ajuste', 'otro', v_ajuste, v_id,
            left(case when v_ctl then format('Envasado desde %s mayor que lo registrado en la línea: pendiente del turno que falta o de un conteo', s.codigo)
                      else format('Envasado desde %s mayor que lo estimado en el silo', s.codigo) end, 300))
    returning id into v_mov;
    -- Ajuste controlado: queda anotado para que el turno que falta, al registrarse, no vuelva a sumar esos kilos.
    if v_ctl then
      insert into public.ajustes_envasado (envasado_silo_id, movimiento_id, linea_id, silo_id, lote_id, kg, envasado_en, turnos_previos)
      values (v_id, v_mov, li.id, s.id, lu.id, v_ajuste, v_en,
              coalesce((select array_agg(distinct e.turno_id) from public.eventos_turno e join public.turnos_planta tp on tp.id = e.turno_id
                         where tp.linea_id = li.id and tp.fecha >= (v_en at time zone 'America/La_Paz')::date - 7
                           and e.tipo = 'llenado' and e.asiento_estimado), '{}'));
    end if;
  end if;

  -- Sale el lote más antiguo primero; cada parte va a un lote envasado con la fecha de producción de su día.
  v_falta := v_kg;
  select vida_util_dias into v_vida from public.productos where id = v_producto;
  -- Primero los lotes de este silo; con el ajuste controlado, después los de los otros silos de la línea (más antiguo primero).
  for lg in select lp.id, lp.codigo, lp.saldo_kg, lp.fecha_produccion, lp.silo_id, x.codigo as silo_codigo
              from public.lotes_producidos lp join public.silos x on x.id = lp.silo_id
             where lp.clase = 'terminado' and lp.presentacion = 'granel' and lp.saldo_kg > 0
               and (lp.silo_id = s.id or (v_ctl and lp.producto_id = li.producto_id and x.linea_id = li.id))
             order by (lp.silo_id <> s.id), lp.creado_en, lp.codigo
             for update of lp loop
    exit when v_falta <= 0;
    v_sale := round(least(lg.saldo_kg, v_falta), 1);
    continue when v_sale <= 0;
    v_acum := v_acum + v_sale;
    if lg.silo_id <> s.id then v_otros := v_otros + v_sale; end if;
    -- Sacos repartidos por kg: la suma de las partes da los sacos registrados.
    v_u := case when v_falta - v_sale <= 0 then v_unid - v_u_antes
                else least(v_unid - v_u_antes, round(v_acum / v_kg * v_unid)::integer - v_u_antes) end;
    v_u_antes := v_u_antes + v_u;

    -- Obs. 49: con «envasado_codigo_pt» cada envasado crea su lote PT-<lote de silo>; si no, se suma al lote de sacos
    -- del mismo día de producción, como antes.
    l := null;
    if not v_pt then
      select * into l from public.lotes_producidos
       where producto_id = v_producto and presentacion = v_pres and clase = 'terminado' and turno_id is null and silo_id is null
         and fecha_produccion = lg.fecha_produccion and estado in ('en_produccion', 'en_analisis')
         and exists (select 1 from public.movimientos_lote m where m.lote_id = lotes_producidos.id and m.envasado_silo_id is not null)
       order by creado_en desc limit 1
       for update;
    end if;
    if l.id is null then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                           unidades_producidas, kg_producidos, nave, lote_origen_id)
      values (v_producto, case when v_pt then public.codigo_lote_pt(lg.codigo) else public.codigo_lote_planta(v_producto, lg.fecha_produccion) end,
              lg.fecha_produccion, lg.fecha_produccion + v_vida, v_pres, 'en_analisis', 'produccion', 'terminado', v_u, v_sale,
              v_nave, lg.id)
      returning * into l;
    else
      update public.lotes_producidos
         set unidades_producidas = unidades_producidas + v_u, kg_producidos = kg_producidos + v_sale,
             nave = coalesce(nave, v_nave)
       where id = l.id;
    end if;
    if v_u > 0 then
      insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_u, v_sale, v_id, left(format('Envasado desde %s (lote %s)', lg.silo_codigo, lg.codigo), 300));
    else
      insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_sale, v_id, left(format('Envasado desde %s (lote %s)', lg.silo_codigo, lg.codigo), 300));
    end if;
    insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
    values (lg.id, 'consumo', -v_sale, v_id, left(format('Envasado a %s (%s)', l.codigo, lg.silo_codigo), 300));
    v_partes := v_partes || jsonb_build_object('origen_id', lg.id, 'origen', lg.codigo, 'fecha_produccion', lg.fecha_produccion,
                                               'lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'unidades', v_u,
                                               'silo', lg.silo_codigo);
    v_falta := round(v_falta - v_sale, 1);
  end loop;

  select coalesce(sum(saldo_kg), 0) into v_saldo
    from public.lotes_producidos where silo_id = s.id and clase = 'terminado' and presentacion = 'granel';
  update public.envasados_silo
     set detalle = jsonb_build_object('silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'saldo_silo_kg', v_saldo,
                              'nave', v_nave, 'otros_silos_kg', v_otros)
   where id = v_id;

  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'otros_silos_kg', v_otros,
                            'saldo_silo_kg', v_saldo, 'propone_cierre_lote', v_saldo <= 0,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;
revoke execute on function public.envasar_desde_silo(jsonb) from public, anon;
grant execute on function public.envasar_desde_silo(jsonb) to authenticated;

-- 5. Asiento del turno (reemplaza la versión de 20271229000100_produccion_p4) ---------------------------------------
CREATE OR REPLACE FUNCTION public.asentar_estimado_turno(p_turno uuid, p_parcial boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  li public.lineas_planta;
  e jsonb;
  v_total numeric;
  v_mp numeric;
  v_adit numeric;
  v_adit_tomado numeric := 0;
  v_resta numeric;
  v_his numeric := 0;
  v_soya numeric := 0;
  v_tomado numeric;
  v_old_llen numeric;
  v_old_mp numeric;
  v_old_falta numeric;
  v_hay boolean;
  v_prod uuid;
  v_evento uuid;
  v_primero uuid;
  v_motivo text := 'Recalculado: cambió el estimado del turno';
  lt public.lotes_producidos;
  ev record;
  m record;
  s record;
  -- P4 · llenado en cascada: los silos de producto de la línea en su orden (código), con capacidad y saldo.
  v_ids uuid[] := '{}';
  v_cod text[] := '{}';
  v_cap numeric[] := '{}';
  v_sal numeric[] := '{}';      -- saldo del silo SIN lo de este turno, más lo que el reparto nuevo le pone
  v_viejo_kg numeric[] := '{}'; -- lo que el asiento anterior puso en cada silo
  v_viejo_lote uuid[] := '{}';
  v_nuevo numeric[] := '{}';    -- lo que pone el reparto nuevo en cada silo
  v_orden int[] := '{}';        -- orden de llenado: primero los silos del asiento anterior, después los nuevos
  v_n int;
  v_i int;
  v_j int;
  v_act int;
  v_sig int;
  v_falta numeric;
  v_toma numeric;
  v_lugar numeric;
  v_llenos boolean := false;
  v_viejos uuid[];
  v_reparto jsonb := '[]';
  v_llenando int;
  v_ya_envasado numeric := 0;
begin
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then return jsonb_build_object('aplica', false); end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  -- E1 (prueba de punta a punta): con el turno abierto solo se asienta a pedido del envasado (llenado parcial hasta ahora).
  if li.registro_produccion <> 'estimado' or (t.estado = 'abierto' and not coalesce(p_parcial, false)) then
    return jsonb_build_object('aplica', false);
  end if;

  e := public.calcular_estimado_turno(t.id);
  v_total := round(coalesce((e ->> 'total_kg')::numeric, 0), 1);
  -- Ajuste de envasado: lo que este turno produjo y ya salió en sacos por un ajuste de envasado (turno registrado
  -- después del envasado) no entra otra vez al silo. La materia prima sí se descuenta completa.
  v_ya_envasado := public.absorber_ajustes_envasado(t.id, v_total, e);
  v_total := round(greatest(v_total - v_ya_envasado, 0), 1);
  v_mp := case when e ->> 'materia_prima_kg' is null then 0
               else round(greatest(0, (e ->> 'materia_prima_kg')::numeric - coalesce((e ->> 'consumo_registrado_kg')::numeric, 0)), 1) end;
  v_adit := round(coalesce((e ->> 'aditivos_por_receta_kg')::numeric, 0), 1);

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_falta
    from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null;

  -- Silos de la cascada: los de producto de la línea (activos), el que figura en uso y los del asiento anterior.
  for s in select x.id, x.codigo, x.capacidad_kg from public.silos x
            where (x.linea_id = li.id and x.activo) or x.id = li.silo_llenado_id
               or x.id in (select silo_id from public.eventos_turno
                            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado')
            order by x.codigo for update of x loop
    v_ids := v_ids || s.id; v_cod := v_cod || s.codigo; v_cap := v_cap || s.capacidad_kg;
    v_viejo_kg := v_viejo_kg || 0::numeric; v_viejo_lote := v_viejo_lote || null::uuid; v_nuevo := v_nuevo || 0::numeric;
  end loop;
  v_n := coalesce(array_length(v_ids, 1), 0);
  -- Asiento anterior por silo, en el orden en que se llenó.
  for s in select silo_id, sum(kg) as kg, (array_agg(lote_id order by registrado_en))[1] as lote, min(registrado_en) as desde
             from public.eventos_turno
            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado'
            group by silo_id order by min(registrado_en), min((detalle -> 0 ->> 'orden')::int) loop
    v_i := array_position(v_ids, s.silo_id);
    v_viejo_kg[v_i] := s.kg; v_viejo_lote[v_i] := s.lote;
    v_orden := v_orden || v_i;
  end loop;

  -- Mismo llenado y misma materia prima (descontada + faltante): no se toca; se devuelve el asiento vigente.
  -- Un asiento anterior a la cascada que dejó un silo sobre su capacidad se reparte aunque el estimado no cambie.
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp - v_adit) < 0.05
      and not exists (select 1 from unnest(v_orden) o(i)
                       where v_cap[o.i] is not null and public.saldo_silo(v_ids[o.i]) > v_cap[o.i] + 0.5
                         and public.silo_siguiente_llenado(li.id, v_ids[o.i]) is not null))
     or (not v_hay and v_total <= 0) then
    if v_hay and cardinality(v_orden) > 0 then
      for v_j in 1 .. cardinality(v_orden) loop
        v_i := v_orden[v_j];
        v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', v_viejo_kg[v_i],
                                                     'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_i]));
      end loop;
      v_act := v_orden[cardinality(v_orden)];
      return jsonb_build_object('aplica', true, 'cambio', false, 'llenado_kg', v_old_llen, 'silo', v_cod[v_act],
                                'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_act]),
                                'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                                'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                                'llenando', (select codigo from public.silos where id = li.silo_llenado_id),
                                'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                                'faltante_kg', round(v_old_falta, 1), 'reparto', v_reparto,
                                'todos_llenos', public.silos_llenos_linea(li.id),
                                'sobre_capacidad', public.silos_llenos_linea(li.id));
    end if;
    return jsonb_build_object('aplica', true, 'cambio', false);
  end if;

  v_prod := li.producto_id;
  if v_total > 0 and v_n > 0 and v_prod is null then
    raise exception 'La línea % no tiene producto: asígnelo en Catálogos → Planta → Líneas.', li.nombre;
  end if;

  -- Reparto nuevo. Se respeta lo que ya entró en cada silo (el pasado no cambia de silo).
  for v_i in 1 .. v_n loop
    v_sal := v_sal || (public.saldo_silo(v_ids[v_i]) - v_viejo_kg[v_i]);
  end loop;
  -- Lo que ya entró se respeta hasta la capacidad de cada silo (un asiento anterior que pasó la capacidad, de antes
  -- de la cascada, se reparte ahora: el exceso sigue al siguiente silo).
  v_toma := 0;  -- lo que se conserva del asiento anterior
  foreach v_i in array v_orden loop
    v_lugar := case when v_cap[v_i] is null then v_viejo_kg[v_i] else greatest(v_cap[v_i] - v_sal[v_i], 0) end;
    v_nuevo[v_i] := least(v_viejo_kg[v_i], v_lugar);
    v_sal[v_i] := v_sal[v_i] + v_nuevo[v_i];
    v_toma := v_toma + v_nuevo[v_i];
  end loop;
  if cardinality(v_orden) > 0 and v_total >= v_toma then
    --  · si el estimado sube, lo que falta entra al último silo que se llenaba y sigue en cascada;
    v_falta := v_total - v_toma;
    v_act := v_orden[cardinality(v_orden)];
  elsif cardinality(v_orden) > 0 then
    --  · si baja, sale primero del último silo que se llenó.
    v_falta := 0;
    v_toma := v_toma - v_total;
    for v_j in reverse cardinality(v_orden) .. 1 loop
      v_i := v_orden[v_j];
      v_lugar := least(v_nuevo[v_i], v_toma);
      v_nuevo[v_i] := v_nuevo[v_i] - v_lugar; v_sal[v_i] := v_sal[v_i] - v_lugar;
      v_toma := v_toma - v_lugar;
    end loop;
    v_act := null;
  else
    v_falta := v_total;
    v_act := coalesce(array_position(v_ids, li.silo_llenado_id), case when v_n > 0 then 1 end);
    if v_act is not null then v_orden := v_orden || v_act; end if;
  end if;
  -- Cascada: llena el silo actual hasta su capacidad y pasa al siguiente (el primero vacío en orden; si no hay vacío,
  -- el primero con lugar). El operador no elige. Si los silos están llenos, lo que sobra queda en el último y se avisa.
  while v_falta > 0 and v_act is not null loop
    v_lugar := case when v_cap[v_act] is null then v_falta else greatest(v_cap[v_act] - v_sal[v_act], 0) end;
    v_toma := least(v_lugar, v_falta);
    v_nuevo[v_act] := v_nuevo[v_act] + v_toma; v_sal[v_act] := v_sal[v_act] + v_toma; v_falta := v_falta - v_toma;
    exit when v_falta <= 0;
    v_sig := null;
    for v_i in 1 .. v_n loop
      if not v_i = any (v_orden) and v_sal[v_i] <= 0.5 then v_sig := v_i; exit; end if;
    end loop;
    if v_sig is null then
      for v_i in 1 .. v_n loop
        if not v_i = any (v_orden) and (v_cap[v_i] is null or v_sal[v_i] < v_cap[v_i]) then v_sig := v_i; exit; end if;
      end loop;
    end if;
    if v_sig is null then
      v_llenos := true;
      v_nuevo[v_act] := v_nuevo[v_act] + v_falta; v_sal[v_act] := v_sal[v_act] + v_falta; v_falta := 0;
      exit;
    end if;
    v_orden := v_orden || v_sig;
    v_act := v_sig;
  end loop;

  -- Lo del asiento anterior se guarda para sacarlo DESPUÉS de que entre el nuevo (E1: lo ya envasado no frena).
  select coalesce(array_agg(id), '{}') into v_viejos from public.eventos_turno
   where turno_id = t.id and asiento_estimado and anulado_en is null;
  perform 1 from public.eventos_turno where id = any (v_viejos) for update;

  if v_total > 0 and v_n = 0 then
    -- Sin silo de producto: no se asienta (se avisa en el turno). Se asienta al marcar los silos.
    v_orden := '{}';
  end if;

  -- Llenados nuevos, uno por silo: el mismo lote del asiento anterior, o el lote a granel del día con saldo, o uno nuevo.
  if cardinality(v_orden) > 0 and v_total > 0 then
    foreach v_i in array v_orden loop
      continue when v_nuevo[v_i] <= 0;
      lt := null;
      select * into lt from public.lotes_producidos where id = v_viejo_lote[v_i] and silo_id = v_ids[v_i] for update;
      if lt.id is null then
        select * into lt from public.lotes_producidos
         where silo_id = v_ids[v_i] and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
           and fecha_produccion = t.fecha  -- E4 (B3): un lote a granel por día de llenado
         order by creado_en desc limit 1
         for update;
      end if;
      if lt.id is null then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_prod, public.codigo_lote_planta(v_prod, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion', 'terminado',
                round(v_nuevo[v_i], 1), v_ids[v_i])
        returning * into lt;
      else
        update public.lotes_producidos set kg_producidos = kg_producidos + round(v_nuevo[v_i], 1) where id = lt.id returning * into lt;
      end if;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, nota, detalle)
      values (t.id, gen_random_uuid(), 'llenado', round(v_nuevo[v_i], 1), v_ids[v_i], lt.id, v_prod, true, true,
              'Estimado por horas de extrusora' || case when cardinality(v_orden) > 1 then ' (llenado en cascada)' else '' end,
              jsonb_build_array(jsonb_build_object('lote_id', lt.id, 'codigo', lt.codigo, 'kg', round(v_nuevo[v_i], 1), 'silo', v_cod[v_i],
                                 'producto', (select nombre from public.productos where id = v_prod),
                                 'factor', e -> 'factor', 'base_kg',
                                   case when v_primero is null then e -> 'base_kg' else '0'::jsonb end,
                                 'marcha_h', case when v_primero is null
                                   then (select coalesce(sum((x ->> 'marcha_h')::numeric), 0) from jsonb_array_elements(e -> 'extrusoras') x) else 0 end,
                                 'extrusoras', case when v_primero is null then e -> 'extrusoras' else '[]'::jsonb end,
                                 'total_turno_kg', v_total, 'ya_envasado_kg', v_ya_envasado, 'orden', jsonb_array_length(v_reparto) + 1,
                                 'parcial', t.estado = 'abierto', 'hasta', e -> 'hasta')))
      returning id into v_evento;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lt.id, 'produccion', round(v_nuevo[v_i], 1), v_evento,
              'Llenado estimado turno ' || t.fecha || case when t.estado = 'abierto' then ' (parcial, al envasar)' else '' end);
      v_primero := coalesce(v_primero, v_evento);
      v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', round(v_nuevo[v_i], 1), 'lote', lt.codigo);
    end loop;
  end if;

  -- Ahora sale el asiento anterior (llenados y consumos de materia prima).
  for ev in select * from public.eventos_turno where id = any (v_viejos) order by registrado_en loop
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
  if v_primero is null then
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0, 'falta_silo', true);
  end if;

  -- Materia prima por receta: primero HIS-EXT, luego soya (va con el primer llenado del turno).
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
  if v_adit > 0 then
    v_adit_tomado := public.consumo_por_receta(t.id, li.silo_aditivos_id, 'aditivo', v_adit);
    v_resta := greatest(v_resta, 0) + (v_adit - v_adit_tomado);
  end if;
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'aditivos_kg', v_adit_tomado, 'aditivos_receta_kg', v_adit,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_primero;

  -- El silo que se está llenando pasa solo: el último del reparto, o el siguiente si ese quedó lleno.
  v_act := null;
  foreach v_i in array v_orden loop
    if v_nuevo[v_i] > 0 then v_act := v_i; end if;
  end loop;
  v_llenando := v_act;
  if v_cap[v_act] is not null and public.saldo_silo(v_ids[v_act]) >= v_cap[v_act] then
    v_llenando := coalesce(array_position(v_ids, public.silo_siguiente_llenado(li.id, v_ids[v_act])), v_act);
  end if;
  -- Solo lo mueve el turno más reciente con llenado: recalcular un turno anterior no hace retroceder la cascada.
  if not exists (select 1 from public.eventos_turno e2 join public.turnos_planta t2 on t2.id = e2.turno_id
                  where t2.linea_id = li.id and t2.id <> t.id and t2.abierto_en > t.abierto_en
                    and e2.tipo = 'llenado' and e2.asiento_estimado and e2.anulado_en is null) then
    update public.lineas_planta set silo_llenado_id = v_ids[v_llenando] where id = li.id and silo_llenado_id is distinct from v_ids[v_llenando];
  else
    v_llenando := array_position(v_ids, li.silo_llenado_id);
  end if;

  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_cod[v_act],
                            'lote', v_reparto -> -1 ->> 'lote',
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                            'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                            'llenando', case when v_llenando is not null then v_cod[v_llenando] end,
                            'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                            'reparto', v_reparto,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'aditivos_kg', v_adit_tomado, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'todos_llenos', v_llenos, 'sobre_capacidad', v_llenos,
                            'ya_envasado_kg', v_ya_envasado);
end $function$;
revoke execute on function public.asentar_estimado_turno(uuid, boolean) from public, anon, authenticated;

-- 6. Lo que queda de cada ajuste controlado (para el corte o el conteo) ---------------------------------------------
create or replace function public.ajustes_envasado_pendientes(p_linea uuid default null)
returns table (envasado_silo_id uuid, silo text, envasado_en timestamptz, ajuste_kg numeric, descontado_kg numeric, pendiente_kg numeric)
language sql stable security definer
set search_path = public as $$
  select a.envasado_silo_id, s.codigo, a.envasado_en, a.kg,
         coalesce((select sum(b.kg) from public.ajustes_envasado_absorcion b where b.ajuste_id = a.id), 0),
         a.kg - coalesce((select sum(b.kg) from public.ajustes_envasado_absorcion b where b.ajuste_id = a.id), 0)
    from public.ajustes_envasado a join public.silos s on s.id = a.silo_id
   where public.es_personal() and (p_linea is null or a.linea_id = p_linea)
     and not exists (select 1 from public.envasados_silo v where v.id = a.envasado_silo_id and v.anulado_en is not null)
   order by a.envasado_en desc
$$;
revoke execute on function public.ajustes_envasado_pendientes(uuid) from public, anon;
grant execute on function public.ajustes_envasado_pendientes(uuid) to authenticated;
