-- Cancelar un turno abierto por error y ver quién cargó cada registro (Gerencia, 26-dic-2026).
-- Hasta ahora un turno abierto por equivocación solo se podía cerrar: quedaba como trabajado y ocupaba la línea y el horario.
--   · Un turno sin registros se cancela con motivo. Queda en la historia con quién, cuándo y por qué, y libera la línea y el horario.
--   · Si tiene registros no se cancela: se muestran, con quién los cargó. Si son falsos, primero se anulan uno por uno.
--   · Lo hacen el administrador y Producción; el usuario de planta, no.
-- NADA cambia al aplicar esta migración: no cancela, no cierra ni recalcula ningún turno, y no mueve existencias.
-- «cancelado» es un estado más: lo que ya filtra por abierto, cerrado o aprobado lo deja fuera sin tocarlo.

-- 1. El estado y sus datos.
alter table public.turnos_planta
  add column cancelado_en timestamptz,
  add column cancelado_por uuid references public.usuarios(id) on delete set null,
  add column motivo_cancelacion text check (length(btrim(motivo_cancelacion)) between 10 and 300),
  -- Lo que el turno tenía anotado y no cuenta (personal, lecturas, horas, borrador): se guarda aquí al cancelarlo.
  add column cancelacion_datos jsonb,
  drop constraint turnos_planta_estado_check,
  add constraint turnos_planta_estado_check check (estado in ('abierto', 'cerrado', 'aprobado', 'cancelado')),
  drop constraint turnos_planta_cierre,
  add constraint turnos_planta_cierre check (
    case when estado = 'cancelado' then cerrado_en is not null
         else (estado = 'abierto') = (cerrado_en is null) and (cerrado_en is null) = (jefe_cierre_id is null) end),
  add constraint turnos_planta_cancelado check ((estado = 'cancelado') = (cancelado_en is not null) and (cancelado_en is null) = (motivo_cancelacion is null)),
  drop constraint turnos_planta_linea_id_fecha_turno_id_key;
create unique index turnos_planta_linea_id_fecha_turno_id_key on public.turnos_planta (linea_id, fecha, turno_id) where estado <> 'cancelado';
create index turnos_planta_cancelado_por on public.turnos_planta (cancelado_por) where cancelado_por is not null;

alter table public.turnos_historial
  drop constraint turnos_historial_accion_check,
  add constraint turnos_historial_accion_check
    check (accion in ('aprobado', 'aprobado_con_motivo', 'aprobado_excepcional', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha', 'cancelado'));

-- Las pantallas que leen los turnos directamente dejan de ver los cancelados; se consultan con turnos_cancelados.
drop policy turnos_planta_leer on public.turnos_planta;
create policy turnos_planta_leer on public.turnos_planta for select to authenticated using (public.lee_planta() and estado <> 'cancelado');

-- 2. Un turno cancelado no se cambia ni recibe registros. El bloqueo de la fila evita cancelar mientras otro equipo registra.
create function public.turno_cancelado_fijo() returns trigger
language plpgsql set search_path to 'public' as $$
declare v_libres text[] := array['abierto_por', 'aprobado_por', 'reabierto_por', 'devuelto_por', 'cancelado_por', 'equipo_id'];
begin
  -- Solo se admite que se vacíe quien ya no existe (borrado de un usuario o de una cuadrilla).
  if to_jsonb(new) - v_libres is distinct from to_jsonb(old) - v_libres then
    raise exception 'El turno está cancelado: no se cambia.';
  end if;
  return new;
end $$;
create trigger turnos_planta_cancelado_fijo before update on public.turnos_planta
  for each row when (old.estado = 'cancelado') execute function public.turno_cancelado_fijo();

create function public.turno_cancelado_no_admite() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare v_estado text;
begin
  select estado into v_estado from public.turnos_planta where id = new.turno_id for key share;
  if v_estado = 'cancelado' then raise exception 'El turno está cancelado: no admite registros.'; end if;
  return new;
end $$;
do $$
declare x text;
begin
  foreach x in array array['eventos_turno', 'turno_personal', 'mermas_borrador_turno', 'en_proceso_turno',
                           'lecturas_horometro_turno', 'lecturas_energia_turno', 'horas_efectivas_turno'] loop
    execute format('create trigger %I before insert on public.%I for each row execute function public.turno_cancelado_no_admite()', x || '_turno_cancelado', x);
  end loop;
end $$;

-- 3. Quién y cuándo cargó cada registro. «Fuera del horario»: un envasado cargado antes del inicio o después del margen de cierre.
-- Un turno atrasado se registra siempre después: no se marca.
create function public.turno_quien_registro(p_turnos uuid[])
returns table (evento_id uuid, turno_id uuid, tipo text, anulado boolean, usuario text, registrado_en timestamptz, fuera_de_horario boolean)
language sql stable security definer set search_path to 'public' as $$
  select e.id, e.turno_id, e.tipo, e.anulado_en is not null, u.nombre, e.registrado_en,
         e.tipo = 'envasado' and not t.registro_tardio
           and (e.registrado_en < w.inicio or e.registrado_en > w.fin + make_interval(mins => public.config_entero('cierre_tardio_min', 30)))
    from public.eventos_turno e
    join public.turnos_planta t on t.id = e.turno_id
    left join public.usuarios u on u.id = e.registrado_por
    left join lateral public.ventana_turno(t.id) w on true
   where public.lee_planta() and e.turno_id = any (p_turnos) and not e.asiento_estimado
   order by e.registrado_en, e.id
$$;

-- Registros vigentes de un turno, en palabras. Uso interno.
create function public.turno_registros_vigentes(p_turno uuid)
returns table (evento_id uuid, registrado_en timestamptz, usuario text, calculado boolean, texto text)
language sql stable security definer set search_path to 'public' as $$
  select e.id, e.registrado_en, u.nombre, e.asiento_estimado,
         case e.tipo when 'envasado' then 'Envasado' when 'merma' then 'Merma' when 'parada' then 'Parada' when 'consumo' then 'Consumo'
                     when 'llenado' then 'Producción a silo' when 'transferencia' then 'Transferencia' else initcap(replace(e.tipo, '_', ' ')) end
         || coalesce(' · ' || m.nombre, '')
         || case when e.unidades is not null then format(' · %s unidades', e.unidades)
                 when e.kg is not null then format(' · %s kg', replace(trim_scale(e.kg)::text, '.', ','))
                 when e.minutos is not null then format(' · %s min', e.minutos) else '' end
    from public.eventos_turno e
    left join public.usuarios u on u.id = e.registrado_por
    left join public.motivos_planta m on m.id = e.motivo_id
   where e.turno_id = p_turno and e.anulado_en is null
$$;

-- Por qué no se puede cancelar un turno, o nulo si se puede. La misma regla para la pantalla y para cancelar. Uso interno.
create function public.turno_cancelar_impide(t public.turnos_planta) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare v_n int; v_calc int; v_lista text;
begin
  if t.estado = 'cancelado' then return 'El turno ya está cancelado.'; end if;
  if t.estado = 'aprobado' then return 'El turno ya está aprobado: no se cancela.'; end if;
  select count(*) filter (where not calculado), count(*) filter (where calculado),
         string_agg(format('%s, %s a las %s', texto, coalesce(usuario, 'usuario sin nombre'), to_char(registrado_en at time zone 'America/La_Paz', 'HH24:MI')), '; ' order by registrado_en)
           filter (where not calculado)
    into v_n, v_calc, v_lista from public.turno_registros_vigentes(t.id);
  if v_n > 0 then
    return format('El turno tiene %s: %s. Si son reales, ciérrelo. Si son falsos, anúlelos primero, uno por uno.',
                  case when v_n = 1 then '1 registro' else v_n || ' registros' end, left(v_lista, 600));
  end if;
  if v_calc > 0 then return 'El cierre del turno calculó producción o consumo con sus horas: corrija las horas antes de cancelarlo.'; end if;
  if exists (select 1 from public.cierres_dia_planta c where c.linea_id = t.linea_id and c.fecha = t.fecha and c.estado <> 'anulado') then
    return format('El cierre del día %s ya cuenta este turno: anúlelo primero.', to_char(t.fecha, 'DD/MM'));
  end if;
  if exists (select 1 from public.partes_diarios p where p.fecha = t.fecha and p.estado = 'aprobado') then
    return format('El parte del %s ya está aprobado: pida al administrador que lo reabra.', to_char(t.fecha, 'DD/MM'));
  end if;
  return null;
end $$;

create function public.puede_cancelar_turnos() returns boolean
language sql stable security definer set search_path to 'public' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')
$$;

-- 4. Lo que ve la pantalla antes de cancelar.
create function public.turno_cancelar_ver(p_turno uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t public.turnos_planta;
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object(
    'autorizado', public.puede_cancelar_turnos(),
    'impide', public.turno_cancelar_impide(t),
    'abierto_por', (select nombre from public.usuarios where id = t.abierto_por),
    'abierto_en', t.abierto_en,
    'registros', (select coalesce(jsonb_agg(jsonb_build_object('id', evento_id, 'texto', texto, 'usuario', usuario, 'en', registrado_en) order by registrado_en, evento_id), '[]')
                    from public.turno_registros_vigentes(t.id) where not calculado));
end $$;

-- 5. Cancelar.
create function public.cancelar_turno(p_turno uuid, p_motivo text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  t public.turnos_planta;
  v_motivo text := btrim(regexp_replace(coalesce(p_motivo, ''), '\s+', ' ', 'g'));
  v_impide text; v_datos jsonb := '{}'; v_filas jsonb; x text;
begin
  if not public.puede_cancelar_turnos() then
    raise exception 'Solo producción o el administrador cancelan turnos.' using errcode = '42501';
  end if;
  if length(v_motivo) < 10 then raise exception 'Escriba por qué se cancela el turno (al menos 10 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  v_impide := public.turno_cancelar_impide(t);
  if v_impide is not null then raise exception '%', v_impide; end if;

  -- Lo anotado que no mueve existencias se guarda en el turno y deja de contar (horas de personal, lecturas y borrador de mermas).
  foreach x in array array['turno_personal', 'mermas_borrador_turno', 'en_proceso_turno', 'lecturas_horometro_turno',
                           'lecturas_energia_turno', 'horas_efectivas_turno', 'revision_turno'] loop
    execute format('with b as (delete from public.%I where turno_id = $1 returning *) select jsonb_agg(to_jsonb(b) - ''turno_id'') from b', x) into v_filas using t.id;
    if v_filas is not null then v_datos := v_datos || jsonb_build_object(x, v_filas); end if;
  end loop;
  update public.turno_silos_soya set hasta = coalesce(hasta, greatest(now(), desde)), anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Turno cancelado'
   where turno_id = t.id and anulado_en is null;
  update public.soya_excepciones set estado = 'rechazada', decidido_por = auth.uid(), decidido_en = now(), nota_decision = 'Turno cancelado'
   where turno_id = t.id and estado = 'pedida';
  update public.soya_incidencias set cerrada_en = now(), cierre = 'Turno cancelado' where turno_id = t.id and cerrada_en is null;

  -- El turno anterior vuelve a quedar por recibir si lo recibió este, salvo que después se haya abierto otro.
  if not exists (select 1 from public.turnos_planta z where z.linea_id = t.linea_id and z.id <> t.id and z.estado <> 'cancelado' and z.abierto_en > t.abierto_en) then
    update public.turnos_planta set recibido_por = null, recibido_en = null
     where linea_id = t.linea_id and id <> t.id and estado <> 'cancelado' and recibido_en = t.abierto_en;
  end if;

  update public.turnos_planta
     set estado = 'cancelado', cancelado_en = now(), cancelado_por = auth.uid(), motivo_cancelacion = v_motivo,
         cerrado_en = coalesce(cerrado_en, greatest(now(), abierto_en)), correccion_hasta = null, cancelacion_datos = nullif(v_datos, '{}')
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo) values (t.id, 'cancelado', v_motivo);
  return jsonb_build_object('estado', 'ok');
end $$;

-- 6. Los cancelados, para consultarlos.
create function public.turnos_cancelados(p_desde date, p_hasta date)
returns table (id uuid, fecha date, linea_id uuid, linea text, turno text, abierto_en timestamptz, abierto_por text, cancelado_en timestamptz, cancelado_por text, motivo text)
language sql stable security definer set search_path to 'public' as $$
  select t.id, t.fecha, t.linea_id, l.nombre, p.nombre, t.abierto_en, a.nombre, t.cancelado_en, c.nombre, t.motivo_cancelacion
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
    left join public.usuarios a on a.id = t.abierto_por
    left join public.usuarios c on c.id = t.cancelado_por
   where public.lee_planta() and t.estado = 'cancelado' and t.fecha between p_desde and p_hasta
   order by t.cancelado_en desc
$$;

revoke all on function public.turno_cancelado_fijo(), public.turno_cancelado_no_admite(), public.turno_registros_vigentes(uuid), public.turno_cancelar_impide(public.turnos_planta),
  public.puede_cancelar_turnos(), public.turno_quien_registro(uuid[]), public.turno_cancelar_ver(uuid), public.cancelar_turno(uuid, text), public.turnos_cancelados(date, date)
  from public, anon, authenticated;
grant execute on function public.turno_quien_registro(uuid[]), public.turno_cancelar_ver(uuid), public.cancelar_turno(uuid, text), public.turnos_cancelados(date, date) to authenticated;

-- 7. Lo que suma, busca o cuenta turnos sin mirar su estado deja fuera los cancelados. Se cambia solo esa condición.
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text)',
          $a$where t.linea_id = p_linea and t.fecha between v_fecha - 1 and v_fecha + 1$a$,
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.fecha between v_fecha - 1 and v_fecha + 1$a$],
    array['public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text)',
          $a$where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then$a$,
          $a$where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno and estado <> 'cancelado') then$a$],
    array['public.aprobar_cierre_dia(uuid, text)',
          $a$where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));$a$,
          $a$where t.linea_id = c.linea_id and t.fecha = c.fecha and t.estado <> 'cancelado' and public.registro_turno(t.id));$a$],
    array['public.aprobar_parte_diario(date, text[], jsonb)',
          $a$    from public.turnos_planta where fecha = p_fecha;$a$,
          $a$    from public.turnos_planta where fecha = p_fecha and estado <> 'cancelado';$a$],
    array['public.balance_dia(date)',
          $a$where t.fecha = p_fecha$a$,
          $a$where t.fecha = p_fecha and t.estado <> 'cancelado'$a$],
    array['public.balance_masa(uuid, date, date)',
          $a$where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)$a$,
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha = v_dia;$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha = v_dia and estado <> 'cancelado';$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$where linea_id = p_linea and fecha between v_lunes and v_lunes + 6)$a$,
          $a$where linea_id = p_linea and estado <> 'cancelado' and fecha between v_lunes and v_lunes + 6)$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado';$a$],
    array['public.borrador_mermas_dia(uuid, date)',
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha)$a$,
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha and t.estado <> 'cancelado')$a$],
    array['public.cierre_dia_pesajes(uuid, date)',
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha)$a$,
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha and t.estado <> 'cancelado')$a$],
    array['public.confiabilidad_planta()',
          $a$where t.fecha >= v_hoy - 30) z where$a$,
          $a$where t.fecha >= v_hoy - 30 and t.estado <> 'cancelado') z where$a$],
    array['public.cumplimiento_plan(date, date)',
          $a$       where tp.fecha between p_desde and p_hasta$a$,
          $a$       where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta$a$],
    array['public.fin_ultimo_turno(uuid, date)',
          $a$where linea_id = p_linea and fecha = p_fecha and hora_inicio is not null$a$,
          $a$where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado' and hora_inicio is not null$a$],
    array['public.iot_parada_congelada(uuid, timestamptz)',
          $a$where t.linea_id = p_linea and t.cerrado_en is not null$a$,
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.cerrado_en is not null$a$],
    array['public.linea_ingredientes_activar(uuid, boolean, uuid[], text)',
          $a$where linea_id = li.id and abierto_en >= li.ingredientes_desde)$a$,
          $a$where linea_id = li.id and estado <> 'cancelado' and abierto_en >= li.ingredientes_desde)$a$],
    array['public.mano_obra_turnos(date, date, uuid)',
          $a$where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$,
          $a$where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$],
    array['public.minutos_marcha_linea(uuid, timestamptz, timestamptz)',
          $a$where t.linea_id = p_linea and coalesce(t.cerrado_en, now()) > p_desde$a$,
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and coalesce(t.cerrado_en, now()) > p_desde$a$],
    array['public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)',
          $a$for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha$a$,
          $a$for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado'$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta;$a$,
          $a$from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between p_desde and p_hasta;$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$                 from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta$a$,
          $a$                 from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between p_desde and p_hasta$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha between v_q.desde and v_q.hasta)$a$,
          $a$from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between v_q.desde and v_q.hasta)$a$],
    array['public.turno_pendiente_silo(uuid, timestamptz)',
          $a$where q.linea_id = v_linea and q.estado <> 'abierto' order by$a$,
          $a$where q.linea_id = v_linea and q.estado not in ('abierto', 'cancelado') order by$a$],
    array['public.turno_por_recibir(uuid)',
          $a$where linea_id = p_linea and estado <> 'abierto'$a$,
          $a$where linea_id = p_linea and estado not in ('abierto', 'cancelado')$a$],
    array['public.turno_rechaza_eventos(public.turnos_planta, boolean)',
          $a$  if t.estado = 'aprobado' then$a$,
          $a$  if t.estado = 'cancelado' then return 'El turno está cancelado: no admite registros.'; end if; if t.estado = 'aprobado' then$a$],
    array['public.turnos_consumo_historico(date, date)',
          $a$   where t.fecha between p_desde and p_hasta);$a$,
          $a$   where t.estado <> 'cancelado' and t.fecha between p_desde and p_hasta);$a$],
    array['public.turnos_produccion(date, date, uuid)',
          $a$where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$,
          $a$where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: revise la migración que la cambió.', r[1]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;
