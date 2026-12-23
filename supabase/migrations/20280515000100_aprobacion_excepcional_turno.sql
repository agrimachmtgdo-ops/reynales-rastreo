-- «Aprobación excepcional de turno histórico» (orden de Gerencia del 23-dic-2026).
--
-- Los primeros días de operación no quedó registro de las horas de las extrusoras y Gerencia confirmó que no existe.
-- La excepción resuelve SOLO ese requisito: las horas quedan «Sin registro histórico» (nulas, nunca cero ni supuestas)
-- y los demás controles de la aprobación siguen vigentes. Alcance cerrado: los turnos ya cerrados sin horas de las
-- líneas estimadas del 14 al 17/12/2026, listados una sola vez aquí. No hay pantalla ni función para ampliar la lista.
-- Aprobar no crea, cambia ni anula registros, lotes, silos ni movimientos: se compara antes y después, y si algo
-- cambió la operación entera se deshace.

create table public.turnos_historicos_susceptibles (
  turno_id uuid primary key references public.turnos_planta(id) on delete restrict,
  equipos jsonb not null,
  identificado_en timestamptz not null default now()
);
alter table public.turnos_historicos_susceptibles enable row level security;
create policy turnos_historicos_susceptibles_leer on public.turnos_historicos_susceptibles for select to authenticated using (public.lee_planta());

insert into public.turnos_historicos_susceptibles (turno_id, equipos)
select t.id, q.equipos
  from public.turnos_planta t
  join public.lineas_planta l on l.id = t.linea_id and l.registro_produccion = 'estimado'
  cross join lateral (select jsonb_agg(jsonb_build_object('equipo_id', e.id, 'nombre', e.nombre) order by e.nombre) as equipos
                        from public.equipos_planta e
                       where e.linea_id = t.linea_id and e.activo and coalesce(e.capacidad_kg_h, 0) > 0) q
 where t.fecha between date '2026-12-14' and date '2026-12-17' and t.estado = 'cerrado' and q.equipos is not null
   and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id)
   and not exists (select 1 from public.lecturas_horometro_turno h where h.turno_id = t.id);
do $$
begin
  if (select count(*) from public.turnos_historicos_susceptibles) > 7 then
    raise exception 'La regla encontró más de los siete turnos que revisó Gerencia: no se aplica.';
  end if;
end $$;

create table public.aprobaciones_excepcionales_turno (
  id uuid primary key default gen_random_uuid(),
  turno_id uuid not null references public.turnos_historicos_susceptibles(turno_id) on delete restrict,
  estado text not null default 'aprobada' check (estado in ('aprobada', 'revertida')),
  -- [{equipo_id, nombre, horas: null, dato: 'Sin registro histórico'}]
  equipos jsonb not null,
  motivo text not null check (length(btrim(motivo)) between 20 and 300),
  respaldo text check (respaldo is null or length(btrim(respaldo)) between 5 and 500),
  archivo text check (archivo is null or archivo like 'turnos-excepcion/%'),
  controles jsonb not null,
  integridad jsonb not null,
  autorizado_por uuid not null references public.usuarios(id) on delete restrict default auth.uid(),
  autorizado_en timestamptz not null default now(),
  revertido_por uuid references public.usuarios(id) on delete set null,
  revertido_en timestamptz,
  constraint aprobaciones_excepcionales_reversion check ((estado = 'revertida') = (revertido_en is not null))
);
create unique index aprobaciones_excepcionales_una on public.aprobaciones_excepcionales_turno (turno_id) where estado = 'aprobada';
alter table public.aprobaciones_excepcionales_turno enable row level security;
create policy aprobaciones_excepcionales_leer on public.aprobaciones_excepcionales_turno for select to authenticated using (public.lee_planta());
revoke all on public.turnos_historicos_susceptibles, public.aprobaciones_excepcionales_turno from anon, authenticated;
grant select on public.turnos_historicos_susceptibles, public.aprobaciones_excepcionales_turno to authenticated;

-- La excepción no se edita ni se borra: solo pasa a «revertida» cuando el turno deja de estar aprobado.
create or replace function public.aprobacion_excepcional_inmutable()
returns trigger language plpgsql set search_path to 'public', 'pg_temp' as $$
begin
  if tg_op = 'DELETE' then raise exception 'Una aprobación excepcional no se borra.'; end if;
  if old.estado = 'revertida' or new.estado <> 'revertida'
     or (to_jsonb(new) - array['estado', 'revertido_por', 'revertido_en']) <> (to_jsonb(old) - array['estado', 'revertido_por', 'revertido_en']) then
    raise exception 'Una aprobación excepcional no se modifica.';
  end if;
  return new;
end $$;
create trigger aprobaciones_excepcionales_inmutables before update or delete on public.aprobaciones_excepcionales_turno
  for each row execute function public.aprobacion_excepcional_inmutable();

alter table public.turnos_historial drop constraint turnos_historial_accion_check;
alter table public.turnos_historial add constraint turnos_historial_accion_check
  check (accion in ('aprobado', 'aprobado_con_motivo', 'aprobado_excepcional', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha'));

-- ¿El turno está aprobado con horas históricas inexistentes?
create or replace function public.turno_sin_horas_historicas(p_turno uuid)
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from public.aprobaciones_excepcionales_turno where turno_id = p_turno and estado = 'aprobada')
$$;

create or replace function public.turno_excepcion_autoriza()
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.erp_es_gg()
$$;

-- Si el turno deja de estar aprobado (Corregir), la excepción queda revertida y las horas vuelven a pedirse.
create or replace function public.turno_revierte_excepcion()
returns trigger language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  if old.estado = 'aprobado' and new.estado <> 'aprobado' then
    update public.aprobaciones_excepcionales_turno
       set estado = 'revertida', revertido_por = auth.uid(), revertido_en = now()
     where turno_id = new.id and estado = 'aprobada';
  end if;
  return new;
end $$;
create trigger turnos_planta_revierte_excepcion after update of estado on public.turnos_planta
  for each row execute function public.turno_revierte_excepcion();

-- Foto de todo lo que la aprobación no debe tocar: registros del turno, sus movimientos y los lotes y silos que usó.
create or replace function public.turno_integridad(p_turno uuid)
returns jsonb language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with ev as (select e.* from public.eventos_turno e where e.turno_id = p_turno),
  mv as (select m.* from public.movimientos_lote m where m.evento_turno_id in (select id from ev)),
  lo as (select lp.* from public.lotes_producidos lp
          where lp.id in (select lote_id from mv union select lote_id from ev where lote_id is not null))
  select jsonb_build_object(
    'registros', (select count(*) from ev), 'registros_kg', (select coalesce(sum(kg), 0) from ev where anulado_en is null),
    'produccion_kg', (select coalesce(sum(kg), 0) from ev where anulado_en is null and tipo in ('llenado', 'envasado')),
    'consumo_kg', (select coalesce(sum(kg), 0) from ev where anulado_en is null and tipo = 'consumo'),
    'merma_kg', (select coalesce(sum(kg), 0) from ev where anulado_en is null and tipo = 'merma'),
    'movimientos', (select count(*) from mv), 'movimientos_kg', (select coalesce(sum(kg), 0) from mv),
    'horas', (select count(*) from public.horas_efectivas_turno where turno_id = p_turno),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('codigo', codigo, 'estado', estado, 'saldo_kg', saldo_kg, 'silo_id', silo_id) order by codigo), '[]') from lo),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('codigo', s.codigo, 'kg', public.saldo_silo(s.id)) order by s.codigo), '[]')
                from public.silos s where s.id in (select silo_id from ev where silo_id is not null union select silo_id from lo where silo_id is not null)))
$$;

-- Lo que Gerencia ve antes de decidir. No escribe nada.
create or replace function public.turno_excepcion_ver(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta;
  s public.turnos_historicos_susceptibles;
  a public.aprobaciones_excepcionales_turno;
  v_falta jsonb;
  v_otros jsonb := '[]';
  v_bal jsonb;
  v_alertas jsonb;
  v_dif jsonb;
  v_lotes jsonb;
begin
  if not public.lee_planta() then raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  select * into s from public.turnos_historicos_susceptibles where turno_id = p_turno;
  if t.id is null or s.turno_id is null then return jsonb_build_object('susceptible', false); end if;
  select * into a from public.aprobaciones_excepcionales_turno where turno_id = p_turno order by autorizado_en desc limit 1;
  v_falta := public.faltantes_cierre_turno(p_turno);
  v_bal := public.calcular_balance_planta(t.linea_id, array[t.id], 'turno');
  v_alertas := public.alertas_turno(t.id);
  v_dif := public.diferencia_turno(t.id);
  -- Los demás controles, uno por uno: los mismos que aplica aprobar_turno.
  v_otros := jsonb_build_array(
    jsonb_build_object('texto', 'Turno cerrado y sin corrección abierta', 'ok', t.estado = 'cerrado' and not coalesce(t.correccion_hasta > now(), false)),
    jsonb_build_object('texto', 'Aditivos pesados registrados', 'ok', jsonb_array_length(v_falta -> 'aditivos') = 0,
      'detalle', (select string_agg(x ->> 'producto', ', ') from jsonb_array_elements(v_falta -> 'aditivos') x)),
    jsonb_build_object('texto', 'Controles del cierre', 'ok', jsonb_array_length(public.controles_pendientes_turno(t.id)) = 0,
      'detalle', (select string_agg(x #>> '{}', '; ') from jsonb_array_elements(public.controles_pendientes_turno(t.id)) x)),
    jsonb_build_object('texto', 'Sin datos imposibles', 'ok', not coalesce((v_alertas ->> 'bloquea')::boolean, false), 'detalle', v_alertas ->> 'texto'),
    jsonb_build_object('texto', 'Balance sin error de datos', 'ok', v_bal ->> 'semaforo' is distinct from 'error_datos'),
    jsonb_build_object('texto', 'No se aprueba con el cierre del día', 'ok', not public.linea_cierre_dia(t.linea_id, t.fecha)));
  select coalesce(jsonb_agg(jsonb_build_object('codigo', lp.codigo, 'producto', p.nombre, 'estado', lp.estado, 'saldo_kg', lp.saldo_kg) order by lp.codigo), '[]')
    into v_lotes
    from public.lotes_producidos lp left join public.productos p on p.id = lp.producto_id
   where lp.id in (select e.lote_id from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null and e.tipo in ('llenado', 'envasado') and e.lote_id is not null
                   union select m.lote_id from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id
                          where e.turno_id = t.id and e.anulado_en is null and e.tipo in ('llenado', 'envasado'));
  return jsonb_build_object(
    'susceptible', true,
    'autoriza', public.turno_excepcion_autoriza(),
    'puede', t.estado = 'cerrado' and coalesce(a.estado, '') <> 'aprobada' and jsonb_array_length(v_falta -> 'horas') > 0
             and not exists (select 1 from jsonb_array_elements(v_otros) x where not (x ->> 'ok')::boolean),
    'equipos', (select jsonb_agg(x || jsonb_build_object('horas', null, 'dato', 'Sin registro histórico')) from jsonb_array_elements(s.equipos) x),
    'controles', v_otros,
    'diferencia', v_dif,
    'integridad', public.turno_integridad(t.id),
    'lotes', v_lotes,
    'excluye', jsonb_build_array('Eficiencia por máquina', 'Toneladas por hora', 'Disponibilidad', 'OEE', 'Consumo eléctrico y kWh por tonelada'),
    'excepcion', case when a.id is not null then jsonb_build_object('id', a.id, 'estado', a.estado, 'motivo', a.motivo, 'respaldo', a.respaldo,
      'archivo', a.archivo, 'autorizado_por', (select nombre from public.usuarios where id = a.autorizado_por), 'autorizado_en', a.autorizado_en,
      'revertido_por', (select nombre from public.usuarios where id = a.revertido_por), 'revertido_en', a.revertido_en) end);
end $$;

create or replace function public.turnos_excepcionales()
returns jsonb language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $$
begin
  if not public.lee_planta() then raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object(
            'turno_id', t.id, 'fecha', t.fecha, 'turno', pl.nombre, 'linea', l.nombre, 'estado_turno', t.estado,
            'produccion_kg', (select coalesce(sum(e.kg), 0) from public.eventos_turno e where e.turno_id = t.id and e.anulado_en is null and e.tipo = 'llenado'),
            'equipos', (select string_agg(x ->> 'nombre', ', ') from jsonb_array_elements(s.equipos) x),
            'excepciones', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'estado', a.estado, 'motivo', a.motivo, 'respaldo', a.respaldo, 'archivo', a.archivo is not null,
                               'autorizado_por', u.nombre, 'autorizado_en', a.autorizado_en, 'revertido_en', a.revertido_en,
                               'revertido_por', (select nombre from public.usuarios where id = a.revertido_por)) order by a.autorizado_en desc), '[]')
                              from public.aprobaciones_excepcionales_turno a join public.usuarios u on u.id = a.autorizado_por where a.turno_id = t.id))
          order by t.fecha, coalesce(t.hora_inicio, pl.hora_inicio)), '[]')
            from public.turnos_historicos_susceptibles s
            join public.turnos_planta t on t.id = s.turno_id
            join public.lineas_planta l on l.id = t.linea_id
            left join public.turnos_plantilla pl on pl.id = t.turno_id);
end $$;

create or replace function public.aprobar_turno_excepcional(p_turno uuid, p_motivo text, p_respaldo text default null, p_archivo text default null)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  t public.turnos_planta;
  s public.turnos_historicos_susceptibles;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_ver jsonb;
  v_antes jsonb;
  v_despues jsonb;
  v_id uuid;
begin
  if not public.turno_excepcion_autoriza() then
    raise exception 'Solo Gerencia o el administrador aprueban un turno histórico por excepción.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into s from public.turnos_historicos_susceptibles where turno_id = p_turno;
  if s.turno_id is null then
    raise exception 'Este turno no está entre los turnos históricos sin horas que identificó Gerencia: se aprueba con sus horas anotadas.';
  end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if length(v_motivo) < 20 then raise exception 'Escriba el motivo de la excepción (al menos 20 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if exists (select 1 from public.horas_efectivas_turno where turno_id = p_turno) then
    raise exception 'El turno ya tiene horas anotadas: apruébelo de la forma normal.';
  end if;
  v_ver := public.turno_excepcion_ver(p_turno);
  if exists (select 1 from jsonb_array_elements(v_ver -> 'controles') x where not (x ->> 'ok')::boolean) then
    raise exception 'La excepción resuelve solo las horas. Falta resolver: %.',
      (select string_agg(x ->> 'texto' || coalesce(' (' || (x ->> 'detalle') || ')', ''), '; ')
         from jsonb_array_elements(v_ver -> 'controles') x where not (x ->> 'ok')::boolean);
  end if;
  v_antes := public.turno_integridad(p_turno);
  insert into public.aprobaciones_excepcionales_turno (turno_id, equipos, motivo, respaldo, archivo, controles, integridad)
  values (p_turno, v_ver -> 'equipos', v_motivo, nullif(btrim(coalesce(p_respaldo, '')), ''), nullif(p_archivo, ''), v_ver -> 'controles', v_antes)
  returning id into v_id;
  -- La aprobación normal, con todos sus controles.
  perform public.aprobar_turno(p_turno, v_motivo);
  v_despues := public.turno_integridad(p_turno);
  if v_despues is distinct from v_antes then
    raise exception 'La aprobación cambió existencias o registros del turno: se deshizo por completo.';
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'integridad', v_antes);
end $$;

-- Lo que falta para aprobar: con la excepción vigente no se piden las horas; los aditivos sí.
create or replace function public.faltantes_cierre_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  -- Fase 0: solo quien lee planta (o una función de la base, como cerrar_turno) ve lo que falta.
  if t.id is null or not (public.lee_planta() or public.es_llamada_interna()) or not public.cierre_con_datos_reales(t.linea_id) then
    return jsonb_build_object('aplica', false, 'horas', '[]'::jsonb, 'aditivos', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre) order by q.nombre), '[]')
    into v_horas
    from public.equipos_planta q
   where q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id)
     -- Aprobación excepcional: horas históricas inexistentes, autorizadas por Gerencia para ese turno.
     and not public.turno_sin_horas_historicas(t.id);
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
end $function$;

-- Aprobación: mismos controles; con la excepción queda «aprobado_excepcional» en el historial.
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text DEFAULT NULL::text)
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
  v_gerencia boolean := public.tiene_perfil('gerencia');
  v_super boolean;
  v_rojas jsonb;
  v_bloquea text;
  v_excep boolean := public.turno_sin_horas_historicas(p_turno);
begin
  if not (v_admin or public.tiene_perfil('produccion') or v_gerencia or (v_excep and public.turno_excepcion_autoriza())) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- J2c: lo que registró el supervisor en reemplazo del jefe lo aprueba gerencia (o el administrador).
  v_super := public.turno_por_supervisor(t.id);
  if v_super and not (v_admin or v_gerencia or (v_excep and public.turno_excepcion_autoriza())) then
    raise exception 'Este turno lo registró el supervisor: lo aprueba gerencia.' using errcode = '42501';
  end if;
  if not v_super and not v_admin and not public.tiene_perfil('produccion') and not v_excep then
    raise exception 'Gerencia aprueba solo los turnos que registró el supervisor; este lo aprueba producción.' using errcode = '42501';
  end if;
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
         motivo_aprobacion = case when v_fuera or v_rend or v_alerta or v_propio or v_excep then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_excep then 'aprobado_excepcional' when v_fuera or v_rend or v_alerta or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_rend or v_alerta or v_propio or v_excep then left(case when v_excep then 'Horas sin registro histórico. ' else '' end
            || case when v_propio then 'Aprobación propia: ' else '' end
            || case when v_alerta then 'Alertas: ' || (a ->> 'texto') || '. ' else '' end
            || case when v_rend then 'Rendimiento ' || coalesce(public.pct_texto((r ->> 'rendimiento_pct')::numeric), 'sin dato') || ': ' else '' end
            || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $function$;

-- OEE de todos los turnos (el cálculo de siempre): lo usan los controles, que no se relajan con la excepción.
create or replace function public.oee_turnos_todos(p_turnos uuid[])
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

-- OEE que se muestra y se promedia: deja fuera los turnos con horas históricas desconocidas.
create or replace function public.oee_turnos(p_turnos uuid[])
 returns jsonb
 language sql
 stable security definer
 set search_path to 'public'
as $function$
  select public.oee_turnos_todos(array(select x from unnest(coalesce(p_turnos, '{}')) x where not public.turno_sin_horas_historicas(x)))
$function$;

-- Alertas rojas: siguen revisando el OEE imposible aunque el turno sea de la excepción.
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  o := public.oee_turnos_todos(array[t.id]);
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
end $function$;

-- Horas por máquina: «desconocido» en los turnos de la excepción (la marcha supuesta queda solo para explicar la producción ya asentada).
create or replace function public.horas_equipos_turno(p_turno uuid)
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
  v_excep boolean := public.turno_sin_horas_historicas(p_turno);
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
           'fuente', case when v_excep then 'desconocido' when c.efectivas_h is not null then case when c.efectivas_origen = 'horometro' then 'horometro' else 'manual' end
                          when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.efectivas_h is not null then c.efectivas_h
                            when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;

-- Energía: sin horas conocidas no se calcula (null, no cero).
create or replace function public.energia_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  h jsonb;
  v_factor numeric;
  v_eq jsonb;
  v_kwh numeric;
  v_sin integer;
  v_medidor numeric;
begin
  h := public.horas_equipos_turno(p_turno);
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  select coalesce(jsonb_agg(x || jsonb_build_object('kwh', case when x ->> 'fuente' <> 'desconocido' then round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1) end)
                            order by x ->> 'nombre'), '[]'),
         sum(round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1)) filter (where x ->> 'fuente' <> 'desconocido')
    into v_eq, v_kwh
    from jsonb_array_elements(h -> 'equipos') x
   where x ->> 'potencia_kw' is not null;
  select count(*) into v_sin from jsonb_array_elements(h -> 'equipos') x where x ->> 'potencia_kw' is null;
  select sum(c.lectura - a.lectura) into v_medidor
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = p_turno and a.momento = 'apertura';
  return jsonb_build_object('turno_h', h -> 'turno_h', 'factor_carga', v_factor, 'equipos', v_eq,
                            'kwh', round(v_kwh, 1), 'horas_desconocidas', public.turno_sin_horas_historicas(p_turno), 'equipos_sin_potencia', v_sin, 'kwh_medidor', v_medidor);
end $function$;

-- Balance: kWh por tonelada solo si se conocen las horas de todos los turnos; el resto del balance no cambia.
create or replace function public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text DEFAULT 'turno'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0; v_his_ext numeric := 0; v_partido numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
  -- T1b: producto en proceso, envasado con su peso real y rendimiento en tres cifras.
  v_primero uuid; v_ultimo uuid;
  v_proc_ini numeric; v_proc_fin numeric; v_ini_reg boolean; v_fin_reg boolean; v_disp numeric;
  v_env_nom numeric := 0; v_env_est numeric := 0;
  v_teorico numeric; v_kg_t numeric; v_kg_t_bruto numeric; v_kg_t_total numeric; v_prod_soya numeric; v_rend_ms numeric; v_ms_env numeric;
  -- E2 (A4): línea con producción estimada (harina): sale de la línea el llenado del silo.
  v_est boolean; v_llenado numeric := 0; v_prod numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  -- T1a: tolerancia según el periodo (el turno es informativo; día y semana, el oficial).
  v_tol := case p_periodo when 'dia' then l.tolerancia_dia_pct when 'semana' then l.tolerancia_balance_pct
                          else l.tolerancia_turno_pct end;

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- T1b: lo que había dentro de la línea al abrir el primer turno y lo que quedó al cerrar el último.
  select id into v_primero from public.turnos_planta where id = any (p_turnos) order by abierto_en, id limit 1;
  select id into v_ultimo from public.turnos_planta where id = any (p_turnos) order by abierto_en desc, id desc limit 1;
  v_proc_ini := public.en_proceso_kg(v_primero, 'apertura');
  v_proc_fin := public.en_proceso_kg(v_ultimo, 'cierre');
  v_ini_reg := v_proc_ini is not null; v_fin_reg := v_proc_fin is not null;
  v_proc_ini := coalesce(v_proc_ini, 0); v_proc_fin := coalesce(v_proc_fin, 0);
  v_disp := v_entradas + v_proc_ini - v_proc_fin;

  -- Humedad de entrada (T1a): la medida en el turno en la alimentación de la extrusora (etapa marcada
  -- «humedad de entrada»); si no se midió, la de la recepción de cada lote consumido (dato del mismo grano).
  select round(avg(e.valor), 2), count(*) into v_h_e, v_h_e_medidas
    from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
   where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_entrada;
  if v_h_e is not null then
    v_h_e_origen := 'medida';
  else
    select coalesce(sum((d ->> 'kg')::numeric), 0),
           coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
      into v_kg_h, v_ms_h
      from public.eventos_turno e
      cross join lateral jsonb_array_elements(e.detalle) d
      join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
     where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
    if v_kg_h > 0 then
      v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
      v_h_e_origen := 'recepcion';
      if v_kg_h < v_entradas - 0.5 then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
          'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
      end if;
    end if;
  end if;

  -- Mermas por grupo (M1): el reproceso vuelve a la línea y no es pérdida; HIS-EXT, grano partido y
  -- «pasa a harina» salen de la línea pero se aprovechan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('his_ext', 'partido', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'his_ext'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'partido'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_his_ext, v_partido, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  -- T1b: el envasado cuenta con su peso real (big bag de balanza; sacos corregidos con la muestra de 5).
  select coalesce(sum(kg_balance), 0), coalesce(sum(kg_balance) filter (where origen = 'nominal'), 0),
         coalesce(sum(kg_balance) filter (where origen = 'estimado'), 0)
    into v_env, v_env_nom, v_env_est
    from public.envasado_balance(p_turnos);
  v_est := l.registro_produccion = 'estimado';
  select coalesce(sum(kg), 0) into v_llenado from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'llenado' and anulado_en is null;
  -- E2 (A4): en la harina lo envasado sale del silo (puede ser de otro turno): la salida de la línea es el llenado.
  v_prod := case when v_est then v_llenado else v_env end;
  v_salidas := v_prod + v_trans;
  if v_env_nom > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'peso_nominal',
      'texto', format('%s kg envasados con peso nominal (big bags sin peso de balanza o sacos sin muestra de 5). El balance es menos confiable.', round(v_env_nom)));
  end if;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Tipos consumidos que no están marcados para esta línea (solo aviso, nunca bloquea).
  select v_avisos || coalesce(jsonb_agg(jsonb_build_object('tipo', 'tipo_no_marcado', 'producto_id', q.id, 'producto', q.nombre,
           'texto', format('%s no está marcado para la línea %s: se consumieron %s kg. Revise si fue a propósito.', q.nombre, l.nombre, round(q.kg)))
           order by q.nombre), '[]')
    into v_avisos
    from (select p.id, p.nombre, sum((d ->> 'kg')::numeric) kg
            from public.eventos_turno e
            cross join lateral jsonb_array_elements(e.detalle) d
            join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
            join public.productos p on p.id = lp.producto_id
           where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
             and public.tipo_no_marcado(p.id, p_linea)
           group by p.id, p.nombre) q;

  -- Humedad de salida (solo base seca), T1a: solo medidas del mismo turno, nunca de otro. Cada envasado
  -- o transferencia toma la última medida anterior de su turno (o la primera posterior si no hay antes),
  -- y el promedio se pondera por esos kg.
  if l.base_seca then
    select round(sum(s.kg * h.valor) / nullif(sum(s.kg) filter (where h.valor is not null), 0), 2),
           coalesce(sum(s.kg) filter (where h.valor is null), 0)
      into v_h_s, v_sin_h
      from public.eventos_turno s
      left join lateral (
        select e.valor from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
         where e.turno_id = s.turno_id and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         order by (e.registrado_en <= s.registrado_en) desc,
                  abs(extract(epoch from e.registrado_en - s.registrado_en))
         limit 1) h on true
     where s.turno_id = any (p_turnos) and s.tipo in ('envasado', 'transferencia') and s.anulado_en is null;
    select count(*), max(e.registrado_en) into v_h_s_medidas, v_h_s_cuando
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida;
    select et.nombre into v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_sin_h > 0 then
      -- Un turno envasó sin medir la humedad de salida: no se calcula (gris), no se toma la de otro turno.
      v_h_s := null;
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad_salida',
        'texto', format('%s kg salieron en un turno sin humedad de salida medida: no se puede calcular. Registre la humedad en ese turno.', round(v_sin_h)));
    elsif v_salidas = 0 then
      v_h_s := coalesce((select round(avg(e.valor), 2) from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
                          where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida), v_h_e);
    end if;
    if v_entradas > 0 and v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', 'Falta la humedad de entrada: no se puede calcular. Mídala en la alimentación de la extrusora.');
    end if;
  end if;

  -- Diferencia no explicada. T1b: sobre lo disponible = consumo + en proceso al inicio − en proceso al final.
  if v_entradas > 0 or v_proc_ini > 0 then
    if v_disp <= 0 then
      v_semaforo := 'error_datos';
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Quedó más producto en proceso (%s kg) que lo que entró y había al inicio (%s kg): revise el producto en proceso.',
                        round(v_proc_fin), round(v_entradas + v_proc_ini)));
    else
      if l.base_seca and v_h_e is not null and v_h_s is not null then
        v_ms_e := v_disp * (1 - v_h_e / 100);
        v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
        v_dif_ms := v_ms_e - v_ms_s;
        v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
        v_dif := v_dif_ms / (1 - v_h_e / 100);
        v_agua := v_disp - v_merma - v_merma_est - v_salidas - v_dif;
        v_ref := v_dif_ms_pct;
        v_ms_env := v_prod * (1 - v_h_s / 100);
        v_rend_ms := round(v_ms_env / v_ms_e * 100, 1);
      else
        v_dif := v_disp - v_merma - v_merma_est - v_salidas;
        v_ref := round(v_dif / v_disp * 100, 2);
      end if;
      v_dif_pct := round(v_dif / v_disp * 100, 2);
      v_semaforo := case
        -- T1a: salió más de lo que había (en kg): falta un consumo o hay un registro duplicado.
        when v_salidas + v_merma + v_merma_est > v_disp + 0.5 then 'error_datos'
        -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
        when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
        when abs(v_ref) <= v_tol then 'verde'
        when abs(v_ref) <= 2 * v_tol then 'amarillo'
        else 'rojo' end;
      -- E2 (A4): la harina estimada no se juzga por turno ni por día (consumo y llenado salen de la receta):
      -- la diferencia real se revisa en el corte quincenal.
      if v_est then v_semaforo := 'estimado'; end if;
      if v_semaforo = 'error_datos' then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
          'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos y en proceso (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                          round(v_salidas + v_merma + v_merma_est), round(v_disp), round(v_salidas + v_merma + v_merma_est - v_disp)));
      end if;
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

  -- T1b: kg de producto por tonelada de soya y % del teórico del producto de la línea.
  if v_est and v_semaforo is distinct from 'sin_datos' then
    v_semaforo := 'estimado';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'estimado',
      'texto', 'Harina estimada por horas de extrusora: consumo y llenado salen de la receta. La diferencia real se revisa en el corte quincenal.');
  end if;
  -- Fase 1 (hallazgo 18): los aditivos no son soya; el kg/t compara solo lo que salió de la soya.
  v_prod_soya := greatest(v_prod - v_aditivos, 0);
  if v_soya > 0 then
    v_kg_t := round(v_prod_soya / (v_soya / 1000), 0);
    v_kg_t_bruto := round(v_prod / (v_soya / 1000), 0);
  end if;
  if v_entradas > 0 then v_kg_t_total := round(v_prod / (v_entradas / 1000), 0); end if;
  select p.rendimiento_teorico_kg_t into v_teorico from public.productos p where p.id = l.producto_id;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  -- Plan harina: energía calculada (potencia × horas de marcha × factor de carga); el medidor es opcional.
  select sum((public.energia_turno_interna(x) ->> 'kwh')::numeric) into v_kwh from unnest(p_turnos) x;

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'periodo', coalesce(p_periodo, 'turno'),
    'tolerancia_pct', v_tol,
    'tolerancias', jsonb_build_object('turno', l.tolerancia_turno_pct, 'dia', l.tolerancia_dia_pct, 'semana', l.tolerancia_balance_pct),
    'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e,
                                   'humedad_origen', v_h_e_origen, 'humedad_medidas', v_h_e_medidas),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo),
                                  'producto_id', p.id, 'producto', p.nombre,
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo', p.id, p.nombre) q),
    'por_tipo', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'producto_id', p.id, 'producto', coalesce(p.nombre, 'Sin tipo'),
                                  'kg', sum((d ->> 'kg')::numeric),
                                  'pct', case when v_entradas > 0 then round(sum((d ->> 'kg')::numeric) / v_entradas * 100, 1) end,
                                  'humedad_pct', round(sum((d ->> 'kg')::numeric * r.humedad_pct)
                                                       / nullif(sum((d ->> 'kg')::numeric) filter (where r.humedad_pct is not null), 0), 2),
                                  'lotes', count(distinct d ->> 'codigo'),
                                  'silos', coalesce(jsonb_agg(distinct s.codigo) filter (where s.codigo is not null), '[]'),
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, p.id, p.nombre) q),
    -- E4 (B2): cada motivo una sola vez por grupo (el cierre del día reparte la merma en los 3 turnos).
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', g.etapa, 'orden', min(g.orden), 'estimada', g.estimada,
                                  'destino', g.destino,
                                  'orden_destino', case g.destino when 'descarte' then 1 when 'his_ext' then 2 when 'partido' then 3
                                                        when 'harina' then 4 else 5 end,
                                  'kg', sum(g.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', g.motivo, 'kg', g.kg) order by g.kg desc, g.motivo)) x
          from (select coalesce(et.nombre, 'Sin etapa') as etapa, min(et.orden) as orden, e.estimada,
                       coalesce(e.destino, 'descarte') as destino, m.nombre as motivo, sum(e.kg) as kg
                  from public.eventos_turno e
                  left join public.etapas_planta et on et.id = e.etapa_id
                  left join public.motivos_planta m on m.id = e.motivo_id
                 where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
                 group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte'), m.nombre) g
         group by g.etapa, g.estimada, g.destino) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto', x ->> 'presentacion'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', b.presentacion,
                                  'kg', sum(b.kg_balance), 'kg_registrado', sum(b.kg), 'unidades', sum(b.unidades),
                                  -- Origen del peso: el menos confiable del grupo.
                                  'origen', case when bool_or(b.origen = 'nominal') then 'nominal'
                                                 when bool_or(b.origen = 'estimado') then 'estimado' else 'pesado' end,
                                  'muestra_kg', max(b.muestra_kg),
                                  'lotes', jsonb_agg(distinct b.lote)) x
          from public.envasado_balance(p_turnos) b join public.productos p on p.id = b.producto_id
         group by p.nombre, b.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_nominal_kg', v_env_nom, 'envasado_estimado_kg', v_env_est,
    'proceso', jsonb_build_object('inicio_kg', v_proc_ini, 'fin_kg', v_proc_fin, 'inicio_registrado', v_ini_reg,
                                  'fin_registrado', v_fin_reg, 'disponible_kg', v_disp),
    'rendimiento', jsonb_build_object('ms_pct', v_rend_ms, 'ms_salida_kg', round(v_ms_env), 'ms_entrada_kg', round(v_ms_e),
                                      'kg_t', v_kg_t, 'kg_t_con_aditivos', v_kg_t_bruto, 'kg_t_entrada_total', v_kg_t_total,
                                      'aditivos_t', round(v_aditivos / 1000, 2), 'envasado_t', round(v_env / 1000, 1), 'soya_t', round(v_soya / 1000, 1),
                                      'teorico_kg_t', v_teorico,
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end,
                                      -- E4 (B1): lo recuperado (HIS-EXT, partido, harina) no es pérdida: rendimiento sumándolo.
                                      'recuperado_kg', v_recuperado,
                                      'con_recuperado_kg_t', case when v_soya > 0 and v_recuperado > 0 then round((v_prod_soya + v_recuperado) / (v_soya / 1000), 0) end,
                                      'con_recuperado_pct', case when v_teorico > 0 and v_soya > 0 and v_recuperado > 0
                                                                 then round((v_prod_soya + v_recuperado) / (v_soya / 1000) / v_teorico * 100, 1) end),
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso,
                                        'his_ext_kg', v_his_ext, 'partido_kg', v_partido),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo, 'estimado', v_est, 'llenado_kg', v_llenado,
    'rendimiento_pct', case when v_entradas > 0 then round(v_prod / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_prod_soya / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'turnos_sin_horas', (select count(*) from unnest(p_turnos) x where public.turno_sin_horas_historicas(x)),
    'kwh_t', case when v_kwh is not null and v_env > 0
                   and not exists (select 1 from unnest(p_turnos) x where public.turno_sin_horas_historicas(x)) then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $function$;

-- Energía del período: informa cuántos turnos quedan fuera por no tener horas.
create or replace function public.energia_periodo(p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_factor numeric;
  v_kwh numeric;
  v_turnos integer;
  v_sin integer;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción ven la energía del período.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  select count(*), sum((public.energia_turno_interna(t.id) ->> 'kwh')::numeric)
    into v_turnos, v_kwh
    from public.turnos_planta t
   where t.fecha between p_desde and p_hasta and t.estado in ('cerrado', 'aprobado');
  select count(*) into v_sin from public.turnos_planta t
   where t.fecha between p_desde and p_hasta and t.estado in ('cerrado', 'aprobado') and public.turno_sin_horas_historicas(t.id);
  return jsonb_build_object('turnos_sin_horas', v_sin, 'desde', p_desde, 'hasta', p_hasta, 'turnos', v_turnos, 'factor_actual', v_factor,
                            'kwh_calculado', round(v_kwh, 1),
                            'kwh_placa', case when v_factor > 0 then round(v_kwh / v_factor, 1) end);
end $function$;

-- Datos para el costo: horas efectivas y kg/h solo con turnos de horas conocidas; kilos, consumos y mermas, todos.
create or replace function public.datos_costo_turnos(p_turnos uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with tur as (
    select t.*, l.nombre as linea, tp.nombre as turno_nombre, l.registro_produccion = 'estimado' as est,
           coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin,
           p.inicio as real_ini, p.fin as real_fin, p.minutos as real_min,
           public.turno_sin_horas_historicas(t.id) as sin_horas
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id
      cross join lateral public.periodo_turno_real(t) p
     where t.id = any (p_turnos)
  ),
  horas as (
    select coalesce(sum(extract(epoch from (fin - ini + case when fin <= ini then interval '24 hours' else interval '0' end)) / 3600)
                    filter (where ini is not null and fin is not null), 0) as programadas,
           coalesce(sum(real_min), 0) / 60.0 as reales,
           coalesce(sum(real_min) filter (where not sin_horas), 0) / 60.0 as conocidas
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
           coalesce(sum(case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                             else greatest(0, ceil(extract(epoch from least(coalesce(e.parada_fin, e.parada_inicio + make_interval(mins => e.minutos), t.real_fin), t.real_fin)
                                                                       - greatest(e.parada_inicio, t.real_ini)) / 60)) end) filter (where not t.sin_horas), 0) as minutos_conocidas,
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
    select coalesce(sum(e.kg) filter (where (e.tipo = 'envasado' and not t.est) or (e.tipo = 'llenado' and t.est)), 0) as kg,
           coalesce(sum(e.kg) filter (where not t.sin_horas and ((e.tipo = 'envasado' and not t.est) or (e.tipo = 'llenado' and t.est))), 0) as kg_conocidas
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
           greatest((select conocidas from horas) - (select minutos_conocidas from paradas) / 60.0, 0) as h_efec,
           (select kg_conocidas from salida) as salida_conocida,
           (select count(*) from tur where sin_horas) as sin_horas,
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
    -- Los turnos con horas históricas desconocidas no entran en horas efectivas ni en kg por hora.
    'turnos_sin_horas', tot.sin_horas,
    'horas_efectivas', round(tot.h_efec, 2),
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
    'kg_h_efectivo', case when tot.h_efec > 0 then round(tot.salida_conocida / tot.h_efec, 1) end,
    'rendimiento_pct', case when tot.consumo_kg > 0 then round(tot.salida_kg / tot.consumo_kg * 100, 1) end)
  from tot
$function$;

-- Reporte por turno: horas en marcha y disponibilidad vacías si no hay registro histórico.
create or replace function public.turnos_produccion(p_desde date, p_hasta date, p_linea uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t record;
  b jsonb;
  o jsonb;
  h jsonb;
  v_marcha numeric;
  v_horario numeric;
  v_fuente text;
  v_disp numeric;
  v_productos jsonb;
  v_filas jsonb := '[]';
begin
  if not public.ve_balance_planta() then raise exception 'Sin permiso para ver los reportes de producción.'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el período.'; end if;
  if p_hasta - p_desde > 92 then raise exception 'El reporte por turno va hasta 93 días: elija un período más corto.'; end if;

  for t in select tp.id, tp.fecha, tp.estado, tp.abierto_en, tp.linea_id, l.nombre as linea, l.codigo,
                  l.registro_produccion = 'estimado' as estimado, pl.nombre as turno
             from public.turnos_planta tp
             join public.lineas_planta l on l.id = tp.linea_id
             join public.turnos_plantilla pl on pl.id = tp.turno_id
            where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)
            order by tp.fecha desc, tp.abierto_en desc loop
    b := public.calcular_balance_planta(t.linea_id, array[t.id], 'dia');
    o := public.oee_turnos(array[t.id]);
    if t.estimado then
      h := public.horas_equipos_turno(t.id);
      select avg((e ->> 'marcha_h')::numeric),
             case when bool_or(e ->> 'fuente' = 'desconocido') then 'desconocido'
                  when bool_and(e ->> 'fuente' = 'horometro') then 'horometro'
                  when bool_or(e ->> 'fuente' = 'horometro') then 'mixta' else 'horario' end
        into v_marcha, v_fuente
        from jsonb_array_elements(coalesce(h -> 'equipos', '[]')) e;
      v_horario := coalesce((h ->> 'turno_h')::numeric, (o ->> 'real_min')::numeric / 60);
      v_marcha := coalesce(v_marcha, (o ->> 'marcha_min')::numeric / 60);
      v_fuente := coalesce(v_fuente, 'horario');
      if v_fuente = 'desconocido' then v_marcha := null; end if;
      v_disp := case when v_horario > 0 and v_marcha is not null then round(least(v_marcha / v_horario, 1) * 100, 1) end;
    else
      v_horario := coalesce((o ->> 'real_min')::numeric, 0) / 60;
      v_marcha := coalesce((o ->> 'marcha_min')::numeric, 0) / 60;
      v_fuente := 'horario';
      v_disp := (o ->> 'disponibilidad_pct')::numeric;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('producto', p.nombre, 'presentacion', s.presentacion, 'kg', s.kg, 'unidades', s.uni)
                              order by s.kg desc), '[]')
      into v_productos
      from (select e.producto_id, e.presentacion, sum(e.kg) as kg, sum(coalesce(e.unidades, 0)) as uni
              from public.eventos_turno e
             where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
             group by 1, 2) s
      left join public.productos p on p.id = s.producto_id;
    v_filas := v_filas || jsonb_build_object(
      'id', t.id, 'fecha', t.fecha, 'estado', t.estado, 'linea_id', t.linea_id, 'linea', t.linea, 'codigo', t.codigo,
      'estimado', t.estimado, 'turno', t.turno,
      'envasado_kg', coalesce((b ->> 'envasado_kg')::numeric, 0), 'envasado_unidades', coalesce((b ->> 'envasado_unidades')::numeric, 0),
      'llenado_kg', coalesce((b ->> 'llenado_kg')::numeric, 0), 'aditivos_kg', coalesce((b -> 'entradas' ->> 'aditivos_kg')::numeric, 0),
      'productos', v_productos,
      'horario_h', round(coalesce(v_horario, 0), 2), 'marcha_h', case when v_fuente <> 'desconocido' then round(coalesce(v_marcha, 0), 2) end, 'fuente', v_fuente,
      'disponibilidad_pct', v_disp, 'parada_min', coalesce((b ->> 'parada_min')::numeric, 0));
  end loop;
  return v_filas;
end;
$function$;

-- Resumen de la línea: horas y disponibilidad sin los turnos de horas desconocidas, y cuántos son.
create or replace function public.resumen_produccion_linea(p_linea uuid, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_est boolean;
  v_todos uuid[];
  v_aprob uuid[];
  v_dia record;
  b jsonb;
  o jsonb;
  v_dias jsonb := '[]';
  v_env numeric := 0; v_uni bigint := 0; v_llen numeric := 0; v_mp numeric := 0; v_soya numeric := 0; v_adit numeric := 0;
  v_his numeric := 0; v_desc numeric := 0; v_repr numeric := 0; v_merma numeric := 0; v_par numeric := 0;
  v_env_ofi numeric := 0; v_llen_ofi numeric := 0;
  v_rend_env numeric := 0; v_rend_soya numeric := 0; v_dias_rend integer := 0; v_dias_sin_cierre integer := 0;
  v_horario numeric := 0; v_marcha numeric := 0; v_plan_min numeric := 0; v_n_horo integer := 0; v_n_hor integer := 0;
  v_equipos jsonb := '[]';
  v_silo_env numeric := 0; v_silo_uni bigint := 0;
  v_productos jsonb;
  v_harina jsonb;
  v_atender jsonb := '[]';
  v_n integer;
  q record;
  h jsonb;
  e jsonb;
begin
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then return null; end if;
  v_est := l.registro_produccion = 'estimado';

  select coalesce(array_agg(id order by abierto_en), '{}'),
         coalesce(array_agg(id order by abierto_en) filter (where estado = 'aprobado'), '{}')
    into v_todos, v_aprob
    from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta;

  -- Por día: el mismo cálculo del Parte diario.
  for v_dia in select fecha, array_agg(id order by abierto_en) as turnos,
                      count(*) filter (where estado = 'aprobado') as aprobados,
                      count(*) filter (where estado = 'abierto') as abiertos,
                      bool_and(estado = 'aprobado') as todo_aprobado
                 from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta
                group by fecha order by fecha loop
    b := public.calcular_balance_planta(p_linea, v_dia.turnos, 'dia');
    o := public.oee_turnos(v_dia.turnos);
    v_env := v_env + coalesce((b ->> 'envasado_kg')::numeric, 0);
    v_uni := v_uni + coalesce((b ->> 'envasado_unidades')::numeric, 0)::bigint;
    v_llen := v_llen + coalesce((b ->> 'llenado_kg')::numeric, 0);
    v_mp := v_mp + coalesce((b -> 'entradas' ->> 'total_kg')::numeric, 0);
    v_soya := v_soya + coalesce((b -> 'entradas' ->> 'soya_kg')::numeric, 0);
    v_adit := v_adit + coalesce((b -> 'entradas' ->> 'aditivos_kg')::numeric, 0);
    v_his := v_his + coalesce((b -> 'merma_destino' ->> 'his_ext_kg')::numeric, 0);
    v_desc := v_desc + coalesce((b -> 'merma_destino' ->> 'descarte_kg')::numeric, 0);
    v_repr := v_repr + coalesce((b -> 'merma_destino' ->> 'reproceso_kg')::numeric, 0);
    v_merma := v_merma + coalesce((b ->> 'merma_kg')::numeric, 0);
    v_par := v_par + coalesce((b ->> 'parada_min')::numeric, 0);
    if v_dia.todo_aprobado then
      v_env_ofi := v_env_ofi + coalesce((b ->> 'envasado_kg')::numeric, 0);
      v_llen_ofi := v_llen_ofi + coalesce((b ->> 'llenado_kg')::numeric, 0);
    end if;
    -- Rendimiento solo en líneas pesadas y días con materia prima registrada (soya: con cierre del día).
    if not v_est and coalesce((b -> 'entradas' ->> 'soya_kg')::numeric, 0) > 0 then
      v_rend_env := v_rend_env + coalesce((b ->> 'envasado_kg')::numeric, 0);
      v_rend_soya := v_rend_soya + (b -> 'entradas' ->> 'soya_kg')::numeric;
      v_dias_rend := v_dias_rend + 1;
    elsif not v_est then
      v_dias_sin_cierre := v_dias_sin_cierre + 1;
    end if;
    v_dias := v_dias || jsonb_build_object(
      'fecha', v_dia.fecha, 'turnos', cardinality(v_dia.turnos), 'aprobados', v_dia.aprobados, 'abiertos', v_dia.abiertos,
      'provisional', not v_dia.todo_aprobado,
      'envasado_kg', (b ->> 'envasado_kg')::numeric, 'envasado_unidades', (b ->> 'envasado_unidades')::numeric,
      'llenado_kg', (b ->> 'llenado_kg')::numeric,
      'materia_prima_kg', (b -> 'entradas' ->> 'total_kg')::numeric, 'soya_kg', (b -> 'entradas' ->> 'soya_kg')::numeric,
      'aditivos_kg', (b -> 'entradas' ->> 'aditivos_kg')::numeric,
      'his_ext_kg', (b -> 'merma_destino' ->> 'his_ext_kg')::numeric, 'descarte_kg', (b -> 'merma_destino' ->> 'descarte_kg')::numeric,
      'reproceso_kg', (b -> 'merma_destino' ->> 'reproceso_kg')::numeric,
      'rendimiento_pct', case when not v_est then (b ->> 'rendimiento_soya_pct')::numeric end,
      'semaforo', b ->> 'semaforo',
      'disponibilidad_pct', (o ->> 'disponibilidad_pct')::numeric, 'desempeno_pct', (o ->> 'desempeno_pct')::numeric,
      'calidad_pct', (o ->> 'calidad_pct')::numeric, 'oee', (o ->> 'oee')::numeric,
      'parada_min', (b ->> 'parada_min')::numeric);
  end loop;

  o := case when cardinality(v_todos) > 0 then public.oee_turnos(v_todos) end;

  -- Horas: en la harina, horómetro de cada extrusora (o horario − paradas); en lo demás, las del desempeño (OEE).
  if v_est and cardinality(v_todos) > 0 then
    for q in select x.id from unnest(v_todos) x(id) where not public.turno_sin_horas_historicas(x.id) loop
      h := public.horas_equipos_turno(q.id);
      v_horario := v_horario + coalesce((h ->> 'turno_h')::numeric, 0);
      for e in select * from jsonb_array_elements(coalesce(h -> 'equipos', '[]')) loop
        if e ->> 'fuente' = 'horometro' then v_n_horo := v_n_horo + 1; else v_n_hor := v_n_hor + 1; end if;
        v_equipos := v_equipos || jsonb_build_object('id', e -> 'id', 'nombre', e -> 'nombre', 'marcha_h', (e ->> 'marcha_h')::numeric,
                                                      'turno_h', (e ->> 'turno_h')::numeric, 'fuente', e -> 'fuente');
      end loop;
    end loop;
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'marcha_h', round(marcha, 2), 'turno_h', round(turno, 2),
                                                 'horometro_turnos', nh, 'horario_turnos', nt) order by nombre), '[]'),
           coalesce(avg(marcha), 0)
      into v_equipos, v_marcha
      from (select x ->> 'id' as id, x ->> 'nombre' as nombre, sum((x ->> 'marcha_h')::numeric) as marcha, sum((x ->> 'turno_h')::numeric) as turno,
                   count(*) filter (where x ->> 'fuente' = 'horometro') as nh, count(*) filter (where x ->> 'fuente' <> 'horometro') as nt
              from jsonb_array_elements(v_equipos) x group by 1, 2) s;
  elsif o is not null then
    v_horario := coalesce((o ->> 'real_min')::numeric, 0) / 60;
    v_marcha := coalesce((o ->> 'marcha_min')::numeric, 0) / 60;
  end if;
  v_plan_min := coalesce((o ->> 'planificada_min')::numeric, 0);

  -- Productos envasados en los turnos del período (y, en harina, también desde silo sin turno).
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', s.producto_id, 'producto', p.nombre, 'presentacion', s.presentacion,
                                               'kg', s.kg, 'unidades', s.uni, 'origen', s.origen) order by s.kg desc), '[]')
    into v_productos
    from (select e.producto_id, e.presentacion, 'turno' as origen, sum(e.kg) as kg, sum(coalesce(e.unidades, 0)) as uni
            from public.eventos_turno e
           where e.turno_id = any (v_todos) and e.tipo = 'envasado' and e.anulado_en is null
           group by 1, 2
          union all
          select v.producto_id, v.presentacion, 'silo', sum(v.kg), sum(v.unidades)
            from public.envasados_silo v
           where v.linea_id = p_linea and v.anulado_en is null
             and (v.envasado_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
           group by 1, 2) s
    left join public.productos p on p.id = s.producto_id;

  if v_est then
    select coalesce(sum(kg), 0), coalesce(sum(unidades), 0) into v_silo_env, v_silo_uni
      from public.envasados_silo
     where linea_id = p_linea and anulado_en is null and (envasado_en at time zone 'America/La_Paz')::date between p_desde and p_hasta;
    v_harina := jsonb_build_object(
      'factor_en_uso', l.factor_capacidad,
      'envasado_silo_kg', v_silo_env, 'envasado_silo_unidades', v_silo_uni,
      'envasado_real_kg', v_env + v_silo_env,
      'cortes', coalesce((select jsonb_agg(jsonb_build_object('desde', c.desde, 'hasta', c.hasta, 'estado', c.estado,
                                  'estimado_kg', c.estimado_kg, 'real_kg', c.real_kg, 'diferencia_pct', c.diferencia_pct,
                                  'factor_actual', c.factor_actual, 'factor_propuesto', c.factor_propuesto,
                                  'factor_aprobado', c.factor_aprobado, 'aprobado_en', c.aprobado_en) order by c.hasta desc)
                            from (select * from public.cortes_quincena where linea_id = p_linea order by hasta desc limit 3) c), '[]'),
      'silos', coalesce((select jsonb_agg(jsonb_build_object('silo_id', s.id, 'codigo', s.codigo, 'capacidad_kg', s.capacidad_kg,
                                  'kg', x.kg, 'lotes', x.lotes, 'desde', x.desde, 'dias', ((now() at time zone 'America/La_Paz')::date - x.desde)) order by s.codigo)
                           from public.silos s
                           left join lateral (select round(coalesce(sum(lp.saldo_kg), 0), 1) as kg, count(*) filter (where lp.saldo_kg > 0) as lotes,
                                                     min(lp.fecha_produccion) filter (where lp.saldo_kg > 0) as desde
                                                from public.lotes_producidos lp
                                               where lp.silo_id = s.id and lp.clase = 'terminado' and lp.presentacion = 'granel') x on true
                          where s.linea_id = p_linea and s.activo), '[]'));
  end if;

  -- Por atender de la línea (todo lo que está pendiente hoy, no solo del período).
  select count(*) into v_n from public.turnos_planta where linea_id = p_linea and estado = 'cerrado';
  if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'por_aprobar', 'cantidad', v_n); end if;
  select count(*) into v_n from public.turnos_planta t
   where t.linea_id = p_linea and t.estado = 'abierto' and t.abierto_en < now() - interval '24 hours';
  if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'sin_cerrar', 'cantidad', v_n); end if;
  if l.registro_consumo = 'dia' then
    select count(distinct t.fecha) into v_n from public.turnos_planta t
     where t.linea_id = p_linea and t.fecha >= l.cierre_dia_desde and t.fecha < (now() at time zone 'America/La_Paz')::date
       and t.estado in ('cerrado', 'aprobado')
       and not exists (select 1 from public.cierres_dia_planta c where c.linea_id = p_linea and c.fecha = t.fecha and c.estado <> 'anulado');
    if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'cierre_dia', 'cantidad', v_n); end if;
  end if;
  if v_est then
    declare
      v_q record;
    begin
      select * into v_q from public.ultima_quincena((now() at time zone 'America/La_Paz')::date);
      if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha between v_q.desde and v_q.hasta)
         and not exists (select 1 from public.cortes_quincena where linea_id = p_linea and desde = v_q.desde) then
        v_atender := v_atender || jsonb_build_object('tipo', 'corte_pendiente', 'desde', v_q.desde, 'hasta', v_q.hasta,
                                                     'dias', (now() at time zone 'America/La_Paz')::date - v_q.hasta);
      end if;
    end;
    select count(*) into v_n from public.cortes_quincena where linea_id = p_linea and estado = 'por_aprobar';
    if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'corte_por_aprobar', 'cantidad', v_n); end if;
    for q in select x ->> 'codigo' as codigo, (x ->> 'dias')::integer as dias from jsonb_array_elements(v_harina -> 'silos') x
              where (x ->> 'kg')::numeric > 0 and (x ->> 'dias')::integer > 7 loop
      v_atender := v_atender || jsonb_build_object('tipo', 'silo_antiguo', 'silo', q.codigo, 'dias', q.dias);
    end loop;
  end if;

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'estimado', v_est, 'registro_consumo', l.registro_consumo,
    'capacidad_kg_h', l.capacidad_kg_h, 'desde', p_desde, 'hasta', p_hasta,
    'turnos', cardinality(v_todos), 'aprobados', cardinality(v_aprob), 'provisionales', cardinality(v_todos) - cardinality(v_aprob),
    'envasado_kg', v_env, 'envasado_unidades', v_uni, 'envasado_oficial_kg', v_env_ofi,
    'llenado_kg', v_llen, 'llenado_oficial_kg', v_llen_ofi,
    'produccion_kg', case when v_est then v_llen else v_env end,
    'materia_prima_kg', v_mp, 'soya_kg', v_soya, 'aditivos_kg', v_adit,
    'his_ext_kg', v_his, 'descarte_kg', v_desc, 'reproceso_kg', v_repr, 'merma_kg', v_merma,
    'rendimiento_pct', case when v_rend_soya > 0 then round(v_rend_env / v_rend_soya * 100, 1) end,
    'dias_con_rendimiento', v_dias_rend, 'dias_sin_cierre', v_dias_sin_cierre,
    'turnos_sin_horas', (select count(*) from unnest(v_todos) x(id) where public.turno_sin_horas_historicas(x.id)),
    'horas', jsonb_build_object('horario_h', round(v_horario, 2), 'marcha_h', round(v_marcha, 2),
                                'planificada_h', round(v_plan_min / 60, 2), 'parada_min', v_par,
                                'fuente', case when v_est then case when v_n_horo > 0 and v_n_hor = 0 then 'horometro'
                                                                    when v_n_horo > 0 then 'mixta' else 'horario' end
                                               else 'horario' end,
                                'disponibilidad_pct', case when v_horario - v_plan_min / 60 > 0
                                                           then round(least(v_marcha / (v_horario - v_plan_min / 60), 1) * 100, 1) end,
                                'equipos', v_equipos),
    'oee', o, 'dias', v_dias, 'productos', v_productos, 'harina', v_harina, 'por_atender', v_atender);
end $function$;

create policy turno_excepcion_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'erp' and split_part(name, '/', 1) = 'turnos-excepcion' and public.turno_excepcion_autoriza());
create policy turno_excepcion_leer on storage.objects for select to authenticated
  using (bucket_id = 'erp' and split_part(name, '/', 1) = 'turnos-excepcion' and public.turno_excepcion_autoriza());

revoke all on function public.turno_sin_horas_historicas(uuid), public.turno_excepcion_autoriza(), public.turno_revierte_excepcion(),
  public.aprobacion_excepcional_inmutable(), public.turno_integridad(uuid), public.turno_excepcion_ver(uuid), public.turnos_excepcionales(),
  public.aprobar_turno_excepcional(uuid, text, text, text), public.oee_turnos_todos(uuid[]) from public, anon, authenticated;
grant execute on function public.turno_sin_horas_historicas(uuid), public.turno_excepcion_autoriza(), public.turno_excepcion_ver(uuid),
  public.turnos_excepcionales(), public.aprobar_turno_excepcional(uuid, text, text, text) to authenticated;
