-- Producción · Revisión y aprobación del turno (encargo B, registro guiado del 13/12/2026, observaciones 31-43).
--
-- Ronald aprobó un turno de harina con datos imposibles (horómetro de 1,0 h en un turno de 21 min, OEE 104 %).
-- Esta migración:
--  1. Una sola duración del turno: de «la línea corrió desde» (si se anotó) o de la apertura, al cierre.
--     public.periodo_turno_real(turno) la da; la usan las alertas, el OEE y los datos para el costo.
--  2. Alertas rojas (alertas_rojas_turno_interna): horómetro mayor que la duración, OEE con un factor sobre
--     100 % y balance del turno en rojo (diferencia sobre la tolerancia de la línea + margen).
--     alertas_turno las devuelve con 'nivel' = 'rojo' y 'bloquea'.
--  3. Interruptores (controles_produccion, fase 3):
--       aprobar_horometro_imposible  ENCENDIDO: solo impide datos imposibles. La tolerancia es la del control del cierre
--       («horometro_dentro_turno», 30 min), para que un turno que cerró nunca quede sin poder aprobarse.
--       aprobar_oee_imposible        apagado: la alerta roja pide motivo; encendido, no se aprueba.
--       aprobar_balance_fuera        apagado: idem (margen 2 puntos sobre la tolerancia de la línea).
--       aprobacion_propia_sin_rojas  apagado: encendido, quien registró el turno no lo aprueba con alertas rojas.
--     Con el bloqueo encendido no aprueba nadie, tampoco el administrador ni con motivo.
--  4. aprobar_turno: alertas rojas que bloquean primero; aprobación propia según el interruptor.
--     Disparador turnos_planta_sin_alertas_rojas: el mismo bloqueo para el parte diario y el cierre del día.
--  5. oee_turnos: el turno cuenta desde la apertura (ya no desde la parada más temprana) y cada parada se
--     recorta a ese tramo. Devuelve 'imposible' si algún factor pasa de 100 %.
--  6. datos_costo_turnos: horas reales (apertura a cierre), paradas recortadas, horas de horómetro, salida
--     (envasado o harina al silo) y kg por hora con esa salida. Las claves anteriores se mantienen.
--
-- No toca horas_equipos_turno ni energia_turno_interna (encargo A: horario y energía desde la apertura).
-- Reversión: supabase/revertir/20280217000100_produccion_turno_aprobacion.sql

-- 1. Interruptores ---------------------------------------------------------------------------------
insert into public.controles_produccion (clave, nombre, descripcion, fase, hallazgos, activo, valor, unidad) values
 ('aprobar_horometro_imposible', 'Horómetro mayor que el turno',
  'No se aprueba un turno cuyo horómetro marca más horas que el tiempo entre la apertura y el cierre (más la tolerancia del control «Horómetro dentro del turno»), tampoco el administrador. Nace encendido: solo impide datos imposibles.',
  3, '27, 31, 43', true, null, null),
 ('aprobar_oee_imposible', 'OEE con un factor sobre 100 %',
  'Un turno con disponibilidad, desempeño o calidad sobre 100 % es alerta roja. Apagado pide motivo; encendido no se aprueba (tampoco el administrador).',
  3, '37, 43', false, null, null),
 ('aprobar_balance_fuera', 'Balance del turno en rojo',
  'Diferencia del turno sobre la tolerancia de la línea más este margen (puntos): alerta roja. Apagado pide motivo; encendido no se aprueba.',
  3, '32, 43', false, 2, '%'),
 ('aprobacion_propia_sin_rojas', 'Aprobación propia sin alertas rojas',
  'Quien registró el turno puede aprobarlo con motivo solo si no tiene alertas rojas; con alertas rojas lo corrige o lo aprueba otra persona.',
  3, '34', false, null, null)
on conflict (clave) do nothing;
insert into public.controles_produccion_historial (clave, activo, valor, motivo)
select 'aprobar_horometro_imposible', true, null, 'Nace encendido: solo impide datos imposibles (registro guiado del 13/12).'
 where not exists (select 1 from public.controles_produccion_historial where clave = 'aprobar_horometro_imposible');

-- 2. Duración real del turno -----------------------------------------------------------------------
-- Inicio: «la línea corrió desde» si se anotó, si no la apertura. Fin: el cierre, o ahora si sigue abierto.
-- Es la misma regla que duracion_turno_interna del encargo A (planta); al juntar las dos ramas se puede
-- hacer que esta llame a aquella.
create or replace function public.periodo_turno_real(t public.turnos_planta)
returns table (inicio timestamptz, fin timestamptz, minutos numeric)
language sql stable set search_path = public as $$
  -- La misma duración única del registro en planta (duracion_turno_interna, migración 20280216000100).
  select x.ini, x.fin, round(greatest(0, extract(epoch from x.fin - x.ini) / 60)::numeric, 1)
    from (select (d ->> 'desde')::timestamptz as ini,
                 greatest((d ->> 'hasta')::timestamptz, (d ->> 'desde')::timestamptz) as fin
            from (select public.duracion_turno_interna(t.id) as d) z) x
$$;
revoke execute on function public.periodo_turno_real(public.turnos_planta) from public, anon, authenticated;

-- Número con coma decimal («0,35»).
create or replace function public.num_es(p numeric, p_formato text default 'FM999G999G990.0')
returns text language sql immutable set search_path = public as $$
  select translate(to_char(p, p_formato), ',.', '.,')
$$;
revoke execute on function public.num_es(numeric, text) from public, anon, authenticated;

-- 3. Alertas rojas ---------------------------------------------------------------------------------
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  p record;
  v jsonb := '[]';
  v_tol_min numeric := coalesce(public.control_valor('horometro_dentro_turno', 30), 30);
  v_margen numeric := public.control_valor('aprobar_balance_fuera', 2);
  v_horo text;
  o jsonb;
  v_factores text;
  v_entra numeric; v_sale numeric; v_dif numeric; v_tol numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.cerrado_en is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  select * into p from public.periodo_turno_real(t);

  -- Horómetro mayor que la duración (datos imposibles).
  select string_agg(q.nombre || ' ' || public.num_es(h.cierre - h.apertura, 'FM999G990.09') || ' h', ', ' order by q.nombre)
    into v_horo
    from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
   where h.turno_id = t.id and (h.cierre - h.apertura) * 60 > p.minutos + v_tol_min;
  if v_horo is not null then
    v := v || jsonb_build_object('clave', 'aprobar_horometro_imposible', 'nivel', 'rojo',
      'bloquea', public.control_activo('aprobar_horometro_imposible'),
      'texto', 'Horómetro mayor que el turno: ' || v_horo || ' en un turno de ' || public.num_es(round(p.minutos / 60, 2), 'FM990.09')
               || ' h (' || round(p.minutos) || ' min, de ' || to_char(p.inicio at time zone 'America/La_Paz', 'HH24:MI')
               || ' a ' || to_char(p.fin at time zone 'America/La_Paz', 'HH24:MI') || ')');
  end if;

  -- OEE con un factor sobre 100 %.
  o := public.oee_turnos(array[t.id]);
  if o is not null then
    select string_agg(x.nombre || ' ' || public.num_es(x.v, 'FM999G990.0') || ' %', ', ') into v_factores
      from (values ('disponibilidad', (o ->> 'disponibilidad_pct')::numeric), ('desempeño', (o ->> 'desempeno_pct')::numeric),
                   ('calidad', (o ->> 'calidad_pct')::numeric)) x(nombre, v)
     where x.v > 100;
    if v_factores is not null then
      v := v || jsonb_build_object('clave', 'aprobar_oee_imposible', 'nivel', 'rojo',
        'bloquea', public.control_activo('aprobar_oee_imposible'),
        'texto', 'OEE imposible: ' || v_factores || ' (no puede pasar de 100 %; revise horómetro, paradas y capacidad)');
    end if;
  end if;

  -- Balance del turno en rojo (las líneas con cierre del día cuadran con el día).
  if not public.linea_cierre_dia(t.linea_id, t.fecha) then
    select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
           coalesce(sum(kg) filter (where (tipo = 'envasado' and ln.registro_produccion is distinct from 'estimado')
                                       or (tipo = 'llenado' and ln.registro_produccion = 'estimado')
                                       or tipo = 'transferencia'
                                       or (tipo = 'merma' and coalesce(destino, '') <> 'reproceso')), 0)
      into v_entra, v_sale
      from public.eventos_turno where turno_id = t.id and anulado_en is null;
    v_tol := coalesce(ln.tolerancia_turno_pct, public.config_numero('turnos_tolerancia_pct', 3));
    if v_entra > 0 then
      v_dif := round((v_entra - v_sale) / v_entra * 100, 2);
      if abs(v_dif) > v_tol + v_margen then
        v := v || jsonb_build_object('clave', 'aprobar_balance_fuera', 'nivel', 'rojo',
          'bloquea', public.control_activo('aprobar_balance_fuera'),
          'texto', 'Balance en rojo: diferencia ' || case when v_dif > 0 then '+' else '' end || public.num_es(v_dif, 'FM999G990.0')
                   || ' % (tolerancia ±' || public.num_es(v_tol, 'FM990.09') || ' %, rojo desde ±' || public.num_es(v_tol + v_margen, 'FM990.09') || ' %)');
      end if;
    end if;
  end if;
  return v;
end $$;
revoke execute on function public.alertas_rojas_turno_interna(uuid) from public, anon, authenticated;

-- alertas_turno: las de la fase 2 (nivel «aviso») más las rojas.
create or replace function public.alertas_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  v_alertas jsonb := '[]';
  v_rojas jsonb;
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
  p record;
begin
  if not (public.opera_planta() or public.es_personal()) then
    raise exception 'Sin permiso para ver las alertas del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;

  -- Duración real (no aplica a un turno cargado tarde, que se abre y cierra de una vez). La misma de toda la ficha.
  if t.cerrado_en is not null and not coalesce(t.registro_tardio, false) then
    select * into p from public.periodo_turno_real(t);
    v_horas := round(p.minutos / 60.0, 2);
    if v_horas < v_min or v_horas > v_max then
      v_alertas := v_alertas || jsonb_build_object('clave', case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end,
        'nivel', 'aviso', 'bloquea', false,
        'texto', 'El turno duró ' || replace(to_char(v_horas, 'FM990.09'), '.', ',') || ' h (' ||
                 case when v_horas < v_min then 'mínimo ' || replace(to_char(v_min, 'FM990.##'), '.', ',')
                      else 'máximo ' || replace(to_char(v_max, 'FM990.##'), '.', ',') end || ' h)');
      v_pide := v_pide or public.control_activo(case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end);
    end if;
  end if;

  -- Consumo de soya ≤ capacidad × horas del turno × (1 + margen).
  select coalesce(t.hora_inicio, p2.hora_inicio), coalesce(t.hora_fin, p2.hora_fin) into v_hi, v_hf
    from public.turnos_plantilla p2 where p2.id = t.turno_id;
  if v_hi is not null and v_hf is not null then
    v_horas_turno := extract(epoch from (v_hf - v_hi)) / 3600.0;
    if v_horas_turno <= 0 then v_horas_turno := v_horas_turno + 24; end if;
  end if;
  if ln.capacidad_kg_h is not null and ln.capacidad_kg_h > 0 and v_horas_turno is not null then
    select coalesce(sum(kg), 0) into v_consumo from public.eventos_turno
     where turno_id = t.id and tipo = 'consumo' and clase = 'materia_prima' and anulado_en is null;
    v_tope := round(ln.capacidad_kg_h * v_horas_turno * (1 + v_margen / 100.0), 1);
    if v_consumo > v_tope then
      v_alertas := v_alertas || jsonb_build_object('clave', 'turno_capacidad_margen_pct', 'nivel', 'aviso', 'bloquea', false,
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
    v_alertas := v_alertas || jsonb_build_object('clave', 'eventos_hora_real', 'nivel', 'aviso', 'bloquea', false,
      'texto', v_tardios || case when v_tardios = 1 then ' registro cargado tarde' else ' registros cargados tarde' end ||
               ' (más de ' || v_tardio::integer || ' min después de la hora real o después del cierre)');
    v_pide := v_pide or public.control_activo('eventos_hora_real');
  end if;

  -- Alertas rojas: primero. Las que no bloquean (interruptor apagado) piden motivo.
  v_rojas := public.alertas_rojas_turno_interna(t.id);
  v_pide := v_pide or exists (select 1 from jsonb_array_elements(v_rojas) a where not (a ->> 'bloquea')::boolean);
  v_alertas := v_rojas || v_alertas;

  return jsonb_build_object('alertas', v_alertas, 'pide_motivo', v_pide,
                            'rojas', jsonb_array_length(v_rojas),
                            'bloquea', exists (select 1 from jsonb_array_elements(v_rojas) a where (a ->> 'bloquea')::boolean),
                            'propia_sin_rojas', public.control_activo('aprobacion_propia_sin_rojas'),
                            'texto', (select string_agg(a ->> 'texto', '; ') from jsonb_array_elements(v_alertas) a));
end $$;
revoke execute on function public.alertas_turno(uuid) from public, anon;
grant execute on function public.alertas_turno(uuid) to authenticated;

-- 4. Aprobar turno ---------------------------------------------------------------------------------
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
  v_rojas jsonb;
  v_bloquea text;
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
  -- Encargo B: alertas rojas con su bloqueo encendido. No aprueba nadie, tampoco el administrador ni con motivo.
  v_rojas := public.alertas_rojas_turno_interna(t.id);
  select string_agg(x ->> 'texto', '; ') into v_bloquea from jsonb_array_elements(v_rojas) x where (x ->> 'bloquea')::boolean;
  if v_bloquea is not null then
    raise exception 'No se puede aprobar: %. Corrija el turno (Corregir) y vuelva a revisarlo.', v_bloquea;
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
  -- Encargo B: la aprobación propia, solo sin alertas rojas (interruptor aprobacion_propia_sin_rojas).
  if v_propio and jsonb_array_length(v_rojas) > 0 and public.control_activo('aprobacion_propia_sin_rojas') then
    raise exception 'Usted registró este turno y tiene alertas rojas: corríjalo o pida que lo apruebe otra persona.' using errcode = '42501';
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
  r := public.rendimiento_turno(t.id);
  v_rend := coalesce((r ->> 'pide_motivo')::boolean, false);
  if v_rend and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', r ->> 'aviso';
  end if;
  -- Fase 2 y encargo B: alertas con su control encendido y alertas rojas que no bloquean piden motivo.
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

-- El mismo bloqueo para cualquier camino que apruebe el turno (parte diario, cierre del día).
create or replace function public.turnos_planta_sin_alertas_rojas()
returns trigger language plpgsql security definer set search_path = public as $$
declare v text; v_nombre text;
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    select string_agg(a ->> 'texto', '; ') into v
      from jsonb_array_elements(public.alertas_rojas_turno_interna(new.id)) a where (a ->> 'bloquea')::boolean;
    if v is not null then
      select l.nombre || coalesce(' · ' || tp.nombre, '') || ' del ' || to_char(new.fecha, 'DD/MM') into v_nombre
        from public.lineas_planta l left join public.turnos_plantilla tp on tp.id = new.turno_id where l.id = new.linea_id;
      raise exception 'No se puede aprobar el turno %: %. Corríjalo y vuelva a revisarlo.', coalesce(v_nombre, ''), v;
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.turnos_planta_sin_alertas_rojas() from public, anon, authenticated;
drop trigger if exists turnos_planta_sin_alertas_rojas on public.turnos_planta;
create trigger turnos_planta_sin_alertas_rojas before update of estado on public.turnos_planta
  for each row execute function public.turnos_planta_sin_alertas_rojas();

-- 5. OEE: una sola duración y paradas recortadas al turno ------------------------------------------
CREATE OR REPLACE FUNCTION public.oee_turnos(p_turnos uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with tt as (
    -- Encargo B: el turno cuenta desde la apertura (o desde «la línea corrió desde», si es anterior), no desde
    -- la parada más temprana; una parada anotada antes de abrir se recorta al turno.
    select t.id, t.estado, p.inicio as abierto_en, p.fin, l.capacidad_kg_h as cap,
           l.registro_produccion = 'estimado' as est
      from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
      cross join lateral public.periodo_turno_real(t) p
     where t.id = any (coalesce(p_turnos, '{}'))
  ), par as (
    select tt.id,
           coalesce(e.parada_tipo, 'no_planificada') as ptipo,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, tt.fin), tt.fin) - greatest(e.parada_inicio, tt.abierto_en)) / 60) end as min,
           (e.parada_inicio is not null and e.parada_fin is null) as abierta
      from tt join public.eventos_turno e on e.turno_id = tt.id and e.tipo = 'parada' and e.anulado_en is null
  ), por_turno as (
    select tt.id, tt.cap,
           greatest(0, extract(epoch from tt.fin - tt.abierto_en) / 60) as real_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'planificada'), 0) as plan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'no_planificada'), 0) as noplan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'externa'), 0) as ext_min,
           -- E2 (M3): en la harina estimada lo producido por la línea es el llenado del silo.
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and anulado_en is null
                                                         and tipo = case when tt.est then 'llenado' else 'envasado' end), 0) as env_kg,
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and tipo = 'merma' and anulado_en is null
                                                         and destino in ('descarte', 'reproceso')), 0) as nc_kg
      from tt
  ), calc as (
    select *, greatest(0, real_min - plan_min) as planif_min,
           greatest(0, real_min - plan_min - noplan_min - ext_min) as marcha_min
      from por_turno
  ), tot as (
    select count(*) as n, sum(real_min) as real_min, sum(plan_min) as plan_min, sum(noplan_min) as noplan_min, sum(ext_min) as ext_min,
           sum(planif_min) as planif_min, sum(marcha_min) as marcha_min, sum(env_kg) as env_kg, sum(nc_kg) as nc_kg,
           sum(cap * marcha_min / 60) as posible_kg, bool_and(cap is not null) as con_cap,
           case when count(distinct cap) = 1 then max(cap) end as cap
      from calc
  ), r as (
    select tot.*,
           case when planif_min > 0 then marcha_min / planif_min end as disp,
           case when con_cap and posible_kg > 0 then env_kg / posible_kg end as desemp,
           case when env_kg + nc_kg > 0 then env_kg / (env_kg + nc_kg) end as cal
      from tot
  )
  select case when r.n = 0 then null else jsonb_build_object(
    'turnos', r.n,
    'en_curso', exists (select 1 from tt where tt.estado = 'abierto'),
    'parada_abierta', exists (select 1 from par where par.abierta),
    'real_min', round(r.real_min), 'planificada_min', round(r.plan_min), 'no_planificada_min', round(r.noplan_min),
    'externa_min', round(r.ext_min), 'planificado_min', round(r.planif_min), 'marcha_min', round(r.marcha_min),
    'envasado_kg', round(r.env_kg, 1), 'no_conforme_kg', round(r.nc_kg, 1),
    'capacidad_kg_h', r.cap, 'con_capacidad', r.con_cap, 'posible_kg', case when r.con_cap then round(r.posible_kg) end,
    'disponibilidad_pct', round(r.disp * 100, 1), 'desempeno_pct', round(r.desemp * 100, 1), 'calidad_pct', round(r.cal * 100, 1),
    'oee', round(r.disp * r.desemp * r.cal * 100, 1),
    'imposible', coalesce(greatest(r.disp, r.desemp, r.cal) > 1.0005, false)) end
    from r
$function$;

-- 6. Datos para el costo: horas reales, horómetro y salida ----------------------------------------
CREATE OR REPLACE FUNCTION public.datos_costo_turnos(p_turnos uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with tur as (
    select t.*, l.nombre as linea, tp.nombre as turno_nombre, l.registro_produccion = 'estimado' as est,
           coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin,
           p.inicio as real_ini, p.fin as real_fin, p.minutos as real_min
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id
      cross join lateral public.periodo_turno_real(t) p
     where t.id = any (p_turnos)
  ),
  horas as (
    select coalesce(sum(extract(epoch from (fin - ini + case when fin <= ini then interval '24 hours' else interval '0' end)) / 3600)
                    filter (where ini is not null and fin is not null), 0) as programadas,
           coalesce(sum(real_min), 0) / 60.0 as reales
      from tur
  ),
  ev as (
    select e.* from public.eventos_turno e where e.turno_id = any (p_turnos) and e.anulado_en is null
  ),
  paradas as (
    -- Encargo B: cada parada recortada a la duración real del turno (apertura a cierre).
    select coalesce(sum(case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                             else greatest(0, ceil(extract(epoch from least(coalesce(e.parada_fin, e.parada_inicio + make_interval(mins => e.minutos), t.real_fin), t.real_fin)
                                                                       - greatest(e.parada_inicio, t.real_ini)) / 60)) end), 0) as minutos,
           count(*) as cantidad
      from ev e join tur t on t.id = e.turno_id
     where e.tipo = 'parada'
  ),
  horometro as (
    select q.nombre as equipo, sum(h.cierre - h.apertura) as horas
      from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
     where h.turno_id = any (p_turnos)
     group by q.nombre
  ),
  consumo as (
    select s.codigo as silo, x.material, e.clase, sum(e.kg) as kg
      from ev e
      left join public.silos s on s.id = e.silo_id
      cross join lateral (
        select coalesce(
          (select string_agg(distinct p.nombre, ' + ')
             from public.movimientos_lote m
             join public.lotes_producidos lp on lp.id = m.lote_id
             join public.productos p on p.id = lp.producto_id
            where m.evento_turno_id = e.id),
          (select p.nombre from public.productos p where p.id = s.producto_id),
          case e.clase when 'materia_prima' then 'Materia prima' when 'aditivo' then 'Aditivo'
                       when 'subproducto' then 'Subproducto' else 'Sin dato' end) as material
      ) x
     where e.tipo = 'consumo'
     group by s.codigo, x.material, e.clase
  ),
  mermas as (
    select m.nombre as motivo, e.destino as grupo, sum(e.kg) as kg
      from ev e left join public.motivos_planta m on m.id = e.motivo_id
     where e.tipo = 'merma'
     group by m.nombre, e.destino
  ),
  envasado as (
    select p.nombre as producto, e.presentacion, sum(e.kg) as kg, sum(e.unidades) as bolsas,
           sum(e.kg) filter (where lp.estado = 'liberado') as liberado_kg
      from ev e
      left join public.productos p on p.id = e.producto_id
      left join public.lotes_producidos lp on lp.id = e.lote_id
     where e.tipo = 'envasado'
     group by p.nombre, e.presentacion
  ),
  salida as (
    -- Lo que produjo la línea: envasado; en la harina estimada, la harina al silo (el envasado sale del silo después).
    select coalesce(sum(e.kg) filter (where (e.tipo = 'envasado' and not t.est) or (e.tipo = 'llenado' and t.est)), 0) as kg
      from ev e join tur t on t.id = e.turno_id
  ),
  energia as (
    -- Plan harina: energía calculada por equipo (potencia × horas de marcha × factor de carga).
    select q ->> 'nombre' as equipo, null::numeric as apertura, null::numeric as cierre,
           sum((q ->> 'kwh')::numeric) as kwh, count(*) as turnos, 0::bigint as incompletas
      from unnest(p_turnos) tt(id)
      cross join lateral jsonb_array_elements(public.energia_turno_interna(tt.id) -> 'equipos') q
     where q ->> 'kwh' is not null
     group by q ->> 'nombre'
  ),
  tot as (
    select (select programadas from horas) as h_prog,
           (select reales from horas) as h_real,
           (select minutos from paradas) as min_par,
           (select coalesce(sum(kg), 0) from consumo) as consumo_kg,
           (select coalesce(sum(kg), 0) from mermas where coalesce(grupo, '') <> 'reproceso') as merma_kg,
           (select coalesce(sum(kg), 0) from envasado) as envasado_kg,
           (select coalesce(sum(liberado_kg), 0) from envasado) as liberado_kg,
           (select coalesce(sum(bolsas), 0) from envasado) as bolsas,
           (select kg from salida) as salida_kg,
           (select sum(horas) from horometro) as h_horo,
           (select case when count(*) > 0 and sum(incompletas) = 0 then sum(kwh) end from energia) as kwh
  )
  select jsonb_build_object(
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'linea', linea, 'turno', turno_nombre,
                          'estado', estado, 'abierto_en', abierto_en, 'cerrado_en', cerrado_en, 'inicio', real_ini, 'fin', real_fin)
                          order by fecha, ini) from tur), '[]'),
    'horas_programadas', round(tot.h_prog, 2),
    'horas_turno', round(tot.h_real, 2),
    'minutos_parada', tot.min_par,
    'paradas', (select cantidad from paradas),
    'horas_efectivas', round(greatest(tot.h_real - tot.min_par / 60.0, 0), 2),
    'horas_horometro', round(tot.h_horo, 2),
    'horometro', coalesce((select jsonb_agg(jsonb_build_object('equipo', equipo, 'horas', round(horas, 2)) order by equipo) from horometro), '[]'),
    'consumo', coalesce((select jsonb_agg(jsonb_build_object('silo', silo, 'material', material, 'clase', clase, 'kg', kg)
                          order by silo, material) from consumo), '[]'),
    'consumo_kg', tot.consumo_kg,
    'mermas', coalesce((select jsonb_agg(jsonb_build_object('motivo', motivo, 'grupo', grupo, 'kg', kg) order by kg desc) from mermas), '[]'),
    'merma_kg', tot.merma_kg,
    'envasado', coalesce((select jsonb_agg(jsonb_build_object('producto', producto, 'presentacion', presentacion, 'kg', kg,
                          'bolsas', bolsas, 'liberado_kg', coalesce(liberado_kg, 0)) order by producto, presentacion) from envasado), '[]'),
    'envasado_kg', tot.envasado_kg,
    'salida_kg', tot.salida_kg,
    'liberado_kg', tot.liberado_kg,
    'bolsas', tot.bolsas,
    'energia', coalesce((select jsonb_agg(jsonb_build_object('equipo', equipo, 'apertura', apertura, 'cierre', cierre,
                          'kwh', kwh, 'incompletas', incompletas) order by equipo) from energia), '[]'),
    'kwh', tot.kwh,
    'kg_h_efectivo', case when tot.h_real - tot.min_par / 60.0 > 0
                          then round(tot.salida_kg / (tot.h_real - tot.min_par / 60.0), 1) end,
    'rendimiento_pct', case when tot.consumo_kg > 0 then round(tot.salida_kg / tot.consumo_kg * 100, 1) end)
  from tot
$function$;
