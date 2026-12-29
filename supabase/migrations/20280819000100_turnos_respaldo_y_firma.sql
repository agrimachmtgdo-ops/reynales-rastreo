-- Turnos: respaldo del HIS-EXT que se usa y protección de los turnos entregados con firma (Gerencia, 29-dic-2026).
--
-- 1. HIS-EXT. Que el lote sea del mismo día ya no alcanza: solo se declara lo que estaba en el silo antes del cierre del turno.
--      · Vale lo guardado en el sistema antes del cierre. Lo guardado después necesita un respaldo: hora en que entró, documento y
--        motivo, de una persona de Producción o Gerencia que no registró el turno ni hace la declaración.
--      · La cantidad se compara con lo que había a esa hora, descontado lo que usaron los demás turnos.
--      · Cada consumo guarda lote, silo, kilos, hora de ingreso y respaldo. El respaldo no se edita ni se borra: se anula con motivo.
-- 2. Turnos firmados. Un turno entregado con firma no se cancela ni se borra, tampoco escribiendo en la tabla. Se corrige: con motivo,
--    responsable, fecha y el dato anterior, en la misma bitácora (turnos_historial).
--
-- NADA se recalcula al aplicarla: no mueve existencias ni toca turnos anteriores. La regla de HIS-EXT vale para los turnos abiertos
-- después de aplicarla (turnos_respaldo_desde); la protección de la firma, para todos.
-- Reversión: supabase/revertir/20280819000100_turnos_respaldo_y_firma.sql

-- ───────── 1. HIS-EXT con respaldo ─────────

insert into public.configuracion (clave, valor) values ('turnos_respaldo_desde', to_jsonb(now()));
create function public.turnos_respaldo_rige(p_abierto timestamptz) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select (valor #>> '{}')::timestamptz <= p_abierto from public.configuracion where clave = 'turnos_respaldo_desde'), false)
$$;

-- Un respaldo por ingreso: dice que esos kilos estaban en el silo desde una hora anterior a la que se guardaron.
create table public.his_ext_respaldos (
  id uuid primary key,
  turno_id uuid not null references public.turnos_planta (id),
  movimiento_id uuid not null references public.movimientos_lote (id) on delete restrict,
  lote_id uuid not null references public.lotes_producidos (id) on delete restrict,
  silo_id uuid not null references public.silos (id) on delete restrict,
  lote text not null,
  silo text not null,
  kg numeric(12,1) not null check (kg > 0),
  hora_efectiva timestamptz not null,
  -- El cierre del turno y la hora en que el ingreso se guardó, como estaban al dar el respaldo.
  cierre_turno timestamptz not null,
  guardado_en timestamptz not null,
  documento text not null check (length(btrim(documento)) between 5 and 200),
  motivo text not null check (length(btrim(motivo)) between 10 and 500),
  registrado_por uuid not null default auth.uid() references public.usuarios (id),
  registrado_en timestamptz not null default clock_timestamp(),
  anulado_por uuid references public.usuarios (id),
  anulado_en timestamptz,
  motivo_anulacion text check (length(btrim(motivo_anulacion)) between 10 and 300),
  check (hora_efectiva < cierre_turno and cierre_turno < guardado_en),
  check ((anulado_en is null) = (motivo_anulacion is null) and (anulado_en is null) = (anulado_por is null)));
create unique index his_ext_respaldos_vigente on public.his_ext_respaldos (movimiento_id) where anulado_en is null;
create index his_ext_respaldos_lote on public.his_ext_respaldos (lote_id);
create index his_ext_respaldos_turno on public.his_ext_respaldos (turno_id);
create index his_ext_respaldos_silo on public.his_ext_respaldos (silo_id);
create index his_ext_respaldos_por on public.his_ext_respaldos (registrado_por);
create index his_ext_respaldos_anulado_por on public.his_ext_respaldos (anulado_por) where anulado_por is not null;
alter table public.his_ext_respaldos enable row level security;
revoke all on table public.his_ext_respaldos from public, anon, authenticated;

create function public.his_ext_respaldo_fijo() returns trigger
language plpgsql set search_path to 'public', 'pg_temp' as $$
declare v_libres text[] := array['anulado_en', 'anulado_por', 'motivo_anulacion'];
begin
  if tg_op = 'DELETE' then raise exception 'El respaldo de HIS-EXT no se borra: se anula con su motivo.'; end if;
  if old.anulado_en is not null or new.anulado_en is null or to_jsonb(new) - v_libres is distinct from to_jsonb(old) - v_libres then
    raise exception 'El respaldo de HIS-EXT no se cambia: anúlelo con su motivo y registre otro.';
  end if;
  return new;
end $$;
create trigger his_ext_respaldos_fijo before update or delete on public.his_ext_respaldos for each row execute function public.his_ext_respaldo_fijo();

-- Lo que había de un lote a una hora (al_corte) y lo menos que tuvo desde entonces (minimo): sacar más que eso dejaría sin material a
-- otro. Un ingreso cuenta desde que se guardó o desde la hora de su respaldo; un consumo, desde el cierre del turno que lo usó, o
-- desde que se declaró si fue antes. p_sin: sin contar los respaldos de esa persona.
create function public.his_ext__lote_saldos(p_lote uuid, p_corte timestamptz, p_sin uuid default null) returns table (al_corte numeric, minimo numeric)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with r as (select x.movimiento_id, x.hora_efectiva, x.kg from public.his_ext_respaldos x where x.lote_id = p_lote and x.anulado_en is null and x.registrado_por is distinct from p_sin),
  m as (select case when e.id is null or m.tipo not in ('consumo', 'anulacion_consumo') then m.creado_en
                    when public.turnos_respaldo_rige(t.abierto_en) then least(e.registrado_en, t.cerrado_en) else e.registrado_en end as en, m.kg - coalesce(r.kg, 0) as kg
          from public.movimientos_lote m left join public.eventos_turno e on e.id = m.evento_turno_id left join public.turnos_planta t on t.id = e.turno_id
          left join r on r.movimiento_id = m.id where m.lote_id = p_lote
        union all select r.hora_efectiva, r.kg from r),
  b as (select coalesce(sum(m.kg) filter (where m.en <= p_corte), 0) as kg from m),
  q as (select sum(g.kg) over (order by g.en) as kg from (select m.en, sum(m.kg) as kg from m where m.en > p_corte group by m.en) g)
  select b.kg, b.kg + least(0, coalesce((select min(q.kg) from q), 0)) from b
$$;
-- Hasta cuánto puede tomar un turno de un lote. Fuera de esta regla (otro material o un turno anterior), todo su saldo.
create function public.his_ext__tope_turno(p_lote uuid, p_turno uuid) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when public.turnos_respaldo_rige(t.abierto_en) and public.lote__es_his_ext(l.id)
              then greatest(0, least(l.saldo_kg, (select s.minimo from public.his_ext__lote_saldos(l.id, coalesce(t.cerrado_en, now())) s))) else l.saldo_kg end
    from public.lotes_producidos l, public.turnos_planta t where l.id = p_lote and t.id = p_turno
$$;
-- Lo que el turno pudo usar: lo que había a su cierre, contando lo que ya se declaró para esa hora o antes.
create function public.his_ext__disponible_al_cierre(p_turno uuid) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select greatest(0, coalesce((select sum(greatest(0, s.al_corte))
           from (select id, coalesce(cerrado_en, now()) as corte from public.turnos_planta where id = p_turno) t
           join public.lotes_producidos l on l.clase = 'subproducto' and l.estado = 'liberado' and l.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
            and (l.saldo_kg > 0 or exists (select 1 from public.movimientos_lote m where m.lote_id = l.id and m.creado_en > t.corte))
           cross join lateral public.his_ext__lote_saldos(l.id, t.corte) s), 0)
       - coalesce((select sum(greatest(0, e.kg + coalesce((select sum(m.kg) from public.movimientos_lote m where m.evento_turno_id = e.id), 0)))
                     from public.eventos_turno e where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'subproducto' and not e.asiento_estimado and e.anulado_en is null), 0))
$$;

-- Ingresos de HIS-EXT que se guardaron después del cierre y todavía no tienen respaldo. Los que no pudieron existir a esa hora no figuran.
create function public.his_ext__tardios(p_turno uuid)
returns table (movimiento_id uuid, lote_id uuid, lote text, silo_id uuid, silo text, kg numeric, guardado_en timestamptz, por text, producido date, desde timestamptz)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select m.id, l.id, l.codigo, s.id, s.codigo, m.kg, m.creado_en, u.nombre, l.fecha_produccion, coalesce(o.abierto_en, rp.entrada_en)
    from public.turnos_planta t
    join public.lotes_producidos l on l.clase = 'subproducto' and l.estado = 'liberado' and l.saldo_kg > 0 and l.fecha_produccion <= (t.cerrado_en at time zone 'America/La_Paz')::date
    join public.silos s on s.id = l.silo_id and s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
    join public.movimientos_lote m on m.lote_id = l.id and m.kg > 0 and m.tipo in ('produccion', 'recepcion', 'inventario_inicial') and m.creado_en > t.cerrado_en
    left join public.eventos_turno e on e.id = m.evento_turno_id left join public.turnos_planta o on o.id = e.turno_id
    left join public.recepciones_planta rp on rp.lote_id = l.id and m.tipo = 'recepcion' left join public.usuarios u on u.id = m.registrado_por
   where t.id = p_turno and t.estado = 'cerrado' and public.turnos_respaldo_rige(t.abierto_en) and e.anulado_en is null and coalesce(o.abierto_en, rp.entrada_en, '-infinity') < t.cerrado_en
     and not exists (select 1 from public.his_ext_respaldos r where r.movimiento_id = m.id and r.anulado_en is null)
   order by m.creado_en, l.codigo limit 30
$$;
-- Qué falta para poder usarlos, para el mensaje de quien declara. Vacío: no hay ninguno.
create function public.his_ext__falta_respaldo(p_turno uuid) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce(' Falta el respaldo de lo que se guardó después del cierre: ' || string_agg(q.txt, '; ' order by q.n) || case when max(q.de) > 3 then format(' y %s más', max(q.de) - 3) else '' end
         || '. Producción o Gerencia escribe la hora en que entró al silo, el documento y el motivo.', '')
    from (select x.n, x.de, format('lote %s en %s%s, guardado el %s', x.lote, x.silo, case when public.conteo__a_ciegas() then '' else ', ' || public.num_es(x.kg, 'FM999G990.0') || ' kg' end, to_char(x.guardado_en at time zone 'America/La_Paz', 'DD/MM HH24:MI')) as txt
            from (select z.*, row_number() over (order by z.guardado_en, z.lote) as n, count(*) over () as de from public.his_ext__tardios(p_turno) z) x where x.n <= 3) q
$$;

-- Lo que se guarda en cada consumo además del lote y los kilos: desde cuándo estaba en el silo y con qué respaldo.
create function public.his_ext__traza(p_lote uuid, p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select jsonb_strip_nulls(jsonb_build_object('silo', s.codigo, 'hasta', q.corte,
           'ingreso_en', (select max(z.en) from (select coalesce(r.hora_efectiva, m.creado_en) as en from public.movimientos_lote m left join public.his_ext_respaldos r on r.movimiento_id = m.id and r.anulado_en is null
                                                  where m.lote_id = l.id and m.kg > 0 and m.tipo in ('produccion', 'recepcion', 'inventario_inicial')) z where z.en <= q.corte),
           'respaldos', (select jsonb_agg(r.id order by r.hora_efectiva) from public.his_ext_respaldos r where r.lote_id = l.id and r.anulado_en is null and r.hora_efectiva <= q.corte and r.guardado_en > q.corte)))
    from public.turnos_planta t cross join lateral (select coalesce(t.cerrado_en, now()) as corte) q, public.lotes_producidos l left join public.silos s on s.id = l.silo_id
   where t.id = p_turno and l.id = p_lote and public.turnos_respaldo_rige(t.abierto_en) and public.lote__es_his_ext(l.id)), '{}')
$$;
-- Quien dio el respaldo no declara con él.
create function public.his_ext__otro_declara(p_turno uuid, p_detalle jsonb) returns void
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare v_lote text;
begin
  select string_agg(x ->> 'codigo', ', ') into v_lote from jsonb_array_elements(p_detalle) x join public.turnos_planta t on t.id = p_turno
   where x ? 'respaldos' and (select s.al_corte from public.his_ext__lote_saldos((x ->> 'lote_id')::uuid, coalesce(t.cerrado_en, now()), auth.uid()) s) < 0;
  if v_lote is not null then raise exception 'Usted dio el respaldo de %: la declaración la hace otra persona.', v_lote using errcode = '42501'; end if;
end $$;
-- Para aprobar: lo declarado tiene que haber estado en el silo al cierre. Falla si se anuló el respaldo después de usarlo.
create function public.his_ext__alerta_respaldo(p_turno uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select coalesce((select jsonb_build_array(jsonb_build_object('clave', 'his_ext_sin_respaldo', 'nivel', 'rojo', 'bloquea', true,
           'texto', 'HIS-EXT usado sin respaldo de que estaba antes del cierre: ' || string_agg(q.codigo || ' ' || public.num_es(q.kg, 'FM999G990.0') || ' kg', ', ' order by q.codigo) || '. Registre el respaldo o corrija la declaración'))
    from (select l.codigo, -s.al_corte as kg from public.turnos_planta t
            join lateral (select distinct m.lote_id from public.eventos_turno e join public.movimientos_lote m on m.evento_turno_id = e.id where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'subproducto' and e.anulado_en is null) u on true
            join public.lotes_producidos l on l.id = u.lote_id and public.lote__es_his_ext(l.id) cross join lateral public.his_ext__lote_saldos(l.id, coalesce(t.cerrado_en, now())) s
           where t.id = p_turno and public.turnos_respaldo_rige(t.abierto_en) and s.al_corte < 0) q having count(*) > 0), '[]')
$$;

-- Quién puede dar el respaldo para un turno: Producción o Gerencia, y no quien registró algo en él.
create function public.his_ext__puede_respaldar(p_turno uuid) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.revision__justifica() and not public.registro_turno(p_turno)
     and not exists (select 1 from public.turno_his_ext_confirmaciones c where c.turno_id = p_turno and c.registrado_por = auth.uid() and c.anulado_en is null)
$$;

create function public.his_ext_respaldo_registrar(p_turno uuid, p_id uuid, p_datos jsonb) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta; x record; v_hora timestamptz; v_kg numeric; v_mov uuid;
  v_doc text := btrim(coalesce(p_datos ->> 'documento', '')); v_motivo text := btrim(coalesce(p_datos ->> 'motivo', ''));
begin
  if not public.revision__justifica() then raise exception 'El respaldo lo da una persona de Producción o Gerencia, con su propia cuenta.' using errcode = '42501'; end if;
  if p_id is null then raise exception 'Falta el identificador del respaldo. Recargue la página.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if exists (select 1 from public.his_ext_respaldos where id = p_id) then return jsonb_build_object('estado', 'repetido'); end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if t.estado <> 'cerrado' then raise exception 'El respaldo se da con el turno cerrado: mientras está abierto, basta con guardar el ingreso.'; end if;
  if not public.turnos_respaldo_rige(t.abierto_en) then raise exception 'Este turno se abrió antes de esta regla: no necesita respaldo.'; end if;
  if not public.his_ext__puede_respaldar(t.id) then raise exception 'Usted registró este turno: el respaldo lo da otra persona de Producción o Gerencia.' using errcode = '42501'; end if;
  begin
    v_mov := nullif(p_datos ->> 'movimiento', '')::uuid; v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    v_hora := (nullif(p_datos ->> 'hora', '')::timestamp) at time zone 'America/La_Paz';
  exception when data_exception then raise exception 'Hay un dato mal escrito: revise la fecha, la hora y los kilos.'; end;
  select * into x from public.his_ext__tardios(t.id) z where z.movimiento_id = v_mov;
  if x.movimiento_id is null then raise exception 'Ese ingreso ya tiene respaldo o no lo necesita: recargue la página.'; end if;
  if v_hora is null then raise exception 'Escriba el día y la hora en que entró al silo.'; end if;
  if v_hora >= t.cerrado_en then raise exception 'El turno cerró el %: la hora de ingreso debe ser anterior.', to_char(t.cerrado_en at time zone 'America/La_Paz', 'DD/MM HH24:MI'); end if;
  if (v_hora at time zone 'America/La_Paz')::date < x.producido then raise exception 'El lote % es del %: no pudo entrar antes.', x.lote, to_char(x.producido, 'DD/MM/YYYY'); end if;
  if v_hora < x.desde then raise exception 'El ingreso de % viene de un turno o una recepción que empezó el %: no pudo entrar antes.', x.lote, to_char(x.desde at time zone 'America/La_Paz', 'DD/MM HH24:MI'); end if;
  v_kg := coalesce(v_kg, x.kg);
  if v_kg <= 0 or v_kg > x.kg then raise exception 'Los kilos van de más de cero hasta los % kg de ese ingreso.', public.num_es(x.kg, 'FM999G990.0'); end if;
  if length(v_doc) not between 5 and 200 then raise exception 'Escriba el documento o la evidencia (de 5 a 200 letras; ej. boleta de balanza y su número).'; end if;
  if length(v_motivo) not between 10 and 500 then raise exception 'Escriba por qué se guardó después (de 10 a 500 letras).'; end if;
  insert into public.his_ext_respaldos (id, turno_id, movimiento_id, lote_id, silo_id, lote, silo, kg, hora_efectiva, cierre_turno, guardado_en, documento, motivo)
  values (p_id, t.id, x.movimiento_id, x.lote_id, x.silo_id, x.lote, x.silo, v_kg, v_hora, t.cerrado_en, x.guardado_en, v_doc, v_motivo);
  return jsonb_build_object('estado', 'ok');
end $$;

-- Anular no mueve kilos. Si un turno ya los declaró con este respaldo, no se aprueba hasta resolverlo; si ya se aprobó, no se anula.
create function public.his_ext_respaldo_anular(p_id uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare r public.his_ext_respaldos; v_motivo text := btrim(coalesce(p_motivo, '')); v_usa text;
begin
  if not public.revision__justifica() then raise exception 'El respaldo lo anula una persona de Producción o Gerencia.' using errcode = '42501'; end if;
  if length(v_motivo) not between 10 and 300 then raise exception 'Escriba por qué se anula (de 10 a 300 letras).'; end if;
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  select * into r from public.his_ext_respaldos where id = p_id for update;
  if r.id is null then raise exception 'Ese respaldo no existe.'; end if;
  if r.anulado_en is not null then return jsonb_build_object('estado', 'repetido'); end if;
  select string_agg(distinct coalesce(tp.nombre, 'turno') || ' del ' || to_char(t.fecha, 'DD/MM'), ', ') into v_usa
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id left join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.estado = 'aprobado' and e.tipo = 'consumo' and e.anulado_en is null and e.detalle @> jsonb_build_array(jsonb_build_object('respaldos', jsonb_build_array(r.id)));
  if v_usa is not null then raise exception 'Con este respaldo ya se aprobó %: primero hay que corregir ese turno.', v_usa; end if;
  update public.his_ext_respaldos set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = r.id;
  return jsonb_build_object('estado', 'ok');
end $$;

-- Lo que ven planta y quien revisa: qué ingresos necesitan respaldo y cuáles lo tienen.
create function public.turno_his_ext_respaldos(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v_ciego boolean := public.conteo__a_ciegas();
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.turnos_respaldo_rige(t.abierto_en) or not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then return jsonb_build_object('aplica', false); end if;
  return jsonb_build_object('aplica', true, 'cierre', t.cerrado_en, 'puede', t.estado = 'cerrado' and public.his_ext__puede_respaldar(t.id), 'autoriza', public.revision__justifica(),
    'tardios', (select coalesce(jsonb_agg(jsonb_build_object('movimiento_id', x.movimiento_id, 'lote', x.lote, 'silo', x.silo, 'kg', case when not v_ciego then x.kg end, 'guardado_en', x.guardado_en, 'por', x.por, 'producido', x.producido) order by x.guardado_en, x.lote), '[]') from public.his_ext__tardios(t.id) x),
    'respaldos', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'lote', r.lote, 'silo', r.silo, 'kg', case when not v_ciego then r.kg end, 'hora_efectiva', r.hora_efectiva, 'guardado_en', r.guardado_en, 'documento', r.documento, 'motivo', r.motivo,
                            'por', u.nombre, 'en', r.registrado_en, 'anulado_en', r.anulado_en, 'anulado_por', a.nombre, 'motivo_anulacion', r.motivo_anulacion) order by r.registrado_en), '[]')
                    from public.his_ext_respaldos r left join public.usuarios u on u.id = r.registrado_por left join public.usuarios a on a.id = r.anulado_por
                   where r.turno_id = t.id or (r.anulado_en is null and r.hora_efectiva <= t.cerrado_en and r.guardado_en > t.cerrado_en)));
end $$;

-- ───────── 2. Turnos entregados con firma ─────────

-- Firmado: lo cerró un jefe con su PIN, o tiene una entrega o una continuidad firmada, aunque se haya reemplazado. Un turno atrasado
-- nace cerrado: mientras se carga por primera vez todavía no se entregó.
create function public.turno__firmado(t public.turnos_planta) returns boolean
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from public.turno_relevos r where r.turno_id = t.id or r.continua_turno_id = t.id)
      or t.estado = 'aprobado'
      or (t.estado = 'cerrado' and not (t.registro_tardio and coalesce(t.correccion_hasta > now(), false)
            and not exists (select 1 from public.turnos_historial h where h.turno_id = t.id and h.accion not in ('corregir', 'horas', 'marcha'))
            and (select count(*) from public.turnos_historial h where h.turno_id = t.id and h.accion = 'corregir') <= 1))
$$;

-- La misma bitácora guarda el dato anterior de cada corrección.
alter table public.turnos_historial
  add column datos jsonb,
  drop constraint turnos_historial_accion_check,
  add constraint turnos_historial_accion_check
    check (accion in ('aprobado', 'aprobado_con_motivo', 'aprobado_excepcional', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha', 'cancelado', 'correccion'));

-- Un solo punto que vale para cualquier vía: la función de cancelar, otra función o una escritura directa.
create function public.turno_firmado_fijo() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'DELETE' then
    if public.turno__firmado(old) then raise exception 'El turno se entregó con firma: no se elimina. Si hay un dato errado, se corrige con su motivo.'; end if;
    return old;
  end if;
  if not public.turno__firmado(old) then return new; end if;
  if new.estado = 'cancelado' and old.estado <> 'cancelado' then raise exception 'El turno se entregó con firma: no se cancela. Si hay un dato errado, se corrige con su motivo.'; end if;
  if new.estado = 'abierto' and old.estado <> 'abierto' then raise exception 'El turno se entregó con firma: no vuelve a abrirse. Se corrige sin quitar la firma.'; end if;
  if old.estado <> 'abierto' and (new.id, new.linea_id, new.fecha, new.turno_id, new.jefe_apertura_id, new.jefe_cierre_id)
     is distinct from (old.id, old.linea_id, old.fecha, old.turno_id, old.jefe_apertura_id, old.jefe_cierre_id) or new.cerrado_en is null then
    raise exception 'El turno se entregó con firma: su línea, su fecha y sus firmas no se cambian.';
  end if;
  return new;
end $$;
create trigger turnos_planta_firmado_fijo before update or delete on public.turnos_planta for each row execute function public.turno_firmado_fijo();

-- La entrega firmada tampoco se borra ni se reescribe: solo se completa (recepción, continuidad, ratificación) o se reemplaza por otra.
create function public.turno_relevo_fijo() returns trigger
language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'DELETE' then raise exception 'La entrega firmada no se borra.'; end if;
  if exists (select 1 from jsonb_each(to_jsonb(old)) o where o.value <> 'null' and to_jsonb(new) -> o.key is distinct from o.value) then raise exception 'La entrega firmada no se cambia.'; end if;
  if new.anulado_en is not null and old.anulado_en is null and (old.recibido_en is not null or old.continua_en is not null) then raise exception 'El turno ya fue recibido: la entrega no se cambia.'; end if;
  return new;
end $$;
create trigger turno_relevos_fijo before update or delete on public.turno_relevos for each row execute function public.turno_relevo_fijo();

-- Por qué se está corrigiendo: lo que escribió quien corrige o el motivo con que se devolvió o reabrió el turno.
create function public.turno__motivo_correccion(t public.turnos_planta) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select left(coalesce(nullif(btrim(current_setting('planta.motivo_correccion', true)), ''),
                       case when t.correccion_hasta > now() then case when t.devuelto_en >= coalesce(t.reabierto_en, t.devuelto_en) then t.observacion_devolucion else t.motivo_reapertura end end), 300)
$$;
create function public.turnos_historial_completar() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v text;
begin
  if tg_op = 'INSERT' then
    if new.accion in ('horas', 'marcha', 'devuelto') then
      select * into t from public.turnos_planta where id = new.turno_id;
      if new.accion = 'devuelto' then v := case when length(t.observacion_devolucion) > 300 then t.observacion_devolucion end; else v := public.turno__motivo_correccion(t); end if;
      if v is not null then new.datos := coalesce(new.datos, '{}') || jsonb_build_object(case new.accion when 'devuelto' then 'completo' else 'por_que' end, v); end if;
    end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    select * into t from public.turnos_planta where id = old.turno_id;
    if t.id is not null and public.turno__firmado(t) then raise exception 'El historial de un turno entregado con firma no se borra.'; end if;
    return old;
  end if;
  -- Solo se vacía quien ya no existe (borrado de un usuario).
  if to_jsonb(new) - 'usuario_id' is distinct from to_jsonb(old) - 'usuario_id' or (new.usuario_id is not null and new.usuario_id is distinct from old.usuario_id) then raise exception 'El historial del turno no se cambia.'; end if;
  return new;
end $$;
create trigger turnos_historial_completar before insert or update or delete on public.turnos_historial for each row execute function public.turnos_historial_completar();

create function public.turno__valor_texto(p_columna text, p_valor jsonb) returns text
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case when p_valor is null or p_valor = 'null' then 'sin dato'
              when p_columna = 'silo_id' then (select codigo from public.silos where id = (p_valor #>> '{}')::uuid)
              when p_columna = 'motivo_id' then (select nombre from public.motivos_planta where id = (p_valor #>> '{}')::uuid)
              when p_columna = 'equipo_id' then (select nombre from public.equipos_planta where id = (p_valor #>> '{}')::uuid)
              when p_columna = 'aprobado_por' then (select nombre from public.usuarios where id = (p_valor #>> '{}')::uuid)
              when p_columna in ('arranque', 'parada', 'parada_inicio', 'parada_fin', 'abierto_en', 'cerrado_en', 'aprobado_en') then to_char((p_valor #>> '{}')::timestamptz at time zone 'America/La_Paz', 'DD/MM HH24:MI')
              when jsonb_typeof(p_valor) = 'number' then replace(trim_scale((p_valor #>> '{}')::numeric)::text, '.', ',') else p_valor #>> '{}' end
$$;
-- Anota en la bitácora el dato que se reemplaza en un turno firmado: qué decía, qué dice, quién lo anotó antes y por qué se cambia.
-- Argumentos: cómo se llama el dato y las columnas que se comparan. Lo que se completa por primera vez no es una corrección.
create function public.turno_corregido_bitacora() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare o jsonb := to_jsonb(old); n jsonb := case when tg_op = 'DELETE' then '{}' else to_jsonb(new) end; t public.turnos_planta; c text; a jsonb := '{}'; d jsonb := '{}'; v_txt text; v_de text;
begin
  foreach c in array tg_argv[1:] loop
    if coalesce(o -> c, 'null') <> 'null' and o -> c is distinct from n -> c then
      a := a || jsonb_build_object(c, o -> c); d := d || jsonb_build_object(c, n -> c);
      v_txt := concat_ws(', ', v_txt, format('%s %s → %s', replace(regexp_replace(c, '_id$', ''), '_', ' '), public.turno__valor_texto(c, o -> c), public.turno__valor_texto(c, n -> c)));
    end if;
  end loop;
  -- Lo que se ajusta en la misma operación que lo registró, o que cerró el turno, todavía no es una corrección.
  if v_txt is null or (o ->> 'registrado_en')::timestamptz = now() then return null; end if;
  select * into t from public.turnos_planta where id = (o ->> case tg_table_name when 'turnos_planta' then 'id' else 'turno_id' end)::uuid;
  if t.id is null or t.cerrado_en = now() or not public.turno__firmado(t) then return null; end if;
  v_de := coalesce((select nombre from public.equipos_planta where id = (o ->> 'equipo_id')::uuid), (select nombre from public.motivos_planta where id = (o ->> 'motivo_id')::uuid));
  insert into public.turnos_historial (turno_id, accion, motivo, datos)
  values (t.id, 'correccion', public.turno__motivo_correccion(t), jsonb_strip_nulls(jsonb_build_object('resumen', tg_argv[0] || coalesce(' de ' || v_de, '') || ': ' || v_txt, 'tabla', tg_table_name, 'fila', o ->> 'id',
            'registro_original', jsonb_build_object('por', o ->> 'registrado_por', 'en', o ->> 'registrado_en'))) || jsonb_build_object('antes', a, 'despues', d));
  return null;
end $$;
create trigger horas_efectivas_turno_bitacora after update or delete on public.horas_efectivas_turno for each row execute function public.turno_corregido_bitacora('Reloj', 'arranque', 'parada', 'motivo_sin_reloj');
create trigger lecturas_horometro_turno_bitacora after update or delete on public.lecturas_horometro_turno for each row execute function public.turno_corregido_bitacora('Horómetro', 'apertura', 'cierre');
create trigger lecturas_energia_turno_bitacora after update or delete on public.lecturas_energia_turno for each row execute function public.turno_corregido_bitacora('Medidor de energía', 'lectura');
create trigger mermas_borrador_turno_bitacora after update or delete on public.mermas_borrador_turno for each row execute function public.turno_corregido_bitacora('Borrador de mermas', 'cantidad');
create trigger turno_silos_destino_bitacora after update on public.turno_silos_destino for each row execute function public.turno_corregido_bitacora('Silo de destino', 'silo_id');
create trigger eventos_turno_bitacora after update on public.eventos_turno for each row when (not old.asiento_estimado) execute function public.turno_corregido_bitacora('Registro', 'kg', 'unidades', 'silo_id', 'equipo_id', 'motivo_id', 'parada_inicio', 'parada_fin', 'nota');
create trigger turnos_planta_bitacora after update on public.turnos_planta for each row when (old.estado <> 'abierto') execute function public.turno_corregido_bitacora('Turno', 'abierto_en', 'cerrado_en', 'novedades', 'hora_inicio', 'hora_fin', 'factor_capacidad', 'aprobado_en', 'aprobado_por', 'motivo_aprobacion');

-- Lo registrado en un turno firmado se anula con motivo; no se borra.
create function public.evento_firmado_no_se_borra() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta;
begin
  select * into t from public.turnos_planta where id = old.turno_id;
  if t.id is not null and public.turno__firmado(t) then raise exception 'El turno se entregó con firma: el registro no se borra, se anula con su motivo.'; end if;
  return old;
end $$;
create trigger eventos_turno_firmado before delete on public.eventos_turno for each row execute function public.evento_firmado_no_se_borra();

-- Personal y producto en proceso se guardan completos cada vez: se compara la lista anterior con la nueva.
create function public.turno__lista_datos(p_turno uuid, p_que text) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select case p_que
    when 'personal' then jsonb_build_object('cuadrilla', (select equipo_id from public.turnos_planta where id = p_turno),
      'personas', (select coalesce(jsonb_agg(to_jsonb(x) - array['turno_id', 'registrado_por', 'registrado_en'] order by x.trabajador_id), '[]') from public.turno_personal x where x.turno_id = p_turno))
    else (select coalesce(jsonb_agg(jsonb_build_object('etapa_id', x.etapa_id, 'momento', x.momento, 'kg', x.kg) order by x.momento, x.etapa_id), '[]') from public.en_proceso_turno x where x.turno_id = p_turno) end
$$;
create function public.turno__anotar_lista(p_turno uuid, p_que text, p_antes jsonb) returns void
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare t public.turnos_planta; v_despues jsonb := public.turno__lista_datos(p_turno, p_que); v_txt text;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if p_antes = v_despues or not public.turno__firmado(t) then return; end if;
  if p_que = 'personal' then
    if jsonb_array_length(p_antes -> 'personas') = 0 then return; end if;
    v_txt := format('Personal: personas %s → %s, horas-hombre %s → %s',
      (select count(*) filter (where (x ->> 'horas')::numeric > 0) from jsonb_array_elements(p_antes -> 'personas') x), (select count(*) filter (where (x ->> 'horas')::numeric > 0) from jsonb_array_elements(v_despues -> 'personas') x),
      (select replace(trim_scale(coalesce(sum((x ->> 'horas')::numeric), 0))::text, '.', ',') from jsonb_array_elements(p_antes -> 'personas') x), (select replace(trim_scale(coalesce(sum((x ->> 'horas')::numeric), 0))::text, '.', ',') from jsonb_array_elements(v_despues -> 'personas') x));
  else
    if jsonb_array_length(p_antes) = 0 then return; end if;
    v_txt := format('Producto en proceso: %s kg → %s kg', (select replace(trim_scale(coalesce(sum((x ->> 'kg')::numeric), 0))::text, '.', ',') from jsonb_array_elements(p_antes) x), (select replace(trim_scale(coalesce(sum((x ->> 'kg')::numeric), 0))::text, '.', ',') from jsonb_array_elements(v_despues) x));
  end if;
  insert into public.turnos_historial (turno_id, accion, motivo, datos) values (t.id, 'correccion', public.turno__motivo_correccion(t), jsonb_build_object('resumen', v_txt, 'tabla', case p_que when 'personal' then 'turno_personal' else 'en_proceso_turno' end, 'antes', p_antes, 'despues', v_despues));
end $$;
-- Cambiar el personal de un turno firmado que no está en corrección: solo con el motivo escrito.
create function public.corregir_personal_turno(p_turno uuid, p_equipo uuid, p_personal jsonb, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare v_motivo text := btrim(coalesce(p_motivo, '')); r jsonb;
begin
  if length(v_motivo) not between 10 and 300 then raise exception 'Escriba por qué se corrige el personal (de 10 a 300 letras).'; end if;
  perform set_config('planta.motivo_correccion', v_motivo, true);
  r := public.fijar_personal_turno(p_turno, p_equipo, p_personal);
  perform set_config('planta.motivo_correccion', '', true);
  return r;
end $$;

-- ───────── 3. Funciones vigentes: se cambia solo el fragmento ─────────

do $parche$
declare r text[]; v text; v_funcion text;
begin
  foreach r slice 1 in array array[
    -- Lo que se puede declarar y lo disponible: el lote ya no entra por su fecha, sino por los kilos que había al cierre.
    array['public.his_ext__saldo_turno(uuid)', $a$select coalesce(sum(lp.saldo_kg), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte from$a$,
      $a$select coalesce(sum(case when t.rige then public.his_ext__tope_turno(lp.id, p_turno) else lp.saldo_kg end), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte, public.turnos_respaldo_rige(abierto_en) as rige from$a$],
    array['public.his_ext__saldo_turno(uuid)', $a$and public.his_ext__a_tiempo(lp.creado_en, lp.fecha_produccion, t.corte)$a$, $a$and (t.rige or public.his_ext__a_tiempo(lp.creado_en, lp.fecha_produccion, t.corte))$a$],
    array['public.his_ext_disponible_turno(uuid)', $a$  select greatest(0, coalesce(($a$,
      $a$  select case when public.turnos_respaldo_rige((select abierto_en from public.turnos_planta where id = p_turno)) then public.his_ext__disponible_al_cierre(p_turno) else greatest(0, coalesce(($a$],
    array['public.his_ext_disponible_turno(uuid)', $a$and not e.asiento_estimado and e.anulado_en is null), 0))$a$, $a$and not e.asiento_estimado and e.anulado_en is null), 0)) end$a$],
    array['public.his_ext__lote_del_turno(uuid, uuid)', $a$  select coalesce((select not$a$,
      $a$  select case when public.lote__es_his_ext(p_lote) and public.turnos_respaldo_rige((select abierto_en from public.turnos_planta where id = p_turno)) then public.his_ext__tope_turno(p_lote, p_turno) > 0 else coalesce((select not$a$],
    array['public.his_ext__lote_del_turno(uuid, uuid)', $a$where t.id = p_turno and l.id = p_lote), true)$a$, $a$where t.id = p_turno and l.id = p_lote), true) end$a$],
    -- El consumo: una declaración a la vez, solo hasta lo que había de cada lote, y con su hora de ingreso guardada.
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
$a$, $a$    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;
    if v_clase = 'subproducto' then perform pg_advisory_xact_lock(hashtext('his_ext__declarar')); end if;
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$raise exception 'El lote % entró después de este turno: no pudo usarlo.', l.codigo; end if;
$a$, $a$raise exception 'El lote % entró después de este turno: no pudo usarlo.%', l.codigo, public.his_ext__falta_respaldo(t.id); end if;
      if l.saldo_kg >= v_kg and public.his_ext__tope_turno(l.id, t.id) < v_kg then
        raise exception 'Del lote % había % kg al cierre del turno: no alcanza para % kg.%', l.codigo, public.num_es(public.his_ext__tope_turno(l.id, t.id), 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);
      end if;
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos$a$, $a$      select coalesce(sum(case when v_clase = 'subproducto' then public.his_ext__tope_turno(q.id, t.id) else q.saldo_kg end), 0) into v_disponible
        from (select id, saldo_kg from public.lotes_producidos$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      v_sale := least(l.saldo_kg, v_falta);
$a$, $a$      v_sale := least(l.saldo_kg, v_falta);
      if v_clase = 'subproducto' then v_sale := least(v_sale, public.his_ext__tope_turno(l.id, t.id)); continue when v_sale <= 0; end if;
$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$'kg', v_sale, 'saldo', l.saldo_kg - v_sale);$a$, $a$'kg', v_sale, 'saldo', l.saldo_kg - v_sale) || case when v_clase = 'subproducto' then public.his_ext__traza(l.id, t.id) else '{}' end);$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id,$a$, $a$      v_detalle := v_detalle || (jsonb_build_object('lote_id', l.id,$a$],
    array['public.registrar_evento_turno_base(uuid, jsonb)', $a$    update public.eventos_turno set detalle = v_detalle where id = v_id;
$a$, $a$    if v_clase = 'subproducto' then perform public.his_ext__otro_declara(t.id, v_detalle); end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;
$a$],
    -- Si no alcanza, se dice qué falta.
    array['public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', $a$lo que declararon los otros turnos.', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0');$a$,
      $a$lo que declararon los otros turnos.%', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);$a$],
    array['public.his_ext__declarar(uuid, uuid, jsonb)', $a$lo que declararon los otros turnos.', public.num_es(v_hay, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0');$a$,
      $a$lo que declararon los otros turnos.%', public.num_es(v_hay, 'FM999G990.0'), public.num_es(v_kg, 'FM999G990.0'), public.his_ext__falta_respaldo(t.id);$a$],
    -- La revisión y la aprobación.
    array['public.alertas_rojas_turno_interna(uuid)', $a$  -- Paradas sin inicio o sin fin, y más horas que el tiempo posible$a$, $a$  -- HIS-EXT declarado que no consta en el silo antes del cierre.
  v := v || public.his_ext__alerta_respaldo(t.id);

  -- Paradas sin inicio o sin fin, y más horas que el tiempo posible$a$],
    array['public.turno__his_usado(uuid)', $a$ order by d.codigo), '[]')
    from m join$a$, $a$ || (public.his_ext__traza(d.lote_id, p_turno) - 'silo') order by d.codigo), '[]')
    from m join$a$],
    array['public.turno_his_ext_ver(uuid)', $a$    'registros', coalesce(($a$, $a$    'respaldo', public.turno_his_ext_respaldos(t.id),
    'registros', coalesce(($a$],
    -- Cancelar: la firma del cierre también cuenta.
    array['public.turno_cancelar_impide(public.turnos_planta)', $a$'El turno ya está aprobado: no se cancela.'; end if;
$a$, $a$'El turno ya está aprobado: no se cancela.'; end if;
  if t.estado = 'cerrado' and public.turno__firmado(t) then return 'El turno ya se entregó con la firma del jefe: no se cancela. Si hay un dato errado, se corrige con su motivo.'; end if;
$a$],
    -- Correcciones: el dato anterior del personal y del producto en proceso.
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  v_hh numeric := 0; v_personas int := 0;
$a$, $a$  v_hh numeric := 0; v_personas int := 0;
  v_antes jsonb := public.turno__lista_datos(p_turno, 'personal');
$a$],
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  if p_equipo is not null and not exists$a$, $a$  if t.estado = 'cerrado' and not coalesce(t.correccion_hasta > now(), false) and nullif(btrim(current_setting('planta.motivo_correccion', true)), '') is null then
    raise exception 'El turno ya se entregó con firma: escriba el motivo para corregir el personal.';
  end if;
  if p_equipo is not null and not exists$a$],
    array['public.fijar_personal_turno(uuid, uuid, jsonb)', $a$  update public.turnos_planta set equipo_id = p_equipo where id = t.id;
$a$, $a$  update public.turnos_planta set equipo_id = p_equipo where id = t.id;
  if t.estado <> 'abierto' then perform public.turno__anotar_lista(t.id, 'personal', v_antes); end if;
$a$],
    array['public.guardar_en_proceso(uuid, text, jsonb)', $a$  v_total numeric := 0;
$a$, $a$  v_total numeric := 0;
  v_antes jsonb := public.turno__lista_datos(p_turno, 'proceso');
$a$],
    array['public.guardar_en_proceso(uuid, text, jsonb)', $a$  return jsonb_build_object('estado', 'ok', 'total_kg', v_total);$a$, $a$  if t.estado <> 'abierto' then perform public.turno__anotar_lista(t.id, 'proceso', v_antes); end if;
  return jsonb_build_object('estado', 'ok', 'total_kg', v_total);$a$]
  ] loop
    -- En producción varias tienen fines de línea de Windows: se comparan y se guardan sin ellos. El texto es el mismo.
    if r[1] is distinct from v_funcion then
      if v is not null then execute v; end if;
      v_funcion := r[1]; v := replace(pg_get_functiondef(r[1]::regprocedure), chr(13), '');
    end if;
    if length(v) - length(replace(v, r[2], '')) <> length(r[2]) then raise exception '% no es la esperada: %', r[1], left(r[2], 80); end if;
    v := replace(v, r[2], r[3]);
  end loop;
  execute v;
end $parche$;

-- ───────── Permisos ─────────
revoke all on function public.turnos_respaldo_rige(timestamptz), public.his_ext_respaldo_fijo(), public.his_ext__lote_saldos(uuid, timestamptz, uuid), public.his_ext__tope_turno(uuid, uuid), public.his_ext__disponible_al_cierre(uuid),
  public.his_ext__tardios(uuid), public.his_ext__falta_respaldo(uuid), public.his_ext__traza(uuid, uuid), public.his_ext__otro_declara(uuid, jsonb), public.his_ext__alerta_respaldo(uuid), public.his_ext__puede_respaldar(uuid),
  public.his_ext_respaldo_registrar(uuid, uuid, jsonb), public.his_ext_respaldo_anular(uuid, text), public.turno_his_ext_respaldos(uuid),
  public.turno__firmado(public.turnos_planta), public.turno_firmado_fijo(), public.turno_relevo_fijo(), public.turno__motivo_correccion(public.turnos_planta), public.turnos_historial_completar(), public.turno__valor_texto(text, jsonb),
  public.turno_corregido_bitacora(), public.evento_firmado_no_se_borra(), public.turno__lista_datos(uuid, text), public.turno__anotar_lista(uuid, text, jsonb), public.corregir_personal_turno(uuid, uuid, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.his_ext_respaldo_registrar(uuid, uuid, jsonb), public.his_ext_respaldo_anular(uuid, text), public.turno_his_ext_respaldos(uuid), public.corregir_personal_turno(uuid, uuid, jsonb, text) to authenticated;
