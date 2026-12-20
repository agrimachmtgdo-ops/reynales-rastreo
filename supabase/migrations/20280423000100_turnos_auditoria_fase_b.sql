-- Auditoría del módulo de turnos (19-dic-2026) · Fase B, aprobada por Ronald el 20-dic: controles del turno atrasado.
--   1. «Terminar corrección» y aprobar un turno exigen los mismos controles del cierre (J2b, J3 e IA1): equipo y horas,
--      paradas del sensor con motivo, borrador de mermas. Una corrección vencida no deja el turno por bueno: sin esos
--      datos no se aprueba (se devuelve al jefe). Solo turnos desde la fecha de esta migración
--      (configuracion.turnos_fase_b_desde), para no trabar los turnos atrasados que ya esperan aprobación.
--   2. Turno atrasado: la fecha es obligatoria y el turno tiene que haber terminado. Ningún turno nuevo se cruza en
--      horario con otro de la misma línea.
--   3. Consumo del turno: la soya sale del silo de la línea y los aditivos de sus silos de aditivos (si están
--      configurados). El peso real de un aditivo se registra aunque pase el saldo del sistema: se descuenta lo que hay
--      y el evento guarda el peso real con un aviso de cuánto falta registrar en la recepción.
-- Patrón: abrir_turno y registrar_evento_turno se renombran a *_base y una función con el mismo nombre controla antes.
-- Reversión: supabase/revertir/20280423000100_turnos_auditoria_fase_b.sql

insert into public.configuracion (clave, valor) values
  ('turnos_fase_b_desde', to_jsonb(to_char(now() at time zone 'America/La_Paz', 'YYYY-MM-DD')))
on conflict (clave) do nothing;

-- 1. Controles del cierre al terminar la corrección y al aprobar ---------------------------------------------------
-- Lista de lo que bloquea (vacía si el turno es anterior a la fase B).
create or replace function public.controles_pendientes_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_desde date := coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'turnos_fase_b_desde'), date '2999-01-01');
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.fecha < v_desde then return '[]'::jsonb; end if;
  return coalesce(public.controles_cierre_turno(t.id) -> 'bloqueos', '[]'::jsonb);
end $$;
revoke all on function public.controles_pendientes_turno(uuid) from public, anon;
grant execute on function public.controles_pendientes_turno(uuid) to authenticated;

create or replace function public.exigir_controles_turno(p_turno uuid, p_accion text)
returns void language plpgsql stable security definer
set search_path = public as $$
declare
  v jsonb := public.controles_pendientes_turno(p_turno);
begin
  if jsonb_array_length(v) > 0 then
    raise exception 'No se puede % todavía: %.', p_accion,
      (select string_agg(x #>> '{}', '; ') from jsonb_array_elements(v) x);
  end if;
end $$;
revoke all on function public.exigir_controles_turno(uuid, text) from public, anon, authenticated;

create or replace function public.terminar_correccion(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador terminan la corrección.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not coalesce(t.correccion_hasta > now(), false) then raise exception 'El turno no está en corrección.'; end if;
  -- Auditoría 17-dic: el turno tardío (y cualquier corrección) termina solo con las horas y los aditivos anotados.
  perform public.exigir_datos_reales_turno(t.id, 'terminar la corrección');
  -- Fase B: y con los mismos controles del cierre (equipo, paradas del sensor, borrador de mermas).
  perform public.exigir_controles_turno(t.id, 'terminar la corrección');
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
  insert into public.turnos_historial (turno_id, accion) values (t.id, 'terminar_correccion');
end $$;

create or replace function public.turnos_planta_aprobar_con_datos()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    perform public.exigir_datos_reales_turno(new.id, 'aprobar el turno');
    perform public.exigir_controles_turno(new.id, 'aprobar el turno');
  end if;
  return new;
end $$;
revoke execute on function public.turnos_planta_aprobar_con_datos() from public, anon, authenticated;

-- 2. Turno atrasado con fecha y sin cruces de horario ---------------------------------------------------------------
alter function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) rename to abrir_turno_base;
revoke all on function public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text) from public, anon, authenticated;

create or replace function public.abrir_turno(p_linea uuid, p_turno uuid, p_fecha date, p_jefe uuid, p_pin text, p_lecturas jsonb,
                                               p_recibe boolean default false, p_motivo_tardio text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(coalesce(p_motivo_tardio, '')), '');
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  pl public.turnos_plantilla;
  v_ini timestamptz;
  v_fin timestamptz;
  c record;
begin
  if public.opera_planta() then
    if v_motivo is not null and p_fecha is null then
      raise exception 'Elija la fecha del turno atrasado.';
    end if;
    select * into pl from public.turnos_plantilla where id = p_turno and activo;
    if pl.id is not null then
      v_ini := (v_fecha + pl.hora_inicio) at time zone 'America/La_Paz';
      v_fin := ((v_fecha + case when pl.hora_fin <= pl.hora_inicio then 1 else 0 end) + pl.hora_fin) at time zone 'America/La_Paz';
      if v_motivo is not null and now() <= v_fin then
        raise exception 'El turno % del % todavía no termina (hasta las %): ábralo como turno normal, no como atrasado.',
          lower(pl.nombre), to_char(v_fecha, 'DD/MM'), to_char(pl.hora_fin, 'HH24:MI');
      end if;
      -- Dos turnos de la misma línea no se cruzan en horario (la producción estimada se contaría dos veces).
      select t.fecha, p2.nombre into c
        from public.turnos_planta t
        join public.turnos_plantilla p2 on p2.id = t.turno_id
       cross join lateral public.ventana_turno(t.id) w
       where t.linea_id = p_linea and t.fecha between v_fecha - 1 and v_fecha + 1
         and not (t.turno_id = p_turno and t.fecha = v_fecha)
         and w.inicio < v_fin and v_ini < w.fin
       order by t.fecha, w.inicio
       limit 1;
      if c.fecha is not null then
        raise exception 'El turno % del % se cruza en horario con el turno % del % ya registrado en esta línea. Revise la fecha y el turno.',
          lower(pl.nombre), to_char(v_fecha, 'DD/MM'), lower(c.nombre), to_char(c.fecha, 'DD/MM');
      end if;
    end if;
  end if;
  return public.abrir_turno_base(p_linea, p_turno, p_fecha, p_jefe, p_pin, p_lecturas, p_recibe, p_motivo_tardio);
end $$;
revoke all on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) from public, anon;
grant execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) to authenticated;

-- 3. Consumo desde los silos de la línea; aditivo con su peso real ------------------------------------------------
alter function public.registrar_evento_turno(uuid, jsonb) rename to registrar_evento_turno_base;
revoke all on function public.registrar_evento_turno_base(uuid, jsonb) from public, anon, authenticated;

create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_uid uuid; v_clase text; v_silo uuid; v_lote uuid; v_kg numeric;
  t public.turnos_planta;
  l public.lineas_planta;
  v_disponible numeric;
  v_codigo text;
  v_falta numeric;
  v_r jsonb;
  v_aviso text;
begin
  if not public.opera_planta() or coalesce(p_evento ->> 'tipo', '') <> 'consumo' then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
  exception when data_exception then
    return public.registrar_evento_turno_base(p_turno, p_evento);   -- la base da el mensaje del dato mal escrito
  end;
  -- Envío repetido: lo resuelve la base sin volver a controlar.
  if v_uid is null or v_silo is null or v_kg is null or v_kg <= 0
     or exists (select 1 from public.eventos_turno where uid = v_uid) then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return public.registrar_evento_turno_base(p_turno, p_evento); end if;
  select * into l from public.lineas_planta where id = t.linea_id;

  if v_clase = 'materia_prima' and l.silo_materia_prima_id is not null and v_silo <> l.silo_materia_prima_id then
    raise exception 'La soya de la línea % sale del silo %: elija ese silo.',
      l.nombre, (select codigo from public.silos where id = l.silo_materia_prima_id);
  end if;
  if v_clase = 'aditivo' and cardinality(l.silos_aditivos) > 0 and not (v_silo = any (l.silos_aditivos)) then
    raise exception 'Los aditivos de la línea % salen de %: elija uno de esos silos.',
      l.nombre, (select string_agg(codigo, ', ' order by codigo) from public.silos where id = any (l.silos_aditivos));
  end if;

  -- Aditivo pesado en planta: su peso real se registra aunque pase el saldo del sistema.
  if v_clase = 'aditivo' and v_lote is null then
    select coalesce(sum(saldo_kg), 0) into v_disponible
      from public.lotes_producidos
     where silo_id = v_silo and clase = 'aditivo' and estado = 'liberado' and saldo_kg > 0;
    if v_kg > v_disponible then
      select codigo into v_codigo from public.silos where id = v_silo;
      if v_disponible <= 0 then
        raise exception 'El silo % no tiene aditivo en el sistema: registre primero la recepción del aditivo y después su peso real.', coalesce(v_codigo, '');
      end if;
      v_r := public.registrar_evento_turno_base(p_turno, jsonb_set(p_evento, '{kg}', to_jsonb(v_disponible)));
      if v_r ->> 'estado' = 'ok' then
        v_falta := v_kg - v_disponible;
        v_aviso := format('El peso real (%s kg) pasa el saldo del sistema en %s (%s kg): faltan %s kg por registrar en la recepción del aditivo.',
          replace(trim_scale(v_kg)::text, '.', ','), v_codigo, replace(trim_scale(v_disponible)::text, '.', ','), replace(trim_scale(v_falta)::text, '.', ','));
        update public.eventos_turno
           set kg = v_kg, nota = left(concat_ws(' · ', nota, v_aviso), 500)
         where id = (v_r ->> 'evento_id')::uuid;
        -- Línea estimada con el turno cerrado: el asiento se recalcula con el peso real.
        if l.registro_produccion = 'estimado' and t.estado <> 'abierto' then
          perform public.asentar_estimado_turno(t.id);
        end if;
        v_r := v_r || jsonb_build_object('aviso', v_aviso, 'faltante_kg', v_falta);
      end if;
      return v_r;
    end if;
  end if;

  return public.registrar_evento_turno_base(p_turno, p_evento);
end $$;
revoke all on function public.registrar_evento_turno(uuid, jsonb) from public, anon;
grant execute on function public.registrar_evento_turno(uuid, jsonb) to authenticated;
