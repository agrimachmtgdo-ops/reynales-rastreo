-- Producción · Registro del turno en planta (observaciones de Ronald del 13/12/2026, encargo A).
--
--  1. Una sola duración del turno: duracion_turno_interna / duracion_turno. Cuenta desde la APERTURA real
--     (o desde la hora en que corrió la línea, si se anotó; un turno registrado tarde, desde el inicio de su
--     plantilla) hasta el cierre (abierto: hasta ahora). Antes se contaba desde el inicio de la plantilla y,
--     cerrado el turno, hasta el fin de la plantilla (obs. 19, 22, 24, 26, 31, 40).
--  2. horas_equipos_turno usa esa duración: horario, marcha, estimado a silo y energía salen de la misma cuenta.
--  3. Horómetro imposible (obs. 27): al cerrar, ninguna extrusora puede marcar más horas que el tiempo desde la
--     apertura + 30 min. Control «horometro_dentro_turno» ENCENDIDO (es un dato imposible; si la línea corrió antes de abrir,
--     se anota la hora de marcha). Los turnos anteriores a esta migración conservan la cuenta por plantilla (duracion_unica).
--  4. fijar_marcha_turno: vacío = desde la apertura (antes: desde el inicio de la plantilla).
--  5. Paradas (obs. 14): una parada que empieza antes de la apertura se recorta a la apertura; una que terminó
--     antes de abrir no corresponde al turno y se rechaza. Control «paradas_desde_apertura» APAGADO (revisión de
--     especialistas: en Yacuiba los turnos se abren a menudo horas después de arrancar la línea).
--  6. Merma (obs. 10, 12): motivos por línea (motivos_planta.lineas; vacío = todas), etapa tomada del motivo si
--     no se indica; etapa obligatoria con el control «merma_etapa_obligatoria» (APAGADO; la pantalla ya la pide).
--  7. Humedad (obs. 1, 6, 38): rango esperado por etapa (etapas_planta.humedad_min / humedad_max) y etapas que
--     cuentan para el producto en proceso (etapas_planta.en_proceso). Datos de la línea de harina: Molienda es la
--     entrada a la extrusora (grano molido) y Extrusado la salida (harina); antes Extrusado era entrada y salida.
--
-- Sin reversión automática de los datos de catálogo (puntos 6 y 7): son configuración y se cambian en Catálogos.

-- 1. Duración del turno ---------------------------------------------------------------------------
-- Los turnos ya registrados conservan la cuenta anterior (plantilla), para que sus cifras de energía, OEE,
-- costo y estimado no cambien con esta migración ni se aparten de lo asentado en stock. Solo los turnos
-- abiertos desde aquí usan la duración única.
alter table public.turnos_planta add column if not exists duracion_unica boolean not null default false;
alter table public.turnos_planta alter column duracion_unica set default true;
comment on column public.turnos_planta.duracion_unica is
  'true: la duración cuenta desde la apertura real (migración 20280216000100). false: turno anterior, cuenta con el horario de la plantilla.';

CREATE OR REPLACE FUNCTION public.duracion_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_ini_h timestamptz;
  v_fin_h timestamptz;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_origen text;
  v_tardio boolean;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  v_ini_h := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
             at time zone 'America/La_Paz';
  v_fin_h := coalesce(public.fin_turno_planta(t), v_ini_h + interval '12 hours');
  v_tardio := coalesce(t.registro_tardio, false);
  if not coalesce(t.duracion_unica, false) then
    -- Turno anterior a la duración única: la misma cuenta que usaba horas_equipos_turno.
    v_desde := v_ini_h; v_origen := 'plantilla';
    if t.marcha_desde is not null then v_desde := least(greatest(v_ini_h, t.marcha_desde), v_fin_h); v_origen := 'marcha'; end if;
    v_hasta := case when t.estado = 'abierto' and now() < v_fin_h then greatest(now(), v_desde) else v_fin_h end;
  elsif t.marcha_desde is not null then
    v_desde := t.marcha_desde; v_origen := 'marcha';
  elsif v_tardio then
    v_desde := v_ini_h; v_origen := 'plantilla';
  else
    v_desde := t.abierto_en; v_origen := 'apertura';
  end if;
  if not coalesce(t.duracion_unica, false) then
    null;
  elsif v_tardio then
    -- Turno cargado después de los hechos: la línea corrió el horario de la plantilla.
    v_hasta := case when t.estado = 'abierto' then least(now(), v_fin_h) else v_fin_h end;
  else
    v_hasta := case when t.estado = 'abierto' or t.cerrado_en is null then now() else t.cerrado_en end;
  end if;
  v_hasta := greatest(v_hasta, v_desde);
  return jsonb_build_object(
    'desde', v_desde, 'hasta', v_hasta, 'origen', v_origen,
    'horas', round((extract(epoch from v_hasta - v_desde) / 3600)::numeric, 2),
    'minutos', round(extract(epoch from v_hasta - v_desde) / 60),
    'en_curso', t.estado = 'abierto',
    'abierto_en', t.abierto_en, 'cerrado_en', t.cerrado_en,
    'inicio_horario', v_ini_h, 'fin_horario', v_fin_h,
    'abierto_tarde_min', greatest(0, round(extract(epoch from t.abierto_en - v_ini_h) / 60)),
    'apertura_fuera_horario', t.abierto_en < v_ini_h - interval '30 minutes' or t.abierto_en > v_fin_h);
end $function$;
revoke execute on function public.duracion_turno_interna(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.duracion_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  return public.duracion_turno_interna(p_turno);
end $function$;
revoke execute on function public.duracion_turno(uuid) from public, anon;
grant execute on function public.duracion_turno(uuid) to authenticated;

-- 2. Horas de cada equipo con la duración única --------------------------------------------------
CREATE OR REPLACE FUNCTION public.horas_equipos_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  d jsonb;
  v_ini timestamptz;
  v_ini_horario timestamptz;
  v_fin timestamptz;
  v_turno_h numeric;
  v_eq jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- Una sola duración (obs. 19, 31, 40): desde la apertura (o la marcha anotada) hasta el cierre.
  d := public.duracion_turno_interna(t.id);
  v_ini := (d ->> 'desde')::timestamptz;
  v_fin := (d ->> 'hasta')::timestamptz;
  v_ini_horario := (d ->> 'inicio_horario')::timestamptz;
  v_turno_h := (d ->> 'horas')::numeric;

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), eq as (
    select q.id, q.nombre, q.capacidad_kg_h as cap, q.potencia_kw, q.horometro, h.apertura, h.cierre,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
      left join public.lecturas_horometro_turno h on h.turno_id = t.id and h.equipo_id = q.id
     where q.linea_id = t.linea_id and q.activo
  ), calc as (
    select eq.*, round(greatest(0, v_turno_h - eq.paradas_min / 60.0), 2) as horario_h,
           case when eq.cierre is not null then round(eq.cierre - eq.apertura, 2) end as horometro_h
      from eq
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'nombre', c.nombre, 'capacidad_kg_h', c.cap, 'potencia_kw', c.potencia_kw, 'horometro', c.horometro,
           'turno_h', v_turno_h, 'paradas_min', c.paradas_min, 'horario_h', c.horario_h,
           'horometro_apertura', c.apertura, 'horometro_cierre', c.cierre, 'horometro_h', c.horometro_h,
           'fuente', case when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;
revoke execute on function public.horas_equipos_turno(uuid) from public, anon, authenticated;

-- Controles nuevos (el umbral del horómetro, en minutos, se cambia en Producción → Controles).
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('horometro_dentro_turno', 'Horómetro dentro del turno',
  'Al cerrar, ninguna extrusora puede marcar más horas que el tiempo desde la apertura (o desde la hora en que corrió la línea) más estos minutos (30: cubre horómetros que marcan sin decimales). Es un dato imposible: nace encendido. Si la línea corrió antes de abrir el turno en el sistema, se anota «¿Desde qué hora corrió la línea?».',
  3, 'obs. 27 del registro guiado', true, 30, 'min'),
 ('paradas_desde_apertura', 'Paradas dentro del turno',
  'Una parada que empieza antes de la apertura del turno se cuenta desde la apertura; una que terminó antes de abrir no corresponde al turno y se rechaza. Nace apagado: en Yacuiba los turnos se abren a menudo horas después de arrancar la línea (y la línea de leche no anota la hora de marcha); encenderlo cuando la apertura se haga al empezar.',
  3, 'obs. 14 del registro guiado', false, null, null),
 ('merma_etapa_obligatoria', 'Merma con etapa',
  'Toda merma del turno lleva la etapa donde salió (si el motivo tiene una por defecto, se toma esa). Apagado: la etapa sigue pedida en la pantalla, pero la base acepta mermas sin etapa (por ejemplo las guardadas sin señal).',
  3, 'obs. 12 del registro guiado', false, null, null)
on conflict (clave) do nothing;

-- 3. Lecturas al cerrar: horómetro contra el tiempo real del turno ---------------------------------
CREATE OR REPLACE FUNCTION public.guardar_lecturas_turno(p_turno uuid, p_linea uuid, p_momento text, p_lecturas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e record;
  v numeric;
  inicio numeric;
  t public.turnos_planta;
  v_a numeric;
  v_c numeric;
  v_dur numeric;
  v_tol numeric;
  v_real boolean;
  d jsonb;
  x jsonb;
begin
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and medidor_energia order by nombre loop
    begin
      v := (select (x2 ->> 'lectura')::numeric from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2
             where x2 ->> 'equipo_id' = e.id::text limit 1);
    exception when data_exception then
      raise exception 'La lectura del medidor de % está mal escrita (solo números).', e.nombre;
    end;
    continue when v is null;
    if v < 0 then
      raise exception 'La lectura de % no puede ser negativa.', e.nombre;
    end if;
    if p_momento = 'cierre' then
      select lectura into inicio from public.lecturas_energia_turno where turno_id = p_turno and equipo_id = e.id and momento = 'apertura';
      if inicio is not null and v < inicio then
        raise exception 'La lectura final de % (%) es menor que la de inicio (%).', e.nombre, v, inicio;
      end if;
    end if;
    insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura)
    values (p_turno, e.id, p_momento, v)
    on conflict (turno_id, equipo_id, momento) do update set lectura = excluded.lectura;
  end loop;

  if p_momento <> 'cierre' then return; end if;
  select * into t from public.turnos_planta where id = p_turno;
  -- Obs. 27: con el control encendido, el tope es el tiempo real del turno (apertura → ahora) + tolerancia.
  v_real := public.control_activo('horometro_dentro_turno');
  if v_real then
    d := public.duracion_turno_interna(p_turno);
    v_dur := (d ->> 'horas')::numeric;
    v_tol := coalesce(public.control_valor('horometro_dentro_turno', 30), 30) / 60.0;
  else
    v_dur := extract(epoch from public.fin_turno_planta(t)
               - (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
                 at time zone 'America/La_Paz') / 3600;
    v_tol := 0.5;
  end if;
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and horometro order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    begin
      v_c := round((x ->> 'horometro')::numeric, 2);
      v_a := round((x ->> 'horometro_apertura')::numeric, 2);
    exception when data_exception then
      raise exception 'La lectura del horómetro de % está mal escrita (solo números, con coma decimal).', e.nombre;
    end;
    if v_c is null then raise exception 'Falta la lectura del horómetro de % al cerrar.', e.nombre; end if;
    if v_a is null then
      select h.cierre into v_a
        from public.lecturas_horometro_turno h join public.turnos_planta tp on tp.id = h.turno_id
       where h.equipo_id = e.id and h.turno_id <> p_turno
       order by tp.fecha desc, h.registrado_en desc limit 1;
    end if;
    if v_a is null then
      raise exception 'Escriba también la lectura del horómetro de % al abrir: es su primer turno con horómetro.', e.nombre;
    end if;
    if v_c < 0 or v_a < 0 then raise exception 'El horómetro de % no puede ser negativo.', e.nombre; end if;
    if v_c < v_a then
      raise exception 'El horómetro de % al cerrar (%) es menor que al abrir (%). Si se cambió o reinició, escriba también la lectura al abrir.',
        e.nombre, replace(v_c::text, '.', ','), replace(v_a::text, '.', ',');
    end if;
    if v_c - v_a > v_dur + v_tol then
      if v_real then
        raise exception 'El horómetro de % marca % h de marcha, pero el turno lleva % h (desde las %). Corrija la lectura al cerrar o la hora desde la que corrió la línea.',
          e.nombre, replace(round(v_c - v_a, 2)::text, '.', ','), replace(round(v_dur, 2)::text, '.', ','),
          to_char((d ->> 'desde')::timestamptz at time zone 'America/La_Paz', 'HH24:MI');
      end if;
      raise exception 'Revise el horómetro de %: marca % h de marcha y el turno dura % h.',
        e.nombre, replace(round(v_c - v_a, 1)::text, '.', ','), replace(round(v_dur, 1)::text, '.', ',');
    end if;
    insert into public.lecturas_horometro_turno (turno_id, equipo_id, apertura, cierre)
    values (p_turno, e.id, v_a, v_c)
    on conflict (turno_id, equipo_id) do update
      set apertura = excluded.apertura, cierre = excluded.cierre, registrado_en = now(), registrado_por = auth.uid();
  end loop;
end $function$;
revoke execute on function public.guardar_lecturas_turno(uuid, uuid, text, jsonb) from public, anon, authenticated;

-- 4. Hora desde la que corrió la línea: vacío = desde la apertura ----------------------------------
CREATE OR REPLACE FUNCTION public.fijar_marcha_turno(p_turno uuid, p_hora time)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_ini timestamptz;
  v_tope timestamptz;
  v_desde timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan la marcha del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    raise exception 'La hora de marcha es solo para líneas con producción estimada.';
  end if;
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id))) at time zone 'America/La_Paz';
  v_tope := case when t.estado = 'abierto' or t.cerrado_en is null then now() else t.cerrado_en end;
  if p_hora is null then
    v_desde := null;
  else
    v_desde := (t.fecha + p_hora) at time zone 'America/La_Paz';
    if v_desde < v_ini - interval '1 hour' then v_desde := v_desde + interval '1 day'; end if;
    if v_desde > v_tope + interval '1 minute' then
      raise exception 'La hora de marcha (%) es después de %.', to_char(p_hora, 'HH24:MI'),
        case when t.estado = 'abierto' then 'ahora' else 'el cierre del turno' end;
    end if;
    -- La misma hora que la apertura: no hace falta anotarla.
    if date_trunc('minute', v_desde) = date_trunc('minute', t.abierto_en) then v_desde := null; end if;
  end if;
  update public.turnos_planta set marcha_desde = v_desde where id = t.id;
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'marcha_desde', v_desde);
end $function$;
revoke execute on function public.fijar_marcha_turno(uuid, time) from public, anon;
grant execute on function public.fijar_marcha_turno(uuid, time) to authenticated;

-- 5. Paradas dentro del turno -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_parada_en_turno()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_desde timestamptz;
  d jsonb;
  hm constant text := 'HH24:MI';
begin
  if new.tipo <> 'parada' or new.parada_inicio is null or new.anulado_en is not null then return new; end if;
  if not public.control_activo('paradas_desde_apertura') then return new; end if;
  d := public.duracion_turno_interna(new.turno_id);
  -- Turno abierto tarde en el sistema y sin hora de marcha: la línea pudo correr antes; no se toca la parada.
  if d ->> 'origen' = 'apertura' and coalesce((d ->> 'abierto_tarde_min')::numeric, 0) > 30 then return new; end if;
  v_desde := date_trunc('minute', (d ->> 'desde')::timestamptz);
  if new.parada_inicio >= v_desde then return new; end if;
  if new.parada_fin is not null and new.parada_fin <= v_desde then
    raise exception 'La parada de % a % terminó antes de que se abriera el turno (%): no corresponde a este turno.',
      to_char(new.parada_inicio at time zone 'America/La_Paz', hm), to_char(new.parada_fin at time zone 'America/La_Paz', hm),
      to_char(v_desde at time zone 'America/La_Paz', hm);
  end if;
  -- Empieza antes de abrir: se cuenta desde la apertura (no resta disponibilidad que no es del turno).
  new.parada_inicio := v_desde;
  if new.parada_fin is not null then
    new.minutos := round(extract(epoch from new.parada_fin - new.parada_inicio) / 60)::integer;
  end if;
  return new;
end $function$;
revoke execute on function public.trg_parada_en_turno() from public, anon, authenticated;
drop trigger if exists eventos_turno_parada_en_turno on public.eventos_turno;
create trigger eventos_turno_parada_en_turno before insert or update of parada_inicio, parada_fin on public.eventos_turno
  for each row when (new.tipo = 'parada') execute function public.trg_parada_en_turno();

-- 6. Merma: motivos por línea y etapa ----------------------------------------------------------------
alter table public.motivos_planta add column if not exists lineas uuid[];
comment on column public.motivos_planta.lineas is 'Líneas donde se usa el motivo (vacío o nulo: todas).';

CREATE OR REPLACE FUNCTION public.trg_merma_etapa()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_linea uuid;
begin
  if new.tipo <> 'merma' or new.etapa_id is not null or new.turno_id is null then return new; end if;
  select linea_id into v_linea from public.turnos_planta where id = new.turno_id;
  select m.etapa_id into new.etapa_id
    from public.motivos_planta m join public.etapas_planta e on e.id = m.etapa_id
   where m.id = new.motivo_id and e.linea_id = v_linea and e.activo;
  if new.etapa_id is null and public.control_activo('merma_etapa_obligatoria') then
    raise exception 'Indique la etapa donde salió la merma.';
  end if;
  return new;
end $function$;
revoke execute on function public.trg_merma_etapa() from public, anon, authenticated;
drop trigger if exists eventos_turno_merma_etapa on public.eventos_turno;
create trigger eventos_turno_merma_etapa before insert on public.eventos_turno
  for each row when (new.tipo = 'merma') execute function public.trg_merma_etapa();

-- 7. Etapas: rango de humedad y producto en proceso -------------------------------------------------
alter table public.etapas_planta add column if not exists humedad_min numeric;
alter table public.etapas_planta add column if not exists humedad_max numeric;
alter table public.etapas_planta add column if not exists en_proceso boolean not null default true;
alter table public.etapas_planta drop constraint if exists etapas_planta_humedad_rango;
alter table public.etapas_planta add constraint etapas_planta_humedad_rango
  check ((humedad_min is null or humedad_min between 0 and 40) and (humedad_max is null or humedad_max between 0 and 40)
         and (humedad_min is null or humedad_max is null or humedad_min <= humedad_max));
comment on column public.etapas_planta.humedad_min is 'Humedad esperada (mínimo, %) en el punto de medición de esta etapa.';
comment on column public.etapas_planta.en_proceso is 'Se pide el producto en proceso de esta etapa al abrir y cerrar el turno.';

-- Datos de la línea de harina integral (Yacuiba). Sin esa línea (otra base) no cambia nada.
do $$
declare
  v_h uuid := (select id from public.lineas_planta where codigo = 'harina');
  v_des uuid := (select id from public.silos where codigo = 'DES-01');
  v_sp_des uuid := (select id from public.productos where codigo = 'SP-DES');
begin
  if v_h is null then return; end if;
  -- Humedad: entrada a la extrusora = Molienda (grano molido); salida = Extrusado (harina).
  update public.etapas_planta set humedad_entrada = true, humedad_salida = false, humedad_min = 9, humedad_max = 14
   where linea_id = v_h and nombre = 'Molienda';
  update public.etapas_planta set humedad_entrada = false, humedad_salida = true, humedad_min = 5, humedad_max = 10
   where linea_id = v_h and nombre = 'Extrusado';
  update public.etapas_planta set humedad_min = 5, humedad_max = 10 where linea_id = v_h and nombre = 'Enfriado y mezcla';
  -- Producto en proceso: solo entre molienda y enfriado.
  update public.etapas_planta set en_proceso = (nombre in ('Molienda', 'Extrusado', 'Enfriado y mezcla')) where linea_id = v_h;
  -- Motivos de selección de grano: no van en la harina.
  update public.motivos_planta set lineas = array(select id from public.lineas_planta where id <> v_h)
   where tipo = 'merma' and nombre in ('Sobre medida', 'Granillo', 'Grano partido', 'Rechazo electrónica', 'Cascarilla') and lineas is null;
  update public.motivos_planta set lineas = array[v_h], etapa_id = coalesce(etapa_id, (select id from public.etapas_planta where linea_id = v_h and nombre = 'Extrusado'))
   where tipo = 'merma' and nombre = 'Purga de arranque o parada';
  if not exists (select 1 from public.motivos_planta where tipo = 'merma' and nombre = 'Harina fuera de especificación') then
    insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id, lineas, etapa_id)
    values ('merma', 'Harina fuera de especificación', 'descarte', 5, v_des, case when v_des is not null then v_sp_des end, array[v_h],
            (select id from public.etapas_planta where linea_id = v_h and nombre = 'Enfriado y mezcla'));
  end if;
end $$;
