-- Producción · Envasado desde silo, conteo de silos y lotes (observaciones 44 a 60 del registro guiado del 13/12/2026).
--
-- Qué cambia:
--   1. Tope del envasado desde silo (obs. 48), interruptor «envasado_tope_silo», NACE APAGADO tras la revisión de
--      especialistas (el 2 % sobre el saldo frena los últimos sacos cuando la harina real supera al estimado, el conteo
--      semanal no se puede rehacer y un conteo por aprobar más su ajuste del envasado suman dos veces). Encendido: no se envasa más que el saldo a granel del silo + la tolerancia (valor, 2 %). Para pasar de ahí
--      hace falta un conteo firmado de ese silo, posterior al último envasado y de las últimas 48 h, que muestre al
--      menos lo que se envasa. Con el interruptor apagado se vuelve al comportamiento anterior (ajuste al lote).
--   2. Código propio del lote de sacos (obs. 49), interruptor «envasado_codigo_pt», NACE APAGADO (cambia los códigos
--      que ve despacho): encendido, cada envasado crea un lote nuevo PT-<lote de silo> (PT-HIS-261213-01; si el mismo
--      lote de silo se envasa otra vez, -2, -3). No renombra lotes existentes.
--   3. Vínculo al lote de silo de origen: lotes_producidos.lote_origen_id (los lotes de sacos que nacen de un envasado
--      guardan el lote a granel del que salieron) y la trazabilidad (lotes_entrada_lote / lotes_salida_lote) sigue
--      también los envasados desde silo. Se completa para los envasados ya registrados cuando el lote de sacos tiene
--      un solo lote de silo de origen.
--   4. Nave al envasar (obs. 57): envasados_silo.nave, opcional; se copia al lote de sacos si no tiene nave.
-- Reversión: supabase/revertir/20280218000100_produccion_envasado_lotes.sql

-- 1 y 2. Interruptores ---------------------------------------------------------------------------
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('envasado_tope_silo', 'Envasado desde silo con tope',
  'No se envasa desde un silo más que su saldo a granel más esta tolerancia. Para pasar de ahí, primero un conteo firmado del silo que muestre esos kilos. Nace apagado: revisar antes la tolerancia y el conteo semanal.',
  3, 'obs. 48', false, 2, '%'),
 ('envasado_codigo_pt', 'Código PT para los sacos envasados desde silo',
  'Cada envasado desde silo crea su propio lote de sacos con el código PT- y el del lote de silo de origen (PT-HIS-261213-01, -2, -3). Cambia los códigos que ve despacho.',
  3, 'obs. 49', false, null, null)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'envasado_tope_silo', false, 2, 'Nace apagado (revisión de especialistas): el 2 % sobre el saldo frenaría los últimos sacos de cada silo.'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'envasado_tope_silo');

-- 3 y 4. Columnas ----------------------------------------------------------------------------------
alter table public.lotes_producidos add column if not exists lote_origen_id uuid references public.lotes_producidos (id) on delete set null;
create index if not exists lotes_producidos_origen_idx on public.lotes_producidos (lote_origen_id) where lote_origen_id is not null;
comment on column public.lotes_producidos.lote_origen_id is
  'Lote a granel (silo) del que salió este lote de sacos al envasar desde silo. Nulo en los demás lotes.';
alter table public.envasados_silo add column if not exists nave text check (nave is null or length(btrim(nave)) between 1 and 40);

-- Envasados ya registrados: el lote de sacos con un solo lote de silo de origen guarda ese origen.
update public.lotes_producidos l
   set lote_origen_id = o.origen_id
  from (select (p ->> 'lote_id')::uuid as lote_id, min(p ->> 'origen_id')::uuid as origen_id
          from public.envasados_silo v
          cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
         where v.anulado_en is null and p ? 'lote_id' and p ? 'origen_id'
         group by 1
        having count(distinct p ->> 'origen_id') = 1) o
 where l.id = o.lote_id and l.lote_origen_id is null;

-- Código PT- libre para un lote de sacos que sale del lote de silo p_origen: PT-X, PT-X-2, PT-X-3…
create or replace function public.codigo_lote_pt(p_origen text)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_base text := left('PT-' || upper(btrim(p_origen)), 36);
  v_cod text := v_base;
  n integer := 1;
begin
  while exists (select 1 from public.lotes_producidos where codigo = v_cod) loop
    n := n + 1;
    v_cod := v_base || '-' || n;
  end loop;
  return v_cod;
end $$;
revoke execute on function public.codigo_lote_pt(text) from public, anon, authenticated;

-- Tope de un silo para la pantalla «Envasado»: saldo a granel, tolerancia, tope y el último conteo vigente.
create or replace function public.tope_envasado_silo(p_silo uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_saldo numeric;
  v_tol numeric := coalesce(public.control_valor('envasado_tope_silo', 2), 2);
  c public.conteos_silo;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  select coalesce(sum(saldo_kg), 0) into v_saldo from public.lotes_producidos
   where silo_id = p_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0;
  select * into c from public.conteos_silo
   where silo_id = p_silo and estado in ('ok', 'por_aprobar', 'aprobado') and contado_en >= now() - interval '48 hours'
     and contado_en > coalesce((select max(registrado_en) from public.envasados_silo where silo_id = p_silo and anulado_en is null), '-infinity')
   order by contado_en desc limit 1;
  return jsonb_build_object('activo', public.control_activo('envasado_tope_silo'), 'saldo_kg', round(v_saldo, 1),
    'tolerancia_pct', v_tol, 'tope_kg', round(greatest(v_saldo, coalesce(c.kg_contado, 0)) * (1 + v_tol / 100), 1),
    'conteo_kg', c.kg_contado, 'conteo_en', c.contado_en);
end $$;
revoke execute on function public.tope_envasado_silo(uuid) from public, anon;
grant execute on function public.tope_envasado_silo(uuid) to authenticated;

-- Envasado desde silo con tope (obs. 48), código PT (obs. 49), origen y nave (obs. 57).
-- p_datos: {uid, silo_id, producto_id, presentacion, unidades, kg_balanza?, envasado_en?, destino?, nota?, nave?, jefe_id, pin|firma}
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
  if t.id is not null and (s.id = li.silo_llenado_id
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
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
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
            left(format('Envasado desde %s mayor que lo estimado en el silo', s.codigo), 300));
  end if;

  -- Sale el lote más antiguo primero; cada parte va a un lote envasado con la fecha de producción de su día.
  v_falta := v_kg;
  select vida_util_dias into v_vida from public.productos where id = v_producto;
  for lg in select id, codigo, saldo_kg, fecha_produccion from public.lotes_producidos
             where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             order by creado_en, codigo
             for update loop
    exit when v_falta <= 0;
    v_sale := round(least(lg.saldo_kg, v_falta), 1);
    continue when v_sale <= 0;
    v_acum := v_acum + v_sale;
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
      values (l.id, 'produccion', v_u, v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    else
      insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    end if;
    insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
    values (lg.id, 'consumo', -v_sale, v_id, left(format('Envasado a %s (%s)', l.codigo, s.codigo), 300));
    v_partes := v_partes || jsonb_build_object('origen_id', lg.id, 'origen', lg.codigo, 'fecha_produccion', lg.fecha_produccion,
                                               'lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'unidades', v_u);
    v_falta := round(v_falta - v_sale, 1);
  end loop;

  select coalesce(sum(saldo_kg), 0) into v_saldo
    from public.lotes_producidos where silo_id = s.id and clase = 'terminado' and presentacion = 'granel';
  update public.envasados_silo
     set detalle = jsonb_build_object('silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'saldo_silo_kg', v_saldo,
                              'nave', v_nave)
   where id = v_id;

  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste,
                            'saldo_silo_kg', v_saldo, 'propone_cierre_lote', v_saldo <= 0,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;
revoke execute on function public.envasar_desde_silo(jsonb) from public, anon;
grant execute on function public.envasar_desde_silo(jsonb) to authenticated;

-- Trazabilidad: sigue también los envasados desde silo (lote de sacos ↔ lote a granel).
create or replace function public.lotes_entrada_lote(p_lote uuid)
returns table (lote_id uuid, kg numeric)
language sql
stable
security definer
set search_path = public
as $$
  with grupos as (
    select coalesce(e.turno_id, e.cierre_dia_id) as g
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where m.lote_id = p_lote and m.tipo in ('produccion', 'anulacion_envasado')
     group by 1
    having sum(m.kg) > 0
  )
  select x.lote_id, sum(x.kg) from (
    select m.lote_id, -sum(m.kg) as kg
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where coalesce(e.turno_id, e.cierre_dia_id) in (select g from grupos)
       and m.tipo in ('consumo', 'anulacion_consumo') and m.lote_id <> p_lote
     group by m.lote_id
    having sum(m.kg) < 0
    union all
    -- Envasado desde silo: el lote de sacos sale del lote a granel de cada parte del envasado.
    select (p ->> 'origen_id')::uuid, sum((p ->> 'kg')::numeric)
      from public.envasados_silo v
      cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
     where v.anulado_en is null and p ->> 'lote_id' = p_lote::text and p ->> 'origen_id' <> p_lote::text
     group by 1) x
   group by x.lote_id
$$;
revoke execute on function public.lotes_entrada_lote(uuid) from public, anon, authenticated;

create or replace function public.lotes_salida_lote(p_lote uuid)
returns table (lote_id uuid, kg numeric)
language sql
stable
security definer
set search_path = public
as $$
  with grupos as (
    select coalesce(e.turno_id, e.cierre_dia_id) as g
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where m.lote_id = p_lote and m.tipo in ('consumo', 'anulacion_consumo')
     group by 1
    having sum(m.kg) < 0
  )
  select x.lote_id, sum(x.kg) from (
    select m.lote_id, sum(m.kg) as kg
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where coalesce(e.turno_id, e.cierre_dia_id) in (select g from grupos)
       and m.tipo in ('produccion', 'anulacion_envasado') and m.lote_id <> p_lote
     group by m.lote_id
    having sum(m.kg) > 0
    union all
    -- Envasado desde silo: los lotes de sacos que salieron de este lote a granel.
    select (p ->> 'lote_id')::uuid, sum((p ->> 'kg')::numeric)
      from public.envasados_silo v
      cross join lateral jsonb_array_elements(coalesce(v.detalle -> 'partes', '[]')) p
     where v.anulado_en is null and p ->> 'origen_id' = p_lote::text and p ->> 'lote_id' <> p_lote::text
     group by 1) x
   group by x.lote_id
$$;
revoke execute on function public.lotes_salida_lote(uuid) from public, anon, authenticated;

