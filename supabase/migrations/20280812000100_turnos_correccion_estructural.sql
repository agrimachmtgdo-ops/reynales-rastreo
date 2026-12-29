-- Turnos · Etapa 02-B: corrección estructural (Yacuiba). Autorizada por Gerencia para programarse en borrador.
--
-- Qué corrige (el número es el de la matriz de veinte mejoras):
--   1. Conciliación: la soya pendiente se atribuye al silo que confirmó cada turno, no al silo fijo de la línea; y los turnos
--      abiertos, los cerrados por declarar y los que esperan aprobación van por separado, también en Confiabilidad.
--   3. HIS-EXT: se declara al entregar el turno.
--   4. O queda una excepción con responsable, plazo, causa y quién la autoriza: deja cerrar, y la aprobación sigue bloqueada.
--   5. El saldo de HIS-EXT es uno solo para todos los turnos: se muestra una vez y dos declaraciones a la vez no lo pasan.
--   8. Vista previa de una corrección (horas, HIS-EXT o silo de la soya) sobre materia prima, harina, lotes, envasado y despachos.
--   9. Horas: cada extrusora frente a su tiempo posible, con la unión de sus paradas y las de la línea (nunca dos veces).
--  13. «Liberado automáticamente» y «dictamen de Calidad» se distinguen; una incidencia histórica se anota sin mover existencias.
--  18. La constancia guarda el silo y los lotes que de verdad se movieron.
--
-- NADA se recalcula al aplicarla: no mueve existencias, no toca turnos anteriores ni sus constancias. Los dos controles
-- nacen apagados y solo rigen para turnos abiertos después de encenderlos. No depende de los PR 583 ni 585 y convive con ellos.
-- Reversión: supabase/revertir/20280812000100_turnos_correccion_estructural.sql

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
  ('his_ext_al_entregar', 'HIS-EXT declarado al entregar el turno',
   'Encendido: un turno de harina no se cierra sin declarar el HIS-EXT, confirmar que no se usó o dejar una excepción con responsable y plazo. Apagado: solo avisa. La aprobación queda bloqueada en los dos casos mientras falte declarar. Rige para turnos abiertos después de encenderlo.',
   3, 'Etapa 02-B', false, null, null),
  ('horas_sobre_maximo', 'Horas de extrusora dentro del tiempo posible',
   'Encendido: no se cierra ni se aprueba un turno con más horas que su duración menos las paradas de esa extrusora. Apagado: solo avisa. Rige para turnos abiertos después de encenderlo. El valor es la diferencia que se acepta, en minutos.',
   3, 'Etapa 02-B', false, 5, 'min');

-- ───────── Piezas comunes ─────────

-- Un control vale para los turnos abiertos después de encenderlo: nunca alcanza a los anteriores.
create function public.control_rige(p_clave text, p_abierto timestamptz) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select c.activo and c.actualizado_en <= p_abierto from public.controles_produccion c where c.clave = p_clave), false)
$$;

-- Minutos parados de una extrusora: sus paradas y las de toda la línea, unidas. Dos que se cruzan cuentan una sola vez.
-- Las que se anotaron solo en minutos no tienen hora: se suman, porque no se puede saber si coinciden con otra.
create function public.paradas_equipo_min(p_turno uuid, p_equipo uuid, p_desde timestamptz, p_hasta timestamptz) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with e as (select x.parada_inicio as ini, least(coalesce(x.parada_fin, p_hasta), p_hasta) as fin, x.minutos
               from public.eventos_turno x
              where x.turno_id = p_turno and x.tipo = 'parada' and x.anulado_en is null and (x.equipo_id = p_equipo or x.equipo_id is null))
  select coalesce((select sum(extract(epoch from upper(r) - lower(r)) / 60)
                     from unnest((select range_agg(tstzrange(greatest(e.ini, p_desde), e.fin)) from e where e.ini is not null and e.fin > greatest(e.ini, p_desde))) r), 0)
       + coalesce((select sum(e.minutos) from e where e.ini is null), 0)
$$;

do $do$
declare r text[]; v text;
begin
  -- La duración de cada extrusora usa esa unión.
  v := pg_get_functiondef('public.horas_equipos_turno(uuid)'::regprocedure);
  foreach r slice 1 in array array[
    array[$a$  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), eq as ($a$, $a$  with eq as ($a$],
    array[$a$round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min$a$,
          $a$round(public.paradas_equipo_min(t.id, q.id, v_ini, v_fin)) as paradas_min$a$]
  ] loop
    if (length(v) - length(replace(v, r[1], ''))) / length(r[1]) <> 1 then raise exception 'horas_equipos_turno no es la esperada: %', left(r[1], 60); end if;
    v := replace(v, r[1], r[2]);
  end loop;
  execute v;
  -- Y las horas que se proponen con arranque y parada, también.
  v := pg_get_functiondef('public.fijar_horas_efectivas_turno(uuid, jsonb)'::regprocedure);
  r := array[$a$      select coalesce(sum(case when ev.parada_inicio is null then coalesce(ev.minutos, 0)
                               else greatest(0, extract(epoch from least(coalesce(ev.parada_fin, v_par), v_par) - greatest(ev.parada_inicio, v_arr)) / 60) end), 0)
        into v_det from public.eventos_turno ev
       where ev.turno_id = t.id and ev.tipo = 'parada' and ev.anulado_en is null and (ev.equipo_id = e.id or ev.equipo_id is null);
$a$, $a$      v_det := public.paradas_equipo_min(t.id, e.id, v_arr, v_par);
$a$];
  if (length(v) - length(replace(v, r[1], ''))) / length(r[1]) <> 1 then raise exception 'fijar_horas_efectivas_turno no es la esperada'; end if;
  execute replace(v, r[1], r[2]);
end $do$;

-- ───────── 9. Horas posibles de cada extrusora ─────────

-- Tiempo posible = de su arranque a su parada (o el turno completo, si no se anotaron) menos sus minutos parados.
-- Las horas anotadas ya son horas en marcha: aquí solo se comparan. Nunca se les vuelve a restar una parada.
create function public.turno__horas_maximas(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with t as (select t.*, coalesce(t.factor_capacidad, l.factor_capacidad, 1) as factor, coalesce(public.control_valor('horas_sobre_maximo', 5), 5) as tol, public.duracion_turno_interna(t.id) as d
               from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno and l.registro_produccion = 'estimado'),
  q as (select e.id, e.nombre, e.capacidad_kg_h as cap, h.horas, h.arranque is not null as con_reloj, t.factor, t.tol,
               coalesce(h.arranque, (t.d ->> 'desde')::timestamptz) as desde, coalesce(h.parada, (t.d ->> 'hasta')::timestamptz) as hasta
          from t join public.equipos_planta e on e.linea_id = t.linea_id and coalesce(e.capacidad_kg_h, 0) > 0
          left join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = e.id
         where e.activo or h.turno_id is not null),
  c as (select q.*, round((extract(epoch from q.hasta - q.desde) / 3600)::numeric, 2) as tramo_h, round(public.paradas_equipo_min(p_turno, q.id, q.desde, q.hasta)) as paradas_min,
               (select coalesce(sum(x.minutos), 0) from public.eventos_turno x where x.turno_id = p_turno and x.tipo = 'parada' and x.anulado_en is null and x.parada_inicio is null and (x.equipo_id = q.id or x.equipo_id is null)) as sin_hora_min
          from q),
  m as (select c.*, greatest(0, round(c.tramo_h - c.paradas_min / 60.0, 2)) as maximo_h from c)
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', m.id, 'nombre', m.nombre, 'desde', m.desde, 'hasta', m.hasta, 'con_reloj', m.con_reloj, 'tramo_h', m.tramo_h,
           'paradas_min', m.paradas_min, 'sin_hora_min', m.sin_hora_min, 'maximo_h', m.maximo_h, 'horas', m.horas,
           'exceso_h', case when m.horas > m.maximo_h + m.tol / 60 then round(m.horas - m.maximo_h, 2) else 0 end,
           'exceso_kg', case when m.horas > m.maximo_h + m.tol / 60 then round((m.horas - m.maximo_h) * m.cap * m.factor, 1) else 0 end,
           'sin_explicar_h', case when m.horas < m.maximo_h - m.tol / 60 then round(m.maximo_h - m.horas, 2) else 0 end) order by m.nombre), '[]') from m
$$;
create function public.turno_horas_maximas(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  return jsonb_build_object('equipos', public.turno__horas_maximas(p_turno), 'tolerancia_min', coalesce(public.control_valor('horas_sobre_maximo', 5), 5),
                            'rige', public.control_rige('horas_sobre_maximo', (select abierto_en from public.turnos_planta where id = p_turno)));
end $$;
-- Texto único del exceso. Null: las horas caben.
create function public.turno__texto_exceso(p_turno uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select string_agg(format('%s: %s h anotadas y caben %s h (%s h menos %s min de paradas)', x ->> 'nombre', replace(trim_scale((x ->> 'horas')::numeric)::text, '.', ','),
                           replace(trim_scale((x ->> 'maximo_h')::numeric)::text, '.', ','), replace(trim_scale((x ->> 'tramo_h')::numeric)::text, '.', ','), x ->> 'paradas_min'), '; ' order by x ->> 'nombre')
    from jsonb_array_elements(public.turno__horas_maximas(p_turno)) x where (x ->> 'exceso_h')::numeric > 0
$$;

-- ───────── 1. Silo efectivo de cada turno ─────────

-- De qué silos sale la soya de un turno y en qué parte. Con el origen confirmado manda lo que anotó el operador; un rato sin
-- silo confirmado queda con silo vacío: no se carga a ninguno. Sin ese registro (turnos anteriores) es el silo de la línea.
create function public.turno__silos_soya(p_turno uuid) returns table (silo_id uuid, codigo text, parte numeric)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.turno_usa_origen_soya(p_turno) then
    return query select s.id, s.codigo, 1::numeric from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id join public.silos s on s.id = l.silo_materia_prima_id where t.id = p_turno;
    return;
  end if;
  return query
    with q as (select x.silo_id as id, sum(x.peso) as peso, sum(extract(epoch from x.hasta - x.desde)) as seg from public.soya_tramos_turno(p_turno) x group by 1),
    p as (select q.id, case when sum(q.peso) over () > 0 then q.peso / sum(q.peso) over () else q.seg / nullif(sum(q.seg) over (), 0) end::numeric as parte from q)
    select p.id, s.codigo, p.parte from p left join public.silos s on s.id = p.id where p.parte > 0;
end $$;
-- Reparte unos kilos entre esos silos. El último lleva el redondeo: la suma siempre es exacta.
create function public.turno__soya_por_silo(p_turno uuid, p_kg numeric) returns table (silo_id uuid, codigo text, kg numeric)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with q as (select x.*, row_number() over (order by x.parte, x.codigo nulls first) as n, count(*) over () as de from public.turno__silos_soya(p_turno) x),
  r as (select q.*, round(p_kg * q.parte, 1) as k from q)
  select r.silo_id, r.codigo, case when r.n = r.de then p_kg - coalesce((select sum(z.k) from r z where z.n < r.de), 0) else r.k end from r
$$;
create function public.turno__silos_texto(p_turno uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$ select string_agg(x.codigo, ', ' order by x.codigo) from public.turno__silos_soya(p_turno) x where x.codigo is not null $$;

-- Saldos que se guardan en la constancia: los del silo o los silos de ESE turno.
create function public.his_ext__saldos_turno(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with h as (select s.id, s.codigo from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo)),
  s as (select x.silo_id as id, x.codigo from public.turno__silos_soya(p_turno) x where x.silo_id is not null)
  select jsonb_build_object('silo_his', (select string_agg(codigo, ', ' order by codigo) from h), 'his_kg', (select coalesce(sum(public.saldo_silo(id)), 0) from h),
                            'silo_soya', (select string_agg(codigo, ', ' order by codigo) from s), 'soya_kg', (select sum(public.saldo_silo(id)) from s))
$$;

create or replace function public.his_ext_por_declarar() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v jsonb; v_his text;
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then return '[]'; end if;
  select string_agg(distinct s.codigo, ', ') into v_his from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo;
  select coalesce(jsonb_agg(jsonb_build_object('turno_id', q.id, 'fecha', q.fecha, 'linea', q.linea, 'turno', q.turno, 'estado', q.estado,
           'responsable', q.jefe, 'cerrado_en', q.cerrado_en, 'pendiente_kg', q.pend, 'silo_his', v_his, 'silo_soya', public.turno__silos_texto(q.id),
           'excepcion', public.his_ext__excepcion(q.id)) order by q.fecha, q.abierto_en), '[]')
    into v
    from (select t.id, t.fecha, t.abierto_en, t.estado, t.cerrado_en, l.nombre as linea, tp.nombre as turno, j.nombre as jefe,
                 (public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric as pend
            from public.turnos_planta t
            join public.lineas_planta l on l.id = t.linea_id
            left join public.turnos_plantilla tp on tp.id = t.turno_id
            left join public.jefes_turno j on j.id = coalesce(t.jefe_cierre_id, t.jefe_apertura_id)
           where t.estado in ('abierto', 'cerrado') and l.his_ext_registro_desde <= t.abierto_en) q
   where q.pend > 0;
  return v;
end $$;

-- ───────── 13. Liberado por el sistema o por Calidad ─────────

-- Un subproducto nace «liberado» sin que nadie lo revise. Dictamen es solo la decisión de una persona (o la aceptación al recibir).
create function public.lotes__dictamen(p_lotes uuid[]) returns table (lote_id uuid, codigo text, silo text, estado text, saldo_kg numeric, dictamen text, por text, en timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select l.id, l.codigo, s.codigo, l.estado, l.saldo_kg,
         case when l.estado <> 'liberado' then 'no_liberado' when c.persona then 'calidad' when r.ok then 'recepcion' else 'automatica' end,
         case when c.persona then u.nombre end, case when c.persona then c.creado_en end
    from public.lotes_producidos l left join public.silos s on s.id = l.silo_id
    left join lateral (select x.registrado_por, x.creado_en, not x.automatico and x.estado_nuevo = l.estado as persona from public.cambios_estado_lote x
                        where x.lote_id = l.id and x.tipo = 'estado' order by x.creado_en desc, x.id desc limit 1) c on true
    left join lateral (select bool_and(x.decision is not distinct from 'aceptada') as ok from public.recepciones_planta x where x.lote_id = l.id) r on true
    left join public.usuarios u on u.id = c.registrado_por
   where l.id = any (p_lotes)
$$;

-- ¿Hay un conteo físico abierto y quien mira opera la planta? Entonces no se le muestran saldos nuevos.
create function public.conteo__a_ciegas() returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$ select public.opera_planta() and exists (select 1 from public.conteos_corte where estado = 'abierto') $$;

-- Lotes de HIS-EXT con saldo: el fondo que comparten todos los turnos.
create function public.his_ext__fondo() returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(jsonb_build_object('lote_id', d.lote_id, 'lote', d.codigo, 'silo', d.silo, 'estado', d.estado, 'saldo_kg', d.saldo_kg, 'dictamen', d.dictamen, 'por', d.por, 'en', d.en) order by d.codigo), '[]')
    from public.lotes__dictamen((select array_agg(l.id) from public.lotes_producidos l where l.clase = 'subproducto' and l.saldo_kg > 0
                                    and l.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo))) d
$$;
-- Lo que un turno ya sacó de HIS-EXT, por silo y lote, con su dictamen. «posterior»: Calidad decidió después de que se usó.
create function public.turno__his_usado(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with m as (select m.lote_id, -sum(m.kg) as kg, min(e.registrado_en) as usado from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id
              where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'subproducto' and e.anulado_en is null group by 1 having abs(sum(m.kg)) > 0.04)
  select coalesce(jsonb_agg(jsonb_build_object('lote_id', d.lote_id, 'lote', d.codigo, 'silo', d.silo, 'estado', d.estado, 'kg', m.kg, 'dictamen', d.dictamen, 'por', d.por, 'en', d.en,
                            'posterior', coalesce(d.en > coalesce(t.cerrado_en, m.usado), false)) order by d.codigo), '[]')
    from m join public.turnos_planta t on t.id = p_turno join public.lotes__dictamen((select array_agg(lote_id) from m)) d on d.lote_id = m.lote_id
$$;
create function public.turno__his_incidencias(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'nota', a.nota, 'responsable', a.responsable, 'datos', a.datos, 'por', u.nombre, 'en', a.registrado_en) order by a.registrado_en desc), '[]')
    from public.turno_revision_avances a left join public.usuarios u on u.id = a.registrado_por where a.turno_id = p_turno and a.clave = 'his_ext_incidencia'
$$;

-- ───────── 3 y 4. HIS-EXT al entregar ─────────

-- Última excepción de entrega vigente: con plazo y responsable. Una marca «sin respaldo» suelta no lo es.
create function public.his_ext__excepcion(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object('responsable', a.responsable, 'causa', a.nota, 'plazo', a.datos -> 'plazo', 'autoriza', a.datos -> 'autoriza', 'por', u.nombre, 'en', a.registrado_en,
                            'vencida', (a.datos ->> 'plazo')::timestamptz < now())
    from public.turno_revision_avances a left join public.usuarios u on u.id = a.registrado_por
   where a.turno_id = p_turno and a.clave = 'his_ext' and a.estado = 'sin_respaldo' and a.datos ->> 'tipo' = 'entrega' order by a.registrado_en desc limit 1
$$;
-- ¿Falta declarar para entregar? Con el turno abierto las horas pueden faltar todavía: basta con que haya HIS-EXT que pudo usarse.
create function public.his_ext__falta_entrega(p_turno uuid) returns boolean
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return false; end if;
  if exists (select 1 from public.turno_his_ext_confirmaciones where turno_id = t.id and anulado_en is null) then return false; end if;
  if t.estado = 'abierto' then return public.his_ext_disponible_turno(t.id) > 0; end if;
  return coalesce((public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric, 0) > 0;
end $$;

create function public.his_ext_excepcion_entrega(p_turno uuid, p_id uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; v_plazo timestamptz;
  v_resp text := btrim(coalesce(p_datos ->> 'responsable', '')); v_causa text := btrim(coalesce(p_datos ->> 'causa', '')); v_aut text := btrim(coalesce(p_datos ->> 'autoriza', ''));
begin
  if not public.opera_planta() then raise exception 'Solo la tableta de planta, producción o el administrador dejan esta excepción.' using errcode = '42501'; end if;
  if p_id is null then raise exception 'Falta el identificador de la excepción. Recargue la página.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if exists (select 1 from public.turno_revision_avances where id = p_id) then return jsonb_build_object('estado', 'repetido'); end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not public.his_ext__falta_entrega(t.id) then raise exception 'Este turno no tiene HIS-EXT por declarar: no necesita una excepción.'; end if;
  if length(v_resp) not between 3 and 80 then raise exception 'Escriba quién va a declarar la cantidad.'; end if;
  if length(v_aut) not between 3 and 80 then raise exception 'Escriba quién autoriza entregar sin la cantidad.'; end if;
  if length(v_causa) not between 20 and 500 then raise exception 'Escriba por qué no se conoce la cantidad (entre 20 y 500 letras).'; end if;
  begin v_plazo := (nullif(p_datos ->> 'plazo', '')::timestamp) at time zone 'America/La_Paz'; exception when data_exception then v_plazo := null; end;
  if v_plazo is null or v_plazo <= now() or v_plazo > now() + interval '72 hours' then raise exception 'Escriba hasta cuándo se declara: una fecha y hora dentro de las próximas 72 horas.'; end if;
  insert into public.turno_revision_avances (id, turno_id, clave, estado, responsable, nota, datos)
  values (p_id, t.id, 'his_ext', 'sin_respaldo', v_resp, v_causa, jsonb_build_object('tipo', 'entrega', 'plazo', v_plazo, 'autoriza', v_aut));
  return jsonb_build_object('estado', 'ok', 'excepcion', public.his_ext__excepcion(t.id));
end $$;

-- Incidencia de HIS-EXT, también de un turno ya aprobado: queda escrita con el estado del lote en ese momento. No mueve kilos,
-- no cambia el lote ni la aprobación, y no se borra.
create function public.his_ext_incidencia_registrar(p_turno uuid, p_id uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; v_lote uuid; v_kg numeric; d record; v_tipo text := p_datos ->> 'tipo'; v_nota text := btrim(coalesce(p_datos ->> 'nota', '')); v_resp text := nullif(left(btrim(coalesce(p_datos ->> 'responsable', '')), 80), '');
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then raise exception 'Solo planta, producción, gerencia o el administrador anotan incidencias.' using errcode = '42501'; end if;
  if p_id is null then raise exception 'Falta el identificador de la incidencia. Recargue la página.'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then raise exception 'Este turno no registra HIS-EXT.'; end if;
  if exists (select 1 from public.turno_revision_avances where id = p_id) then return jsonb_build_object('estado', 'repetido'); end if;
  if v_tipo is null or v_tipo not in ('sin_dictamen', 'no_liberado', 'cantidad', 'otro') then raise exception 'Indique qué ocurrió.'; end if;
  if length(v_nota) not between 20 and 500 then raise exception 'Describa lo que ocurrió (entre 20 y 500 letras).'; end if;
  begin v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1); exception when data_exception then raise exception 'Los kilos están mal escritos.'; end;
  if v_kg <= 0 then raise exception 'Los kilos deben ser mayores que cero; si no se conocen, déjelo vacío.'; end if;
  if nullif(btrim(coalesce(p_datos ->> 'lote', '')), '') is not null then
    select l.id into v_lote from public.lotes_producidos l where l.clase = 'subproducto' and upper(l.codigo) = upper(btrim(p_datos ->> 'lote'));
    if v_lote is null then raise exception 'No existe un lote de subproducto con ese código.'; end if;
    select * into d from public.lotes__dictamen(array[v_lote]);
  elsif v_tipo in ('sin_dictamen', 'no_liberado') then raise exception 'Escriba el lote.';
  end if;
  insert into public.turno_revision_avances (id, turno_id, clave, estado, responsable, nota, datos)
  values (p_id, t.id, 'his_ext_incidencia', 'en_gestion', v_resp, v_nota,
          jsonb_strip_nulls(jsonb_build_object('tipo', v_tipo, 'kg', v_kg, 'turno_estado', t.estado) || case when v_lote is null then '{}' else jsonb_build_object('lote', d.codigo, 'estado_lote', d.estado, 'dictamen', d.dictamen) end));
  return jsonb_build_object('estado', 'ok');
end $$;

create or replace function public.turno_his_ext_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  e jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  e := public.calcular_estimado_turno(t.id);
  return jsonb_build_object('aplica', true,
    'silo', (select s.codigo from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo order by m.silo_id limit 1),
    'saldo_kg', round(public.his_ext__saldo_turno(t.id), 1),
    'registrado_kg', e -> 'his_ext_registro' -> 'registrado_kg',
    'pendiente_kg', e -> 'his_ext_registro' -> 'pendiente_kg',
    'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'silos_soya', public.turno__silos_texto(t.id), 'usado', public.turno__his_usado(t.id),
    -- Con un conteo físico abierto, quien opera la planta no ve el saldo de cada lote.
    'fondo', case when public.conteo__a_ciegas() then (select coalesce(jsonb_agg(x - 'saldo_kg'), '[]') from jsonb_array_elements(public.his_ext__fondo()) x) else public.his_ext__fondo() end, 'incidencias', public.turno__his_incidencias(t.id),
    'entrega', jsonb_build_object('falta', public.his_ext__falta_entrega(t.id), 'obligatoria', public.control_rige('his_ext_al_entregar', t.abierto_en), 'excepcion', public.his_ext__excepcion(t.id)),
    'registros', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'kg', x.kg, 'estimada', x.estimada, 'nota', x.nota, 'registrado_en', x.registrado_en) order by x.registrado_en)
                             from public.eventos_turno x
                            where x.turno_id = t.id and x.tipo = 'consumo' and x.clase = 'subproducto' and x.anulado_en is null and not x.asiento_estimado), '[]'),
    'confirmacion', (select jsonb_build_object('nota', c.nota, 'registrado_en', c.registrado_en, 'registrado_kg', c.registrado_kg)
                       from public.turno_his_ext_confirmaciones c where c.turno_id = t.id and c.anulado_en is null));
end $$;

-- Lo que se revisa antes de cerrar y al terminar una corrección. Sin el control, avisa; con él, impide.
create function public.turno__controles_entrega(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v jsonb := '[]'; x jsonb; v_falta boolean; v_txt text;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if public.his_ext_por_registro(t.linea_id, t.abierto_en) then
    v_falta := public.his_ext__falta_entrega(t.id); x := case when v_falta then public.his_ext__excepcion(t.id) end;
    v := v || jsonb_build_object('clave', 'his_ext_entrega', 'ok', not v_falta or x is not null, 'bloquea', public.control_rige('his_ext_al_entregar', t.abierto_en),
      'texto', case when not v_falta then 'HIS-EXT declarado' when x is not null then 'HIS-EXT con excepción: el turno no se aprueba' else 'Falta declarar el HIS-EXT' end,
      'detalle', case when not v_falta then 'No queda nada por declarar'
                      when x is not null then format('Lo declara %s hasta el %s. Autorizó %s', x ->> 'responsable', to_char((x ->> 'plazo')::timestamptz at time zone 'America/La_Paz', 'DD/MM HH24:MI'), x ->> 'autoriza')
                      else 'Registre lo usado, confirme que no se usó o deje una excepción con responsable y plazo' end);
  end if;
  if exists (select 1 from public.horas_efectivas_turno where turno_id = t.id) and exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    v_txt := public.turno__texto_exceso(t.id);
    v := v || jsonb_build_object('clave', 'horas_maximas', 'ok', v_txt is null, 'bloquea', public.control_rige('horas_sobre_maximo', t.abierto_en),
      'texto', case when v_txt is null then 'Las horas caben en el turno' else 'Hay más horas que las posibles' end,
      'detalle', coalesce(v_txt || '. Corrija las horas o la parada', 'Descontadas las paradas de cada extrusora, una sola vez'));
  end if;
  return v;
end $$;

do $do$
declare r text[]; v text; f text;
begin
  for f, r in select * from (values
    ('public.controles_cierre_turno(uuid)', array[$a$  -- 4. IA1: controles del revisor$a$, $a$  -- HIS-EXT y horas de cada extrusora al entregar.
  v_items := v_items || public.turno__controles_entrega(t.id);

  -- 4. IA1: controles del revisor$a$]),
    -- La aprobación solo suma la alerta cuando el control rige: los turnos anteriores se aprueban como antes.
    ('public.alertas_rojas_turno_interna(uuid)', array[$a$  -- Horómetro mayor que la duración (datos imposibles).
$a$, $a$  -- Más horas que el tiempo posible de esa extrusora, descontadas sus paradas una sola vez.
  if public.control_rige('horas_sobre_maximo', t.abierto_en) and public.turno__texto_exceso(t.id) is not null then
    v := v || jsonb_build_object('clave', 'horas_sobre_maximo', 'nivel', 'rojo', 'bloquea', true, 'texto', 'Horas por encima de lo posible. ' || public.turno__texto_exceso(t.id));
  end if;

  -- Horómetro mayor que la duración (datos imposibles).
$a$]),
    -- La constancia guarda los saldos del silo del turno y, al final, los lotes que se movieron.
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  v_saldos := public.his_ext__saldos(t.linea_id);
$a$, $a$  v_saldos := public.his_ext__saldos_turno(t.id);
$a$]),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  insert into public.turno_revision_avances (id, turno_id, clave, estado, nota, datos)
  values (gen_random_uuid(), t.id, 'his_ext', 'declarado', case when length(v_fund) >= 3 then left(v_fund, 500) end,
          jsonb_build_object('metodo', v_metodo, 'kg', coalesce(v_kg, 0), 'es_total', v_total or v_metodo = 'no_usado', 'antes', v_saldos, 'despues', public.his_ext__saldos(t.linea_id)));
$a$, '']),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  return jsonb_build_object('estado', 'ok', 'evento_id', r ->> 'evento_id', 'antes', v_antes,$a$, $a$  insert into public.turno_revision_avances (id, turno_id, clave, estado, nota, datos)
  values (gen_random_uuid(), t.id, 'his_ext', 'declarado', case when length(v_fund) >= 3 then left(v_fund, 500) end,
          jsonb_build_object('metodo', v_metodo, 'kg', coalesce(v_kg, 0), 'es_total', v_total or v_metodo = 'no_usado', 'antes', v_saldos, 'despues', public.his_ext__saldos_turno(t.id),
                             'movidos', public.his_ext__movidos(v_mov)));
  return jsonb_build_object('estado', 'ok', 'evento_id', r ->> 'evento_id', 'antes', v_antes,$a$]),
    -- Dos registros a la vez, aunque lleguen por otra pantalla: el segundo espera y se compara con lo que quedó.
    ('public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', array[$a$  if v_silo is null then raise exception 'No hay un silo de HIS-EXT configurado.'; end if;
$a$, $a$  if v_silo is null then raise exception 'No hay un silo de HIS-EXT configurado.'; end if;
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if p_kg > public.his_ext__saldo_turno(t.id) and not exists (select 1 from public.eventos_turno where uid = p_uid) then
    raise exception 'Quedan % kg de HIS-EXT para este turno y declara % kg: no alcanza. Revise la cantidad o lo que declararon los otros turnos.', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0');
  end if;
$a$]),
    -- Confiabilidad: el turno abierto todavía no debe nada; va aparte de los cerrados por declarar.
    ('public.confiabilidad_planta()', array[$a$from jsonb_array_elements(public.his_ext_por_declarar()) x
$a$, $a$from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'cerrado'
    union all
    select 'consumo_turno_abierto', (x ->> 'linea') || ' · ' || to_char((x ->> 'fecha')::date, 'DD/MM/YYYY') || coalesce(' · ' || (x ->> 'turno'), ''), 'Turno en curso: el HIS-EXT se declara al entregarlo' || coalesce('. Responsable: ' || (x ->> 'responsable'), ''),
           (x ->> 'pendiente_kg')::numeric, null::timestamptz, '/planta/' || (x ->> 'turno_id') from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'abierto'
$a$]),
    ('public.confiabilidad_planta()', array[$a$    select 'turno_pendiente', li.nombre$a$, $a$    select case when t.id = any (v_declarar) then 'turno_por_declarar' else 'turno_pendiente' end, li.nombre$a$]),
    ('public.confiabilidad_planta()', array[$a$''), 'Cerrado sin aprobar: sus kilos pueden cambiar', g.kg$a$, $a$''), case when t.id = any (v_declarar) then 'Cerrado y sin declarar el HIS-EXT: todavía no se puede aprobar' else 'Cerrado sin aprobar: sus kilos pueden cambiar' end, g.kg$a$]),
    ('public.confiabilidad_planta()', array[$a$    (16, 'turno_pendiente', 'Turnos por aprobar', 'informativo', 'avisa', 'Sus kilos son provisionales hasta la aprobación.'))$a$,
      $a$    (16, 'turno_pendiente', 'Turnos por aprobar', 'informativo', 'avisa', 'Ya declararon todo. Sus kilos son provisionales hasta la aprobación.'),
    (17, 'turno_por_declarar', 'Turnos cerrados que faltan declarar', 'informativo', 'bloquea la aprobación', 'Son los mismos turnos de «Consumos sin declarar»: aquí figura su producción.'),
    (18, 'consumo_turno_abierto', 'Turnos en curso con HIS-EXT por declarar', 'informativo', 'avisa', 'No es un atraso: se declara al entregar el turno.'))$a$]),
    ('public.confiabilidad_planta()', array[$a$where x ->> 'clave' not in ('lote_sin_analisis');$a$, $a$where x ->> 'clave' not in ('lote_sin_analisis', 'turno_por_declarar', 'consumo_turno_abierto');$a$]),
    ('public.confiabilidad_planta()', array[$a$  v_hoy date := (now() at time zone 'America/La_Paz')::date;
$a$, $a$  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_declarar uuid[] := (select coalesce(array_agg((x ->> 'turno_id')::uuid), '{}') from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'cerrado');
$a$])
  ) z(f, r) loop
    v := pg_get_functiondef(f::regprocedure);
    if (length(v) - length(replace(v, r[1], ''))) / length(r[1]) <> 1 then raise exception '% no es la esperada: %', f, left(r[1], 80); end if;
    execute replace(v, r[1], r[2]);
  end loop;
end $do$;

-- ───────── 18. Constancia con lo que se movió ─────────

-- Resumen de los movimientos de una declaración: silo, lote y kilos. Los de más kilos primero, hasta diez.
create function public.his_ext__movidos(p_mov jsonb) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('silo', q.silo, 'lote', q.lote, 'kg', q.kg, 'dictamen', q.dictamen)) order by q.n), '[]')
    from (select x ->> 'silo' as silo, x ->> 'lote' as lote, (x ->> 'kg')::numeric as kg, row_number() over (order by abs((x ->> 'kg')::numeric) desc, x ->> 'lote') as n,
                 (select d.dictamen from public.lotes_producidos l cross join lateral public.lotes__dictamen(array[l.id]) d where l.codigo = x ->> 'lote' and l.clase = 'subproducto' limit 1) as dictamen
            from jsonb_array_elements(coalesce(p_mov, '[]')) x) q where q.n <= 10
$$;

-- ───────── 1 y 5. Conciliación con el silo de cada turno y un solo saldo de HIS-EXT ─────────

create or replace function public.his_ext_conciliacion() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_turnos jsonb; v_abiertos jsonb; v_his numeric; v_soya numeric; v_total numeric; v_piden numeric; v_tope numeric; v_cod_his text; v_cod_soya text; v_ids uuid[]; v_silos jsonb; v_sin numeric;
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then return null; end if;
  select array_agg(s.id), string_agg(s.codigo, ', ' order by s.codigo), coalesce(sum(public.saldo_silo(s.id)), 0) into v_ids, v_cod_his, v_his
    from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo);
  with q as materialized (
    select t.id, t.fecha, t.abierto_en, t.cerrado_en, t.estado, tp.nombre as turno, j.nombre as jefe, public.turno_rechaza_eventos(t) as rechaza,
           (public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric as pend, public.his_ext__saldo_turno(t.id) as disp
      from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.jefes_turno j on j.id = coalesce(t.jefe_cierre_id, t.jefe_apertura_id)
     where t.estado in ('abierto', 'cerrado') and l.his_ext_registro_desde <= t.abierto_en),
  p as materialized (select q.*, least(q.pend, q.disp) as his_max from q where q.pend > 0 and q.estado = 'cerrado'),
  -- La soya que faltaría descontar de cada silo si nadie usó HIS-EXT, según el silo que confirmó cada turno.
  r as materialized (select p.id, x.silo_id, x.codigo, x.kg, x.kg * p.his_max / p.pend as his from p cross join lateral public.turno__soya_por_silo(p.id, p.pend) x),
  tot as (select coalesce(sum(p.pend), 0) as total, coalesce(sum(p.his_max), 0) as piden, least(v_his, coalesce(sum(p.his_max), 0)) as tope from p),
  s as (select r.silo_id, r.codigo, public.saldo_silo(r.silo_id) as saldo, sum(r.kg) as falta, sum(r.his) as his from r where r.silo_id is not null group by 1, 2)
  select (select coalesce(jsonb_agg(jsonb_build_object('turno_id', p.id, 'fecha', p.fecha, 'turno', p.turno, 'responsable', p.jefe, 'cerrado_en', p.cerrado_en, 'pendiente_kg', p.pend, 'his_max_kg', p.his_max, 'rechaza', p.rechaza,
                   'excepcion', public.his_ext__excepcion(p.id), 'soya', (select jsonb_agg(jsonb_build_object('silo', r.codigo, 'kg', r.kg) order by r.codigo) from r where r.id = p.id)) order by p.abierto_en), '[]') from p),
         (select coalesce(jsonb_agg(jsonb_build_object('turno_id', q.id, 'fecha', q.fecha, 'turno', q.turno, 'responsable', q.jefe) order by q.abierto_en), '[]') from q where q.pend > 0 and q.estado = 'abierto'),
         tot.total, tot.piden, tot.tope,
         (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'saldo_kg', s.saldo, 'falta_kg', s.falta, 'min_kg', round(s.saldo - s.falta, 1), 'max_kg', round(s.saldo - s.falta + least(v_tope_f.t, s.his), 1)) order by s.codigo), '[]') from s),
         (select string_agg(s.codigo, ', ' order by s.codigo) from s), (select coalesce(sum(s.saldo), 0) from s), (select coalesce(sum(r.kg), 0) from r where r.silo_id is null)
    into v_turnos, v_abiertos, v_total, v_piden, v_tope, v_silos, v_cod_soya, v_soya, v_sin
    from tot cross join lateral (select tot.tope as t) v_tope_f;
  if v_cod_soya is null then
    -- Sin nada pendiente: los silos del último turno de cada línea.
    select string_agg(z.codigo, ', ' order by z.codigo), coalesce(sum(public.saldo_silo(z.silo_id)), 0) into v_cod_soya, v_soya from (
      select distinct x.silo_id, x.codigo from public.lineas_planta l cross join lateral (select t.id from public.turnos_planta t where t.linea_id = l.id and t.abierto_en >= l.his_ext_registro_desde order by t.abierto_en desc limit 1) u
        cross join lateral public.turno__silos_soya(u.id) x where l.activo and l.his_ext_registro_desde is not null and x.silo_id is not null) z;
  end if;
  return jsonb_build_object('his', jsonb_build_object('silo', v_cod_his, 'saldo_kg', v_his), 'soya', jsonb_build_object('silo', v_cod_soya, 'saldo_kg', v_soya),
    'silos', v_silos, 'sin_silo_kg', v_sin, 'fondo', public.his_ext__fondo(), 'abiertos', v_abiertos,
    -- El saldo es contable; el físico es el último conteo, si lo hay.
    'conteo_his', (select jsonb_build_object('kg', c.kg_contado, 'en', c.contado_en) from public.conteos_silo c where c.silo_id = any (v_ids) order by c.contado_en desc limit 1),
    -- «piden» suma lo que cada turno podría declarar; «his_max» es lo que de verdad alcanza: el saldo existe una sola vez.
    'turnos', v_turnos, 'total_kg', v_total, 'piden_kg', v_piden, 'his_max_kg', v_tope,
    'proyeccion', jsonb_build_object('his_min', v_his - v_tope, 'his_max', v_his, 'soya_min', v_soya - v_total, 'soya_max', v_soya - v_total + v_tope, 'suma', v_his + v_soya - v_total),
    'regularizados', (select coalesce(jsonb_agg(x.fila order by x.en desc), '[]') from (
        select a.registrado_en as en, jsonb_build_object('turno_id', t.id, 'fecha', t.fecha, 'turno', tp.nombre, 'por', u.nombre, 'en', a.registrado_en, 'datos', a.datos, 'silos_soya', public.turno__silos_texto(t.id)) as fila
          from public.turno_revision_avances a join public.turnos_planta t on t.id = a.turno_id left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.usuarios u on u.id = a.registrado_por
         where a.estado = 'declarado' order by a.registrado_en desc limit 10) x));
end $$;

-- ───────── 8. Vista previa del impacto de una corrección ─────────

-- Todo lo que una corrección puede tocar, medido en un momento: consumos por silo, harina, lotes, envasado y despachos.
create function public.turno__foto_impacto(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with c as (select e.silo_id, e.clase, sum(e.kg) as kg from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'consumo' and e.anulado_en is null and e.silo_id is not null and e.clase in ('materia_prima', 'subproducto') group by 1, 2),
  -- También los silos que el turno podría usar: si hoy no aportan, figuran con cero.
  o as (select x.silo_id, 'materia_prima' as clase from public.turno__silos_soya(p_turno) x where x.silo_id is not null
        union select silo_id, 'subproducto' from public.motivos_planta where destino = 'his_ext' and activo and silo_id is not null
        union select silo_id, clase from c),
  g as (select e.lote_id, e.silo_id, sum(e.kg) as kg from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'llenado' and e.anulado_en is null and e.lote_id is not null group by 1, 2),
  v as (select (x ->> 'origen_id')::uuid as origen, (x ->> 'lote_id')::uuid as lote_id, sum((x ->> 'kg')::numeric) as kg
          from public.envasados_silo z cross join lateral jsonb_array_elements(coalesce(z.detalle -> 'partes', '[]')) x where z.anulado_en is null and x ->> 'origen_id' in (select lote_id::text from g) group by 1, 2)
  select public.his_ext__foto(p_turno) || jsonb_build_object(
    'consumos', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'clase', o.clase, 'turno_kg', coalesce(c.kg, 0), 'saldo_kg', public.saldo_silo(o.silo_id)) order by o.clase, s.codigo), '[]')
                   from o join public.silos s on s.id = o.silo_id left join c on c.silo_id = o.silo_id and c.clase = o.clase),
    'harina', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'silo', s.codigo, 'estado', l.estado, 'turno_kg', g.kg, 'saldo_kg', l.saldo_kg, 'silo_saldo_kg', public.saldo_silo(g.silo_id), 'capacidad_kg', s.capacidad_kg,
                                  'envasado_kg', (select coalesce(sum(v.kg), 0) from v where v.origen = l.id)) order by l.codigo), '[]')
                 from g join public.lotes_producidos l on l.id = g.lote_id left join public.silos s on s.id = g.silo_id),
    'envasados', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'estado', l.estado, 'kg', q.kg, 'saldo_kg', l.saldo_kg) order by l.codigo), '[]') from (select lote_id, sum(kg) as kg from v group by 1) q join public.lotes_producidos l on l.id = q.lote_id),
    'despachos', (select coalesce(jsonb_agg(jsonb_build_object('lote', q.codigo, 'destino', q.destino, 'kg', q.kg) order by q.codigo, q.destino), '[]')
                    from (select l.codigo, case when m.nota_venta_id is not null then 'Venta local' else coalesce(i.codigo, 'Despacho') end as destino, -sum(m.kg) as kg
                            from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.asignaciones a on a.id = m.asignacion_id left join public.misiones i on i.id = a.mision_id
                           where m.lote_id in (select lote_id from v union select lote_id from g) and (m.asignacion_id is not null or m.nota_venta_id is not null) group by 1, 2 having abs(sum(m.kg)) > 0.04) q))
$$;

-- Hace la corrección con las mismas funciones de siempre y devuelve el antes y el después. Solo la llaman las dos de abajo.
-- p_datos: {"horas": [{"equipo_id", "horas", "arranque", "parada", "motivo"}], "his_ext": {…declaración…}, "soya": {"fila", "silo", "hora", "motivo"}}
create function public.turno__corregir(p_turno uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_antes jsonb; v_despues jsonb; v_hizo boolean := false;
begin
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  v_antes := public.turno__foto_impacto(p_turno);
  if jsonb_typeof(p_datos -> 'soya') = 'object' then
    perform public.soya_silo_corregir(p_turno, gen_random_uuid(), (p_datos -> 'soya' ->> 'fila')::uuid, (p_datos -> 'soya' ->> 'silo')::uuid, p_datos -> 'soya' ->> 'hora', p_datos -> 'soya' ->> 'motivo'); v_hizo := true;
  end if;
  if jsonb_typeof(p_datos -> 'horas') = 'array' and jsonb_array_length(p_datos -> 'horas') > 0 then perform public.fijar_horas_efectivas_turno(p_turno, p_datos -> 'horas'); v_hizo := true; end if;
  if jsonb_typeof(p_datos -> 'his_ext') = 'object' then perform public.his_ext__declarar(p_turno, gen_random_uuid(), p_datos -> 'his_ext'); v_hizo := true; end if;
  if not v_hizo then raise exception 'Escriba al menos un dato por corregir.'; end if;
  v_despues := public.turno__foto_impacto(p_turno);
  return jsonb_build_object('estado', 'ok', 'antes', v_antes, 'despues', v_despues, 'horas', public.turno__horas_maximas(p_turno), 'huella', md5(v_antes::text || v_despues::text));
end $$;

-- Calcula y deshace: no queda ningún movimiento. Sirve antes de devolver el turno, para decidir si conviene hacerlo.
create function public.turno_correccion_previa(p_turno uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; r jsonb; v_error text;
begin
  if not public.opera_planta() then raise exception 'La vista previa la usan planta, producción y el administrador.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado: un administrador debe devolverlo antes de calcular una corrección.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: todavía no movió existencias. Corrija el dato directamente.'; end if;
  if public.conteo__a_ciegas() then return jsonb_build_object('estado', 'no_se_puede', 'motivo', 'Hay un conteo físico abierto y la vista previa muestra saldos: termínelo antes de calcular una corrección.'); end if;
  begin
    if not public.turno_editable_datos(t) then update public.turnos_planta set correccion_hasta = now() + interval '1 hour' where id = t.id; end if;
    r := public.turno__corregir(t.id, p_datos);
    raise exception 'Vista previa: se deshace.' using errcode = 'RH001';
  exception when sqlstate 'RH001' then null;
    -- Si la corrección no se puede hacer, el motivo también es parte de la respuesta.
    when others then v_error := sqlerrm;
  end;
  if v_error is not null then return jsonb_build_object('estado', 'no_se_puede', 'motivo', v_error); end if;
  return r || jsonb_build_object('devolver', not public.turno_editable_datos(t));
end $$;

-- Registra lo que se vio. Si algo cambió desde la vista previa, no registra nada.
create function public.turno_correccion_aplicar(p_turno uuid, p_datos jsonb, p_huella text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; r jsonb;
begin
  if not public.opera_planta() then raise exception 'Solo planta, producción o el administrador corrigen el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado <> 'cerrado' or not public.turno_editable_datos(t) then raise exception 'El turno no está en corrección: producción o gerencia lo devuelve primero, con su observación.'; end if;
  r := public.turno__corregir(t.id, p_datos);
  if p_huella is distinct from r ->> 'huella' then raise exception 'El turno o las existencias cambiaron después de la vista previa: no se registró nada. Calcúlela de nuevo.'; end if;
  return r;
end $$;

-- ───────── Permisos ─────────
revoke all on function public.control_rige(text, timestamptz), public.paradas_equipo_min(uuid, uuid, timestamptz, timestamptz), public.turno__horas_maximas(uuid), public.turno_horas_maximas(uuid), public.turno__texto_exceso(uuid),
  public.turno__silos_soya(uuid), public.turno__soya_por_silo(uuid, numeric), public.turno__silos_texto(uuid), public.his_ext__saldos_turno(uuid), public.lotes__dictamen(uuid[]), public.conteo__a_ciegas(), public.his_ext__fondo(), public.turno__his_usado(uuid),
  public.turno__his_incidencias(uuid), public.his_ext__excepcion(uuid), public.his_ext__falta_entrega(uuid), public.his_ext_excepcion_entrega(uuid, uuid, jsonb), public.his_ext_incidencia_registrar(uuid, uuid, jsonb),
  public.turno__controles_entrega(uuid), public.his_ext__movidos(jsonb), public.turno__foto_impacto(uuid), public.turno__corregir(uuid, jsonb), public.turno_correccion_previa(uuid, jsonb), public.turno_correccion_aplicar(uuid, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.turno_horas_maximas(uuid), public.his_ext_excepcion_entrega(uuid, uuid, jsonb), public.his_ext_incidencia_registrar(uuid, uuid, jsonb), public.turno_correccion_previa(uuid, jsonb), public.turno_correccion_aplicar(uuid, jsonb, text) to authenticated;
