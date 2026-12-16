-- Producción · horas efectivas de cada extrusora anotadas en el turno (Ronald, 16-dic).
-- Mientras no funcione el horómetro automático, el turno permite anotar a mano las horas que trabajó cada extrusora,
-- y la producción estimada sale de esas horas en lugar de suponerlas con el horario menos las paradas.
--  1. Tabla horas_efectivas_turno: una fila por turno y extrusora; origen 'manual' hoy, 'horometro' para la automatización.
--  2. horas_equipos_turno: si hay horas efectivas, mandan; si no, el horómetro leído al cerrar; si no, el horario.
--  3. fijar_horas_efectivas_turno: anota o borra las horas; en un turno ya cerrado vuelve a asentar el estimado.
-- Los turnos ya registrados no cambian mientras nadie anote horas en ellos.
--
-- Plan aprobado por Ronald (16-dic, «Aprobado»): datos reales al cerrar y registro de los factores.
--  4. Interruptor «Cierre con horas y aditivos anotados» (nace encendido): en una línea estimada (harina) el cierre pide
--     las horas efectivas de cada extrusora en lugar del horómetro, y el peso real de cada aditivo de la línea.
--     Sin esos datos el turno no se cierra. Los aditivos nunca se completan por receta; la soya sigue calculándose
--     con el rendimiento del producto (97 %) hasta que haya pesaje.
--  5. lineas_planta.silos_aditivos: los silos de aditivos que la línea usa (se toman de lo que ya consumió).
--  6. historial_factores: al registrar el cierre de lote de un silo de harina se calcula la producción real en kg/h;
--     al cierre de lote del silo de soya, el rendimiento real soya → harina. Cada fila guarda fecha, silo, lotes,
--     valor real, valor en uso y diferencia. Un factor nuevo se usa solo cuando producción lo aplica (aplicar_factor).

-- 1. Tabla ---------------------------------------------------------------------------------------------------------
create table if not exists public.horas_efectivas_turno (
  turno_id uuid not null references public.turnos_planta(id) on delete cascade,
  equipo_id uuid not null references public.equipos_planta(id),
  horas numeric not null check (horas >= 0 and horas <= 24),
  origen text not null default 'manual' check (origen in ('manual', 'horometro')),
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid(),
  primary key (turno_id, equipo_id)
);
alter table public.horas_efectivas_turno enable row level security;
drop policy if exists horas_efectivas_turno_leer on public.horas_efectivas_turno;
create policy horas_efectivas_turno_leer on public.horas_efectivas_turno for select to authenticated using (public.lee_planta());
revoke all on public.horas_efectivas_turno from anon;
revoke insert, update, delete on public.horas_efectivas_turno from authenticated;

-- 2. Horas de cada equipo del turno --------------------------------------------------------------------------------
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
    select q.id, q.nombre, q.capacidad_kg_h as cap, q.potencia_kw, q.horometro, h.apertura, h.cierre, m.horas as efectivas_h, m.origen as efectivas_origen,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
      left join public.lecturas_horometro_turno h on h.turno_id = t.id and h.equipo_id = q.id
      left join public.horas_efectivas_turno m on m.turno_id = t.id and m.equipo_id = q.id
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
           'horas_efectivas', c.efectivas_h,
           -- Horas efectivas anotadas en el turno (a mano o, más adelante, por el horómetro automático) mandan.
           'fuente', case when c.efectivas_h is not null then case when c.efectivas_origen = 'horometro' then 'horometro' else 'manual' end
                          when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.efectivas_h is not null then c.efectivas_h
                            when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;

revoke execute on function public.horas_equipos_turno(uuid) from public, anon, authenticated;

-- 3. Anotar las horas efectivas -------------------------------------------------------------------------------------
-- p_horas: [{"equipo_id": "...", "horas": 11.5}]; horas vacías o null borran lo anotado (vuelve al horario).
CREATE OR REPLACE FUNCTION public.fijar_horas_efectivas_turno(p_turno uuid, p_horas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  e record;
  x jsonb;
  v_txt text;
  v_h numeric;
  v_dur numeric;
  v_n integer := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan las horas del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    raise exception 'Las horas efectivas son solo para líneas con producción estimada.';
  end if;
  v_dur := (public.duracion_turno_interna(t.id) ->> 'horas')::numeric;
  for e in select id, nombre from public.equipos_planta
            where linea_id = t.linea_id and activo and coalesce(capacidad_kg_h, 0) > 0 order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_horas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    if x is null then continue; end if;
    v_txt := nullif(btrim(replace(coalesce(x ->> 'horas', ''), ',', '.')), '');
    if v_txt is null then
      delete from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
      continue;
    end if;
    begin
      v_h := round(v_txt::numeric, 2);
    exception when data_exception then
      raise exception 'Las horas de % están mal escritas (solo números, con coma decimal).', e.nombre;
    end;
    if v_h < 0 then raise exception 'Las horas de % no pueden ser negativas.', e.nombre; end if;
    if v_h > least(24, coalesce(v_dur, 24) + 0.5) then
      raise exception 'Las horas de % (%) pasan la duración del turno (% h).', e.nombre,
        replace(v_h::text, '.', ','), replace(round(coalesce(v_dur, 24), 2)::text, '.', ',');
    end if;
    insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen)
    values (t.id, e.id, v_h, 'manual')
    on conflict (turno_id, equipo_id) do update
      set horas = excluded.horas, origen = 'manual', registrado_en = now(), registrado_por = auth.uid();
    v_n := v_n + 1;
  end loop;
  -- Turno ya cerrado: el estimado del silo y la materia prima se vuelven a asentar con las horas nuevas.
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'anotadas', v_n);
end $function$;
revoke execute on function public.fijar_horas_efectivas_turno(uuid, jsonb) from public, anon;
grant execute on function public.fijar_horas_efectivas_turno(uuid, jsonb) to authenticated;


-- 4. Interruptor: cierre con horas y aditivos anotados (nace encendido, decisión de Ronald 16-dic) ----------------
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('cierre_con_datos_reales', 'Cierre con horas y aditivos anotados',
  'Mientras el horómetro automático no funcione: al cerrar el turno de harina se anotan a mano las horas efectivas de cada extrusora (no se pide el horómetro) y el peso real de cada aditivo de la línea. Sin esos datos el turno no se cierra. Encendido por decisión de Ronald (16-dic); se apaga cuando el horómetro registre las horas solo.',
  3, 'plan de datos reales 16-dic', true, null, null)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'cierre_con_datos_reales', true, null, 'Nace encendido: plan aprobado por Ronald el 16-dic (horas y aditivos reales al cerrar).'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'cierre_con_datos_reales');

-- ¿El cierre de este turno pide horas y aditivos anotados? Solo líneas estimadas (harina) y con el interruptor encendido.
create or replace function public.cierre_con_datos_reales(p_linea uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.control_activo('cierre_con_datos_reales'), false)
     and exists (select 1 from public.lineas_planta where id = p_linea and registro_produccion = 'estimado')
$$;
revoke execute on function public.cierre_con_datos_reales(uuid) from public, anon;
grant execute on function public.cierre_con_datos_reales(uuid) to authenticated;

-- 5. Silos de aditivos de la línea ----------------------------------------------------------------------------------
alter table public.lineas_planta add column if not exists silos_aditivos uuid[] not null default '{}';
comment on column public.lineas_planta.silos_aditivos is
  'Silos de aditivos que la línea usa: con el interruptor «Cierre con horas y aditivos anotados», el turno no cierra sin el peso de cada uno.';
-- Se toman de lo que cada línea ya consumió como aditivo en sus turnos.
update public.lineas_planta l
   set silos_aditivos = coalesce((select array_agg(distinct e.silo_id)
                                    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                                   where t.linea_id = l.id and e.tipo = 'consumo' and e.clase = 'aditivo'
                                     and e.anulado_en is null and e.silo_id is not null), '{}')
 where l.registro_produccion = 'estimado';

-- Lo que falta anotar para cerrar el turno: horas de extrusoras y aditivos pesados (lista vacía = no falta nada).
create or replace function public.faltantes_cierre_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.cierre_con_datos_reales(t.linea_id) then
    return jsonb_build_object('aplica', false, 'horas', '[]'::jsonb, 'aditivos', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre) order by q.nombre), '[]')
    into v_horas
    from public.equipos_planta q
   where q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id);
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo,
           'producto', coalesce(p.nombre, (select string_agg(distinct pr.nombre, ', ') from public.lotes_producidos lp
                                             join public.productos pr on pr.id = lp.producto_id
                                            where lp.silo_id = s.id and lp.clase = 'aditivo'), s.nombre, s.codigo))
         order by s.codigo), '[]')
    into v_adit
    from public.lineas_planta l
    cross join lateral unnest(l.silos_aditivos) as x(silo_id)
    join public.silos s on s.id = x.silo_id and s.activo
    left join public.productos p on p.id = s.producto_id
   where l.id = t.linea_id
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'aditivo' and e.silo_id = s.id
                        and e.anulado_en is null and not coalesce(e.asiento_estimado, false) and e.kg > 0);
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'aditivos', v_adit);
end $$;
revoke execute on function public.faltantes_cierre_turno(uuid) from public, anon;
grant execute on function public.faltantes_cierre_turno(uuid) to authenticated;

-- Lecturas al cerrar: con el interruptor encendido el horómetro ya no es obligatorio (las horas se anotan a mano).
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
  v_manual boolean := public.cierre_con_datos_reales(p_linea);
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
    -- Plan de datos reales (16-dic): con las horas anotadas a mano, el horómetro es opcional.
    continue when v_manual and v_c is null;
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

-- Cerrar el turno: con el interruptor encendido no cierra sin las horas de cada extrusora y el peso de cada aditivo.
CREATE OR REPLACE FUNCTION public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb, p_uid uuid DEFAULT NULL::uuid, p_en_proceso jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_pin jsonb;
  v_asiento jsonb;
  v_falta jsonb;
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
  -- Plan de datos reales (16-dic): horas efectivas de cada extrusora y peso real de cada aditivo antes de firmar.
  v_falta := public.faltantes_cierre_turno(t.id);
  if jsonb_array_length(v_falta -> 'horas') > 0 then
    raise exception 'Falta anotar las horas efectivas de %.',
      (select string_agg(x ->> 'nombre', ', ') from jsonb_array_elements(v_falta -> 'horas') x);
  end if;
  if jsonb_array_length(v_falta -> 'aditivos') > 0 then
    raise exception 'Falta el peso real de %. Regístrelo con «+ Agregar aditivo» antes de cerrar.',
      (select string_agg(format('%s (%s)', x ->> 'producto', x ->> 'codigo'), ', ') from jsonb_array_elements(v_falta -> 'aditivos') x);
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
end $function$;

-- 6. Historial de factores ------------------------------------------------------------------------------------------
create table if not exists public.historial_factores (
  id             uuid primary key default gen_random_uuid(),
  linea_id       uuid not null references public.lineas_planta (id) on delete restrict,
  factor         text not null check (factor in ('kg_h', 'rendimiento')),
  fecha          date not null default (now() at time zone 'America/La_Paz')::date,
  cierre_lote_id uuid references public.cierres_lote_silo (id) on delete cascade,
  silo           text not null,
  lotes          text,
  real           numeric(10, 2) not null check (real > 0),
  en_uso         numeric(10, 2) not null,
  diferencia     numeric(10, 2) generated always as (real - en_uso) stored,
  detalle        jsonb not null default '{}',
  estado         text not null default 'propuesto' check (estado in ('propuesto', 'aplicado', 'descartado')),
  resuelto_por   uuid references public.usuarios (id) on delete set null,
  resuelto_en    timestamptz,
  motivo         text check (motivo is null or length(btrim(motivo)) between 3 and 300),
  creado_en      timestamptz not null default now(),
  unique (cierre_lote_id, factor)
);
create index if not exists historial_factores_linea_idx on public.historial_factores (linea_id, factor, fecha);
comment on table public.historial_factores is
  'Evolución de los factores de producción: kg/h real de la línea (cierre de lote de un silo de producto) y rendimiento real soya → harina (cierre de lote del silo de soya). Se aplica solo con aplicar_factor.';
alter table public.historial_factores enable row level security;
drop policy if exists historial_factores_leer on public.historial_factores;
create policy historial_factores_leer on public.historial_factores for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
revoke all on public.historial_factores from anon;
revoke insert, update, delete on public.historial_factores from authenticated;

-- Al registrar el cierre de lote (silo vacío y contado) se calcula el factor real del período del silo.
create or replace function public.factor_al_cierre_lote()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  s public.silos;
  l public.lineas_planta;
  v_cap numeric;
  v_est numeric;
  v_horas numeric;
  v_real numeric;
  v_cons numeric;
  v_teo numeric;
  v_lotes text;
begin
  select * into s from public.silos where id = new.silo_id;
  -- Lotes que se cierran (el ajuste del cierre todavía no se escribió).
  select string_agg(codigo, ', ' order by fecha_produccion, creado_en) into v_lotes
    from public.lotes_producidos where silo_id = s.id and saldo_kg > 0;

  -- Silo de producto de una línea estimada (harina): kg/h real de la línea.
  select * into l from public.lineas_planta where id = s.linea_id and registro_produccion = 'estimado';
  if l.id is not null then
    v_cap := coalesce(nullif(l.capacidad_kg_h, 0),
                      (select sum(capacidad_kg_h) from public.equipos_planta where linea_id = l.id and activo and capacidad_kg_h > 0));
    -- Horas de línea de los turnos que llenaron el silo: kg estimados ÷ (capacidad × factor con que se estimaron).
    select coalesce(sum(e.kg), 0), coalesce(sum(e.kg / nullif(v_cap * coalesce((e.detalle -> 0 ->> 'factor')::numeric, l.factor_capacidad), 0)), 0)
      into v_est, v_horas
      from public.eventos_turno e
     where e.tipo = 'llenado' and e.silo_id = s.id and e.anulado_en is null
       and (new.desde is null or e.registrado_en > new.desde) and e.registrado_en <= new.hasta;
    -- Silo vacío: lo real es lo estimado más los ajustes ya hechos, menos lo que el sistema creía que quedaba.
    v_real := v_est + new.ajustes_kg - new.saldo_sistema_kg;
    if v_est > 0 and v_horas > 0 and v_real > 0 and v_cap > 0 then
      insert into public.historial_factores (linea_id, factor, cierre_lote_id, silo, lotes, real, en_uso, detalle)
      values (l.id, 'kg_h', new.id, s.codigo, v_lotes, round(v_real / v_horas, 2), round(v_cap * l.factor_capacidad, 2),
              jsonb_build_object('real_kg', round(v_real, 1), 'estimado_kg', round(v_est, 1), 'horas_linea', round(v_horas, 2),
                                 'ajustes_kg', new.ajustes_kg, 'sobrante_sistema_kg', new.saldo_sistema_kg,
                                 'capacidad_kg_h', v_cap, 'factor_en_uso', l.factor_capacidad,
                                 'factor_real', round(v_real / v_horas / v_cap, 3)));
    end if;
  end if;

  -- Silo de soya de una línea estimada: rendimiento real soya → harina.
  for l in select * from public.lineas_planta where silo_materia_prima_id = s.id and registro_produccion = 'estimado' loop
    select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
    continue when coalesce(v_teo, 0) <= 0;
    -- Soya que los turnos descontaron desde el cierre anterior.
    select - coalesce(sum(m.kg), 0) into v_cons
      from public.movimientos_lote m join public.lotes_producidos lp on lp.id = m.lote_id
     where lp.silo_id = s.id and m.tipo in ('consumo', 'anulacion_consumo')
       and (new.desde is null or m.creado_en > new.desde);
    -- Silo vacío: lo que el sistema creía que quedaba también se consumió.
    if v_cons > 0 then
      insert into public.historial_factores (linea_id, factor, cierre_lote_id, silo, lotes, real, en_uso, detalle)
      values (l.id, 'rendimiento', new.id, s.codigo, v_lotes,
              round(v_teo / 10 * v_cons / (v_cons + new.saldo_sistema_kg), 2), round(v_teo / 10, 2),
              jsonb_build_object('soya_sistema_kg', round(v_cons, 1), 'soya_real_kg', round(v_cons + new.saldo_sistema_kg, 1),
                                 'sobrante_sistema_kg', new.saldo_sistema_kg, 'ajustes_kg', new.ajustes_kg,
                                 'nota', 'La soya del sistema sale de la harina estimada: aplique primero el factor de kg/h.'));
    end if;
  end loop;
  return new;
end $$;
revoke execute on function public.factor_al_cierre_lote() from public, anon, authenticated;
drop trigger if exists factor_al_cierre_lote on public.cierres_lote_silo;
create trigger factor_al_cierre_lote after insert on public.cierres_lote_silo
  for each row execute function public.factor_al_cierre_lote();

-- Cierre de lote anulado: su factor propuesto se descarta.
create or replace function public.factor_cierre_anulado()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.anulado_en is not null and old.anulado_en is null then
    update public.historial_factores
       set estado = 'descartado', resuelto_en = now(), resuelto_por = auth.uid(), motivo = 'Cierre de lote anulado.'
     where cierre_lote_id = new.id and estado = 'propuesto';
  end if;
  return new;
end $$;
revoke execute on function public.factor_cierre_anulado() from public, anon, authenticated;
drop trigger if exists factor_cierre_anulado on public.cierres_lote_silo;
create trigger factor_cierre_anulado after update of anulado_en on public.cierres_lote_silo
  for each row execute function public.factor_cierre_anulado();

-- Aplicar o descartar un factor propuesto. Aplicado, se usa en los turnos que se cierren desde ahora (lo ya
-- registrado no cambia): kg/h → factor de capacidad de la línea; rendimiento → rendimiento del producto (kg/t).
create or replace function public.aplicar_factor(p_id uuid, p_aplicar boolean, p_motivo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  f public.historial_factores;
  l public.lineas_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_cap numeric;
  v_nuevo numeric;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aplican un factor.' using errcode = '42501';
  end if;
  select * into f from public.historial_factores where id = p_id for update;
  if f.id is null then raise exception 'El factor no existe.'; end if;
  if f.estado <> 'propuesto' then raise exception 'Este factor ya se resolvió.'; end if;
  if v_motivo is not null and length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if not coalesce(p_aplicar, false) then
    if coalesce(length(v_motivo), 0) < 5 then raise exception 'Escriba por qué no se aplica (al menos 5 letras).'; end if;
    update public.historial_factores set estado = 'descartado', resuelto_por = auth.uid(), resuelto_en = now(), motivo = v_motivo
     where id = f.id;
    return jsonb_build_object('estado', 'descartado');
  end if;
  select * into l from public.lineas_planta where id = f.linea_id for update;
  if f.factor = 'kg_h' then
    v_cap := coalesce((f.detalle ->> 'capacidad_kg_h')::numeric, l.capacidad_kg_h);
    v_nuevo := round(f.real / v_cap, 2);
    if v_nuevo not between 0.30 and 1.50 then
      raise exception 'El factor real (%) sale del rango 0,30 a 1,50: revise el cierre de lote antes de aplicarlo.', replace(v_nuevo::text, '.', ',');
    end if;
    update public.lineas_planta set factor_capacidad = v_nuevo where id = l.id;
  else
    v_nuevo := round(f.real * 10, 1);
    if v_nuevo not between 100 and 1500 then raise exception 'El rendimiento real está fuera de rango.'; end if;
    update public.productos set rendimiento_teorico_kg_t = v_nuevo where id = l.producto_id;
  end if;
  update public.historial_factores set estado = 'aplicado', resuelto_por = auth.uid(), resuelto_en = now(), motivo = v_motivo
   where id = f.id;
  return jsonb_build_object('estado', 'aplicado', 'valor', v_nuevo);
end $$;
revoke execute on function public.aplicar_factor(uuid, boolean, text) from public, anon;
grant execute on function public.aplicar_factor(uuid, boolean, text) to authenticated;
