-- J3 (jefe de turno, 19-dic-2026): borrador de mermas de soya por turno y reparto del peso del día.
--  · Al cerrar su turno, el jefe deja un BORRADOR de cada merma: lo que va a HIS-EXT en big bag (en cuartos: ¼, ½, ¾, 1…)
--    y el descarte en bolsas. No mueve inventario. Es obligatorio para cerrar (líneas con cierre del día, desde la fecha
--    de esta migración: configuracion.jefe_turno_j3_desde) y se puede corregir hasta que se registre el cierre del día.
--  · El cierre del día (peso oficial, una vez al día) lleva quién pesó y a qué hora. Cada peso se reparte entre los turnos
--    según el borrador; si un turno del día no dejó borrador, o el motivo no tiene cantidades, se reparte por lo envasado
--    y queda señalado. La soya que salió se reparte por lo que entró a cada turno (envasado + merma).
--  · Si pesó y registró la misma persona, el día lo aprueba gerencia o el administrador.
-- Requiere 20280404000100 (controles_cierre_turno). Reversión: supabase/revertir/20280406000100_mermas_borrador_j3.sql

insert into public.configuracion (clave, valor) values
  ('jefe_turno_j3_desde', to_jsonb(to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD')))
on conflict (clave) do nothing;

-- Unidad del borrador según a dónde va la merma: lo aprovechado (HIS-EXT, harina) en big bag; descarte y reproceso en bolsas.
create or replace function public.unidad_borrador_merma(p_destino text)
returns text language sql immutable set search_path = public as $$
  select case when p_destino in ('descarte', 'reproceso') then 'bolsa' else 'big_bag' end
$$;

alter table public.turnos_planta add column if not exists borrador_mermas_en timestamptz;
comment on column public.turnos_planta.borrador_mermas_en is 'J3: cuándo el jefe dejó (o corrigió) el borrador de mermas del turno.';

create table public.mermas_borrador_turno (
  turno_id       uuid not null references public.turnos_planta (id) on delete cascade,
  motivo_id      uuid not null references public.motivos_planta (id),
  unidad         text not null check (unidad in ('big_bag', 'bolsa')),
  cantidad       numeric(6, 2) not null check (cantidad >= 0),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  primary key (turno_id, motivo_id),
  constraint mermas_borrador_cantidad check (
    (unidad = 'big_bag' and cantidad <= 20 and cantidad * 4 = trunc(cantidad * 4))
    or (unidad = 'bolsa' and cantidad <= 500 and cantidad = trunc(cantidad)))
);
comment on table public.mermas_borrador_turno is
  'J3: borrador de mermas del jefe por turno (big bag en cuartos o n.º de bolsas). Solo reparte el peso del cierre del día.';
alter table public.mermas_borrador_turno enable row level security;
create policy mermas_borrador_leer on public.mermas_borrador_turno for select to authenticated using (public.lee_planta());
revoke all on public.mermas_borrador_turno from anon;
revoke insert, update, delete, truncate on public.mermas_borrador_turno from authenticated;

alter table public.cierres_dia_planta
  add column if not exists pesado_por uuid references public.trabajadores (id) on delete set null,
  add column if not exists pesado_en timestamptz,
  add column if not exists misma_persona_pesaje boolean not null default false,
  add column if not exists reparto_por text check (reparto_por is null or reparto_por in ('borrador', 'envasado'));
comment on column public.cierres_dia_planta.reparto_por is
  'J3: borrador = las mermas se repartieron por el borrador de los jefes; envasado = algún turno no lo dejó. Nulo: antes de J3.';

-- Motivos de merma de la línea (los de la línea o de todas), con su unidad de borrador.
create or replace function public.motivos_borrador_linea(p_linea uuid)
returns table (id uuid, nombre text, destino text, unidad text, orden integer)
language sql stable security definer set search_path = public as $$
  select m.id, m.nombre, m.destino, public.unidad_borrador_merma(m.destino), m.orden
    from public.motivos_planta m
   where m.tipo = 'merma' and m.activo and (m.lineas is null or p_linea = any (m.lineas))
   order by case when public.unidad_borrador_merma(m.destino) = 'big_bag' then 0 else 1 end, m.orden, m.nombre
$$;

-- ¿El turno lleva borrador? (línea con cierre del día, desde J3) y ¿todavía se puede corregir? (sin cierre del día vigente)
create or replace function public.borrador_mermas_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_aplica boolean;
  v_cierre boolean;
begin
  if not public.lee_planta() then raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  v_aplica := public.linea_cierre_dia(t.linea_id, t.fecha)
    and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01');
  v_cierre := exists (select 1 from public.cierres_dia_planta where linea_id = t.linea_id and fecha = t.fecha and estado <> 'anulado');
  return jsonb_build_object(
    'aplica', v_aplica,
    'editable', v_aplica and not v_cierre and t.estado <> 'aprobado' and public.opera_planta(),
    'cierre_registrado', v_cierre,
    'guardado_en', t.borrador_mermas_en,
    'motivos', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'nombre', m.nombre, 'destino', m.destino, 'unidad', m.unidad,
                                  'cantidad', coalesce(b.cantidad, 0)) order by case when m.unidad = 'big_bag' then 0 else 1 end, m.orden, m.nombre)
                          from public.motivos_borrador_linea(t.linea_id) m
                          left join public.mermas_borrador_turno b on b.turno_id = t.id and b.motivo_id = m.id), '[]'::jsonb));
end $$;

-- Guardar el borrador: todos los motivos de la línea (los que no vienen quedan en 0). Hasta el cierre del día.
create or replace function public.guardar_borrador_mermas(p_turno uuid, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  m record;
  v_item jsonb;
  v_cant numeric;
  v_n integer := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan el borrador de mermas.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Esta línea registra las mermas en cada turno: no lleva borrador.';
  end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado: el borrador no se cambia.'; end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = t.linea_id and fecha = t.fecha and estado <> 'anulado') then
    raise exception 'El cierre del día ya está registrado: el borrador ya no se cambia (para corregir, se anula el cierre).';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then raise exception 'Faltan las cantidades del borrador.'; end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    if not exists (select 1 from public.motivos_borrador_linea(t.linea_id) x where x.id::text = v_item ->> 'motivo_id') then
      raise exception 'Hay un motivo de merma que no es de esta línea: recargue la página.';
    end if;
  end loop;
  for m in select * from public.motivos_borrador_linea(t.linea_id) loop
    begin
      v_cant := coalesce((select nullif(x ->> 'cantidad', '')::numeric from jsonb_array_elements(p_items) x
                           where x ->> 'motivo_id' = m.id::text limit 1), 0);
    exception when data_exception then
      raise exception 'La cantidad de «%» está mal escrita.', m.nombre;
    end;
    if v_cant < 0 then raise exception 'La cantidad de «%» no puede ser negativa.', m.nombre; end if;
    if m.unidad = 'big_bag' and (v_cant * 4 <> trunc(v_cant * 4) or v_cant > 20) then
      raise exception '«%» va en big bag por cuartos (¼, ½, ¾, 1…), hasta 20.', m.nombre;
    end if;
    if m.unidad = 'bolsa' and (v_cant <> trunc(v_cant) or v_cant > 500) then
      raise exception '«%» va en número de bolsas enteras, hasta 500.', m.nombre;
    end if;
    insert into public.mermas_borrador_turno (turno_id, motivo_id, unidad, cantidad)
    values (t.id, m.id, m.unidad, v_cant)
    on conflict (turno_id, motivo_id) do update
      set unidad = excluded.unidad, cantidad = excluded.cantidad, registrado_por = auth.uid(), registrado_en = now();
    v_n := v_n + 1;
  end loop;
  update public.turnos_planta set borrador_mermas_en = now() where id = t.id;
  return jsonb_build_object('estado', 'ok', 'motivos', v_n);
end $$;

-- Borradores de los turnos de un día (para el cierre del día: vista previa del reparto).
create or replace function public.borrador_mermas_dia(p_linea uuid, p_fecha date)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.lee_planta() then raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501'; end if;
  return jsonb_build_object(
    'aplica', public.linea_cierre_dia(p_linea, p_fecha)
      and p_fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01'),
    'turnos', coalesce((select jsonb_agg(jsonb_build_object(
        'turno_id', t.id, 'guardado_en', t.borrador_mermas_en,
        'cantidades', coalesce((select jsonb_object_agg(b.motivo_id, b.cantidad) from public.mermas_borrador_turno b where b.turno_id = t.id), '{}'::jsonb))
        order by t.hora_inicio, t.abierto_en)
      from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- controles_cierre_turno: igual que J2b (20280404000100) + el borrador de mermas, que bloquea el cierre.
-- ---------------------------------------------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------------------------------------------
-- registrar_cierre_dia: igual que en producción (20280210000100) + pesaje (quién pesó, hora, misma persona) y reparto
-- de cada merma por el borrador de los jefes. Cambia la firma (p_pesaje al final): se quita la anterior.
-- ---------------------------------------------------------------------------------------------------------------
drop function if exists public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb);
create or replace function public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb, p_pesaje jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ln public.lineas_planta;
  c public.cierres_dia_planta;
  v_pin jsonb;
  v_turnos uuid[];
  v_env numeric[];
  v_envasado numeric := 0;
  v_silo text;
  v_disp numeric;
  v_merma jsonb;
  v_mermas jsonb := '[]';
  v_motivos uuid[] := '{}';
  mo public.motivos_planta;
  v_kg numeric;
  v_destino text;
  v_descarte numeric := 0; v_his numeric := 0; v_repro numeric := 0;
  v_salida numeric;
  v_partes numeric[];
  v_turnos_json jsonb := '[]';
  v_lotes jsonb := '{}';
  t public.turnos_planta;
  t_ancla public.turnos_planta;
  v_ev uuid;
  v_falta numeric; v_sale numeric; v_detalle jsonb;
  l record;
  lm public.lotes_producidos;
  i integer;
  v_nombre text;
  v_etapa uuid;
  v_medido numeric;
  v_fuente text;
  v_nota_consumo text;
  v_consumo numeric;
  v_fin_ultimo timestamptz;
  -- J3: borrador de mermas del jefe y pesaje del día.
  v_j3 boolean;
  v_borrador_ok boolean;
  v_pesos numeric[];
  v_suma numeric;
  v_por text;
  v_rep jsonb;
  v_merma_turno numeric[];
  v_peso_cons numeric[];
  v_mermas2 jsonb := '[]';
  v_pesado_por uuid;
  v_pesado_en timestamptz;
  v_misma boolean := false;
  w public.trabajadores;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if p_uid is null then raise exception 'Falta el identificador del cierre.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  select * into c from public.cierres_dia_planta where uid = p_uid;
  if c.id is not null then
    return jsonb_build_object('estado', 'repetido', 'cierre_id', c.id);
  end if;

  select * into ln from public.lineas_planta where id = p_linea;
  if ln.id is null then raise exception 'La línea no existe.'; end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then
    raise exception 'La línea «%» registra el consumo y las mermas en cada turno: no lleva cierre del día.', ln.nombre;
  end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then
    raise exception 'No se cierra un día que todavía no empezó.';
  end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;
  -- Producción · Fase 2: el cierre del día va después del fin del último turno de la línea.
  if public.control_activo('cierre_dia_tras_ultimo_turno') then
    v_fin_ultimo := public.fin_ultimo_turno(p_linea, p_fecha);
    if v_fin_ultimo is not null and now() < v_fin_ultimo then
      raise exception 'El último turno del día termina el % a las %: registre el cierre después.',
        to_char(v_fin_ultimo at time zone 'America/La_Paz', 'DD/MM'), to_char(v_fin_ultimo at time zone 'America/La_Paz', 'HH24:MI');
    end if;
  end if;

  -- Turnos del día, en orden de inicio: todos cerrados.
  for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha
            order by hora_inicio, abierto_en for update loop
    select nombre into v_nombre from public.turnos_plantilla where id = t.turno_id;
    if t.estado = 'abierto' then
      raise exception 'El turno % sigue abierto: ciérrelo antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t.correccion_hasta > now() then
      raise exception 'El turno % está en corrección: termine la corrección antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t_ancla.id is null then t_ancla := t; end if;
    v_turnos := v_turnos || t.id;
    v_env := v_env || coalesce((select sum(kg) from public.eventos_turno
                                 where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0);
    v_envasado := v_envasado + v_env[array_length(v_env, 1)];
    v_turnos_json := v_turnos_json || jsonb_build_object('turno_id', t.id, 'nombre', v_nombre,
                                                         'envasado_kg', v_env[array_length(v_env, 1)]);
  end loop;
  if t_ancla.id is null then
    raise exception 'El % no tiene turnos registrados en «%».', to_char(p_fecha, 'DD/MM'), ln.nombre;
  end if;

  -- Mermas del día por motivo.
  if p_mermas is null or jsonb_typeof(p_mermas) <> 'array' then raise exception 'Faltan las mermas del día.'; end if;
  for v_merma in select * from jsonb_array_elements(p_mermas) loop
    begin
      v_kg := round(nullif(v_merma ->> 'kg', '')::numeric, 1);
      select * into mo from public.motivos_planta where id = nullif(v_merma ->> 'motivo_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las mermas: revise lo que escribió.';
    end;
    continue when v_kg is null or v_kg = 0;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo then raise exception 'Elija el motivo de cada merma.'; end if;
    if v_kg < 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
    if mo.id = any (v_motivos) then raise exception 'El motivo «%» está dos veces.', mo.nombre; end if;
    v_motivos := v_motivos || mo.id;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    -- Fase 1: punto de rechazo (etapa de la línea); si no se indica, el punto por defecto del motivo.
    begin
      v_etapa := coalesce(nullif(v_merma ->> 'etapa_id', '')::uuid, mo.etapa_id);
    exception when data_exception then
      raise exception 'El punto de rechazo de «%» está mal escrito.', mo.nombre;
    end;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta e
                                            where e.id = v_etapa and e.linea_id = p_linea and e.activo) then
      if nullif(v_merma ->> 'etapa_id', '') is not null then
        raise exception 'El punto de rechazo de «%» no es una etapa activa de la línea.', mo.nombre;
      end if;
      v_etapa := null;  -- el punto por defecto del motivo es de otra línea: se deja sin punto
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'kg', v_kg,
                                               'etapa_id', v_etapa,
                                               'etapa', (select nombre from public.etapas_planta where id = v_etapa));
  end loop;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- J3: desde su fecha, el cierre lleva quién pesó y a qué hora; el peso de cada motivo se reparte entre los turnos según
  -- el borrador de cada jefe (si todos los turnos lo dejaron y el motivo tiene cantidades); si no, por lo envasado.
  v_j3 := p_fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01');
  if v_j3 or (p_pesaje is not null and jsonb_typeof(p_pesaje) = 'object') then
    begin
      v_pesado_por := nullif(p_pesaje ->> 'pesado_por', '')::uuid;
      v_pesado_en := nullif(p_pesaje ->> 'pesado_en', '')::timestamptz;
    exception when data_exception then
      raise exception 'Revise quién pesó y la hora del pesaje.';
    end;
    if v_pesado_por is null then raise exception 'Elija quién pesó las mermas del día.'; end if;
    select * into w from public.trabajadores where id = v_pesado_por and activo;
    if w.id is null then raise exception 'Quien pesó no está en Personal (o está inactivo).'; end if;
    if v_pesado_en is null then raise exception 'Anote la hora del pesaje.'; end if;
    if v_pesado_en > now() + interval '5 minutes' then raise exception 'La hora del pesaje no puede ser futura.'; end if;
    if v_pesado_en < (p_fecha::timestamp at time zone 'America/La_Paz') then
      raise exception 'La hora del pesaje es anterior al día que se cierra.';
    end if;
    -- Pesó y registra la misma persona: la cuenta que registra es la de quien pesó, o firma con el PIN de quien pesó.
    v_misma := (w.usuario_id is not null and w.usuario_id = auth.uid()) or (w.jefe_turno_id is not null and w.jefe_turno_id = p_jefe);
  end if;
  v_borrador_ok := v_j3 and not exists (select 1 from public.turnos_planta x where x.id = any (v_turnos) and x.borrador_mermas_en is null);
  v_merma_turno := array_fill(0::numeric, array[array_length(v_turnos, 1)]);
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    v_pesos := '{}'; v_suma := 0;
    if v_borrador_ok then
      for i in 1 .. array_length(v_turnos, 1) loop
        v_pesos := v_pesos || coalesce((select b.cantidad from public.mermas_borrador_turno b
                                         where b.turno_id = v_turnos[i] and b.motivo_id = (v_merma ->> 'motivo_id')::uuid), 0);
        v_suma := v_suma + v_pesos[i];
      end loop;
    end if;
    v_por := case when v_borrador_ok and v_suma > 0 then 'borrador' else 'envasado' end;
    if v_por = 'envasado' then v_pesos := v_env; end if;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_pesos);
    v_rep := '[]';
    for i in 1 .. array_length(v_turnos, 1) loop
      v_rep := v_rep || jsonb_build_object('turno_id', v_turnos[i], 'kg', v_partes[i],
                                           'cantidad', case when v_por = 'borrador' then v_pesos[i] end);
      if v_merma ->> 'destino' <> 'reproceso' then v_merma_turno[i] := v_merma_turno[i] + v_partes[i]; end if;
    end loop;
    v_mermas2 := v_mermas2 || (v_merma || jsonb_build_object('reparto_por', v_por, 'reparto', v_rep,
                   'unidad', public.unidad_borrador_merma(v_merma ->> 'destino')));
  end loop;
  v_mermas := v_mermas2;
  -- La soya que salió se reparte por lo que entró a cada turno: su envasado más su merma.
  v_peso_cons := '{}';
  for i in 1 .. array_length(v_turnos, 1) loop
    v_peso_cons := v_peso_cons || (v_env[i] + v_merma_turno[i]);
    v_turnos_json := jsonb_set(v_turnos_json, array[(i - 1)::text, 'merma_kg'], to_jsonb(v_merma_turno[i]));
  end loop;

  -- Fase 1: consumo medido (báscula de tolva o nivel del silo). Lo medido es lo que sale del silo.
  if p_consumo is not null and jsonb_typeof(p_consumo) = 'object' and nullif(p_consumo ->> 'kg', '') is not null then
    begin
      v_medido := round((p_consumo ->> 'kg')::numeric, 1);
    exception when data_exception then
      raise exception 'Los kg medidos de soya están mal escritos.';
    end;
    v_fuente := coalesce(nullif(p_consumo ->> 'fuente', ''), 'otro');
    if v_fuente not in ('tolva', 'nivel_silo', 'bascula', 'otro') then
      raise exception 'Indique de dónde sale la medición: báscula de tolva, nivel del silo, báscula u otra.';
    end if;
    v_nota_consumo := nullif(btrim(coalesce(p_consumo ->> 'nota', '')), '');
    if v_medido <= 0 or v_medido > 2000000 then raise exception 'Revise los kg medidos de soya.'; end if;
    if v_medido < v_salida then
      raise exception 'La soya medida (% kg) es menor que lo que salió del día (% kg entre envasado y mermas). Revise la medición o lo envasado.',
        translate(to_char(v_medido, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,');
    end if;
    if v_fuente = 'otro' and v_nota_consumo is null then
      raise exception 'Si la medición no es de la tolva ni del nivel del silo, escriba cómo se midió.';
    end if;
  elsif public.control_activo('cierre_dia_consumo_medido') then
    raise exception 'Anote los kg de soya que salieron del silo (báscula de tolva o nivel del silo): el cierre del día ya no se registra solo con lo envasado.';
  end if;
  v_consumo := coalesce(v_medido, v_salida);

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_consumo then
    raise exception 'El silo % tiene % kg de soya; lo que salió en el día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_consumo, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades,
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg,
                                         pesado_por, pesado_en, misma_persona_pesaje, reparto_por)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida end,
          v_pesado_por, v_pesado_en, v_misma, case when v_j3 then case when v_borrador_ok then 'borrador' else 'envasado' end end)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima',
            case when v_medido is null then 'Cierre del día (repartido)' else 'Cierre del día (medido, repartido)' end, c.id)
    returning id into v_ev;
    v_falta := v_partes[i];
    v_detalle := '[]';
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_ev, left('Cierre del día ' || to_char(p_fecha, 'DD/MM/YYYY'), 300));
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_lotes := jsonb_set(v_lotes, array[l.id::text],
                           jsonb_build_object('lote_id', l.id, 'codigo', l.codigo,
                                              'kg', coalesce((v_lotes -> l.id::text ->> 'kg')::numeric, 0) + v_sale));
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo,
        translate(to_char(v_falta, 'FM999,999,990.0'), ',.', '.,');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_ev;
  end loop;
  update public.cierres_dia_planta
     set lotes = coalesce((select jsonb_agg(x order by x ->> 'codigo') from jsonb_each(v_lotes) e(k, x)), '[]')
   where id = c.id;

  -- Mermas repartidas por turno; las que van a silo forman un lote del día (anclado al primer turno).
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    select * into mo from public.motivos_planta where id = (v_merma ->> 'motivo_id')::uuid;
    select array_agg((x ->> 'kg')::numeric order by o) into v_partes
      from jsonb_array_elements(v_merma -> 'reparto') with ordinality q(x, o);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id,
              case when v_merma ->> 'reparto_por' = 'borrador' then 'Cierre del día (repartido por borrador)' else 'Cierre del día (repartido)' end,
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'reparto_por', c.reparto_por, 'misma_persona_pesaje', v_misma,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida end,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

-- ---------------------------------------------------------------------------------------------------------------
-- aprobar_cierre_dia: igual que en producción + pesó y registró la misma persona → gerencia o administrador.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.aprobar_cierre_dia(p_cierre uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cierres_dia_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  ln public.lineas_planta;
  v_consumo numeric;
  v_pct numeric;
  v_rend numeric;
  v_aviso text;
begin
  if not (v_admin or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día (gerencia, si pesó y registró la misma persona).' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  -- J3: si pesó y registró la misma persona, lo aprueba gerencia o el administrador; gerencia aprueba solo esos días.
  if coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('gerencia')) then
    raise exception 'Pesó y registró la misma persona: este día lo aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  if not coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Gerencia aprueba solo los días que pesó y registró la misma persona: este lo aprueba producción.' using errcode = '42501';
  end if;
  if c.estado = 'aprobado' then raise exception 'El cierre del día ya está aprobado.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día está anulado: registre uno nuevo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha
               and (estado = 'abierto' or correccion_hasta > now())) then
    raise exception 'Hay un turno del día abierto o en corrección: termínelo antes de aprobar.';
  end if;
  -- Como en los turnos: quien registró el día (el cierre o alguno de sus turnos) no lo aprueba; el administrador sí, con motivo.
  v_propio := c.registrado_por = auth.uid()
           or exists (select 1 from public.turnos_planta t
                       where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));
  if v_propio and not v_admin then
    raise exception 'Usted registró este día: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este día: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este día: lo aprueba otra persona.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: la misma tolerancia que el turno, con la del día de la línea.
  if public.control_activo('cierre_dia_tolerancia') then
    select * into ln from public.lineas_planta where id = c.linea_id;
    v_consumo := coalesce(c.consumo_medido_kg, c.salida_kg);
    if c.merma_no_explicada_kg is not null and v_consumo > 0 then
      v_pct := round(c.merma_no_explicada_kg * 100.0 / v_consumo, 2);
      if v_pct > coalesce(ln.tolerancia_dia_pct, 1.5) then
        v_aviso := 'Merma no explicada ' || public.pct_texto(v_pct) || ' (tolerancia del día ' || public.pct_texto(coalesce(ln.tolerancia_dia_pct, 1.5)) || ')';
      end if;
    end if;
    if v_consumo > 0 and (ln.rendimiento_min_pct is not null or ln.rendimiento_max_pct is not null) then
      v_rend := round(c.envasado_kg * 100.0 / v_consumo, 2);
      if v_rend < coalesce(ln.rendimiento_min_pct, 0) or v_rend > coalesce(ln.rendimiento_max_pct, 100) then
        v_aviso := coalesce(v_aviso || '; ', '') || 'Rendimiento ' || public.pct_texto(v_rend) || ' fuera del rango de la línea';
      end if;
    end if;
    if v_aviso is not null and coalesce(length(v_motivo), 0) < 5 then
      raise exception '%: escriba el motivo para aprobar el día.', v_aviso;
    end if;
  end if;

  update public.cierres_dia_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo_aprobacion = case when v_propio or v_aviso is not null then left(v_motivo, 300) end
   where id = c.id;
  insert into public.turnos_historial (turno_id, accion, motivo)
  select id, case when v_propio or v_aviso is not null then 'aprobado_con_motivo' else 'aprobado' end,
         case when v_propio or v_aviso is not null then left(case when v_propio then 'Aprobación propia (cierre del día): ' else 'Cierre del día: ' end
           || coalesce(v_aviso || '. ', '') || v_motivo, 300) end
    from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), aprobado_fuera_tolerancia = v_aviso is not null,
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
end $function$;

revoke execute on function public.unidad_borrador_merma(text), public.motivos_borrador_linea(uuid),
  public.borrador_mermas_turno(uuid), public.guardar_borrador_mermas(uuid, jsonb), public.borrador_mermas_dia(uuid, date),
  public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb) from public, anon;
revoke execute on function public.motivos_borrador_linea(uuid) from authenticated;
grant execute on function public.unidad_borrador_merma(text), public.borrador_mermas_turno(uuid),
  public.guardar_borrador_mermas(uuid, jsonb), public.borrador_mermas_dia(uuid, date),
  public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb) to authenticated;
