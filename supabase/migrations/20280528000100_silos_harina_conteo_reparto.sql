-- Silos de harina · conteo, reparto y envasado (tres cambios aprobados por gerencia el 24-dic-2026).
--   1. Conteo: un silo que se vació y se volvió a llenar queda otra vez «sin contar» y acepta un conteo nuevo en la misma
--      semana. El conteo lleva la hora de la medición y se compara con el saldo a esa hora. El ajuste de un silo de harina
--      lo aprueba gerencia (o el administrador), con el turno que lo llenaba ya cerrado.
--   2. Reparto: con el control «reparto_por_hora» (NACE APAGADO), la harina de un turno se reparte con los saldos que había
--      a la hora del turno, no a la hora de cargarlo. El orden de llenado es el de siempre y el total del turno no cambia.
--   3. Envasado: se guardan el primer conteo, si el silo quedó vacío y lo que tenía el sistema; si no coinciden, aviso a
--      gerencia. El mensaje del tope ya no dice cuánto tiene el sistema.
-- No cambia saldos, lotes, turnos ni conteos existentes.
-- Reversión: supabase/revertir/20280528000100_silos_harina_conteo_reparto.sql

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('reparto_por_hora', 'Reparto de harina a la hora del turno',
  'Al cargar un turno, la harina se reparte en los silos con los saldos que había a la hora del turno (envasados y vaciados a su hora), en el mismo orden de llenado. Apagado: usa los saldos del momento en que se carga. No recalcula turnos ya cargados.',
  3, 'saldos de silos 23-dic', false, null, null)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'reparto_por_hora', false, null, 'Nace apagado: lo enciende gerencia cuando lo decida.'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'reparto_por_hora');

alter table public.conteos_silo
  add column medido_en timestamptz,
  add column anteriores jsonb not null default '[]';
comment on column public.conteos_silo.medido_en is 'Harina: hora en que se midió el silo; el saldo del sistema se toma a esa hora.';
comment on column public.conteos_silo.anteriores is 'Harina: conteos de la misma semana de antes de vaciarse y volver a llenarse el silo.';

alter table public.envasados_silo
  add column primer_conteo integer check (primer_conteo > 0),
  add column recuentos integer not null default 0,
  add column silo_vacio boolean not null default false,
  add column saldo_sistema_kg numeric(12, 1),
  add column diferencia_kg numeric(12, 1),
  add column aviso text;
comment on column public.envasados_silo.saldo_sistema_kg is 'Lo que el sistema tenía en el silo a la hora del envasado. Se muestra después de registrar.';
comment on column public.envasados_silo.diferencia_kg is 'Envasado menos sistema, solo si el silo quedó vacío o salió más de lo que el sistema tenía.';
comment on column public.envasados_silo.aviso is 'Por qué gerencia debe revisarlo: cambió el primer conteo o no coincide con el sistema.';

insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('envasado_diferencia', 'Envasado distinto al primer conteo o al sistema', 'decidir', 'produccion', '{gerencia}', 'manual', null, true, 212)
on conflict (tipo) do nothing;

-- Ayudas ------------------------------------------------------------------------------------------------------------
-- Horas en que un turno llenó silos: el arranque y la parada anotados; si faltan, su duración sin pasar del horario.
create function public.horas_llenado_turno(p_turno uuid, out desde timestamptz, out hasta timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare
  d jsonb := public.duracion_turno_interna(p_turno);
  a timestamptz;
  p timestamptz;
begin
  select min(h.arranque), max(h.parada) into a, p from public.horas_efectivas_turno h
   where h.turno_id = p_turno and h.horas > 0 and h.arranque is not null and h.parada is not null;
  desde := coalesce(a, (d ->> 'desde')::timestamptz);
  hasta := coalesce(p, (d ->> 'hasta')::timestamptz);
  if p is null and (d ->> 'fin_horario')::timestamptz > desde then hasta := least(hasta, (d ->> 'fin_horario')::timestamptz); end if;
end $$;

-- Hora real en que el silo quedó en 0: si el cierre salió del envasado, la hora del envasado y no la del registro.
create function public.hora_cierre_silo(k public.cierres_lote_silo)
returns timestamptz language sql stable security definer set search_path = public as $$
  select coalesce((select v.envasado_en from public.envasados_silo v
                    where v.silo_id = k.silo_id and v.registrado_en between k.hasta - interval '15 minutes' and k.hasta
                    order by v.registrado_en desc limit 1), k.hasta)
$$;

-- Saldo de un silo a una hora: el de ahora menos lo que ocurrió después, cada cosa a su hora (el turno por partes, el
-- envasado a la hora en que se envasó, el ajuste a la hora en que se midió). p_sin_turno deja fuera lo que puso ese turno.
create function public.saldo_silo_a_la_hora(p_silo uuid, p_en timestamptz, p_sin_turno uuid default null)
returns numeric language sql stable security definer set search_path = public as $$
  with mov as (
    select m.kg, m.creado_en, m.evento_turno_id as ev, m.envasado_silo_id as env, m.cierre_lote_id as cie, m.conteo_silo_id as con
      from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
     where l.silo_id = p_silo
  ), llenados as (
    select e.id, e.turno_id, x.kg,
           sum(e.kg) over w as acumulado, sum(e.kg) over (partition by e.turno_id) as total, e.kg as kg_evento
      from public.eventos_turno e
      left join (select ev, sum(kg) as kg from mov where ev is not null group by ev) x on x.ev = e.id
     where e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null
       and e.turno_id in (select e2.turno_id from mov join public.eventos_turno e2 on e2.id = mov.ev
                           where mov.creado_en > p_en or e2.turno_id = p_sin_turno)
    window w as (partition by e.turno_id order by coalesce((e.detalle -> 0 ->> 'orden')::int, 1), e.registrado_en, e.id)
  ), ventanas as (
    select t.turno_id, v.desde, v.hasta from (select distinct turno_id from llenados) t cross join lateral public.horas_llenado_turno(t.turno_id) v
  )
  select public.saldo_silo(p_silo)
    - coalesce((select sum(ll.kg - case
          when ll.turno_id = p_sin_turno then 0
          when p_en >= v.hasta then ll.kg
          when p_en <= v.desde then 0
          else least(ll.kg, greatest(0, ll.total * extract(epoch from p_en - v.desde) / extract(epoch from v.hasta - v.desde) - (ll.acumulado - ll.kg_evento))) end)
        from llenados ll join ventanas v on v.turno_id = ll.turno_id where ll.kg is not null), 0)
    - coalesce((select sum(m.kg) from mov m join public.envasados_silo v on v.id = m.env where v.envasado_en > p_en and m.ev is null), 0)
    - coalesce((select sum(m.kg) from mov m join public.cierres_lote_silo k on k.id = m.cie
                 where m.ev is null and m.env is null and public.hora_cierre_silo(k) > p_en), 0)
    - coalesce((select sum(m.kg) from mov m left join public.conteos_silo c on c.id = m.con
                 where m.ev is null and m.env is null and m.cie is null and coalesce(least(c.medido_en, m.creado_en), m.creado_en) > p_en), 0)
    -- Lo que un turno movió en el silo sin ser un llenado estimado cuenta a la hora en que se registró.
    - coalesce((select sum(m.kg) from mov m join public.eventos_turno e on e.id = m.ev
                 where m.creado_en > p_en and not (e.tipo = 'llenado' and e.asiento_estimado)), 0)
$$;

-- Turno que falta para que el saldo del silo esté completo a esa hora: uno sin cerrar, o el último cargado terminó antes.
create function public.turno_pendiente_silo(p_silo uuid, p_en timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_linea uuid := (select linea_id from public.silos where id = p_silo);
  t record;
begin
  select q.fecha, coalesce(pl.nombre, 'sin nombre') as nombre into t
    from public.turnos_planta q left join public.turnos_plantilla pl on pl.id = q.turno_id
   where q.linea_id = v_linea and q.estado = 'abierto' and (select v.desde from public.horas_llenado_turno(q.id) v) < p_en
   order by q.fecha, q.abierto_en limit 1;
  if found then
    return jsonb_build_object('abierto', true, 'texto', format('el turno %s del %s sigue sin cerrar', t.nombre, to_char(t.fecha, 'DD/MM')));
  end if;
  select max(v.hasta) as hasta into t
    from (select q.id from public.turnos_planta q where q.linea_id = v_linea and q.estado <> 'abierto' order by q.fecha desc, q.abierto_en desc limit 4) q
    cross join lateral public.horas_llenado_turno(q.id) v;
  if t.hasta < p_en - interval '1 hour' then
    return jsonb_build_object('abierto', false, 'texto', format('el último turno cargado termina el %s: si la línea trabajó después, falta cargarlo',
                                                                to_char(t.hasta at time zone 'America/La_Paz', 'DD/MM HH24:MI')));
  end if;
  return null;
end $$;

-- Un conteo aprobado de esta semana deja de valer si después el silo se cerró en 0 y volvió a tener harina.
create function public.conteo_silo_superado(c public.conteos_silo)
returns boolean language sql stable security definer set search_path = public as $$
  select c.estado = 'aprobado' and c.semana = public.lunes_de((now() at time zone 'America/La_Paz')::date)
     and public.es_silo_harina(c.silo_id) and public.saldo_silo(c.silo_id) > 0.5
     and exists (select 1 from public.cierres_lote_silo k where k.silo_id = c.silo_id and k.anulado_en is null and k.hasta >= c.contado_en)
$$;

-- Compara otra vez los conteos sin aprobar de la semana: un turno o un envasado cargado después de medir cambia el saldo
-- que había a esa hora.
create function public.recalcular_conteos_harina(p_linea uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.conteos_silo;
  v_sis numeric;
  v_pct numeric;
begin
  for c in select k.* from public.conteos_silo k join public.silos s on s.id = k.silo_id
            where s.linea_id = p_linea and k.semana >= public.lunes_de((now() at time zone 'America/La_Paz')::date) - 7
              and k.medido_en is not null and k.estado in ('ok', 'por_aprobar') and not coalesce(k.solo_anotar, false)
              and public.es_silo_harina(k.silo_id) for update of k loop
    v_sis := greatest(round(public.saldo_silo_a_la_hora(c.silo_id, c.medido_en), 1), 0);
    continue when v_sis = c.kg_sistema;
    v_pct := case when v_sis > 0 then round((c.kg_contado - v_sis) / v_sis * 100, 2) end;
    update public.conteos_silo
       set kg_sistema = v_sis, diferencia_pct = v_pct,
           estado = case when c.kg_contado = v_sis or abs(v_pct) <= public.tolerancia_conteo_silo(c.silo_id) then 'ok' else 'por_aprobar' end
     where id = c.id;
  end loop;
end $$;

-- Reparto de un turno a su hora. Repite el turno desde como quedaron los silos en el anterior, con una producción pareja: llena el silo en uso
-- hasta su capacidad y pasa al primero vacío en orden (si no hay, al primero con lugar), y descuenta cada envasado y cada
-- vaciado cuando ocurrió. Devuelve los kilos por silo que acercan el saldo del sistema a lo que hay en cada uno, contando
-- también lo que ya se registró después del turno.
-- Null: no se puede a su hora (sin horario, hay un turno posterior ya cargado o el asiento anterior ya se envasó) y sigue el
-- reparto de siempre.
create function public.reparto_por_hora_turno(p_turno uuid, p_ids uuid[], p_cap numeric[], p_total numeric, p_bruto numeric)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  w record;
  a record;
  ev record;
  v_n int := cardinality(p_ids);
  v_ini timestamptz;
  v_en timestamptz;
  v_sil numeric[] := '{}';  -- lo que hay en cada silo mientras corre el turno
  v_fin numeric[];          -- cómo quedaron al terminar: de ahí sigue el turno siguiente
  v_llenos boolean := false;
  v_kg numeric[] := '{}';
  v_ord int[] := '{}';
  v_act int;
  v_sig int;
  v_cae numeric := 0;       -- harina por acomodar
  v_toma numeric;
  v_dif numeric;
  i int;
  j int;
begin
  select * into t from public.turnos_planta where id = p_turno;
  select * into w from public.horas_llenado_turno(p_turno);
  if w.desde is null or w.hasta <= w.desde or p_total <= 0 then return null; end if;
  if exists (select 1 from public.turnos_planta q where q.linea_id = t.linea_id and q.id <> t.id and q.fecha >= t.fecha
              and exists (select 1 from public.eventos_turno e where e.turno_id = q.id and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null)
              and (select v.desde from public.horas_llenado_turno(q.id) v) > w.desde) then return null; end if;

  -- Turno anterior: el último silo que llenaba, a qué hora terminó (entre turnos también se envasa) y cómo quedaron los
  -- silos. Si también se repartió a su hora, se sigue desde ahí; si no, desde el saldo del sistema a esa hora.
  select coalesce((e.detalle -> 0 ->> 'silo_final')::uuid, e.silo_id) as silo_id, v.hasta, e.registrado_en, e.detalle -> 0 -> 'silos_kg' as silos into a
    from public.turnos_planta q cross join lateral public.horas_llenado_turno(q.id) v
    join public.eventos_turno e on e.turno_id = q.id and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null
   where q.linea_id = t.linea_id and q.id <> t.id and q.fecha between t.fecha - 7 and t.fecha and v.desde < w.desde
   order by v.desde desc, (e.detalle -> 0 ->> 'orden')::int desc, e.registrado_en desc limit 1;
  v_act := coalesce(array_position(p_ids, a.silo_id), array_position(p_ids, (select silo_llenado_id from public.lineas_planta where id = t.linea_id)), 1);
  v_ini := least(greatest(coalesce(a.hasta, w.desde), case when a.silos is null then w.desde - interval '24 hours' end), w.desde);
  for i in 1 .. v_n loop
    v_sil := v_sil || coalesce((a.silos ->> p_ids[i]::text)::numeric, greatest(public.saldo_silo_a_la_hora(p_ids[i], v_ini, t.id), 0));
  end loop;

  v_en := w.desde;
  for ev in
    select v.envasado_en as en, 1 as paso, v.silo_id, v.kg from public.envasados_silo v
     where v.silo_id = any (p_ids) and v.anulado_en is null
       -- También el envasado de antes que se registró después de cargar el turno anterior.
       and (v.envasado_en > v_ini or (a.silos is not null and v.registrado_en > a.registrado_en))
    union all
    select public.hora_cierre_silo(k), 2, k.silo_id, 0 from public.cierres_lote_silo k
     where k.silo_id = any (p_ids) and k.anulado_en is null and k.hasta > v_ini and public.hora_cierre_silo(k) > v_ini
    union all
    select c.medido_en, 3, c.silo_id, c.kg_contado from public.conteos_silo c
     where c.silo_id = any (p_ids) and c.estado = 'aprobado' and c.medido_en > v_ini
       and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
    union all
    select m.creado_en, 4, l.silo_id, m.kg from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
     where l.silo_id = any (p_ids) and m.creado_en > v_ini
       and m.evento_turno_id is null and m.envasado_silo_id is null and m.cierre_lote_id is null and m.conteo_silo_id is null
    union all
    select w.hasta, 9, null, 0
    order by 1, 2
  loop
    -- Lo producido desde el evento anterior cae al silo en uso y sigue en cascada; lo que no entra espera un lugar.
    if v_fin is null then
      v_cae := v_cae + p_bruto * greatest(extract(epoch from ev.en - v_en), 0) / extract(epoch from w.hasta - w.desde);
      v_en := greatest(v_en, ev.en);
    end if;
    while v_cae > 0.05 loop
      v_toma := least(v_cae, case when p_cap[v_act] is null then v_cae else greatest(p_cap[v_act] - v_sil[v_act], 0) end);
      if v_toma > 0 then
        v_sil[v_act] := v_sil[v_act] + v_toma; v_cae := v_cae - v_toma;
        v_ord := array_remove(v_ord, v_act) || v_act;
      end if;
      exit when v_cae <= 0.05;
      v_sig := null;
      for i in 1 .. v_n loop if i <> v_act and v_sil[i] <= 0.5 then v_sig := i; exit; end if; end loop;
      if v_sig is null then
        for i in 1 .. v_n loop if i <> v_act and (p_cap[i] is null or v_sil[i] < p_cap[i] - 0.05) then v_sig := i; exit; end if; end loop;
      end if;
      exit when v_sig is null;
      v_act := v_sig;
    end loop;
    if ev.paso = 9 then
      -- Fin del turno. Con todos los silos llenos, lo que no entró queda en el silo en uso y se avisa, como siempre.
      v_llenos := v_cae > 0.5;
      if v_llenos then v_sil[v_act] := v_sil[v_act] + v_cae; v_ord := array_remove(v_ord, v_act) || v_act; end if;
      v_cae := 0; v_fin := v_sil;
    else
      i := array_position(p_ids, ev.silo_id);
      v_sil[i] := case ev.paso when 1 then greatest(v_sil[i] - ev.kg, 0) when 4 then greatest(v_sil[i] + ev.kg, 0) else ev.kg end;
    end if;
  end loop;

  -- Kilos que faltan en el sistema para llegar a lo que hay en cada silo. La suma es siempre la producción del turno.
  for i in 1 .. v_n loop
    v_kg := v_kg || greatest(round(v_sil[i] - (public.saldo_silo(p_ids[i])
      - coalesce((select sum(e.kg) from public.eventos_turno e where e.turno_id = t.id and e.silo_id = p_ids[i] and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null), 0)), 1), 0);
    if v_kg[i] > 0 and not i = any (v_ord) then v_ord := i || v_ord; end if;
  end loop;
  v_dif := p_total - (select sum(x) from unnest(v_kg) x);
  if v_dif > 0 then
    v_kg[v_act] := v_kg[v_act] + v_dif;
    if not v_act = any (v_ord) then v_ord := v_ord || v_act; end if;
  elsif v_dif < 0 then
    for j in reverse cardinality(v_ord) .. 1 loop
      i := v_ord[j];
      v_toma := least(v_kg[i], -v_dif);
      v_kg[i] := v_kg[i] - v_toma; v_dif := v_dif + v_toma;
    end loop;
  end if;

  -- Lo que este turno ya había puesto tiene que poder salir de sus lotes.
  if exists (select 1 from (select e.silo_id, e.lote_id, sum(e.kg) as kg from public.eventos_turno e
                             where e.turno_id = t.id and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null group by 1, 2) x
               join public.lotes_producidos l on l.id = x.lote_id
              where l.saldo_kg + coalesce(v_kg[array_position(p_ids, x.silo_id)], 0) < x.kg) then return null; end if;
  return jsonb_build_object('kg', to_jsonb(v_kg), 'orden', to_jsonb(v_ord), 'ultimo', v_act, 'llenos', v_llenos,
                            'silos_kg', (select jsonb_object_agg(p_ids[x], round(v_fin[x], 1)) from generate_series(1, v_n) x));
end $$;

revoke all on function public.horas_llenado_turno(uuid), public.hora_cierre_silo(public.cierres_lote_silo), public.saldo_silo_a_la_hora(uuid, timestamptz, uuid),
  public.turno_pendiente_silo(uuid, timestamptz), public.conteo_silo_superado(public.conteos_silo), public.recalcular_conteos_harina(uuid),
  public.reparto_por_hora_turno(uuid, uuid[], numeric[], numeric, numeric) from public, anon, authenticated;

-- Funciones que ya existían -----------------------------------------------------------------------------------------

-- conteo_silos: igual que 20280422000100 + silo vaciado y vuelto a llenar, hora de la medición y turno sin cerrar.
create or replace function public.conteo_silos(p_fecha date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_lunes date := public.lunes_de(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date));
  v_desde timestamptz;
  v_hasta timestamptz;
  v_silos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El conteo de silos lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  v_desde := v_lunes::timestamp at time zone 'America/La_Paz';
  v_hasta := (v_lunes + 7)::timestamp at time zone 'America/La_Paz';
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'tipo', s.tipo, 'producto', p.nombre,
           'capacidad_kg', s.capacidad_kg,
           'tolerancia_pct', public.tolerancia_conteo_silo(s.id),
           'saldo_kg', public.saldo_silo(s.id),
           'lotes', coalesce((
             select jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'fecha', l.fecha_produccion,
                                                 'saldo_kg', l.saldo_kg, 'estado', l.estado)
                              order by l.fecha_produccion desc, l.creado_en desc)
               from public.lotes_producidos l where l.silo_id = s.id and l.saldo_kg > 0), '[]'),
           'tabla', coalesce((
             select jsonb_agg(jsonb_build_object('altura_m', t.altura_m, 'kg', t.kg) order by t.altura_m)
               from public.silos_tabla_altura t where t.silo_id = s.id), '[]'),
           'desde_cierre', public.resumen_cierre_lote(s.id),
           'es_harina', public.es_silo_harina(s.id),
           'turno_pendiente', case when public.es_silo_harina(s.id) then public.turno_pendiente_silo(s.id, now()) end,
           -- El silo se vació y se volvió a llenar después de contarlo: ese conteo ya no vale.
           'vaciado_en', (select max(k.hasta) from public.conteos_silo c join public.cierres_lote_silo k on k.silo_id = c.silo_id and k.anulado_en is null
                           where c.silo_id = s.id and c.semana = v_lunes and public.conteo_silo_superado(c)),
           'ultimo_cierre', (
             select jsonb_build_object('id', k.id, 'hasta', k.hasta, 'diferencia_kg', k.diferencia_kg,
                      'diferencia_pct', k.diferencia_pct, 'recibido_kg', k.recibido_kg, 'motivo', k.motivo,
                      'registrado_por', uk.nombre)
               from public.cierres_lote_silo k
               left join public.usuarios uk on uk.id = k.registrado_por
              where k.silo_id = s.id and k.anulado_en is null
              order by k.hasta desc limit 1),
           'conteo', (
             select jsonb_build_object('id', c.id, 'kg_sistema', c.kg_sistema, 'kg_contado', c.kg_contado,
                      'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct, 'estado', c.estado,
                      'jefe', j.nombre, 'contado_por', u.nombre, 'contado_en', c.contado_en, 'nota', c.nota,
                      'aprobado_por', ua.nombre, 'aprobado_en', c.aprobado_en, 'motivo', c.motivo,
                      'recontar_nota', c.recontar_nota, 'altura_m', c.altura_m, 'solo_anotar', c.solo_anotar, 'medido_en', c.medido_en,
                      'turno_pendiente', case when c.estado = 'por_aprobar' and c.medido_en is not null then public.turno_pendiente_silo(c.silo_id, c.medido_en) end)
               from public.conteos_silo c
               left join public.jefes_turno j on j.id = c.jefe_id
               left join public.usuarios u on u.id = c.contado_por
               left join public.usuarios ua on ua.id = c.aprobado_por
              where c.silo_id = s.id and c.semana = v_lunes and not public.conteo_silo_superado(c)))
         order by s.codigo), '[]')
    into v_silos
    from public.silos s
    left join public.productos p on p.id = s.producto_id
   where s.activo;
  return jsonb_build_object(
    'semana', v_lunes, 'hasta', v_lunes + 6, 'tolerancia_pct', public.tolerancia_conteo_silo(),
    'silos', v_silos,
    'total', jsonb_array_length(v_silos),
    'contados', (select count(*) from jsonb_array_elements(v_silos) x
                  where x -> 'conteo' ->> 'estado' in ('ok', 'aprobado', 'por_aprobar')),
    'por_aprobar', (select count(*) from jsonb_array_elements(v_silos) x where x -> 'conteo' ->> 'estado' = 'por_aprobar'),
    'ajuste_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            left join public.conteos_silo c on c.id = m.conteo_silo_id
                            left join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where c.semana = v_lunes
                              or (m.conteo_silo_id is null and m.cierre_lote_id is not null
                                  and k.hasta >= v_desde and k.hasta < v_hasta)), 0),
    'cierre_kg', coalesce((select sum(m.kg) from public.movimientos_lote m
                            join public.cierres_lote_silo k on k.id = m.cierre_lote_id
                           where k.hasta >= v_desde and k.hasta < v_hasta), 0),
    'cierres', (select count(*) from public.cierres_lote_silo k
                 where k.anulado_en is null and k.hasta >= v_desde and k.hasta < v_hasta));
end $$;

-- registrar_conteo_silo: igual que 20280422000100 + hora de la medición y conteo nuevo de un silo vaciado y vuelto a llenar.
create or replace function public.registrar_conteo_silo(p_silo uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  s public.silos;
  c public.conteos_silo;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_lunes date;
  v_kg numeric;
  v_altura numeric;
  v_anotar boolean;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_sistema numeric;
  v_pct numeric;
  v_estado text;
  v_harina boolean := public.es_silo_harina(p_silo);
  v_medido timestamptz;
  v_vacio timestamptz;
  v_superado boolean := false;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el conteo.' using errcode = '42501';
  end if;
  begin
    v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_altura := round(nullif(p_datos ->> 'altura_m', '')::numeric, 2);
    v_anotar := coalesce(nullif(p_datos ->> 'solo_anotar', '')::boolean, false);
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_medido := case when v_harina then least(coalesce(nullif(p_datos ->> 'medido_en', '')::timestamptz, now()), now() + interval '11 minutes') end;
    v_lunes := public.lunes_de(coalesce(nullif(p_datos ->> 'fecha', '')::date, (v_medido at time zone 'America/La_Paz')::date, v_hoy));
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into s from public.silos where id = p_silo for update;
  if s.id is null or not s.activo then raise exception 'El silo no existe o está inactivo.'; end if;
  if v_lunes > public.lunes_de(v_hoy) then raise exception 'No se puede contar una semana que no empezó.'; end if;
  if v_lunes < public.lunes_de(v_hoy) - 7 then raise exception 'Solo se puede contar esta semana o la anterior.'; end if;
  if v_altura is not null then
    if v_altura < 0 or v_altura > 60 then raise exception 'La altura va de 0 a 60 m.'; end if;
    if not exists (select 1 from public.silos_tabla_altura where silo_id = s.id) then
      raise exception 'El silo % no tiene tabla de altura: cárguela en Catálogos → Planta → Silos o escriba los kg.', s.codigo;
    end if;
    v_kg := public.kg_por_altura(s.id, v_altura);
    if v_kg is null then
      raise exception 'La altura % m pasa la última fila de la tabla del silo %.', replace(v_altura::text, '.', ','), s.codigo;
    end if;
  end if;
  if v_kg is null then raise exception 'Escriba los kg contados del silo.'; end if;
  if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg contados van de 0 a 50.000.000.'; end if;
  if s.capacidad_kg is not null and v_kg > s.capacidad_kg * 1.1 then
    raise exception 'El conteo pasa la capacidad del silo (% kg). Revíselo.', to_char(s.capacidad_kg, 'FM999G999G999');
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  -- Harina: el conteo se compara con el saldo a la hora en que se midió.
  if v_medido > now() + interval '10 minutes' then raise exception 'La hora de la medición no puede ser futura.'; end if;
  if v_harina then v_medido := least(v_medido, now()); end if;
  if v_medido < now() - interval '3 days' then raise exception 'La medición es de hace más de 3 días: mida el silo otra vez.'; end if;
  if v_harina then
    select max(public.hora_cierre_silo(k)) into v_vacio from public.cierres_lote_silo k where k.silo_id = s.id and k.anulado_en is null;
    if v_medido < v_vacio then
      raise exception 'El silo % quedó vacío el %: la medición tiene que ser posterior.', s.codigo, to_char(v_vacio at time zone 'America/La_Paz', 'DD/MM HH24:MI');
    end if;
  end if;
  select * into c from public.conteos_silo where semana = v_lunes and silo_id = s.id for update;
  v_superado := c.id is not null and public.conteo_silo_superado(c);
  if c.estado = 'aprobado' and not v_superado then
    raise exception 'El ajuste del silo % de esta semana ya se aprobó.', s.codigo;
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma el conteo.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_sistema := case when v_harina then greatest(round(public.saldo_silo_a_la_hora(s.id, v_medido), 1), 0) else round(public.saldo_silo(s.id), 1) end;
  v_pct := case when v_sistema > 0 then round((v_kg - v_sistema) / v_sistema * 100, 2) end;
  v_estado := case when v_anotar or v_kg = v_sistema or abs(v_pct) <= public.tolerancia_conteo_silo(s.id) then 'ok' else 'por_aprobar' end;

  if c.id is null then
    insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, jefe_id, nota, altura_m, solo_anotar, medido_en)
    values (v_lunes, s.id, v_sistema, v_kg, v_pct, v_estado, v_jefe, v_nota, v_altura, v_anotar, v_medido)
    returning * into c;
  else
    update public.conteos_silo
       set kg_sistema = v_sistema, kg_contado = v_kg, diferencia_pct = v_pct, estado = v_estado, jefe_id = v_jefe,
           nota = v_nota, contado_por = auth.uid(), contado_en = now(), altura_m = v_altura, solo_anotar = v_anotar,
           medido_en = v_medido,
           -- Silo vaciado y vuelto a llenar: el conteo anterior queda guardado y el nuevo empieza sin aprobación.
           anteriores = case when v_superado then anteriores || jsonb_build_array(to_jsonb(c) - 'anteriores') else anteriores end,
           aprobado_por = null, aprobado_en = null, motivo = null,
           recontar_nota = case when v_superado then null else recontar_nota end
     where id = c.id
    returning * into c;
    -- El cierre en 0 queda aparte: anularlo ya no toca este conteo.
    if v_superado then update public.cierres_lote_silo set conteo_silo_id = null, conteo_antes = null where conteo_silo_id = c.id; end if;
  end if;
  return jsonb_build_object('estado', v_estado, 'conteo_id', c.id, 'silo', s.codigo, 'kg', v_kg, 'solo_anotar', v_anotar,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct,
                            'tolerancia_pct', public.tolerancia_conteo_silo(s.id), 'medido_en', v_medido,
                            'turno_pendiente', case when v_harina then public.turno_pendiente_silo(s.id, v_medido) end);
end $$;

-- aprobar_ajuste_silo: igual que 20271221000100; en harina aprueba gerencia, con los turnos cerrados y la diferencia al día.
CREATE OR REPLACE FUNCTION public.aprobar_ajuste_silo(p_conteo uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.conteos_silo;
  s public.silos;
  l record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_resto numeric;
  v_kg numeric;
  v_texto text;
  v_lotes jsonb := '[]';
  v_lote uuid;
  v_harina boolean;
  v_pend jsonb;
begin
  select public.es_silo_harina(silo_id) into v_harina from public.conteos_silo where id = p_conteo;
  -- Harina: mueve el stock, así que lo aprueba gerencia (el perfil, no el cargo) o el administrador.
  if coalesce(v_harina, false) then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      raise exception 'El ajuste de un silo de harina lo aprueba gerencia o el administrador.' using errcode = '42501';
    end if;
  elsif not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el ajuste del conteo.' using errcode = '42501';
  end if;
  select * into c from public.conteos_silo where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'por_aprobar' then
    raise exception 'Este conteo no tiene un ajuste por aprobar.';
  end if;
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into s from public.silos where id = c.silo_id for update;
  if v_harina and c.medido_en is not null then
    v_pend := public.turno_pendiente_silo(s.id, c.medido_en);
    if (v_pend ->> 'abierto')::boolean then
      raise exception 'Primero cierre el turno que llenaba los silos al medir %: %', s.codigo, v_pend ->> 'texto';
    end if;
    -- Con los turnos y envasados cargados después de medir, la diferencia puede ser otra.
    perform public.recalcular_conteos_harina(s.linea_id);
    select * into c from public.conteos_silo where id = p_conteo;
    if c.estado = 'ok' then
      return jsonb_build_object('estado', 'ok', 'silo', s.codigo, 'ajuste_kg', 0, 'lotes', v_lotes);
    end if;
  end if;
  -- E1: si el corte quincenal ya ajustó este silo después del conteo, la diferencia del conteo ya no vale.
  if exists (select 1 from public.cortes_quincena q, jsonb_array_elements(q.silos) x
              where q.estado = 'aprobado' and q.aprobado_en > c.contado_en
                and x ->> 'silo_id' = s.id::text and (x ->> 'ajusta')::boolean) then
    raise exception 'El silo % ya se ajustó con el corte quincenal aprobado después de este conteo: pida recontar.', s.codigo;
  end if;
  v_texto := left(format('Conteo %s semana %s: %s', s.codigo, to_char(c.semana, 'DD/MM'), v_motivo), 300);
  v_resto := c.diferencia_kg;

  if v_resto < 0 then
    -- Falta producto: se descuenta de los lotes con saldo, del más nuevo al más antiguo.
    for l in select id, saldo_kg from public.lotes_producidos
              where silo_id = s.id and saldo_kg > 0
              order by fecha_produccion desc, creado_en desc
              for update loop
      exit when v_resto >= 0;
      v_kg := greatest(v_resto, -l.saldo_kg);
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
      values (l.id, 'ajuste', 'conteo', v_kg, v_texto, c.id);
      v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'kg', v_kg);
      v_resto := v_resto - v_kg;
    end loop;
    if v_resto < 0 then
      raise exception 'Desde el conteo salió producto del silo y ya no alcanza el saldo para el ajuste. Pida recontar.';
    end if;
  elsif v_resto > 0 then
    -- Sobra producto: entra al lote más nuevo del silo.
    select id into v_lote from public.lotes_producidos
     where silo_id = s.id
     order by (saldo_kg > 0) desc, fecha_produccion desc, creado_en desc
     limit 1 for update;
    if v_lote is null then
      raise exception 'El silo % no tiene ningún lote donde cargar el sobrante. Registre la entrada como recepción.', s.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
    values (v_lote, 'ajuste', 'conteo', v_resto, v_texto, c.id);
    v_lotes := v_lotes || jsonb_build_object('lote_id', v_lote, 'kg', v_resto);
  end if;

  update public.conteos_silo
     set estado = 'aprobado', motivo = v_motivo, aprobado_por = auth.uid(), aprobado_en = now()
   where id = c.id;
  return jsonb_build_object('estado', 'aprobado', 'silo', s.codigo, 'ajuste_kg', c.diferencia_kg, 'lotes', v_lotes);
end $function$;

-- pedir_recontar_silo: igual que 20270501000100; también gerencia.
create or replace function public.pedir_recontar_silo(p_conteo uuid, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.conteos_silo;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción, gerencia o el administrador piden recontar.' using errcode = '42501';
  end if;
  select * into c from public.conteos_silo where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'por_aprobar' then raise exception 'Solo se pide recontar un conteo con ajuste por aprobar.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  update public.conteos_silo set estado = 'recontar', recontar_nota = v_nota where id = c.id;
end $$;

-- silos_alarmas_fuentes: igual que 20280422000100 + envasado por revisar.
create or replace function public.silos_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path = public as $$
  select 'silo_harina_sin_contar', s.id::text || ':' || w.lunes::text,
         'Silo ' || s.codigo || ' sin contar',
         'Conteo semanal del lunes ' || to_char(w.lunes, 'DD/MM') || ' (harina: margen 5 %)',
         null::text, '/produccion/silos', w.mediodia, '{}'::jsonb
    from (select public.lunes_de((now() at time zone 'America/La_Paz')::date) as lunes) l0
    cross join lateral (select l0.lunes, (l0.lunes + time '12:00') at time zone 'America/La_Paz' as mediodia) w
    join public.silos s on s.activo and public.es_silo_harina(s.id)
   where now() >= w.mediodia
     and not exists (select 1 from public.conteos_silo c where c.silo_id = s.id and c.semana = w.lunes)
  union all
  -- Envasado cuyo primer conteo cambió o que no coincide con el sistema.
  select 'envasado_diferencia', v.id::text, 'Envasado por revisar · ' || s.codigo, v.aviso, null::text, '/produccion/silos', v.registrado_en, '{}'::jsonb
    from public.envasados_silo v join public.silos s on s.id = v.silo_id
   where v.aviso is not null and v.anulado_en is null and v.registrado_en > now() - interval '3 days'
$$;

-- envasar_desde_silo: igual que 20280301000100 + lo contado a ciegas, la diferencia con el sistema y el aviso.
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
  -- Conteo a ciegas: lo que se contó primero, si el silo quedó vacío y lo que tenía el sistema.
  v_primero integer;
  v_recuentos integer;
  v_vacio boolean;
  v_sis numeric;
  v_dif numeric;
  v_aviso text;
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
    v_primero := nullif(p_datos ->> 'primer_conteo', '')::numeric::integer;
    v_recuentos := least(greatest(coalesce(nullif(p_datos ->> 'recuentos', '')::integer, 0), 0), 99);
    v_vacio := coalesce(nullif(p_datos ->> 'silo_vacio', '')::boolean, false);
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
        -- Sin decir cuánto tiene el sistema: el conteo es a ciegas.
        raise exception 'Lo contado (% kg) pasa lo que el sistema tiene en el silo %. Revise los sacos; si están bien, registre primero el conteo del silo con firma (Producción › Conteo de silos).',
          replace(to_char(v_kg, 'FM999,999,990'), ',', '.'), s.codigo
          using errcode = 'P0001', hint = 'tope_silo';
      end if;
    end if;
  end if;

  -- La diferencia solo dice algo si el silo quedó vacío o si salió más de lo que el sistema tenía a esa hora.
  v_sis := greatest(round(public.saldo_silo_a_la_hora(s.id, v_en), 1), 0);
  if v_vacio or v_kg > v_sis then v_dif := round(v_kg - v_sis, 1); end if;
  v_aviso := concat_ws(' · ',
    case when v_primero > 0 and v_primero <> v_unid then format('Primer conteo %s, registrado %s', v_primero, v_unid) end,
    case when abs(v_dif) > v_sis * public.tolerancia_conteo_silo(s.id) / 100 then
      format('Contó %s kg y el sistema tenía %s kg', replace(to_char(v_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_sis, 'FM999,999,990'), ',', '.')) end);
  if v_aviso = '' then v_aviso := null;
  else v_aviso := left(concat_ws(' · ', v_aviso, public.turno_pendiente_silo(s.id, v_en) ->> 'texto'), 400); end if;

  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en,
                                     destino, nota, jefe_id, nave, primer_conteo, recuentos, silo_vacio, saldo_sistema_kg, diferencia_kg, aviso)
  values (v_uid, s.id, li.id, v_producto, v_pres, v_unid, v_kg, v_origen, v_en, v_destino, v_nota, v_jefe, v_nave,
          case when v_primero > 0 then v_primero end, v_recuentos, v_vacio, v_sis, v_dif, v_aviso)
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
  perform public.recalcular_conteos_harina(li.id);

  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'otros_silos_kg', v_otros,
                            'saldo_silo_kg', v_saldo, 'propone_cierre_lote', v_saldo <= 0,
                            'saldo_sistema_kg', v_sis, 'diferencia_kg', v_dif, 'aviso', v_aviso,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;

-- asentar_estimado_turno_base: igual que 20280521000100 + reparto a la hora del turno (solo con el control encendido).
create or replace function public.asentar_estimado_turno_base(p_turno uuid, p_parcial boolean)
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
  v_ing boolean;
  v_pedir numeric;
  v_queda numeric;
  v_dest int[];
  v_dkg numeric[];
  v_k int := 0;
  v_ultimo int;
  v_pend numeric;
  v_old_pend numeric;
  v_protegido boolean;
  v_hora jsonb;  -- reparto a la hora del turno (control «reparto_por_hora»); null: reparto al cargar, como siempre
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
  v_ing := e -> 'ingredientes' ->> 'activo' = 'true';
  v_protegido := jsonb_typeof(e -> 'his_ext_registro') = 'object';
  v_pend := coalesce((e -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0);

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0),
         coalesce(sum((detalle -> 0 ->> 'his_ext_pendiente_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_falta, v_old_pend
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
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta + v_old_pend - v_mp - v_adit) < 0.05 and abs(v_old_pend - v_pend) < 0.05
      -- Si cambió el silo de soya después del asiento, se vuelve a repartir.
      and not (coalesce(v_ing, false) and exists (select 1 from public.turno_silos_soya o where o.turno_id = t.id and o.registrado_en >
                (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null)))
      and not (coalesce(v_ing, false) and exists (select 1 from public.turno_silos_destino o where o.turno_id = t.id and o.registrado_en >
                (select min(registrado_en) from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null)))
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
  -- Silo de destino cambiado con el turno en marcha: cada tramo entra a su silo, por el tiempo (estimado).
  if coalesce(v_ing, false) and v_total > 0 then
    select array_agg(array_position(v_ids, o.silo_id) order by o.orden), array_agg(round(v_total * o.parte, 1) order by o.orden) into v_dest, v_dkg from public.turno_destinos(t.id) o;
    if v_dest is not null then
      v_dkg[cardinality(v_dkg)] := v_total - coalesce((select sum(x) from unnest(v_dkg[1:cardinality(v_dkg) - 1]) x), 0);
      v_orden := '{}';
      for v_i in 1 .. v_n loop v_nuevo[v_i] := 0; v_sal[v_i] := public.saldo_silo(v_ids[v_i]) - v_viejo_kg[v_i]; end loop;
    end if;
  end if;
  -- Con el control encendido, la misma cascada pero con los saldos que había a la hora del turno, no los de ahora.
  if not coalesce(v_ing, false) and v_total > 0 and v_n > 0 and public.control_activo('reparto_por_hora') then
    v_hora := public.reparto_por_hora_turno(t.id, v_ids, v_cap, v_total, v_total + v_ya_envasado);
    if v_hora is not null then
      select array_agg(x::numeric order by o) into v_nuevo from jsonb_array_elements_text(v_hora -> 'kg') with ordinality q(x, o);
      select coalesce(array_agg(x::int order by o), '{}') into v_orden from jsonb_array_elements_text(v_hora -> 'orden') with ordinality q(x, o);
      v_act := (v_hora ->> 'ultimo')::int; v_llenos := (v_hora ->> 'llenos')::boolean; v_falta := 0;
    end if;
  end if;
  loop
  if v_dest is not null then
    v_k := v_k + 1; exit when v_k > cardinality(v_dest);
    v_act := v_dest[v_k]; v_falta := v_dkg[v_k];
    if not v_act = any (v_orden) then v_orden := v_orden || v_act; end if;
  end if;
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
  v_ultimo := v_act;
  exit when v_dest is null;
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
                                 'parcial', t.estado = 'abierto', 'hasta', e -> 'hasta')
                                || case when v_hora is null then '{}'::jsonb else jsonb_build_object('por_hora', true, 'silo_final', v_ids[v_ultimo], 'silos_kg', v_hora -> 'silos_kg') end))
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
  -- Con registro de ingredientes, HIS-EXT NO se descuenta solo: ya salió lo incorporado.
  -- Transición: HIS-EXT tampoco se descuenta solo; lo que falta declarar no sale de ningún silo hasta confirmarlo.
  v_resta := v_mp - v_pend;
  for s in select distinct silo_id from public.motivos_planta
            where destino = 'his_ext' and silo_id is not null and activo and not coalesce(v_ing, false) and not v_protegido order by silo_id loop
    exit when v_resta <= 0;
    v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'subproducto', v_resta);
    v_his := v_his + v_tomado;
    v_resta := v_resta - v_tomado;
  end loop;
  if v_resta > 0 and coalesce(v_ing, false) then
    -- La soya sale de los silos usados en el turno, por el tiempo de cada uno. Lo que un silo no tiene queda como faltante.
    v_queda := v_resta;
    for s in select o.silo_id, o.parte, row_number() over (order by o.desde desc) as ultimo from public.turno_origenes_soya(t.id) o order by o.desde loop
      v_pedir := case when s.ultimo = 1 then v_queda else round(v_mp * s.parte, 1) end;
      v_queda := v_queda - v_pedir;
      v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'materia_prima', v_pedir);
      v_soya := v_soya + v_tomado;
      v_resta := v_resta - v_tomado;
    end loop;
  elsif v_resta > 0 then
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
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1))
                                     || case when v_protegido then jsonb_build_object('his_ext_pendiente_kg', v_pend) else '{}'::jsonb end)
   where id = v_primero;

  -- El silo que se está llenando pasa solo: el último del reparto, o el siguiente si ese quedó lleno.
  v_act := null;
  foreach v_i in array v_orden loop
    if v_nuevo[v_i] > 0 then v_act := v_i; end if;
  end loop;
  if v_dest is not null or v_hora is not null then v_act := v_ultimo; end if;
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
  -- Los conteos de la semana se comparan otra vez con lo que este turno sumó antes de medir.
  perform public.recalcular_conteos_harina(li.id);

  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_cod[v_act],
                            'lote', v_reparto -> -1 ->> 'lote',
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                            'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                            'llenando', case when v_llenando is not null then v_cod[v_llenando] end,
                            'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                            'reparto', v_reparto,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'aditivos_kg', v_adit_tomado, 'faltante_kg', round(greatest(v_resta, 0), 1), 'his_ext_pendiente_kg', v_pend,
                            'todos_llenos', v_llenos, 'sobre_capacidad', v_llenos,
                            'ya_envasado_kg', v_ya_envasado);
end $function$;

revoke execute on function public.conteo_silos(date), public.registrar_conteo_silo(uuid, jsonb), public.aprobar_ajuste_silo(uuid, text),
  public.pedir_recontar_silo(uuid, text), public.envasar_desde_silo(jsonb) from public, anon;
revoke all on function public.silos_alarmas_fuentes(boolean), public.asentar_estimado_turno_base(uuid, boolean) from public, anon, authenticated;
