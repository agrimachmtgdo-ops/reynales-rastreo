-- IA1 · Revisor del cierre de turno (plan aprobado por Ronald el 19-dic-2026, «Aprobado»).
--
-- Reglas que eligió Ronald el 19-dic:
--  · Horas: las horas anotadas de cada extrusora se comparan con la marcha que midió su ESP32 en el turno.
--    Desde 15 minutos de diferencia (revisor_horas_min) el jefe de turno escribe el motivo para poder cerrar.
--  · Paradas del sensor: aviso desde 5 minutos (parada_sensor_aviso_min); el motivo obligatorio sigue desde
--    10 minutos (parada_sensor_min, J2b). Las de 5 a 10 minutos solo se avisan y no frenan el cierre.
--  · Al cerrar, la IA redacta una nota de 3 a 5 líneas para quien aprueba (función del servidor «revisor-turno»).
--    La nota no cambia ningún dato. Avisa a gerencia y al administrador (alarma «turno_con_diferencias»), que se
--    cierra sola cuando el turno se aprueba.
--  · Todo nace APAGADO: interruptor «revisor_turno» en Controles de producción (lo enciende el administrador).
-- Producción y silos de harina no se comparan aquí: en la línea estimada salen de las mismas horas (pregunta abierta).
--
-- Contenido:
--  1. Interruptor revisor_turno (apagado).
--  2. Tabla revision_turno: motivos del jefe, diferencias al cerrar y la nota de la IA.
--  3. revisor_items_turno(turno): los controles del revisor (lista «Antes de cerrar»).
--  4. guardar_motivo_revisor(turno, clave, texto): el jefe escribe el motivo de una diferencia.
--  5. controles_cierre_turno: igual que J3 (20280406000100) + los controles del revisor.
--  6. Al cerrar el turno: se guardan las diferencias y queda pendiente la nota (disparador).
--  7. Funciones de la nota para el servidor (solo service_role) y tarea programada cada 5 minutos.
--  8. Alarma turno_con_diferencias (turnos_alarmas_fuentes: igual que J2c + la nueva).
-- Reversión: supabase/revertir/20280408000100_revisor_turno_ia1.sql

-- 1. Interruptor ------------------------------------------------------------------------------------------------
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos) values
  ('revisor_turno', 'Revisor del cierre de turno',
   'Al cerrar, compara las horas anotadas de cada extrusora con la marcha del ESP32 (desde 15 min de diferencia el jefe escribe el motivo para poder cerrar) y avisa las paradas del sensor de 5 a 10 min. Al cerrar, la IA redacta una nota para quien aprueba.',
   3, 'IA1')
on conflict (clave) do nothing;

-- 2. Tabla ------------------------------------------------------------------------------------------------------
create table if not exists public.revision_turno (
  turno_id        uuid primary key references public.turnos_planta (id) on delete cascade,
  motivos         jsonb not null default '{}'::jsonb check (jsonb_typeof(motivos) = 'object'),
  diferencias     jsonb,
  estado          text not null default 'abierta'
                  check (estado in ('abierta', 'pendiente', 'sin_diferencias', 'hecha', 'error')),
  nota            text check (nota is null or length(btrim(nota)) between 10 and 1200),
  modelo          text,
  tokens_entrada  integer,
  tokens_salida   integer,
  costo_usd       numeric,
  intentos        integer not null default 0,
  error           text,
  cerrado_en      timestamptz,
  redactada_en    timestamptz,
  actualizado_en  timestamptz not null default now()
);
comment on table public.revision_turno is
  'IA1: revisor del cierre de turno. motivos = {clave: {texto, en, por}} que escribe el jefe; diferencias = controles del '
  'revisor al cerrar; nota = lo que redactó la IA para quien aprueba (no cambia datos). Solo por funciones.';
create index if not exists revision_turno_pendientes on public.revision_turno (cerrado_en) where estado = 'pendiente';
alter table public.revision_turno enable row level security;
drop policy if exists revision_turno_leer on public.revision_turno;
create policy revision_turno_leer on public.revision_turno for select to authenticated using (public.lee_planta());
revoke all on public.revision_turno from anon;
revoke insert, update, delete, truncate on public.revision_turno from authenticated;

-- 3. Controles del revisor --------------------------------------------------------------------------------------
-- items: [{clave, ok, bloquea, texto, detalle, revisor}] con el mismo formato que la lista «Antes de cerrar».
-- Fuera de margen: bloquea = true y ok = true solo si el jefe ya escribió el motivo.
create or replace function public.revisor_items_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_ventana numeric;
  v_items jsonb := '[]'::jsonb;
  v_mot jsonb;
  v_margen int := public.config_entero('revisor_horas_min', 15);
  v_aviso int := public.config_entero('parada_sensor_aviso_min', 5);
  v_exige int := public.config_entero('parada_sensor_min', 10);
  q record;
  v_marcha numeric;
  v_datos numeric;
  v_dif numeric;
  v_clave text;
  v_cortas jsonb;
  v_hecho boolean;
begin
  if not public.control_activo('revisor_turno') then return '[]'::jsonb; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return '[]'::jsonb; end if;
  v_mot := coalesce((select r.motivos from public.revision_turno r where r.turno_id = t.id), '{}'::jsonb);
  -- La misma duración que usan las horas del turno: desde la apertura (o la marcha anotada) hasta el cierre.
  d := public.duracion_turno_interna(t.id);
  v_desde := (d ->> 'desde')::timestamptz;
  v_hasta := least(coalesce((d ->> 'hasta')::timestamptz, now()), now());
  v_ventana := greatest(floor(extract(epoch from v_hasta - v_desde) / 60), 0);

  -- a) Horas anotadas frente a la marcha del ESP32 (solo equipos con ESP32 y con horas anotadas).
  for q in
    select e.id, e.nombre, h.horas
      from public.equipos_planta e
      join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = e.id
     where e.linea_id = t.linea_id and e.activo
       and exists (select 1 from public.iot_devices dv where dv.equipo_id = e.id)
     order by e.nombre
  loop
    select count(*) filter (where m.muestras_marcha * 2 > m.muestras), count(*)
      into v_marcha, v_datos
      from public.iot_telemetry_minute m
     where m.equipo_id = q.id and m.minuto >= v_desde and m.minuto < v_hasta;
    v_clave := 'revisor_horas_' || q.id;
    if v_ventana = 0 or v_datos < v_ventana * 0.8 then
      v_items := v_items || jsonb_build_object(
        'clave', v_clave, 'ok', true, 'bloquea', false,
        'texto', 'Horas de ' || q.nombre || ': el ESP32 no tiene datos suficientes',
        'detalle', 'Envió ' || v_datos::int || ' de ' || v_ventana::int || ' minutos del turno; no se compara.',
        'revisor', jsonb_build_object('tipo', 'horas', 'equipo', q.nombre, 'anotadas_h', q.horas, 'sin_datos', true));
      continue;
    end if;
    v_dif := round(q.horas * 60 - v_marcha);
    v_hecho := v_mot ? v_clave;
    v_items := v_items || jsonb_build_object(
      'clave', v_clave,
      'ok', abs(v_dif) < v_margen or v_hecho,
      'bloquea', abs(v_dif) >= v_margen,
      'texto', case when abs(v_dif) < v_margen then 'Horas de ' || q.nombre || ' coinciden con el ESP32'
                    else 'Horas de ' || q.nombre || ': ' || abs(v_dif)::int || ' min ' ||
                         case when v_dif > 0 then 'más' else 'menos' end || ' que el ESP32' end,
      'detalle', 'Anotadas ' || replace(to_char(q.horas, 'FM990D00'), '.', ',') || ' h · ESP32 '
                 || replace(to_char(v_marcha / 60.0, 'FM990D00'), '.', ',') || ' h'
                 || case when abs(v_dif) < v_margen then ''
                         when v_hecho then ' · motivo: ' || (v_mot -> v_clave ->> 'texto')
                         else ' · escriba el motivo para poder cerrar' end,
      'revisor', jsonb_build_object('tipo', 'horas', 'equipo', q.nombre, 'anotadas_h', q.horas,
                                    'esp32_h', round(v_marcha / 60.0, 2), 'diferencia_min', v_dif,
                                    'margen_min', v_margen, 'motivo', v_mot -> v_clave ->> 'texto'));
  end loop;

  -- b) Paradas cortas del sensor (de 5 a 10 min) sin parada registrada: solo aviso.
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo', q2.nombre,
           'desde', to_char(greatest(p.inicio, v_desde) at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', to_char(least(p.fin, v_hasta) at time zone 'America/La_Paz', 'HH24:MI'),
           'minutos', floor(extract(epoch from least(p.fin, v_hasta) - greatest(p.inicio, v_desde)) / 60)::int)
           order by p.inicio), '[]'::jsonb)
    into v_cortas
    from public.iot_paradas p
    join public.equipos_planta q2 on q2.id = p.equipo_id and q2.linea_id = t.linea_id
   where p.fin is not null and p.inicio < v_hasta and p.fin > v_desde
     and least(p.fin, v_hasta) - greatest(p.inicio, v_desde) >= make_interval(mins => v_aviso)
     and least(p.fin, v_hasta) - greatest(p.inicio, v_desde) < make_interval(mins => v_exige)
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                        and e.parada_inicio < p.fin and coalesce(e.parada_fin, now()) > p.inicio);
  if jsonb_array_length(v_cortas) > 0 then
    v_items := v_items || jsonb_build_object(
      'clave', 'revisor_paradas_cortas', 'ok', false, 'bloquea', false,
      'texto', case when jsonb_array_length(v_cortas) = 1 then '1 parada corta del sensor sin registrar'
                    else jsonb_array_length(v_cortas) || ' paradas cortas del sensor sin registrar' end,
      'detalle', (select string_agg(x ->> 'equipo' || ' ' || (x ->> 'desde') || ' a ' || (x ->> 'hasta')
                                    || ' (' || (x ->> 'minutos') || ' min)', ' · ')
                    from jsonb_array_elements(v_cortas) x)
                 || ' · de ' || v_aviso || ' a ' || v_exige || ' min solo se avisa; regístrela si fue una parada real',
      'revisor', jsonb_build_object('tipo', 'paradas_cortas', 'paradas', v_cortas));
  end if;

  return v_items;
end $$;

-- 4. Motivo de una diferencia -----------------------------------------------------------------------------------
create or replace function public.guardar_motivo_revisor(p_turno uuid, p_clave text, p_texto text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_texto text := btrim(coalesce(p_texto, ''));
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan motivos del turno.' using errcode = '42501';
  end if;
  if not public.control_activo('revisor_turno') then
    raise exception 'El revisor del cierre de turno está apagado.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado <> 'abierto' then raise exception 'Solo se anota el motivo en un turno abierto.'; end if;
  if p_clave is null or p_clave !~ '^revisor_horas_[0-9a-f-]{36}$' then
    raise exception 'La diferencia no existe.';
  end if;
  if not exists (select 1 from jsonb_array_elements(public.revisor_items_turno(t.id)) x
                  where x ->> 'clave' = p_clave and (x ->> 'bloquea')::boolean) then
    raise exception 'Esa diferencia ya no está fuera de margen: no hace falta motivo.';
  end if;
  if length(v_texto) < 5 or length(v_texto) > 300 then
    raise exception 'Escriba el motivo (de 5 a 300 letras).';
  end if;
  insert into public.revision_turno (turno_id, motivos)
  values (t.id, jsonb_build_object(p_clave, jsonb_build_object('texto', v_texto, 'en', now(), 'por', auth.uid())))
  on conflict (turno_id) do update
     set motivos = public.revision_turno.motivos || excluded.motivos, actualizado_en = now();
  return jsonb_build_object('estado', 'ok', 'clave', p_clave);
end $$;

-- 5. controles_cierre_turno -------------------------------------------------------------------------------------
-- controles_cierre_turno: igual que J3 (20280406000100) + los controles del revisor IA1 (apagados por defecto).
create or replace function public.controles_cierre_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz; v_fin timestamptz; v_hasta timestamptz;
  v_tramos jsonb; v_items jsonb := '[]'::jsonb;
  v_con_equipos boolean; v_personas int; v_hh numeric;
  v_sin_motivo jsonb;
  v_min_parada int := public.config_entero('parada_sensor_min', 10);
  v_tardio_min int := public.config_entero('cierre_tardio_min', 30);
begin
  if not public.lee_planta() then
    raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  select w.inicio, w.fin into v_ini, v_fin from public.ventana_turno(t.id) w;
  v_hasta := least(coalesce(t.cerrado_en, now()), v_fin);

  -- Tramos de 2 h desde la hora de inicio (el último puede ser más corto).
  select coalesce(jsonb_agg(jsonb_build_object(
           'desde', to_char(g at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', to_char(least(g + interval '2 hours', v_fin) at time zone 'America/La_Paz', 'HH24:MI'),
           'pasado', g + interval '2 hours' <= now() or g + interval '2 hours' >= v_fin and v_fin <= now(),
           'en_curso', g <= now() and now() < least(g + interval '2 hours', v_fin),
           'bolsas', coalesce((select sum(e.unidades) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
                                  and coalesce(e.ocurrido_en, e.registrado_en) >= g
                                  and coalesce(e.ocurrido_en, e.registrado_en) < g + interval '2 hours'), 0),
           'kg', coalesce((select sum(e.kg) from public.eventos_turno e
                            where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
                              and coalesce(e.ocurrido_en, e.registrado_en) >= g
                              and coalesce(e.ocurrido_en, e.registrado_en) < g + interval '2 hours'), 0),
           'parada_min', coalesce((select sum(extract(epoch from least(coalesce(e.parada_fin, now()), g + interval '2 hours')
                                                         - greatest(e.parada_inicio, g)) / 60)::int
                                     from public.eventos_turno e
                                    where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                                      and e.parada_inicio < g + interval '2 hours' and coalesce(e.parada_fin, now()) > g), 0)
         ) order by g), '[]'::jsonb)
    into v_tramos
    from generate_series(v_ini, v_fin - interval '1 minute', interval '2 hours') g;

  -- 1. Equipo y horas (solo si la línea tiene equipos de turno).
  v_con_equipos := exists (select 1 from public.equipos_turno where linea_id = t.linea_id and activo);
  select count(*) filter (where horas > 0), coalesce(sum(horas), 0) into v_personas, v_hh
    from public.turno_personal where turno_id = t.id;
  v_items := v_items || jsonb_build_object(
    'clave', 'equipo', 'ok', v_personas > 0 or not v_con_equipos, 'bloquea', v_con_equipos,
    'texto', case when v_personas > 0 then 'Equipo y horas anotados' else 'Falta anotar el equipo y las horas' end,
    'detalle', case when v_personas > 0 then v_personas || case when v_personas = 1 then ' persona · ' else ' personas · ' end
                                         || replace(trim(to_char(v_hh, 'FM990D0')), '.', ',') || ' HH'
                    when v_con_equipos then 'Anótelo en «Equipo y horas» para poder cerrar'
                    else 'La línea no tiene equipos de turno' end);

  -- 2. Paradas del sensor (ESP32) sin una parada registrada que las cubra.
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo', q.nombre,
           'desde', to_char(greatest(p.inicio, v_ini) at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', case when p.fin is null then 'ahora' else to_char(least(p.fin, v_hasta) at time zone 'America/La_Paz', 'HH24:MI') end)
           order by p.inicio), '[]'::jsonb)
    into v_sin_motivo
    from public.iot_paradas p
    join public.equipos_planta q on q.id = p.equipo_id and q.linea_id = t.linea_id
   where p.inicio < v_hasta and coalesce(p.fin, now()) > v_ini
     and coalesce(p.fin, now()) - greatest(p.inicio, v_ini) >= make_interval(mins => v_min_parada)
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                        and e.parada_inicio < coalesce(p.fin, now()) and coalesce(e.parada_fin, now()) > p.inicio);
  v_items := v_items || jsonb_build_object(
    'clave', 'paradas_sensor', 'ok', jsonb_array_length(v_sin_motivo) = 0, 'bloquea', true,
    'texto', case when jsonb_array_length(v_sin_motivo) = 0 then 'Paradas con motivo'
                  when jsonb_array_length(v_sin_motivo) = 1 then '1 parada del sensor sin motivo'
                  else jsonb_array_length(v_sin_motivo) || ' paradas del sensor sin motivo' end,
    'detalle', case when jsonb_array_length(v_sin_motivo) = 0 then 'Sin paradas del sensor pendientes'
                    else (select string_agg(x ->> 'equipo' || ' ' || (x ->> 'desde') || ' a ' || (x ->> 'hasta'), ' · ')
                            from jsonb_array_elements(v_sin_motivo) x) || ' · registre la parada con su motivo para poder cerrar' end,
    'paradas', v_sin_motivo);

  -- 3. J3: borrador de mermas (líneas con cierre del día, desde la fecha de J3).
  if public.linea_cierre_dia(t.linea_id, t.fecha)
     and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01') then
    v_items := v_items || jsonb_build_object(
      'clave', 'borrador_mermas', 'ok', t.borrador_mermas_en is not null, 'bloquea', true,
      'texto', case when t.borrador_mermas_en is not null then 'Borrador de mermas anotado' else 'Falta el borrador de mermas' end,
      'detalle', case when t.borrador_mermas_en is not null then
                   (select count(*) || ' motivos · ' || count(*) filter (where cantidad = 0) || ' en 0'
                      from public.mermas_borrador_turno where turno_id = t.id)
                 else 'Anote cuánto se llenó de cada merma (big bag en cuartos o bolsas) para poder cerrar' end);
  end if;

  -- 4. IA1: controles del revisor del cierre de turno (vacío con el interruptor apagado).
  v_items := v_items || public.revisor_items_turno(t.id);

  return jsonb_build_object(
    'inicio', v_ini, 'fin', v_fin,
    'tope_sin_tardio', v_fin + make_interval(mins => v_tardio_min),
    'tardio', coalesce(t.cerrado_en, now()) > v_fin + make_interval(mins => v_tardio_min),
    'registra_envasado', coalesce(l.registro_produccion, 'pesado') <> 'estimado',
    'tramos', v_tramos,
    'items', v_items,
    'bloqueos', (select coalesce(jsonb_agg(x ->> 'texto'), '[]'::jsonb) from jsonb_array_elements(v_items) x
                  where (x ->> 'bloquea')::boolean and not (x ->> 'ok')::boolean)
  );
end $function$;

-- 6. Al cerrar el turno -----------------------------------------------------------------------------------------
-- Guarda los controles del revisor con los motivos del jefe. Si hay algo fuera de margen o un aviso, queda
-- «pendiente» para que la IA redacte la nota; si no, «sin_diferencias» (no se consulta a la IA).
create or replace function public.revision_turno_al_cerrar()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v jsonb;
  v_hay boolean;
begin
  if not public.control_activo('revisor_turno') then return new; end if;
  v := public.revisor_items_turno(new.id);
  v_hay := exists (select 1 from jsonb_array_elements(v) x
                    where (x ->> 'bloquea')::boolean or not (x ->> 'ok')::boolean);
  insert into public.revision_turno (turno_id, diferencias, estado, cerrado_en)
  values (new.id, v, case when v_hay then 'pendiente' else 'sin_diferencias' end, now())
  on conflict (turno_id) do update
     set diferencias = excluded.diferencias, estado = excluded.estado, cerrado_en = excluded.cerrado_en,
         nota = null, modelo = null, tokens_entrada = null, tokens_salida = null, costo_usd = null,
         intentos = 0, error = null, redactada_en = null, actualizado_en = now();
  return new;
end $$;

drop trigger if exists revision_turno_al_cerrar on public.turnos_planta;
create trigger revision_turno_al_cerrar
  after update of estado on public.turnos_planta
  for each row when (old.estado = 'abierto' and new.estado = 'cerrado')
  execute function public.revision_turno_al_cerrar();

-- 7. Nota de la IA (función del servidor «revisor-turno», con la clave de servicio) ------------------------------
create or replace function public.revision_turno_hay_pendientes()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.revision_turno where estado = 'pendiente' and intentos < 3)
$$;

-- Toma hasta p_limite notas pendientes (cuenta un intento) y devuelve lo que la IA necesita: línea, turno,
-- diferencias con los motivos del jefe, novedades y lo que pasó en los últimos 5 turnos revisados de la línea.
create or replace function public.revision_turno_tomar(p_limite integer default 5)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_ids uuid[];
begin
  select array_agg(turno_id) into v_ids from (
    select r.turno_id from public.revision_turno r
     where r.estado = 'pendiente' and r.intentos < 3
     order by r.cerrado_en
     limit greatest(1, least(coalesce(p_limite, 5), 20))
     for update skip locked) s;
  if v_ids is null then return '[]'::jsonb; end if;
  update public.revision_turno set intentos = intentos + 1, actualizado_en = now() where turno_id = any (v_ids);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'turno_id', t.id,
             'linea', l.nombre,
             'fecha', to_char(t.fecha, 'DD/MM/YYYY'),
             'turno', coalesce(p.nombre, 'Turno'),
             'jefe', j.nombre,
             'cierre_tardio', coalesce(t.cierre_tardio, false),
             'novedades', t.novedades,
             'controles', (select coalesce(jsonb_agg(jsonb_build_object('texto', x ->> 'texto', 'detalle', x ->> 'detalle',
                                                                       'fuera_de_margen', (x ->> 'bloquea')::boolean,
                                                                       'aviso', not (x ->> 'ok')::boolean)), '[]'::jsonb)
                             from jsonb_array_elements(r.diferencias) x),
             'anteriores', (select coalesce(jsonb_agg(jsonb_build_object(
                                     'fecha', to_char(t2.fecha, 'DD/MM'), 'turno', coalesce(p2.nombre, 'Turno'),
                                     'jefe', j2.nombre,
                                     'controles', (select coalesce(jsonb_agg(x2 ->> 'texto'), '[]'::jsonb)
                                                     from jsonb_array_elements(r2.diferencias) x2
                                                    where (x2 ->> 'bloquea')::boolean or not (x2 ->> 'ok')::boolean))
                                     order by r2.cerrado_en desc), '[]'::jsonb)
                              from (select * from public.revision_turno r3
                                     where r3.turno_id <> t.id and r3.cerrado_en < r.cerrado_en
                                       and r3.estado in ('pendiente', 'sin_diferencias', 'hecha', 'error')
                                       and exists (select 1 from public.turnos_planta t3 where t3.id = r3.turno_id and t3.linea_id = t.linea_id)
                                     order by r3.cerrado_en desc limit 5) r2
                              join public.turnos_planta t2 on t2.id = r2.turno_id
                              left join public.turnos_plantilla p2 on p2.id = t2.turno_id
                              left join public.jefes_turno j2 on j2.id = t2.jefe_cierre_id)
           ) order by r.cerrado_en)
      from public.revision_turno r
      join public.turnos_planta t on t.id = r.turno_id
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla p on p.id = t.turno_id
      left join public.jefes_turno j on j.id = t.jefe_cierre_id
     where r.turno_id = any (v_ids)), '[]'::jsonb);
end $$;

create or replace function public.revision_turno_guardar(p_turno uuid, p_nota text, p_modelo text,
                                                         p_tokens_entrada integer, p_tokens_salida integer, p_costo numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if length(btrim(coalesce(p_nota, ''))) < 10 then raise exception 'La nota de la IA llegó vacía.'; end if;
  update public.revision_turno
     set nota = left(btrim(p_nota), 1200), modelo = left(p_modelo, 80), tokens_entrada = p_tokens_entrada,
         tokens_salida = p_tokens_salida, costo_usd = p_costo, estado = 'hecha', error = null,
         redactada_en = now(), actualizado_en = now()
   where turno_id = p_turno and estado = 'pendiente';
end $$;

create or replace function public.revision_turno_error(p_turno uuid, p_error text)
returns void language sql security definer set search_path = public as $$
  update public.revision_turno
     set error = left(coalesce(p_error, 'Error sin detalle'), 500),
         estado = case when intentos >= 3 then 'error' else estado end,
         actualizado_en = now()
   where turno_id = p_turno and estado = 'pendiente'
$$;

-- Tarea programada: cada 5 minutos, solo si hay notas pendientes. Nace DETENIDA, como el revisor: al encenderlo
-- se enciende también la tarea (update tareas_programadas set encendida = true …; select programar_tareas();).
insert into public.tareas_programadas (nombre, modulo, horario, comando, encendida, descripcion) values
('revisor-turno-5-min', 'planta', '*/5 * * * *', $job$
        select net.http_post(
          url := public.url_proyecto() || '/functions/v1/revisor-turno',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        )
        where public.revision_turno_hay_pendientes();
      $job$, false, 'IA1: redacta la nota del revisor de los turnos cerrados con diferencias (cada 5 min, solo si hay pendientes).')
on conflict (nombre) do update
   set modulo = excluded.modulo, horario = excluded.horario, comando = excluded.comando,
       descripcion = excluded.descripcion, actualizado_en = now()
 where (tareas_programadas.modulo, tareas_programadas.horario, tareas_programadas.comando, tareas_programadas.descripcion)
       is distinct from (excluded.modulo, excluded.horario, excluded.comando, excluded.descripcion);

-- 8. Alarma: turno cerrado con diferencias, con la nota de la IA, hasta que se aprueba ---------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('turno_con_diferencias', 'Turno con diferencias', 'decidir', 'produccion', '{gerencia,administrador}', 'origen', null, true, 43)
on conflict (tipo) do nothing;

-- turnos_alarmas_fuentes: igual que J2c (20280405000100) + «turno_con_diferencias».
create or replace function public.turnos_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path = public, pg_temp as $$
  select 'envasado_sin_registro', t.id::text || ':' || floor(extract(epoch from x.ultimo))::bigint::text,
         'Sin registrar envasado · ' || l.nombre,
         coalesce(p.nombre, 'Turno') || ' · último registro ' || to_char(x.ultimo at time zone 'America/La_Paz', 'HH24:MI')
           || coalesce(' · jefe ' || j.nombre, '') || '. ¿La línea está parada? Registre la parada o el envasado.',
         null::text, '/planta/' || t.id, x.ultimo + make_interval(mins => public.config_entero('envasado_sin_registro_min', 150)),
         jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
    left join public.jefes_turno j on j.id = t.jefe_apertura_id
   cross join lateral (
     select greatest(coalesce(t.marcha_desde, t.abierto_en),
                     coalesce((select max(coalesce(e.ocurrido_en, e.registrado_en)) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null), t.abierto_en),
                     coalesce((select max(e.parada_fin) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null), t.abierto_en)) as ultimo
   ) x
   where t.estado = 'abierto' and coalesce(l.registro_produccion, 'pesado') <> 'estimado'
     and t.abierto_en > now() - interval '24 hours'
     and x.ultimo < now() - make_interval(mins => public.config_entero('envasado_sin_registro_min', 150))
     and not exists (select 1 from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'parada'
                        and e.anulado_en is null and e.parada_fin is null)
     and not exists (select 1 from public.iot_paradas ip join public.equipos_planta q on q.id = ip.equipo_id
                      where q.linea_id = t.linea_id and ip.fin is null)
  union all
  -- J2c: cerrado y sin aprobar 24 h después del cierre (fuera de corrección; las líneas con cierre del día se aprueban ahí).
  select 'turno_sin_aprobar', t.id::text,
         'Turno sin aprobar · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Cerró ' || to_char(t.cerrado_en at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || case when public.turno_por_supervisor(t.id) then ' · lo registró el supervisor: lo aprueba gerencia' else '' end
           || case when t.cierre_tardio then ' · cierre tardío' else '' end,
         null::text, '/produccion/turnos/' || t.id, t.cerrado_en + interval '24 hours', jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.cerrado_en < now() - interval '24 hours' and t.cerrado_en > now() - interval '15 days'
     and not coalesce(t.correccion_hasta > now(), false)
     and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j2c_desde'), date '2999-01-01')
     and not public.linea_cierre_dia(t.linea_id, t.fecha)
  union all
  -- J2c: devuelto al jefe y venció el plazo sin «Terminar corrección».
  select 'turno_devuelto_vencido', t.id::text || ':' || floor(extract(epoch from t.devuelto_en))::bigint::text,
         'Turno devuelto sin corregir · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Devuelto ' || to_char(t.devuelto_en at time zone 'America/La_Paz', 'DD/MM HH24:MI') || ': «' || t.observacion_devolucion || '»',
         null::text, '/produccion/turnos/' || t.id, t.correccion_hasta, jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.devuelto_en is not null and t.correccion_hasta <= now()
     and t.devuelto_en > now() - interval '15 days'
     and not exists (select 1 from public.turnos_historial h where h.turno_id = t.id and h.accion = 'terminar_correccion'
                       and h.creado_en >= t.devuelto_en)
  union all
  -- IA1: turno cerrado con diferencias y la nota del revisor, mientras no se apruebe.
  select 'turno_con_diferencias', t.id::text,
         'Turno con diferencias · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         left(r.nota, 280),
         null::text, '/produccion/turnos/' || t.id, r.redactada_en, jsonb_build_object('linea_id', t.linea_id)
    from public.revision_turno r
    join public.turnos_planta t on t.id = r.turno_id
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where r.estado = 'hecha' and t.estado = 'cerrado' and r.redactada_en > now() - interval '15 days'
$$;


-- Permisos -------------------------------------------------------------------------------------------------------
revoke all on function public.revisor_items_turno(uuid), public.revision_turno_al_cerrar(),
  public.revision_turno_hay_pendientes(), public.revision_turno_tomar(integer),
  public.revision_turno_guardar(uuid, text, text, integer, integer, numeric), public.revision_turno_error(uuid, text),
  public.turnos_alarmas_fuentes(boolean)
  from public, anon, authenticated;
revoke execute on function public.guardar_motivo_revisor(uuid, text, text) from public, anon;
grant execute on function public.guardar_motivo_revisor(uuid, text, text) to authenticated;
revoke execute on function public.controles_cierre_turno(uuid) from public, anon;
grant execute on function public.controles_cierre_turno(uuid) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.revision_turno_hay_pendientes(), public.revision_turno_tomar(integer),
      public.revision_turno_guardar(uuid, text, text, integer, integer, numeric), public.revision_turno_error(uuid, text)
      to service_role;
  end if;
end
$roles$;
