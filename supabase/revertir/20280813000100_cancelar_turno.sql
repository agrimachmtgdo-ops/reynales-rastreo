-- Revierte 20280813000100_cancelar_turno.sql. No mueve existencias ni cambia turnos vigentes.
-- Los turnos cancelados, con su historial, pasan a «respaldos» y salen de la lista: sin este estado volverían a contar como trabajados.
-- Si alguno tuvo registros (ya anulados), la reversión se detiene: esos registros son historia y no se borran. Con esta migración puesta, el sitio anterior funciona igual.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280813000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$
declare r record; v_n bigint; v_van text[] := '{}';
begin
  perform pg_temp.respaldar('turnos_planta', 'estado = ''cancelado''');
  -- Lo que cuelga de un turno cancelado: lo que es del turno se copia y sale con él; lo que es historia de otros (registros, lotes, excepciones) no se borra y detiene la reversión.
  for r in select c.conrelid::regclass::text as t, a.attname as col from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
            where c.contype = 'f' and c.confrelid = 'public.turnos_planta'::regclass order by 1, 2 loop
    execute format('select count(*) from public.%I x join public.turnos_planta t on t.id = x.%I where t.estado = ''cancelado''', r.t, r.col) into v_n;
    continue when v_n = 0;
    if r.t not in ('turnos_historial', 'turno_silos_soya', 'turno_silos_destino', 'turno_personal', 'mermas_borrador_turno', 'en_proceso_turno', 'lecturas_horometro_turno', 'lecturas_energia_turno', 'horas_efectivas_turno',
                   'revision_turno', 'cierres_rechazados_turno', 'turno_formulas') then
      raise exception 'Hay turnos cancelados con % en «%»: son historia y no se borran. No se cambió nada. Deje puesta esta migración y vuelva atrás solo el sitio (docs/REVERSION-ESTABILIZACION.md).',
        case when v_n = 1 then '1 fila' else v_n || ' filas' end, r.t;
    end if;
    perform pg_temp.respaldar(r.t, format('%I in (select id from public.turnos_planta where estado = ''cancelado'')', r.col));
    v_van := v_van || format('delete from public.%I where %I in (select id from public.turnos_planta where estado = ''cancelado'')', r.t, r.col);
  end loop;
  perform set_config('reversion.borrar', array_to_string(v_van, ';'), true);
end $$;
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.turnos_produccion(date, date, uuid)',
          $a$where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$,
          $a$where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$],
    array['public.turnos_consumo_historico(date, date)',
          $a$   where t.estado <> 'cancelado' and t.fecha between p_desde and p_hasta);$a$,
          $a$   where t.fecha between p_desde and p_hasta);$a$],
    array['public.turno_rechaza_eventos(public.turnos_planta, boolean)',
          $a$  if t.estado = 'cancelado' then return 'El turno está cancelado: no admite registros.'; end if; if t.estado = 'aprobado' then$a$,
          $a$  if t.estado = 'aprobado' then$a$],
    array['public.turno_por_recibir(uuid)',
          $a$where linea_id = p_linea and estado not in ('abierto', 'cancelado')$a$,
          $a$where linea_id = p_linea and estado <> 'abierto'$a$],
    array['public.turno_pendiente_silo(uuid, timestamptz)',
          $a$where q.linea_id = v_linea and q.estado not in ('abierto', 'cancelado') order by$a$,
          $a$where q.linea_id = v_linea and q.estado <> 'abierto' order by$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between v_q.desde and v_q.hasta)$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha between v_q.desde and v_q.hasta)$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$                 from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between p_desde and p_hasta$a$,
          $a$                 from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta$a$],
    array['public.resumen_produccion_linea(uuid, date, date)',
          $a$from public.turnos_planta where linea_id = p_linea and estado <> 'cancelado' and fecha between p_desde and p_hasta;$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta;$a$],
    array['public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid, jsonb, jsonb)',
          $a$for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado'$a$,
          $a$for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha$a$],
    array['public.minutos_marcha_linea(uuid, timestamptz, timestamptz)',
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and coalesce(t.cerrado_en, now()) > p_desde$a$,
          $a$where t.linea_id = p_linea and coalesce(t.cerrado_en, now()) > p_desde$a$],
    array['public.mano_obra_turnos(date, date, uuid)',
          $a$where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$,
          $a$where tp.fecha between p_desde and p_hasta and (p_linea is null or tp.linea_id = p_linea)$a$],
    array['public.linea_ingredientes_activar(uuid, boolean, uuid[], text)',
          $a$where linea_id = li.id and estado <> 'cancelado' and abierto_en >= li.ingredientes_desde)$a$,
          $a$where linea_id = li.id and abierto_en >= li.ingredientes_desde)$a$],
    array['public.iot_parada_congelada(uuid, timestamptz)',
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.cerrado_en is not null$a$,
          $a$where t.linea_id = p_linea and t.cerrado_en is not null$a$],
    array['public.fin_ultimo_turno(uuid, date)',
          $a$where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado' and hora_inicio is not null$a$,
          $a$where linea_id = p_linea and fecha = p_fecha and hora_inicio is not null$a$],
    array['public.cumplimiento_plan(date, date)',
          $a$       where tp.estado <> 'cancelado' and tp.fecha between p_desde and p_hasta$a$,
          $a$       where tp.fecha between p_desde and p_hasta$a$],
    array['public.confiabilidad_planta()',
          $a$where t.fecha >= v_hoy - 30 and t.estado <> 'cancelado') z where$a$,
          $a$where t.fecha >= v_hoy - 30) z where$a$],
    array['public.cierre_dia_pesajes(uuid, date)',
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha and t.estado <> 'cancelado')$a$,
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha)$a$],
    array['public.borrador_mermas_dia(uuid, date)',
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha and t.estado <> 'cancelado')$a$,
          $a$from public.turnos_planta t where t.linea_id = p_linea and t.fecha = p_fecha)$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'cancelado';$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$where linea_id = p_linea and estado <> 'cancelado' and fecha between v_lunes and v_lunes + 6)$a$,
          $a$where linea_id = p_linea and fecha between v_lunes and v_lunes + 6)$a$],
    array['public.balance_oficial(uuid, date, text)',
          $a$from public.turnos_planta where linea_id = p_linea and fecha = v_dia and estado <> 'cancelado';$a$,
          $a$from public.turnos_planta where linea_id = p_linea and fecha = v_dia;$a$],
    array['public.balance_masa(uuid, date, date)',
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)$a$,
          $a$where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)$a$],
    array['public.balance_dia(date)',
          $a$where t.fecha = p_fecha and t.estado <> 'cancelado'$a$,
          $a$where t.fecha = p_fecha$a$],
    array['public.aprobar_parte_diario(date, text[], jsonb)',
          $a$    from public.turnos_planta where fecha = p_fecha and estado <> 'cancelado';$a$,
          $a$    from public.turnos_planta where fecha = p_fecha;$a$],
    array['public.aprobar_cierre_dia(uuid, text)',
          $a$where t.linea_id = c.linea_id and t.fecha = c.fecha and t.estado <> 'cancelado' and public.registro_turno(t.id));$a$,
          $a$where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));$a$],
    array['public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text)',
          $a$where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno and estado <> 'cancelado') then$a$,
          $a$where linea_id = p_linea and fecha = v_fecha and turno_id = p_turno) then$a$],
    array['public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text)',
          $a$where t.linea_id = p_linea and t.estado <> 'cancelado' and t.fecha between v_fecha - 1 and v_fecha + 1$a$,
          $a$where t.linea_id = p_linea and t.fecha between v_fecha - 1 and v_fecha + 1$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: revierta antes la migración que la cambió.', r[1]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;
do $$
declare x text;
begin
  foreach x in array array['eventos_turno', 'turno_personal', 'mermas_borrador_turno', 'en_proceso_turno',
                           'lecturas_horometro_turno', 'lecturas_energia_turno', 'horas_efectivas_turno'] loop
    execute format('drop trigger %I on public.%I', x || '_turno_cancelado', x);
  end loop;
end $$;
drop trigger turnos_planta_cancelado_fijo on public.turnos_planta;
drop function public.turnos_cancelados(date, date), public.cancelar_turno(uuid, text), public.turno_cancelar_ver(uuid), public.turno_quien_registro(uuid[]), public.puede_cancelar_turnos(),
  public.turno_cancelar_impide(public.turnos_planta), public.turno_registros_vigentes(uuid), public.turno_cancelado_no_admite(), public.turno_cancelado_fijo();

do $$ begin if coalesce(current_setting('reversion.borrar', true), '') <> '' then execute current_setting('reversion.borrar'); end if; end $$;
delete from public.turnos_planta where estado = 'cancelado';
drop policy turnos_planta_leer on public.turnos_planta;
create policy turnos_planta_leer on public.turnos_planta for select to authenticated using (public.lee_planta());
alter table public.turnos_historial
  drop constraint turnos_historial_accion_check,
  add constraint turnos_historial_accion_check
    check (accion in ('aprobado', 'aprobado_con_motivo', 'aprobado_excepcional', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha'));
drop index public.turnos_planta_cancelado_por, public.turnos_planta_linea_id_fecha_turno_id_key;
alter table public.turnos_planta
  drop constraint turnos_planta_cancelado,
  drop constraint turnos_planta_cierre,
  add constraint turnos_planta_cierre check ((estado = 'abierto') = (cerrado_en is null) and (cerrado_en is null) = (jefe_cierre_id is null)),
  drop constraint turnos_planta_estado_check,
  add constraint turnos_planta_estado_check check (estado in ('abierto', 'cerrado', 'aprobado')),
  add constraint turnos_planta_linea_id_fecha_turno_id_key unique (linea_id, fecha, turno_id),
  drop column cancelacion_datos, drop column motivo_cancelacion, drop column cancelado_por, drop column cancelado_en;
commit;
