-- Revierte 20280813000100_cancelar_turno.sql. No mueve existencias ni cambia turnos vigentes.
-- Los turnos cancelados se guardan en «respaldos» y salen de la lista: sin este estado volverían a contar como trabajados.
-- Si alguno tuvo registros (ya anulados), la reversión se detiene: esos registros son historia y no se borran.
do $$
begin
  if exists (select 1 from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id where t.estado = 'cancelado') then
    raise exception 'Hay turnos cancelados con registros anulados: no se borran. Coordine la reversión.';
  end if;
  create schema if not exists respaldos;
  create table if not exists respaldos.turnos_cancelados as select *, now() as respaldado_en from public.turnos_planta with no data;
  insert into respaldos.turnos_cancelados select *, now() from public.turnos_planta where estado = 'cancelado';
  alter table respaldos.turnos_cancelados enable row level security;
  create table if not exists respaldos.turnos_cancelados_historial as select *, now() as respaldado_en from public.turnos_historial with no data;
  insert into respaldos.turnos_cancelados_historial select h.*, now() from public.turnos_historial h join public.turnos_planta t on t.id = h.turno_id where t.estado = 'cancelado';
  alter table respaldos.turnos_cancelados_historial enable row level security;
  create table if not exists respaldos.turnos_cancelados_silos_soya as select *, now() as respaldado_en from public.turno_silos_soya with no data;
  insert into respaldos.turnos_cancelados_silos_soya select z.*, now() from public.turno_silos_soya z join public.turnos_planta t on t.id = z.turno_id where t.estado = 'cancelado';
  alter table respaldos.turnos_cancelados_silos_soya enable row level security;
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

delete from public.turno_silos_soya z using public.turnos_planta t where t.id = z.turno_id and t.estado = 'cancelado';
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
