-- Producción · Fase 2: controles de turno, parte diario y cierre del día.
--
-- Informe de revisión del módulo de producción (13/12/2026), fase 2. Base de Yacuiba.
-- Todo control que puede detener la planta va detrás de un interruptor de controles_produccion
-- (fase 1), APAGADO por defecto: con todo apagado, la planta funciona como antes, salvo que
-- cada evento guarda su hora real y que la ficha del turno muestra las alertas (solo aviso).
--
--  1. Umbrales: controles_produccion.valor (horas, %, minutos) y fijar_valor_control_produccion.
--  2. Hora real de cada evento: eventos_turno.ocurrido_en (la hora de carga es registrado_en).
--     registrar_evento_turno acepta 'hora_real' ('HH:MM'); un registro tardío pide nota con el
--     control eventos_hora_real encendido.
--  3. alertas_turno: duración fuera de mínimo y máximo, consumo sobre capacidad × horas × margen,
--     eventos cargados tarde. Con su control encendido, cada alerta pide motivo para aprobar.
--  4. aprobar_turno: alertas con motivo; con aprobacion_otra_persona nadie aprueba lo que registró
--     (tampoco el administrador).
--  5. aprobar_parte_diario: con parte_diario_mismas_reglas, las mismas tolerancias que el turno y
--     sin aprobar los turnos de las líneas con cierre del día (esos van con su cierre).
--  6. registrar_cierre_dia: con cierre_dia_tras_ultimo_turno, solo después del fin del último turno.
--  7. aprobar_cierre_dia: con cierre_dia_tolerancia, merma no explicada sobre la tolerancia del día
--     o rendimiento fuera del rango de la línea piden motivo; aprobación por otra persona.
--  8. registrar_recepcion: con mp_cuarentena_laboratorio, la soya recibida entra en análisis hasta
--     que calidad la libera (decidir_lote).
--
-- Reversión: supabase/revertir/20280211000100_produccion_f2_controles.sql

-- 1. Umbrales -------------------------------------------------------------------------------------
alter table public.controles_produccion add column if not exists valor numeric;
alter table public.controles_produccion add column if not exists unidad text;
alter table public.controles_produccion_historial add column if not exists valor numeric;
alter table public.controles_produccion_historial alter column activo drop not null;

create or replace function public.control_valor(p_clave text, p_defecto numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select valor from public.controles_produccion where clave = p_clave), p_defecto)
$$;
revoke execute on function public.control_valor(text, numeric) from public, anon;
grant execute on function public.control_valor(text, numeric) to authenticated;

create or replace function public.fijar_valor_control_produccion(p_clave text, p_valor numeric, p_motivo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  c public.controles_produccion;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia los umbrales de producción.' using errcode = '42501';
  end if;
  select * into c from public.controles_produccion where clave = p_clave for update;
  if c.clave is null then raise exception 'Ese control no existe.'; end if;
  if c.unidad is null then raise exception 'Ese control no lleva un valor.'; end if;
  if p_valor is null or p_valor < 0 or p_valor > 100000 then raise exception 'Escriba un valor entre 0 y 100.000.'; end if;
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (queda en el historial).'; end if;
  if c.valor = p_valor then return jsonb_build_object('estado', 'sin_cambio'); end if;
  update public.controles_produccion set valor = round(p_valor, 2), actualizado_por = auth.uid(), actualizado_en = now()
   where clave = p_clave;
  insert into public.controles_produccion_historial (clave, activo, valor, motivo)
  values (p_clave, null, round(p_valor, 2), left(v_motivo, 300));
  return jsonb_build_object('estado', 'ok');
end $$;
revoke execute on function public.fijar_valor_control_produccion(text, numeric, text) from public, anon;
grant execute on function public.fijar_valor_control_produccion(text, numeric, text) to authenticated;

insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, valor, unidad) values
 ('turno_duracion_min_h', 'Turno demasiado corto',
  'Un turno que duró menos de estas horas (de la apertura al cierre) muestra una alerta; encendido, pide motivo para aprobarlo.', 2, '12', 4, 'h'),
 ('turno_duracion_max_h', 'Turno demasiado largo',
  'Un turno que duró más de estas horas muestra una alerta; encendido, pide motivo para aprobarlo.', 2, '12', 14, 'h'),
 ('turno_capacidad_margen_pct', 'Consumo sobre la capacidad de la línea',
  'Alerta si el consumo de soya del turno pasa la capacidad de la línea × horas del turno × (1 + este %). Encendido, pide motivo.', 2, '13', 10, '%'),
 ('eventos_hora_real', 'Registros tardíos',
  'Un evento cargado más de estos minutos después de su hora real es tardío: pide nota al registrarlo y motivo para aprobar el turno.', 2, '14', 120, 'min'),
 ('aprobacion_otra_persona', 'Aprueba otra persona',
  'Nadie aprueba un turno o un cierre del día que registró, tampoco el administrador.', 2, '10', null, null),
 ('parte_diario_mismas_reglas', 'Parte diario con las reglas del turno',
  'El parte diario no aprueba turnos fuera de tolerancia o con alertas (se aprueban por separado, con motivo) ni los turnos de líneas con cierre del día.', 2, '15', null, null),
 ('cierre_dia_tras_ultimo_turno', 'Cierre del día después del último turno',
  'El cierre del día se registra solo después de la hora de fin del último turno de la línea.', 2, '16', null, null),
 ('cierre_dia_tolerancia', 'Cierre del día con tolerancia',
  'El cierre del día con merma no explicada sobre la tolerancia del día de la línea, o rendimiento fuera de su rango, se aprueba solo con motivo.', 2, '15, 17', null, null),
 ('mp_cuarentena_laboratorio', 'Soya en cuarentena hasta laboratorio',
  'La soya recibida entra «en análisis» y no se consume hasta que calidad la libera.', 2, '19', null, null)
on conflict (clave) do nothing;

CREATE OR REPLACE FUNCTION public.controles_produccion_lista()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.opera_planta() then
    raise exception 'Sin permiso para ver los controles de producción.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'clave', c.clave, 'nombre', c.nombre, 'descripcion', c.descripcion, 'fase', c.fase,
             'hallazgos', c.hallazgos, 'activo', c.activo, 'valor', c.valor, 'unidad', c.unidad, 'actualizado_en', c.actualizado_en,
             'ultimo', (select jsonb_build_object('activo', h.activo, 'valor', h.valor, 'motivo', h.motivo, 'en', h.en,
                                                   'por', (select nombre from public.usuarios where id = h.por))
                          from public.controles_produccion_historial h where h.clave = c.clave order by h.en desc limit 1))
           order by c.fase, c.nombre)
      from public.controles_produccion c), '[]');
end $function$;

-- 2. Hora real ------------------------------------------------------------------------------------
alter table public.eventos_turno add column if not exists ocurrido_en timestamptz;
comment on column public.eventos_turno.ocurrido_en is
  'Hora real del hecho (fase 2). registrado_en es la hora de carga. Nulo en eventos anteriores: se toma registrado_en.';

-- 'HH:MM' de La Paz → la última vez que fue esa hora, sin pasar de ahora.
create or replace function public.hora_real_evento(p_hora text)
returns timestamptz language plpgsql stable set search_path = public as $$
declare v timestamptz;
begin
  if p_hora is null or btrim(p_hora) = '' then return null; end if;
  if btrim(p_hora) !~ '^([01]?[0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception 'Escriba la hora real como 09:15.';
  end if;
  v := (((now() at time zone 'America/La_Paz')::date + btrim(p_hora)::time) at time zone 'America/La_Paz');
  if v > now() + interval '5 minutes' then v := v - interval '1 day'; end if;
  return v;
end $$;
revoke execute on function public.hora_real_evento(text) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text; v_destino text;
  v_previo uuid;
  v_ptipo text; v_ini timestamptz; v_fin timestamptz;
  v_id uuid;
  v_silo_codigo text;
  v_disponible numeric;
  v_falta numeric;
  v_sale numeric;
  v_detalle jsonb := '[]';
  mo public.motivos_planta;
  v_rechazo text;
  lm public.lotes_producidos;
  l record;
  v_ocurrido timestamptz;
  v_tardio_min numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_tipo := p_evento ->> 'tipo';
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_etapa := nullif(p_evento ->> 'etapa_id', '')::uuid;
    v_equipo := nullif(p_evento ->> 'equipo_id', '')::uuid;
    v_motivo := nullif(p_evento ->> 'motivo_id', '')::uuid;
    v_minutos := nullif(p_evento ->> 'minutos', '')::numeric::integer;
    v_valor := round(nullif(p_evento ->> 'valor', '')::numeric, 1);
    v_estimada := coalesce(nullif(p_evento ->> 'estimada', '')::boolean, false);
    v_nota := nullif(btrim(coalesce(p_evento ->> 'nota', '')), '');
    v_destino := nullif(p_evento ->> 'destino', '');
    v_ocurrido := public.hora_real_evento(p_evento ->> 'hora_real');
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;

  -- Envío repetido desde la tableta (también dos envíos al mismo tiempo): no se registra dos veces.
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  -- Producción · Fase 2: hora real del hecho (la hora de carga es registrado_en).
  if v_ocurrido is not null then
    if v_ocurrido < t.abierto_en - interval '1 hour' then
      raise exception 'La hora real (%) es anterior a la apertura del turno.', to_char(v_ocurrido at time zone 'America/La_Paz', 'HH24:MI');
    end if;
    v_tardio_min := public.control_valor('eventos_hora_real', 120);
    if public.control_activo('eventos_hora_real') and now() - v_ocurrido > make_interval(mins => v_tardio_min::integer)
       and coalesce(length(v_nota), 0) < 5 then
      raise exception 'Este registro es tardío (más de % min después de la hora real): escriba en la nota por qué se carga tarde.', v_tardio_min::integer;
    end if;
  end if;

  if v_tipo = 'consumo' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que salen del silo.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
    if v_clase is null or v_clase not in ('materia_prima', 'aditivo', 'subproducto') then
      raise exception 'Indique si es soya, aditivo o subproducto.';
    end if;
    select codigo into v_silo_codigo from public.silos where id = v_silo and activo;
    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;

    if v_lote is not null then
      -- Lote elegido a mano.
      select * into l from public.lotes_producidos where id = v_lote and silo_id = v_silo for update;
      if l.id is null or l.clase <> v_clase then raise exception 'Ese lote no está en el silo %.', v_silo_codigo; end if;
      if l.estado <> 'liberado' then
        raise exception 'El lote % no está liberado (%): no se consume.', l.codigo,
          case l.estado when 'en_analisis' then 'en cuarentena' when 'rechazado' then 'rechazado' else l.estado end;
      end if;
      if l.saldo_kg < v_kg then
        raise exception 'El lote % tiene % kg: no alcanza para % kg.', l.codigo, replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    else
      -- Se bloquean los lotes antes de sumar: dos consumos a la vez no sacan más de lo que hay.
      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0
               order by id for update) q;
      if v_disponible < v_kg then
        raise exception 'El silo % tiene % kg disponibles para consumir; no alcanza para % kg.', v_silo_codigo, replace(to_char(v_disponible, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    end if;

    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, clase, nota)
    values (t.id, v_uid, 'consumo', v_kg, v_silo, v_lote, v_clase, v_nota)
    returning id into v_id;

    -- El más antiguo primero (o solo el elegido).
    v_falta := v_kg;
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where (v_lote is not null and id = v_lote)
                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_id, 'Consumo turno ' || t.fecha);
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo_codigo, replace(to_char(v_falta, 'FM999,999,990'), ',', '.');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;

  elsif v_tipo = 'merma' then
    if v_kg is null or v_kg <= 0 or v_kg > 50000 then raise exception 'Escriba los kg de la merma (hasta 50.000).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'merma' and activo) then
      raise exception 'Elija el motivo de la merma.';
    end if;
    -- M1: el grupo sale siempre del motivo (descarte, his_ext, partido o reproceso); el destino
    -- que mande la pantalla se ignora.
    select * into mo from public.motivos_planta where id = v_motivo;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota, destino)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota, v_destino)
    returning id into v_id;
    -- M2: si el motivo tiene silo (HIS-EXT o descarte), la merma entra a ese silo como lote del turno.
    -- En el descarte el silo es opcional: el jefe puede elegir otro silo de descarte o «No entra a silo»
    -- (silo_id vacío). Sin la clave silo_id se usa el del motivo.
    if v_destino = 'descarte' and p_evento ? 'silo_id' then
      mo.producto_id := coalesce(mo.producto_id, (select id from public.productos where codigo = 'SP-DES'));
      if v_silo is not null and not exists (select 1 from public.silos where id = v_silo and activo and producto_id = mo.producto_id) then
        raise exception 'Ese silo no guarda descarte: elija un silo de descarte o «No entra a silo».';
      end if;
      mo.silo_id := v_silo;
    end if;
    if mo.silo_id is not null and mo.producto_id is not null then
      lm := public.merma_a_silo(t, mo, v_kg, v_id);
    end if;

  elsif v_tipo = 'parada' then
    -- T2c: hora de inicio y de fin (el fin puede quedar vacío: la línea sigue parada) y tipo.
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    v_ptipo := coalesce(nullif(p_evento ->> 'parada_tipo', ''), 'no_planificada');
    if v_ptipo not in ('planificada', 'no_planificada', 'externa') then raise exception 'Elija el tipo de parada.'; end if;
    if nullif(p_evento ->> 'inicio', '') is not null then
      v_ini := public.hora_en_turno(t, p_evento ->> 'inicio');
      if nullif(p_evento ->> 'fin', '') is not null then v_fin := public.hora_en_turno(t, p_evento ->> 'fin'); end if;
    else
      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
      if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
      if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
      v_fin := date_trunc('minute', least(now(), coalesce(t.cerrado_en, now())));
      v_ini := greatest(v_fin - v_minutos * interval '1 minute', date_trunc('minute', t.abierto_en));
    end if;
    perform public.validar_parada(t, null, v_ini, v_fin);
    v_minutos := case when v_fin is not null then round(extract(epoch from v_fin - v_ini) / 60)::integer end;
    if v_fin is not null and v_minutos < 10 then
      raise exception 'Se registran paradas de 10 minutos o más (esta dura % min).', v_minutos;
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin, parada_tipo)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota, v_ini, v_fin, v_ptipo)
    returning id into v_id;

  elsif v_tipo = 'humedad' then
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Elija la etapa donde midió la humedad.';
    end if;
    if v_valor is null or v_valor < 2 or v_valor > 30 then raise exception 'La humedad va de 2 a 30 %%.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, nota)
    values (t.id, v_uid, 'humedad', v_etapa, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'energia' then
    if not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and medidor_energia) then
      raise exception 'Elija un equipo de esta línea con medidor de energía.';
    end if;
    if v_valor is null or v_valor < 0 then raise exception 'Escriba la lectura del medidor.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, valor, nota)
    values (t.id, v_uid, 'energia', v_equipo, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'nota' then
    if v_nota is null or length(v_nota) < 2 then raise exception 'Escriba la nota.'; end if;
    if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, nota)
    values (t.id, v_uid, 'nota', v_nota)
    returning id into v_id;

  else
    raise exception 'Tipo de evento no válido.';
  end if;

  update public.eventos_turno set ocurrido_en = coalesce(v_ocurrido, registrado_en) where uid = v_uid;
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id);
end $function$;

-- 3. Alertas del turno ----------------------------------------------------------------------------
create or replace function public.alertas_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  v_alertas jsonb := '[]';
  v_pide boolean := false;
  v_horas numeric;
  v_min numeric := public.control_valor('turno_duracion_min_h', 4);
  v_max numeric := public.control_valor('turno_duracion_max_h', 14);
  v_margen numeric := public.control_valor('turno_capacidad_margen_pct', 10);
  v_tardio numeric := public.control_valor('eventos_hora_real', 120);
  v_hi time; v_hf time;
  v_horas_turno numeric;
  v_consumo numeric;
  v_tope numeric;
  v_tardios integer;
begin
  if not (public.opera_planta() or public.es_personal()) then
    raise exception 'Sin permiso para ver las alertas del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;

  -- Duración real (no aplica a un turno cargado tarde, que se abre y cierra de una vez).
  if t.cerrado_en is not null and not coalesce(t.registro_tardio, false) then
    v_horas := round(extract(epoch from (t.cerrado_en - t.abierto_en)) / 3600.0, 2);
    if v_horas < v_min or v_horas > v_max then
      v_alertas := v_alertas || jsonb_build_object('clave', case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end,
        'texto', 'El turno duró ' || replace(to_char(v_horas, 'FM990.0'), '.', ',') || ' h (' ||
                 case when v_horas < v_min then 'mínimo ' || replace(to_char(v_min, 'FM990.##'), '.', ',')
                      else 'máximo ' || replace(to_char(v_max, 'FM990.##'), '.', ',') end || ' h)');
      v_pide := v_pide or public.control_activo(case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end);
    end if;
  end if;

  -- Consumo de soya ≤ capacidad × horas del turno × (1 + margen).
  select coalesce(t.hora_inicio, p.hora_inicio), coalesce(t.hora_fin, p.hora_fin) into v_hi, v_hf
    from public.turnos_plantilla p where p.id = t.turno_id;
  if v_hi is not null and v_hf is not null then
    v_horas_turno := extract(epoch from (v_hf - v_hi)) / 3600.0;
    if v_horas_turno <= 0 then v_horas_turno := v_horas_turno + 24; end if;
  end if;
  if ln.capacidad_kg_h is not null and ln.capacidad_kg_h > 0 and v_horas_turno is not null then
    select coalesce(sum(kg), 0) into v_consumo from public.eventos_turno
     where turno_id = t.id and tipo = 'consumo' and clase = 'materia_prima' and anulado_en is null;
    v_tope := round(ln.capacidad_kg_h * v_horas_turno * (1 + v_margen / 100.0), 1);
    if v_consumo > v_tope then
      v_alertas := v_alertas || jsonb_build_object('clave', 'turno_capacidad_margen_pct',
        'texto', 'Consumo de soya ' || replace(to_char(v_consumo, 'FM999G999G990'), ',', '.') || ' kg: pasa la capacidad de la línea (' ||
                 replace(to_char(v_tope, 'FM999G999G990'), ',', '.') || ' kg en ' || replace(to_char(v_horas_turno, 'FM990.#'), '.', ',') || ' h con margen)');
      v_pide := v_pide or public.control_activo('turno_capacidad_margen_pct');
    end if;
  end if;

  -- Eventos cargados tarde: más de N minutos después de su hora real, o después del cierre.
  select count(*) into v_tardios from public.eventos_turno e
   where e.turno_id = t.id and e.anulado_en is null and not coalesce(e.asiento_estimado, false)
     and ((e.ocurrido_en is not null and e.registrado_en - e.ocurrido_en > make_interval(mins => v_tardio::integer))
          or (t.cerrado_en is not null and e.registrado_en > t.cerrado_en + interval '5 minutes' and e.cierre_dia_id is null));
  if v_tardios > 0 then
    v_alertas := v_alertas || jsonb_build_object('clave', 'eventos_hora_real',
      'texto', v_tardios || case when v_tardios = 1 then ' registro cargado tarde' else ' registros cargados tarde' end ||
               ' (más de ' || v_tardio::integer || ' min después de la hora real o después del cierre)');
    v_pide := v_pide or public.control_activo('eventos_hora_real');
  end if;

  return jsonb_build_object('alertas', v_alertas, 'pide_motivo', v_pide,
                            'texto', (select string_agg(a ->> 'texto', '; ') from jsonb_array_elements(v_alertas) a));
end $$;
revoke execute on function public.alertas_turno(uuid) from public, anon;
grant execute on function public.alertas_turno(uuid) to authenticated;

-- 4. Aprobar turno ------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.aprobar_turno(p_turno uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  d jsonb;
  r jsonb;
  v_fuera boolean;
  v_rend boolean;
  a jsonb;
  v_alerta boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_propio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- Turnos · E1: en una línea con cierre del día, los turnos se aprueban juntos con el cierre.
  if public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Este turno se aprueba junto con el Cierre del día del %.', to_char(t.fecha, 'DD/MM');
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  -- Turnos · E0: el ADMINISTRADOR sí puede aprobar lo que registró, con motivo (queda en el historial).
  v_propio := public.registro_turno(t.id);
  if v_propio and not v_admin then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: con el control encendido, ni el administrador aprueba lo que registró.
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este turno: lo aprueba otra persona.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este turno: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  -- Etapa 2 (costo por tonelada): en una línea con rango de rendimiento, un rendimiento fuera del rango, o un
  -- turno con consumo y sin ninguna merma, se aprueba solo con motivo (como la diferencia fuera de tolerancia).
  r := public.rendimiento_turno(t.id);
  v_rend := coalesce((r ->> 'pide_motivo')::boolean, false);
  if v_rend and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', r ->> 'aviso';
  end if;
  -- Producción · Fase 2: alertas (duración, capacidad, registros tardíos) con su control encendido.
  a := public.alertas_turno(t.id);
  v_alerta := coalesce((a ->> 'pide_motivo')::boolean, false);
  if v_alerta and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', a ->> 'texto';
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera or v_rend or v_alerta,
         motivo_aprobacion = case when v_fuera or v_rend or v_alerta or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_rend or v_alerta or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_rend or v_alerta or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end
            || case when v_alerta then 'Alertas: ' || (a ->> 'texto') || '. ' else '' end
            || case when v_rend then 'Rendimiento ' || coalesce(public.pct_texto((r ->> 'rendimiento_pct')::numeric), 'sin dato') || ': ' else '' end
            || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $function$;

-- 5. Parte diario -------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.aprobar_parte_diario(p_fecha date, p_novedades text[], p_metas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nov text[];
  v_abiertos integer;
  v_turnos integer;
  v_aprobados integer;
  p public.partes_diarios;
  v_propios text;
  v_error text;
  v_rend text;
  v_reglas boolean := public.control_activo('parte_diario_mismas_reglas');
  v_fuera text;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el parte diario.' using errcode = '42501';
  end if;
  select coalesce(array_agg(btrim(x) order by o), '{}') into v_nov
    from unnest(coalesce(p_novedades, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '';
  if cardinality(v_nov) > 3 then raise exception 'Son hasta tres novedades.'; end if;
  if exists (select 1 from unnest(v_nov) x where length(x) > 300) then
    raise exception 'Cada novedad va hasta 300 letras.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is not null and p.estado = 'aprobado' then raise exception 'El parte de ese día ya está aprobado.'; end if;
  select count(*), count(*) filter (where estado = 'abierto') into v_turnos, v_abiertos
    from public.turnos_planta where fecha = p_fecha;
  if v_turnos = 0 then raise exception 'No hay turnos ese día.'; end if;
  if v_abiertos > 0 then
    raise exception 'Hay % turno% abierto%: ciérrelo% antes de aprobar el día.',
      v_abiertos, case when v_abiertos = 1 then '' else 's' end, case when v_abiertos = 1 then '' else 's' end,
      case when v_abiertos = 1 then '' else 's' end;
  end if;

  -- T2a: un turno en corrección no se aprueba hasta que termine la corrección.
  if exists (select 1 from public.turnos_planta where fecha = p_fecha and correccion_hasta > now()) then
    raise exception 'Hay un turno en corrección ese día: termine la corrección antes de aprobar el día.';
  end if;

  -- T1a: aprobar el día aprueba sus turnos cerrados: las mismas reglas que aprobar_turno.
  select string_agg(l.nombre || ' · ' || tp.nombre, ', ') into v_propios
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.fecha = p_fecha and t.estado = 'cerrado' and public.registro_turno(t.id);
  if v_propios is not null then
    raise exception 'Usted registró %: otra persona de producción aprueba el día.', v_propios using errcode = '42501';
  end if;
  select string_agg(b ->> 'linea', ', ') into v_error
    from jsonb_array_elements(public.balance_dia(p_fecha)) b where b ->> 'semaforo' = 'error_datos';
  if v_error is not null then
    raise exception 'El balance de % tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar el día.', v_error;
  end if;

  -- Etapa 2: un turno con el rendimiento por revisar se aprueba solo, con su motivo (aprobar_turno).
  select string_agg(l.nombre || ' · ' || tp.nombre || ' (' || (public.rendimiento_turno(t.id) ->> 'aviso') || ')', ', ') into v_rend
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    join public.turnos_plantilla tp on tp.id = t.turno_id
   where t.fecha = p_fecha and t.estado = 'cerrado'
     and coalesce((public.rendimiento_turno(t.id) ->> 'pide_motivo')::boolean, false);
  if v_rend is not null then
    raise exception 'Revise el rendimiento de %: apruebe ese turno por separado, con motivo, antes de aprobar el día.', v_rend;
  end if;

  -- Producción · Fase 2: con el control encendido, las mismas tolerancias que el turno.
  if v_reglas then
    select string_agg(l.nombre || ' · ' || tp.nombre, ', ') into v_fuera
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      join public.turnos_plantilla tp on tp.id = t.turno_id
     where t.fecha = p_fecha and t.estado = 'cerrado' and not public.linea_cierre_dia(t.linea_id, t.fecha)
       and (coalesce((public.diferencia_turno(t.id) ->> 'fuera')::boolean, false)
            or coalesce((public.alertas_turno(t.id) ->> 'pide_motivo')::boolean, false));
    if v_fuera is not null then
      raise exception 'El turno % está fuera de tolerancia o tiene alertas: apruébelo por separado, con motivo, antes de aprobar el día.', v_fuera;
    end if;
  end if;

  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now()
   where fecha = p_fecha and estado = 'cerrado'
     and not (v_reglas and public.linea_cierre_dia(linea_id, fecha));
  get diagnostics v_aprobados = row_count;

  insert into public.partes_diarios (fecha, estado, novedades, copia, aprobado_por, aprobado_en)
  values (p_fecha, 'aprobado', v_nov,
          jsonb_build_object('lineas', public.balance_dia(p_fecha), 'metas', coalesce(p_metas, '{}'), 'turnos', v_turnos),
          auth.uid(), now())
  on conflict (fecha) do update
    set estado = 'aprobado', novedades = excluded.novedades, copia = excluded.copia,
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en;
  return jsonb_build_object('turnos_aprobados', v_aprobados);
end $function$;

-- 6. Cierre del día después del último turno ----------------------------------------------------
-- Fin del último turno de la línea ese día: plantillas activas de la línea (o generales si la línea
-- no tiene propias) y los turnos ya abiertos; un turno que cruza la medianoche termina al día siguiente.
create or replace function public.fin_ultimo_turno(p_linea uuid, p_fecha date)
returns timestamptz language sql stable security definer set search_path = public as $$
  with h as (
    select hora_inicio, hora_fin from public.turnos_plantilla
     where activo and (linea_id = p_linea
           or (linea_id is null and not exists (select 1 from public.turnos_plantilla x where x.activo and x.linea_id = p_linea)))
    union all
    select hora_inicio, hora_fin from public.turnos_planta
     where linea_id = p_linea and fecha = p_fecha and hora_inicio is not null and hora_fin is not null
  )
  select max(((p_fecha + case when hora_fin <= hora_inicio then 1 else 0 end) + hora_fin) at time zone 'America/La_Paz') from h
$$;
revoke execute on function public.fin_ultimo_turno(uuid, date) from public, anon;
grant execute on function public.fin_ultimo_turno(uuid, date) to authenticated;

CREATE OR REPLACE FUNCTION public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb)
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
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida end)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_env);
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
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_env);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id, 'Cierre del día (repartido)',
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida end,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

-- 7. Aprobar cierre del día ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.aprobar_cierre_dia(p_cierre uuid, p_motivo text DEFAULT NULL::text)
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
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día.' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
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

-- 8. Soya en cuarentena hasta laboratorio --------------------------------------------------------
CREATE OR REPLACE FUNCTION public.registrar_recepcion(p_datos jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(public.tipo_recepcion_normal(p_datos ->> 'tipo'), 'materia_prima');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_proveedor uuid := coalesce(nullif(p_datos ->> 'proveedor_id', ''), nullif(p_datos ->> 'productor_id', ''))::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := round((p_datos ->> 'bruto_kg')::numeric, 1);
  v_tara numeric := round((p_datos ->> 'tara_kg')::numeric, 1);
  v_humedad numeric := round((p_datos ->> 'humedad_pct')::numeric, 1);
  v_impurezas numeric := round(nullif(p_datos ->> 'impurezas_pct', '')::numeric, 1);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_bruto_min numeric;
  v_hum_min numeric;
  v_motivo text;
  v_previa uuid;
  v_version uuid;
  p public.productos;
  s public.silos;
  v_lote uuid;
  v_id uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;

  -- 3. El mismo envío repetido (corte de señal, doble clic) devuelve la recepción ya registrada.
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    select id into v_previa from public.recepciones_planta where uid = v_uid;
    if v_previa is not null then return v_previa; end if;
  end if;

  if v_tipo not in ('materia_prima', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija un proveedor activo de materia prima.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material <> (case v_tipo when 'materia_prima' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'materia_prima' then 'Elija el tipo de materia prima.' else 'Elija el tipo de aditivo.' end;
  end if;
  -- El silo se bloquea: dos recepciones al mismo silo no se cruzan.
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  -- 9. Límites por tipo.
  v_bruto_min := case v_tipo when 'materia_prima' then 1000 else 100 end;
  v_hum_min := case v_tipo when 'materia_prima' then 5 else 2 end;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 75000 then
    raise exception 'El peso bruto debe estar entre % y 75.000 kg.', case v_tipo when 'materia_prima' then '1.000' else '100' end;
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < v_hum_min or v_humedad > 30 then
    raise exception 'La humedad debe estar entre % y 30 %%.', v_hum_min;
  end if;
  if v_tipo = 'materia_prima' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  -- 2 y 6. Neto con los pesos ya redondeados; el descuento nunca pasa del neto.
  v_neto := v_bruto - v_tara;
  v_dh := public.descuento_tabla(v_producto, 'humedad', v_humedad);
  v_di := public.descuento_tabla(v_producto, 'impurezas', v_impurezas);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when v_tipo = 'materia_prima' and v_humedad > v_hb then v_neto * (v_humedad - v_hb) / (100 - v_hb)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when v_tipo = 'materia_prima' and v_impurezas > v_ib then v_neto * (v_impurezas - v_ib) / 100
                 else 0 end;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = v_producto order by version desc limit 1;

  -- 8. Código con año, sin choques: un solo número a la vez por día.
  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := coalesce(v_codigo, public.sugerir_codigo_recepcion(v_producto, v_dia));
  if v_codigo !~ '^[A-Z0-9][A-Z0-9./-]{0,39}$' then
    raise exception 'El número de lote solo admite letras, números, punto, guion y barra (hasta 40).';
  end if;
  if exists (select 1 from public.lotes_producidos where codigo = v_codigo) then
    raise exception 'Ya existe el lote %. Deje el número vacío para que el sistema lo asigne.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', case when v_tipo = 'materia_prima' and not public.control_activo('mp_cuarentena_laboratorio') then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case v_tipo when 'materia_prima' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  insert into public.recepciones_planta (uid, tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, descuento_humedad_pct, descuento_impurezas_pct, descuentos_version_id, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), v_hb, v_ib,
          least(round(v_kg_h + v_kg_i, 1), v_neto), v_dh, v_di, v_version,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $function$;

