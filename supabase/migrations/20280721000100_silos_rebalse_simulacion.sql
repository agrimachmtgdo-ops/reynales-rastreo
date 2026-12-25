-- Llenado de los silos de harina por rebalse, SOLO EN SIMULACIÓN (Gerencia, 25/12/2026).
-- La planta llena los silos sola y en orden: EX-01, EX-02, EX-03, EX-04. Si un silo anterior vuelve a tener lugar, la
-- harina entra primero ahí. Se produce y se envasa a la vez, y el operador solo decide de qué silo envasa.
-- Aquí no hay tablas, disparadores ni escrituras: dos funciones que calculan y una que lee los registros. No mueve
-- existencias, no reasigna lo ya cargado y no enciende el reparto por hora del turno (20280528000100).

-- Motor --------------------------------------------------------------------------------------------------------------
-- Entra un caso y sale su historia; no lee la base. Entre dos hechos los caudales son constantes, así que cada silo sube
-- o baja en línea recta y el cálculo es exacto: se corta en cada hecho y cada vez que un silo se llena o se vacía.
--   silos:     [{id, codigo, capacidad_kg|null, inicial_kg, inicial_comprobado}] en el orden del transportador
--   ingresos:  [{id, turno, lote, desde, hasta, kg, exacto}]   una extrusora o un tramo por línea
--   salidas:   [{id, silo, desde, hasta, kg, exacto}]          un envasado
--   ajustes:   [{silo, en, kg}]
--   controles: [{silo, en, kg, aplica, comprobado}]            aplica: el silo pasa a tener esos kg; si no, solo se compara
create function public.simular_rebalse(p jsonb)
returns jsonb language plpgsql immutable parallel safe set search_path to 'public', 'pg_temp' as $$
declare
  c_eps constant numeric := 0.000001;
  v_ini timestamptz := (p ->> 'desde')::timestamptz;
  v_fin timestamptz := (p ->> 'hasta')::timestamptz;
  n int := jsonb_array_length(coalesce(p -> 'silos', '[]'));
  v_id text[]; v_cod text[]; v_cap numeric[]; s numeric[]; v_inicial numeric[]; v_comp boolean[];
  v_entro numeric[]; v_salio numeric[]; v_falta numeric[]; v_ajuste numeric[]; v_max numeric[]; v_tope boolean[]; v_lleno boolean[];
  v_lotes jsonb[]; v_dudas jsonb[];
  a numeric[]; r numeric[]; sale numeric[];
  t timestamptz; t1 timestamptz; h numeric; d numeric; q numeric; rem numeric; net numeric; w numeric;
  e record; i int; x numeric; v_vueltas int := 0;
  v_asig jsonb := '{}'; v_pend jsonb := '{}'; v_fsal jsonb := '{}'; v_orig jsonb := '{}';
  v_puntos jsonb := '[]'; v_tramos jsonb := '[]'; v_hechos jsonb := '[]'; v_controles jsonb := '[]';
  v_k text; v_p jsonb; v_ubicar numeric := 0; v_silos jsonb := '[]'; v_ing jsonb; v_sal jsonb; v_prod numeric; v_mot jsonb;
begin
  if n = 0 then raise exception 'Falta indicar los silos.'; end if;
  if v_ini is null or v_fin is null or v_fin <= v_ini then raise exception 'El final tiene que ser posterior al comienzo.'; end if;
  if exists (select 1 from jsonb_array_elements(p -> 'silos') y where coalesce((y ->> 'inicial_kg')::numeric, 0) < 0 or (y ->> 'capacidad_kg')::numeric <= 0)
     or exists (select 1 from jsonb_array_elements(coalesce(p -> 'ingresos', '[]') || coalesce(p -> 'salidas', '[]')) y
                 where (y ->> 'kg')::numeric is null or (y ->> 'kg')::numeric < 0 or (y ->> 'desde')::timestamptz is null or (y ->> 'hasta')::timestamptz < (y ->> 'desde')::timestamptz) then
    raise exception 'Hay un kilo negativo o una hora que termina antes de empezar.';
  end if;
  select array_agg(y ->> 'id' order by o), array_agg(y ->> 'codigo' order by o), array_agg((y ->> 'capacidad_kg')::numeric order by o),
         array_agg(coalesce((y ->> 'inicial_kg')::numeric, 0) order by o), array_agg(coalesce((y ->> 'inicial_comprobado')::boolean, false) order by o)
    into v_id, v_cod, v_cap, s, v_comp from jsonb_array_elements(p -> 'silos') with ordinality u(y, o);
  if exists (select 1 from jsonb_array_elements(coalesce(p -> 'salidas', '[]') || coalesce(p -> 'ajustes', '[]') || coalesce(p -> 'controles', '[]')) y
              where not coalesce(y ->> 'silo', '') = any (v_id)) then raise exception 'Un envasado o un control nombra un silo que no está en la lista.'; end if;
  v_inicial := s; v_max := s;
  v_entro := array_fill(0::numeric, array[n]); v_salio := v_entro; v_falta := v_entro; v_ajuste := v_entro;
  v_tope := array_fill(false, array[n]); v_lleno := v_tope;
  v_dudas := array_fill('[]'::jsonb, array[n]);
  -- Origen de la harina de cada silo: con una mezcla no se sabe cuál salió primero, así que se listan todos los posibles.
  for i in 1 .. n loop
    v_lotes[i] := case when s[i] > 0 then '{"Saldo inicial": true}'::jsonb else '{}'::jsonb end;
    v_lleno[i] := v_cap[i] is not null and s[i] >= v_cap[i];
    if v_cap[i] is not null and s[i] > v_cap[i] then v_dudas[i] := v_dudas[i] || '["Empieza con más de lo que cabe"]'::jsonb; end if;
  end loop;

  t := v_ini;
  loop
    -- 1. Hechos de este instante: primero lo que sale (deja lugar), después ajustes, controles físicos e ingresos sin duración.
    for e in
      select 1 as paso, y, o from jsonb_array_elements(coalesce(p -> 'salidas', '[]')) with ordinality u(y, o)
       where (y ->> 'desde')::timestamptz = t and coalesce((y ->> 'hasta')::timestamptz, t) = t
      union all select 2, y, o from jsonb_array_elements(coalesce(p -> 'ajustes', '[]')) with ordinality u(y, o) where (y ->> 'en')::timestamptz = t
      union all select 3, y, o from jsonb_array_elements(coalesce(p -> 'controles', '[]')) with ordinality u(y, o) where (y ->> 'en')::timestamptz = t
      union all select 4, y, o from jsonb_array_elements(coalesce(p -> 'ingresos', '[]')) with ordinality u(y, o)
       where (y ->> 'desde')::timestamptz = t and coalesce((y ->> 'hasta')::timestamptz, t) = t
      order by 1, 3
    loop
      i := array_position(v_id, e.y ->> 'silo');
      x := (e.y ->> 'kg')::numeric;
      if e.paso = 1 then
        v_k := e.y ->> 'id';
        v_orig := jsonb_set(v_orig, array[v_k], coalesce(v_orig -> v_k, '{}') || v_lotes[i]);
        w := least(s[i], x);
        s[i] := s[i] - w; v_salio[i] := v_salio[i] + w; v_falta[i] := v_falta[i] + x - w;
        if x - w > c_eps then v_fsal := jsonb_set(v_fsal, array[v_k], to_jsonb(coalesce((v_fsal ->> v_k)::numeric, 0) + x - w)); end if;
      elsif e.paso = 2 then
        w := greatest(x, -s[i]); s[i] := s[i] + w; v_ajuste[i] := v_ajuste[i] + w;
      elsif e.paso = 3 then
        v_controles := v_controles || jsonb_build_object('silo', v_cod[i], 'en', t, 'medido_kg', round(x, 1), 'simulado_kg', round(s[i], 1), 'diferencia_kg', round(x - s[i], 1),
          'aplica', coalesce((e.y ->> 'aplica')::boolean, false), 'comprobado', coalesce((e.y ->> 'comprobado')::boolean, false));
        if (e.y ->> 'aplica')::boolean then
          v_ajuste[i] := v_ajuste[i] + x - s[i]; s[i] := x;
          v_comp[i] := coalesce((e.y ->> 'comprobado')::boolean, false);
          if v_comp[i] then
            v_dudas[i] := '[]';
            -- Solo un vacío comprobado en planta borra los orígenes anteriores: un cero calculado no prueba que se vació.
            v_lotes[i] := case when x = 0 then '{}'::jsonb else v_lotes[i] end;
          elsif x = 0 then v_dudas[i] := v_dudas[i] || '["Se declaró vacío sin comprobación física"]'::jsonb; end if;
        end if;
      else
        rem := x; v_k := e.y ->> 'id';
        for i in 1 .. n loop
          w := least(rem, case when v_cap[i] is null then rem else greatest(v_cap[i] - s[i], 0) end);
          if w > 0 then
            s[i] := s[i] + w; v_entro[i] := v_entro[i] + w; rem := rem - w;
            v_lotes[i] := v_lotes[i] || jsonb_build_object(coalesce(e.y ->> 'lote', e.y ->> 'turno', v_k), true);
            v_asig := jsonb_set(v_asig, array[v_k], coalesce(v_asig -> v_k, '{}') || jsonb_build_object(v_cod[i], coalesce((v_asig -> v_k ->> v_cod[i])::numeric, 0) + w));
          end if;
        end loop;
        if rem > c_eps then v_pend := jsonb_set(v_pend, array[v_k], to_jsonb(coalesce((v_pend ->> v_k)::numeric, 0) + rem)); v_ubicar := v_ubicar + rem; end if;
      end if;
    end loop;
    for i in 1 .. n loop v_max[i] := greatest(v_max[i], s[i]); end loop;
    -- Dos puntos con la misma hora son un salto: antes y después del hecho.
    v_p := jsonb_build_object('en', t, 'kg', (select jsonb_agg(round(z, 1)) from unnest(s) z), 'por_ubicar', round(v_ubicar, 1));
    if v_puntos -> -1 is distinct from v_p then v_puntos := v_puntos || v_p; end if;
    exit when t >= v_fin;

    -- 2. Hasta el hecho siguiente, los caudales no cambian.
    select min(z) into t1 from (
      select v_fin as z
      union all select z from jsonb_array_elements(coalesce(p -> 'ingresos', '[]') || coalesce(p -> 'salidas', '[]')) y,
                 lateral (values ((y ->> 'desde')::timestamptz), (coalesce((y ->> 'hasta')::timestamptz, (y ->> 'desde')::timestamptz))) k(z)
      union all select (y ->> 'en')::timestamptz from jsonb_array_elements(coalesce(p -> 'ajustes', '[]') || coalesce(p -> 'controles', '[]')) y) f where z > t;
    select jsonb_object_agg(y ->> 'id', (y ->> 'kg')::numeric * 3600 / extract(epoch from (y ->> 'hasta')::timestamptz - (y ->> 'desde')::timestamptz))
      into v_ing from jsonb_array_elements(coalesce(p -> 'ingresos', '[]')) y where (y ->> 'desde')::timestamptz <= t and (y ->> 'hasta')::timestamptz > t and (y ->> 'kg')::numeric > 0;
    select jsonb_object_agg(y ->> 'id', jsonb_build_object('s', array_position(v_id, y ->> 'silo'), 'r', (y ->> 'kg')::numeric * 3600 / extract(epoch from (y ->> 'hasta')::timestamptz - (y ->> 'desde')::timestamptz)))
      into v_sal from jsonb_array_elements(coalesce(p -> 'salidas', '[]')) y where (y ->> 'desde')::timestamptz <= t and (y ->> 'hasta')::timestamptz > t and (y ->> 'kg')::numeric > 0;
    q := coalesce((select sum(value::numeric) from jsonb_each_text(coalesce(v_ing, '{}'))), 0);
    for i in 1 .. n loop
      r[i] := coalesce((select sum((value ->> 'r')::numeric) from jsonb_each(coalesce(v_sal, '{}')) where (value ->> 's')::int = i), 0);
    end loop;
    h := extract(epoch from t1 - t) / 3600;

    while h > c_eps / 1000 loop
      v_vueltas := v_vueltas + 1;
      if v_vueltas > 20000 then raise exception 'El período tiene demasiados movimientos: elija menos días.'; end if;
      rem := q;
      d := h;
      for i in 1 .. n loop
        -- El primer silo con lugar recibe todo. Uno lleno solo recibe lo que se le está sacando. Uno pasado de su
        -- capacidad no recibe nada hasta bajar de ella.
        a[i] := case when v_cap[i] is null or s[i] < v_cap[i] - c_eps then rem when s[i] > v_cap[i] + c_eps then 0 else least(rem, r[i]) end;
        rem := rem - a[i];
        sale[i] := case when s[i] <= c_eps then least(r[i], a[i]) else r[i] end;
        net := a[i] - sale[i];
        if net > 0 and v_cap[i] is not null and s[i] < v_cap[i] - c_eps then d := least(d, (v_cap[i] - s[i]) / net);
        elsif net < 0 and v_cap[i] is not null and s[i] > v_cap[i] + c_eps then d := least(d, (v_cap[i] - s[i]) / net);
        elsif net < 0 and s[i] > c_eps then d := least(d, s[i] / -net); end if;
      end loop;
      v_tramos := v_tramos || jsonb_build_object('desde', t, 'hasta', case when d >= h then t1 else t + make_interval(secs => (d * 3600)::double precision) end,
        'produccion', round(q, 1), 'por_ubicar', round(rem, 1),
        'entra', coalesce((select jsonb_object_agg(v_cod[k], round(a[k], 1)) from generate_series(1, n) k where a[k] > 0.05), '{}'),
        'sale', coalesce((select jsonb_object_agg(v_cod[k], round(sale[k], 1)) from generate_series(1, n) k where r[k] > 0), '{}'));
      v_ubicar := v_ubicar + rem * d;
      for i in 1 .. n loop
        s[i] := s[i] + (a[i] - sale[i]) * d;
        if abs(s[i]) < 0.0005 then s[i] := 0; elsif v_cap[i] is not null and abs(s[i] - v_cap[i]) < 0.0005 then s[i] := v_cap[i]; end if;
        v_max[i] := greatest(v_max[i], s[i]);
        v_entro[i] := v_entro[i] + a[i] * d; v_salio[i] := v_salio[i] + sale[i] * d; v_falta[i] := v_falta[i] + (r[i] - sale[i]) * d;
        if a[i] > 0 then
          for e in select key, value::numeric as kgh from jsonb_each_text(v_ing) loop
            v_asig := jsonb_set(v_asig, array[e.key], coalesce(v_asig -> e.key, '{}') || jsonb_build_object(v_cod[i], coalesce((v_asig -> e.key ->> v_cod[i])::numeric, 0) + a[i] * d * e.kgh / q));
            v_lotes[i] := v_lotes[i] || (select jsonb_build_object(coalesce(y ->> 'lote', y ->> 'turno', e.key), true) from jsonb_array_elements(p -> 'ingresos') y where y ->> 'id' = e.key limit 1);
          end loop;
        end if;
        if r[i] > 0 then
          for e in select key, (value ->> 'r')::numeric as kgh from jsonb_each(v_sal) where (value ->> 's')::int = i loop
            v_orig := jsonb_set(v_orig, array[e.key], coalesce(v_orig -> e.key, '{}') || v_lotes[i]);
            if r[i] - sale[i] > c_eps then v_fsal := jsonb_set(v_fsal, array[e.key], to_jsonb(coalesce((v_fsal ->> e.key)::numeric, 0) + (r[i] - sale[i]) * d * e.kgh / r[i])); end if;
          end loop;
        end if;
      end loop;
      if rem > 0 then
        for e in select key, value::numeric as kgh from jsonb_each_text(v_ing) loop
          v_pend := jsonb_set(v_pend, array[e.key], to_jsonb(coalesce((v_pend ->> e.key)::numeric, 0) + rem * d * e.kgh / q));
        end loop;
      end if;
      t := case when d >= h then t1 else t + make_interval(secs => (d * 3600)::double precision) end;
      h := h - d;
      for i in 1 .. n loop
        if v_cap[i] is not null and s[i] >= v_cap[i] and not v_lleno[i] then
          v_lleno[i] := true; v_tope[i] := true;
          v_hechos := v_hechos || jsonb_build_object('en', t, 'silo', v_cod[i], 'tipo', 'lleno');
        elsif v_lleno[i] and s[i] < v_cap[i] - 1 then
          v_lleno[i] := false;
          v_hechos := v_hechos || jsonb_build_object('en', t, 'silo', v_cod[i], 'tipo', 'con_lugar');
        end if;
      end loop;
      v_puntos := v_puntos || jsonb_build_object('en', t, 'kg', (select jsonb_agg(round(z, 1)) from unnest(s) z), 'por_ubicar', round(v_ubicar, 1));
    end loop;
    t := t1;
  end loop;

  -- 3. Resultado, con la confianza de cada saldo y sus motivos.
  for i in 1 .. n loop
    v_mot := v_dudas[i];
    if not v_comp[i] then v_mot := v_mot || '["El saldo de partida no se comprobó en planta"]'::jsonb; end if;
    if v_falta[i] > 0.05 then v_mot := v_mot || '["Se envasó más de lo que había según el cálculo"]'::jsonb; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(p -> 'salidas', '[]')) y where y ->> 'silo' = v_id[i] and not coalesce((y ->> 'exacto')::boolean, true)) then
      v_mot := v_mot || '["Hay envasados sin hora de inicio y fin"]'::jsonb; end if;
    if v_entro[i] > 0.05 and exists (select 1 from jsonb_array_elements(coalesce(p -> 'ingresos', '[]')) y where not coalesce((y ->> 'exacto')::boolean, true) and coalesce((v_asig -> (y ->> 'id') ->> v_cod[i])::numeric, 0) > 0.05) then
      v_mot := v_mot || '["Hay producción repartida con un promedio por hora"]'::jsonb; end if;
    if v_tope[i] then v_mot := v_mot || '["Llegó a su capacidad, que es provisional"]'::jsonb; end if;
    v_silos := v_silos || jsonb_build_object('id', v_id[i], 'codigo', v_cod[i], 'capacidad_kg', v_cap[i], 'inicial_kg', round(v_inicial[i], 1), 'entro_kg', round(v_entro[i], 1),
      'salio_kg', round(v_salio[i], 1), 'ajuste_kg', round(v_ajuste[i], 1), 'final_kg', round(s[i], 1), 'maximo_kg', round(v_max[i], 1), 'faltante_kg', round(v_falta[i], 1),
      'origenes', coalesce((select jsonb_agg(z order by z) from jsonb_object_keys(v_lotes[i]) z), '[]'),
      'confianza', case when jsonb_array_length(v_dudas[i]) > 0 or not v_comp[i] or v_falta[i] > 0.05 then 'baja' when jsonb_array_length(v_mot) > 0 then 'media' else 'alta' end, 'motivos', v_mot);
  end loop;
  -- Un ingreso o un envasado que pasa los límites del período cuenta completo: quien arma el caso lo recorta antes.
  select coalesce(sum((y ->> 'kg')::numeric), 0) into v_prod from jsonb_array_elements(coalesce(p -> 'ingresos', '[]')) y;
  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'silos', v_silos, 'puntos', v_puntos, 'tramos', v_tramos, 'hechos', v_hechos, 'controles', v_controles,
    'ingresos', coalesce((select jsonb_agg(jsonb_build_object('id', y ->> 'id', 'turno', y ->> 'turno', 'kg', round((y ->> 'kg')::numeric, 1),
                   'silos', coalesce((select jsonb_object_agg(key, round(value::numeric, 1)) from jsonb_each_text(v_asig -> (y ->> 'id')) where value::numeric > 0.05), '{}'),
                   'por_ubicar_kg', round(coalesce((v_pend ->> (y ->> 'id'))::numeric, 0), 1)) order by (y ->> 'desde')::timestamptz, o) from jsonb_array_elements(coalesce(p -> 'ingresos', '[]')) with ordinality u(y, o)), '[]'),
    'salidas', coalesce((select jsonb_agg(jsonb_build_object('id', y ->> 'id', 'silo', v_cod[array_position(v_id, y ->> 'silo')], 'desde', y ->> 'desde', 'kg', round((y ->> 'kg')::numeric, 1),
                   'faltante_kg', round(coalesce((v_fsal ->> (y ->> 'id'))::numeric, 0), 1),
                   'origenes', coalesce((select jsonb_agg(z order by z) from jsonb_object_keys(coalesce(v_orig -> (y ->> 'id'), '{}')) z), '[]')) order by (y ->> 'desde')::timestamptz, o) from jsonb_array_elements(coalesce(p -> 'salidas', '[]')) with ordinality u(y, o)), '[]'),
    'total', (select jsonb_build_object('inicial_kg', round(sum(v_inicial[k]), 1), 'producido_kg', round(v_prod, 1), 'envasado_kg', round(sum(v_salio[k] + v_falta[k]), 1), 'ajuste_kg', round(sum(v_ajuste[k]), 1),
                'final_kg', round(sum(s[k]), 1), 'por_ubicar_kg', round(v_ubicar, 1), 'faltante_kg', round(sum(v_falta[k]), 1),
                -- Tiene que dar cero: nada se crea ni se pierde al simular.
                'control_kg', round(sum(v_inicial[k]) + v_prod + sum(v_ajuste[k]) - sum(v_salio[k]) - sum(s[k]) - v_ubicar, 1)) from generate_series(1, n) k));
end $$;
comment on function public.simular_rebalse(jsonb) is 'Motor del llenado por rebalse: recibe silos, producción, envasados y controles, y devuelve la historia minuto a minuto. No lee ni escribe la base.';

-- Lectura ------------------------------------------------------------------------------------------------------------
-- Arma el caso con lo registrado en el período y lo compara con el reparto que hoy tiene el sistema.
-- p_inicial: {id del silo: kg} para partir de una medición en lugar del saldo del sistema.
create function public.simular_silos_harina(p_desde timestamptz, p_hasta timestamptz default now(), p_inicial jsonb default null, p_linea uuid default null)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  v_caso jsonb; v_res jsonb; v_silos jsonb; v_ing jsonb; v_turnos jsonb; v_aviso jsonb := '[]'; v_ids uuid[]; v_conteo timestamptz;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'La simulación de los silos la consultan gerencia y el administrador.' using errcode = '42501';
  end if;
  p_hasta := coalesce(p_hasta, now());
  if p_desde is null or p_hasta <= p_desde then raise exception 'El final tiene que ser posterior al comienzo.'; end if;
  if p_hasta > now() + interval '1 minute' then raise exception 'La simulación no puede pasar de la hora actual.'; end if;
  if p_hasta - p_desde > interval '31 days' then raise exception 'Elija hasta 31 días.'; end if;
  if exists (select 1 from jsonb_each_text(coalesce(p_inicial, '{}')) where value::numeric < 0 or value::numeric > 100000) then raise exception 'Revise los kilos de partida.'; end if;
  -- Conteo a ciegas: con un conteo físico abierto, quien puede contar no recibe saldos.
  select k.corte into v_conteo from public.conteos_corte k where k.estado = 'abierto';
  if v_conteo is not null and public.opera_planta() then return jsonb_build_object('conteo_abierto', v_conteo, 'simulacion', null); end if;

  -- Un transportador por línea: el rebalse nunca pasa a los silos de otra.
  p_linea := coalesce(p_linea, (select s.linea_id from public.silos s join public.lineas_planta l on l.id = s.linea_id where s.activo and l.activo and public.es_silo_harina(s.id) order by l.orden, l.codigo limit 1));
  select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'capacidad_kg', s.capacidad_kg, 'inicial_comprobado', coalesce(p_inicial, '{}') ? s.id::text,
           'inicial_kg', coalesce((p_inicial ->> s.id::text)::numeric, greatest(round(public.saldo_silo_a_la_hora(s.id, p_desde), 1), 0))) order by s.codigo), '[]'), array_agg(s.id)
    into v_silos, v_ids from public.silos s where s.activo and s.linea_id = p_linea and public.es_silo_harina(s.id);
  if v_ids is null then raise exception 'No hay silos de harina activos.'; end if;

  -- Producción: lo que el turno cargó, repartido entre sus extrusoras y sus horas de marcha (sin las paradas anotadas con hora).
  with tur as (
    select t.id, t.linea_id, to_char(t.fecha, 'DD/MM') || ' ' || coalesce(m.nombre, 'turno') as nombre, v.desde, v.hasta, sum(e.kg) as kg, max(e.registrado_en) as cargado, min(e.detalle -> 0 ->> 'orden') is not null as con_orden,
           (array_agg(e.detalle -> 0 -> 'extrusoras' order by e.registrado_en) filter (where jsonb_typeof(e.detalle -> 0 -> 'extrusoras') = 'array'))[1] as ext,
           (select jsonb_object_agg(z.codigo, z.kg) from (select s.codigo, sum(g.kg) as kg from public.eventos_turno g join public.silos s on s.id = g.silo_id
                                                          where g.turno_id = t.id and g.tipo = 'llenado' and g.anulado_en is null group by 1) z) as sistema
      from public.turnos_planta t
      left join public.turnos_plantilla m on m.id = t.turno_id
      join public.eventos_turno e on e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null and e.silo_id = any (v_ids)
      cross join lateral public.horas_llenado_turno(t.id) v
     where t.fecha between (p_desde at time zone 'America/La_Paz')::date - 2 and (p_hasta at time zone 'America/La_Paz')::date + 1
     group by t.id, m.nombre, v.desde, v.hasta
    having v.hasta > p_desde and v.desde < p_hasta and v.hasta > v.desde
  ), ext as (
    select u.*, coalesce(x ->> 'id', 'linea') as eq, coalesce((x ->> 'kg')::numeric, 1) as peso, coalesce((x ->> 'arranque')::timestamptz, u.desde) as a, coalesce((x ->> 'parada')::timestamptz, u.hasta) as b,
           x ->> 'arranque' is not null and x ->> 'parada' is not null as exacto
      from tur u left join lateral jsonb_array_elements(u.ext) x on coalesce((x ->> 'kg')::numeric, 0) > 0
  ), marcha as (
    -- Quita las paradas con hora de inicio y fin; las que solo traen minutos ya están en los kilos, no en la hora.
    select x.id, x.nombre, x.eq, x.kg * x.peso / sum(x.peso) over (partition by x.id) as kg, x.exacto,
           tstzmultirange(tstzrange(x.a, greatest(x.b, x.a))) - coalesce((select range_agg(tstzrange(k.parada_inicio, k.parada_fin)) from public.eventos_turno k
             where k.turno_id = x.id and k.tipo = 'parada' and k.anulado_en is null and k.parada_fin > k.parada_inicio and (k.equipo_id is null or k.equipo_id::text = x.eq)), '{}'::tstzmultirange) as horas
      from ext x
  ), tramo as (
    select m.*, z.tr, z.o, sum(extract(epoch from upper(z.tr) - lower(z.tr))) over (partition by m.id, m.eq) as seg from marcha m, unnest(m.horas) with ordinality z(tr, o)
  ), corte as (
    select *, tr * tstzrange(p_desde, p_hasta) as dentro from tramo where seg > 0
  )
  select coalesce((select jsonb_agg(jsonb_build_object('id', id || ':' || eq || ':' || o, 'turno', id, 'lote', nombre, 'desde', lower(dentro), 'hasta', upper(dentro), 'exacto', exacto,
                                                       'kg', kg * extract(epoch from upper(dentro) - lower(dentro)) / seg)) from corte where not isempty(dentro)), '[]'),
         coalesce((select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'desde', desde, 'hasta', hasta, 'kg', round(kg, 1), 'sistema', sistema, 'cargado_en', cargado,
                                                       'tarde', cargado > hasta + interval '3 hours', 'completo', desde >= p_desde and hasta <= p_hasta) order by desde) from tur), '[]')
    into v_ing, v_turnos;

  if exists (select 1 from public.turnos_planta t where t.estado = 'abierto' and t.linea_id = p_linea
              and not exists (select 1 from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null)) then
    v_aviso := v_aviso || '["Hay un turno abierto: su producción todavía no está cargada y no entra en el cálculo."]'::jsonb;
  end if;
  if exists (select 1 from jsonb_array_elements(v_turnos) x where (x ->> 'tarde')::boolean) then
    v_aviso := v_aviso || '["Hay turnos cargados más de 3 horas después de terminar: aquí cuentan a la hora en que se produjo."]'::jsonb;
  end if;

  v_caso := jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'silos', v_silos, 'ingresos', v_ing,
    -- El envasado sale del silo que nombró el operador. Sin hora de inicio cuenta entero a su hora de registro.
    'salidas', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'silo', v.silo_id, 'kg', v.kg, 'exacto', z.ini < v.envasado_en, 'desde', greatest(z.ini, p_desde + interval '1 millisecond'), 'hasta', v.envasado_en) order by v.envasado_en)
                 from public.envasados_silo v cross join lateral (select least(coalesce((to_jsonb(v) ->> 'iniciado_en')::timestamptz, v.envasado_en), v.envasado_en) as ini) z
                where v.silo_id = any (v_ids) and v.anulado_en is null and v.envasado_en > p_desde + interval '1 millisecond' and v.envasado_en <= p_hasta), '[]'),
    'ajustes', coalesce((select jsonb_agg(jsonb_build_object('silo', l.silo_id, 'en', m.creado_en, 'kg', m.kg)) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                where l.silo_id = any (v_ids) and m.creado_en > p_desde and m.creado_en <= p_hasta
                  and m.evento_turno_id is null and m.envasado_silo_id is null and m.cierre_lote_id is null and m.conteo_silo_id is null), '[]'),
    -- Cada conteo y vaciado se compara con lo simulado, para saber cuánto acierta. Solo la corrigen un conteo
    -- aprobado que se midió de verdad (no el que crea el cierre de lote) o un vacío con su comprobación física.
    'controles', coalesce((select jsonb_agg(z) from (
        select jsonb_build_object('silo', k.silo_id, 'en', public.hora_cierre_silo(k), 'kg', 0, 'aplica', to_jsonb(k) ->> 'comprobacion' is not null, 'comprobado', to_jsonb(k) ->> 'comprobacion' is not null) as z from public.cierres_lote_silo k
         where k.silo_id = any (v_ids) and k.anulado_en is null and public.hora_cierre_silo(k) > p_desde and public.hora_cierre_silo(k) <= p_hasta
        union all select jsonb_build_object('silo', c.silo_id, 'en', coalesce(c.medido_en, c.contado_en), 'kg', c.kg_contado, 'aplica', c.estado = 'aprobado', 'comprobado', true) from public.conteos_silo c
         where c.silo_id = any (v_ids) and coalesce(c.medido_en, c.contado_en) > p_desde and coalesce(c.medido_en, c.contado_en) <= p_hasta
           and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)) y), '[]'));
  v_res := public.simular_rebalse(v_caso);
  return jsonb_build_object('conteo_abierto', v_conteo, 'calculado_en', now(), 'avisos', v_aviso, 'turnos', v_turnos, 'simulacion', v_res,
    'sistema', (select jsonb_object_agg(s.codigo, round(public.saldo_silo_a_la_hora(s.id, p_hasta), 1)) from public.silos s where s.id = any (v_ids)));
end $$;
comment on function public.simular_silos_harina(timestamptz, timestamptz, jsonb, uuid) is 'Simula el llenado por rebalse con lo registrado en un período y lo compara con el sistema. Solo lectura: gerencia y administrador.';

revoke all on function public.simular_rebalse(jsonb), public.simular_silos_harina(timestamptz, timestamptz, jsonb, uuid) from public, anon, authenticated;
grant execute on function public.simular_silos_harina(timestamptz, timestamptz, jsonb, uuid) to authenticated;
