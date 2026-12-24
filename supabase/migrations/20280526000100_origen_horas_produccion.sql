-- Horas medidas, declaradas y estimadas; producción calculada y comprobada (24/12/2026).
-- No cambia ningún cálculo ni dato existente: clasifica y muestra. El control «exigir_arranque_parada» nace apagado.
-- Reversión: supabase/revertir/20280526000100_origen_horas_produccion.sql

-- 1 · Por qué no se conoce el arranque y la parada (las horas quedan como estimadas).
alter table public.horas_efectivas_turno add column motivo_sin_reloj text
  constraint horas_efectivas_turno_motivo_sin_reloj check (length(btrim(motivo_sin_reloj)) between 5 and 300);

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo) values
 ('exigir_arranque_parada', 'Arranque y parada de cada extrusora',
  'Al anotar las horas de una extrusora se pide su arranque y su parada, o el motivo por el que no se conocen. Sin ellos las horas quedan como estimadas y el turno no se aprueba hasta corregirlas o hasta apagar este control.', 3, 'cierres rechazados del 24-dic', false);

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
  v_antes numeric;
  v_dur numeric;
  v_n integer := 0;
  v_cambios integer := 0;
  v_exige boolean;
  d jsonb;
  v_arr timestamptz;
  v_par timestamptz;
  v_det numeric;
  v_entre numeric;
  v_motivo text;
  v_exige_reloj boolean := public.control_activo('exigir_arranque_parada');
  a public.horas_efectivas_turno;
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
  -- Fase A: un turno cerrado solo cambia horas en corrección (cargado tarde, devuelto al jefe o corregido).
  if not public.turno_editable_datos(t) then
    raise exception 'El turno ya está cerrado: las horas se cambian solo en corrección. Producción o gerencia lo devuelve al jefe con una observación (Devolver).';
  end if;
  v_exige := public.cierre_con_datos_reales(t.linea_id);
  d := public.duracion_turno_interna(t.id);
  v_dur := (d ->> 'horas')::numeric;
  for e in select id, nombre from public.equipos_planta
            where linea_id = t.linea_id and activo and coalesce(capacidad_kg_h, 0) > 0 order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_horas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    if x is null then continue; end if;
    select horas into v_antes from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
    v_arr := public.hora_en_turno(d, x ->> 'arranque', 'arranque de ' || e.nombre);
    v_par := public.hora_en_turno(d, x ->> 'parada', 'parada de ' || e.nombre);
    if (v_arr is null) <> (v_par is null) then
      raise exception 'Escriba la hora de arranque y la de parada de %.', e.nombre;
    end if;
    if v_par <= v_arr then
      raise exception 'La hora de parada de % debe ser posterior a la de arranque.', e.nombre;
    end if;
    v_det := null;
    if v_arr is not null then
      select coalesce(sum(case when ev.parada_inicio is null then coalesce(ev.minutos, 0)
                               else greatest(0, extract(epoch from least(coalesce(ev.parada_fin, v_par), v_par) - greatest(ev.parada_inicio, v_arr)) / 60) end), 0)
        into v_det from public.eventos_turno ev
       where ev.turno_id = t.id and ev.tipo = 'parada' and ev.anulado_en is null and (ev.equipo_id = e.id or ev.equipo_id is null);
    end if;
    v_txt := nullif(btrim(replace(coalesce(x ->> 'horas', ''), ',', '.')), '');
    if v_txt is null and v_arr is not null then
      v_txt := round(greatest(0, extract(epoch from v_par - v_arr) / 3600 - v_det / 60)::numeric, 2)::text;
    end if;
    if v_txt is null then
      -- Fase A: con el plan de datos reales, el sistema no supone horas.
      if v_exige then
        raise exception 'Escriba las horas de %: el sistema ya no supone el horario.', e.nombre;
      end if;
      delete from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
      if v_antes is not null and t.estado <> 'abierto' then
        insert into public.turnos_historial (turno_id, accion, motivo)
        values (t.id, 'horas', left(format('%s: %s h → sin anotar', e.nombre, replace(trim_scale(v_antes)::text, '.', ',')), 300));
        v_cambios := v_cambios + 1;
      end if;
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
    v_entre := round((extract(epoch from v_par - v_arr) / 3600)::numeric, 2);
    if v_arr is not null and v_h > v_entre then
      raise exception 'Las horas de % (%) pasan el tiempo entre su arranque y su parada: de % a % hay % h.', e.nombre, replace(v_h::text, '.', ','),
        to_char(v_arr at time zone 'America/La_Paz', 'HH24:MI'), to_char(v_par at time zone 'America/La_Paz', 'HH24:MI'), replace(trim_scale(v_entre)::text, '.', ',');
    end if;
    -- Sin arranque ni parada las horas quedan estimadas; con el control encendido hay que decir por qué no se conocen.
    v_motivo := left(nullif(btrim(coalesce(x ->> 'motivo', '')), ''), 300);
    if length(v_motivo) < 5 then v_motivo := null; end if;
    select * into a from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
    if v_exige_reloj and v_arr is null and v_h > 0 and v_motivo is null and a.motivo_sin_reloj is null
       and (a.arranque is null or v_h > extract(epoch from a.parada - a.arranque) / 3600) then
      raise exception 'Escriba el arranque y la parada de %, o explique por qué no los conoce: esas horas quedarán como estimadas.', e.nombre;
    end if;
    insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen, arranque, parada, motivo_sin_reloj)
    values (t.id, e.id, v_h, 'manual', v_arr, v_par, case when v_arr is null then v_motivo end)
    on conflict (turno_id, equipo_id) do update
      set horas = excluded.horas, origen = 'manual',
          -- Si solo se corrigen las horas, el arranque y la parada anotados se conservan mientras sean compatibles.
          arranque = case when excluded.arranque is not null then excluded.arranque
                          when excluded.horas <= extract(epoch from horas_efectivas_turno.parada - horas_efectivas_turno.arranque) / 3600 then horas_efectivas_turno.arranque end,
          parada = case when excluded.arranque is not null then excluded.parada
                        when excluded.horas <= extract(epoch from horas_efectivas_turno.parada - horas_efectivas_turno.arranque) / 3600 then horas_efectivas_turno.parada end,
          motivo_sin_reloj = case when excluded.arranque is not null
                                    or excluded.horas <= extract(epoch from horas_efectivas_turno.parada - horas_efectivas_turno.arranque) / 3600 then null
                                  else coalesce(excluded.motivo_sin_reloj, horas_efectivas_turno.motivo_sin_reloj) end,
          registrado_en = now(), registrado_por = auth.uid();
    v_n := v_n + 1;
    -- Fase A: en un turno cerrado, cada cambio queda en el historial con el valor anterior.
    if t.estado <> 'abierto' and v_antes is distinct from v_h then
      insert into public.turnos_historial (turno_id, accion, motivo)
      values (t.id, 'horas', left(format('%s: %s → %s h', e.nombre,
        coalesce(replace(trim_scale(v_antes)::text, '.', ',') || ' h', 'sin anotar'), replace(trim_scale(v_h)::text, '.', ',')), 300));
      v_cambios := v_cambios + 1;
    end if;
  end loop;
  -- Turno ya cerrado: el estimado del silo y la materia prima se vuelven a asentar con las horas nuevas.
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'anotadas', v_n, 'cambios', v_cambios);
end $function$;

-- 2 · Intentos de cierre que la base rechazó. El rechazo deshace la operación: la pantalla lo anota después.
create table public.cierres_rechazados_turno (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_planta(id) on delete cascade,
  jefe_id uuid references public.jefes_turno(id) on delete set null,
  mensaje text not null check (length(mensaje) between 1 and 500),
  marcha_desde text check (marcha_desde ~ '^[0-9]{2}:[0-9]{2}$'),
  horas jsonb not null default '[]'::jsonb,
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  creado_en timestamptz not null default now()
);
comment on table public.cierres_rechazados_turno is 'Lo que se escribió en cada cierre de turno rechazado. Nunca guarda el PIN.';
create index cierres_rechazados_turno_turno on public.cierres_rechazados_turno (turno_id, creado_en);
create index cierres_rechazados_turno_jefe on public.cierres_rechazados_turno (jefe_id);
create index cierres_rechazados_turno_usuario on public.cierres_rechazados_turno (registrado_por);
alter table public.cierres_rechazados_turno enable row level security;
create policy cierres_rechazados_leer on public.cierres_rechazados_turno for select to authenticated using (public.lee_planta());
revoke all on public.cierres_rechazados_turno from public, anon, authenticated;
grant select on public.cierres_rechazados_turno to authenticated;

create function public.anotar_cierre_rechazado(p_turno uuid, p_jefe uuid, p_mensaje text, p_marcha text, p_horas jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.turnos_planta where id = p_turno and estado <> 'aprobado') then return; end if;
  -- Tope por turno: es una bitácora, no un depósito.
  if (select count(*) from public.cierres_rechazados_turno where turno_id = p_turno) >= 100 then return; end if;
  -- La cola de la tableta reintenta sola: el mismo intento repetido en un minuto se anota una vez.
  if exists (select 1 from public.cierres_rechazados_turno where turno_id = p_turno and mensaje = left(p_mensaje, 500) and creado_en > now() - interval '1 minute'
                and (select string_agg(concat_ws('|', y ->> 'equipo_id', y ->> 'horas', y ->> 'arranque', y ->> 'parada'), ',' order by y ->> 'equipo_id') from jsonb_array_elements(horas) y)
                    is not distinct from (select string_agg(concat_ws('|', y ->> 'equipo_id', y ->> 'horas', y ->> 'arranque', y ->> 'parada'), ',' order by y ->> 'equipo_id')
                                            from jsonb_array_elements(case when jsonb_typeof(p_horas) = 'array' then p_horas else '[]' end) y)) then return; end if;
  insert into public.cierres_rechazados_turno (turno_id, jefe_id, mensaje, marcha_desde, horas)
  select p_turno, (select id from public.jefes_turno where id = p_jefe), left(coalesce(nullif(btrim(p_mensaje), ''), 'Sin mensaje'), 500),
         case when p_marcha ~ '^[0-9]{2}:[0-9]{2}$' then p_marcha end,
         -- Solo extrusoras de la línea y solo estos datos.
         coalesce((select jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre, 'horas', left(x ->> 'horas', 10),
                                                       'arranque', left(x ->> 'arranque', 5), 'parada', left(x ->> 'parada', 5), 'motivo', left(x ->> 'motivo', 300)) order by q.nombre)
                     from public.turnos_planta t join public.equipos_planta q on q.linea_id = t.linea_id
                     join jsonb_array_elements(case when jsonb_typeof(p_horas) = 'array' then p_horas else '[]' end) x on x ->> 'equipo_id' = q.id::text
                    where t.id = p_turno), '[]');
end $$;

-- 3 · Origen de las horas. Un dispositivo en pruebas nunca cuenta como medición: solo el puesto en servicio por Gerencia.
create function public.categoria_horas(p_fuente text, p_arranque timestamptz, p_oficial boolean)
returns text language sql immutable set search_path = public, pg_temp as $$
  select case when p_fuente = 'desconocido' then 'desconocida'
              when p_fuente = 'horometro' and p_oficial then 'medida'
              when p_fuente = 'manual' and p_arranque is not null then 'declarada'
              else 'estimada' end
$$;

create function public.horas_estimadas_turno(p_turno uuid)
returns text language sql stable security definer set search_path = public, pg_temp as $$
  select string_agg(x ->> 'nombre', ', ' order by x ->> 'nombre')
    from public.turnos_planta t, jsonb_array_elements(public.horas_equipos_turno(t.id) -> 'equipos') x
   where t.id = p_turno and coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0 and (x ->> 'marcha_h')::numeric > 0
     and public.categoria_horas(x ->> 'fuente', (x ->> 'arranque')::timestamptz, public.iot_medicion_oficial((x ->> 'id')::uuid, t.abierto_en)) = 'estimada'
$$;

-- 4 · Controles físicos de un silo: cierre en cero o conteo vigente (sin diferencia pendiente de aprobar).
create function public.controles_fisicos_silo(p_silo uuid)
returns table (momento timestamptz, tipo text, fisico_kg numeric)
language sql stable security definer set search_path = public, pg_temp as $$
  select k.hasta, 'cierre', 0::numeric from public.cierres_lote_silo k where k.silo_id = p_silo and k.anulado_en is null
  union all
  select c.contado_en, 'conteo', c.kg_contado from public.conteos_silo c
   where c.silo_id = p_silo and c.estado in ('ok', 'aprobado')
     and not exists (select 1 from public.cierres_lote_silo k where k.conteo_silo_id = c.id and k.anulado_en is null)
$$;

create function public.turno_origen_produccion(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_silos jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    return jsonb_build_object('aplica', false);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', x ->> 'id', 'nombre', x ->> 'nombre', 'horas', x -> 'marcha_h', 'arranque', x -> 'arranque', 'parada', x -> 'parada',
           'categoria', public.categoria_horas(x ->> 'fuente', (x ->> 'arranque')::timestamptz, public.iot_medicion_oficial((x ->> 'id')::uuid, t.abierto_en)),
           'motivo', h.motivo_sin_reloj) order by x ->> 'nombre'), '[]')
    into v_horas
    from jsonb_array_elements(public.horas_equipos_turno(t.id) -> 'equipos') x
    left join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = (x ->> 'id')::uuid
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  -- Lo que el turno sumó a cada silo y si después hubo un cierre en cero o un conteo.
  select coalesce(jsonb_agg(jsonb_build_object('silo', q.codigo, 'kg', q.kg, 'control', (
           select jsonb_build_object('tipo', c.tipo, 'fecha', c.momento) from public.controles_fisicos_silo(q.silo_id) c
            where c.momento > q.ultimo order by c.momento limit 1)) order by q.codigo), '[]')
    into v_silos
    from (select e.silo_id, s.codigo, sum(e.kg) as kg, max(e.registrado_en) as ultimo
            from public.eventos_turno e join public.silos s on s.id = e.silo_id
           where e.turno_id = t.id and e.tipo = 'llenado' and e.anulado_en is null group by 1, 2) q;
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'silos', v_silos,
    'calculada_kg', (select coalesce(sum((x ->> 'kg')::numeric), 0) from jsonb_array_elements(v_silos) x),
    'exige_reloj', public.control_activo('exigir_arranque_parada'),
    'rechazados', (select coalesce(jsonb_agg(jsonb_build_object('fecha', r.creado_en, 'mensaje', r.mensaje, 'horas', r.horas, 'marcha_desde', r.marcha_desde,
                             'jefe', j.nombre, 'usuario', u.nombre) order by r.creado_en), '[]')
                     from public.cierres_rechazados_turno r left join public.jefes_turno j on j.id = r.jefe_id left join public.usuarios u on u.id = r.registrado_por
                    where r.turno_id = t.id));
end $$;

-- 5 · Por silo de producto: lo comprobado entre dos controles físicos y lo calculado que sigue sin comprobar.
--     Comprobada = envasado + variación física − otras entradas netas. Los ajustes no cuentan: solo corrigen los libros.
create function public.produccion_calculada_comprobada()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  return (
    with sil as (
      select s.id, s.codigo, s.capacidad_kg, round(public.saldo_silo(s.id), 1) as saldo,
             u.momento as b, u.tipo as b_tipo, coalesce(u.fisico_kg, 0) as b_kg, a.momento as a, coalesce(a.fisico_kg, 0) as a_kg
        from public.silos s join public.lineas_planta l on l.id = s.linea_id and l.registro_produccion = 'estimado'
        left join lateral (select * from public.controles_fisicos_silo(s.id) c order by c.momento desc limit 1) u on true
        left join lateral (select * from public.controles_fisicos_silo(s.id) c where c.momento < u.momento order by c.momento desc limit 1) a on true
       where s.activo
    ), mov as (
      select l.silo_id, m.creado_en, m.kg,
             case when m.tipo = 'produccion' or (m.tipo = 'anulacion_envasado' and e.tipo = 'llenado') then 'calculada'
                  when m.tipo in ('consumo', 'anulacion_consumo') then 'envasada'
                  when m.tipo in ('ajuste', 'correccion') then 'libros' else 'otras' end as g
        from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id left join public.eventos_turno e on e.id = m.evento_turno_id
       where l.silo_id in (select id from sil)
    ), sumas as (
      select s.id,
             coalesce(sum(m.kg) filter (where g = 'calculada' and (s.b is null or m.creado_en > s.b)), 0) as calc_ab,
             - coalesce(sum(m.kg) filter (where g = 'envasada' and (s.b is null or m.creado_en > s.b)), 0) as env_ab,
             coalesce(sum(m.kg) filter (where g = 'calculada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as calc_c,
             - coalesce(sum(m.kg) filter (where g = 'envasada' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as env_c,
             coalesce(sum(m.kg) filter (where g = 'otras' and m.creado_en <= s.b and (s.a is null or m.creado_en > s.a)), 0) as otras_c,
             max(m.creado_en) filter (where g = 'envasada' and m.kg < 0) as ult_env
        from sil s left join mov m on m.silo_id = s.id group by s.id
    )
    select coalesce(jsonb_agg(jsonb_build_object('silo_id', s.id, 'silo', s.codigo, 'capacidad_kg', s.capacidad_kg, 'saldo_kg', s.saldo,
             'exceso_kg', case when s.capacidad_kg > 0 and s.saldo > s.capacidad_kg then round(s.saldo - s.capacidad_kg, 1) end,
             'ultimo_envasado', x.ult_env,
             'sin_comprobar', jsonb_build_object('desde', s.b, 'calculada_kg', round(x.calc_ab, 1), 'envasada_kg', round(x.env_ab, 1)),
             'comprobado', case when s.b is not null then jsonb_build_object('desde', s.a, 'hasta', s.b, 'control', s.b_tipo, 'fisico_kg', s.b_kg,
                 'calculada_kg', round(x.calc_c, 1), 'comprobada_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c, 1),
                 'diferencia_kg', round(x.env_c + s.b_kg - s.a_kg - x.otras_c - x.calc_c, 1)) end) order by s.codigo), '[]')
      from sil s join sumas x on x.id = s.id);
end $$;

-- 6 · Con el control encendido, un turno con horas estimadas no se aprueba (salvo la excepción histórica autorizada).
CREATE OR REPLACE FUNCTION public.turnos_planta_aprobar_con_datos()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    if public.control_activo('exigir_arranque_parada') and not public.turno_sin_horas_historicas(new.id)
       and exists (select 1 from public.lineas_planta where id = new.linea_id and registro_produccion = 'estimado')
       and public.horas_estimadas_turno(new.id) is not null then
      raise exception 'Las horas de % son estimadas: anote su arranque y su parada antes de aprobar el turno.', public.horas_estimadas_turno(new.id);
    end if;
    perform public.exigir_datos_reales_turno(new.id, 'aprobar el turno');
    perform public.exigir_controles_turno(new.id, 'aprobar el turno');
  end if;
  return new;
end $function$;

revoke all on function public.anotar_cierre_rechazado(uuid, uuid, text, text, jsonb), public.categoria_horas(text, timestamptz, boolean), public.horas_estimadas_turno(uuid),
  public.controles_fisicos_silo(uuid), public.turno_origen_produccion(uuid), public.produccion_calculada_comprobada() from public, anon, authenticated;
grant execute on function public.anotar_cierre_rechazado(uuid, uuid, text, text, jsonb), public.turno_origen_produccion(uuid), public.produccion_calculada_comprobada() to authenticated;
