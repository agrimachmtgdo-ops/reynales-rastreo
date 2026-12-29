-- Revierte 20280813000300_cancelar_con_operacion.sql: cancelar vuelve a mirar solo los registros del turno. No cambia turnos ni existencias.
-- Va antes de revertir 20280813000200 y 20280813000100.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
drop trigger turnos_planta_cancelado_operacion on public.turnos_planta;
drop function public.turno_cancelado_operacion();
do $$
declare x text;
begin
  foreach x in array array['turno_marcha', 'turno_en_proceso', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_por_regularizar'] loop
    execute format('drop trigger %I on public.%I', x || '_turno_cancelado', x);
  end loop;
end $$;
create or replace function public.turno_registros_vigentes(p_turno uuid)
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
create or replace function public.turno_cancelar_impide(t public.turnos_planta) returns text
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

-- Las tres consultas de la corrección estructural vuelven a su texto anterior.
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.his_ext_excepciones_pendientes()', $a$t.estado not in ('aprobado', 'cancelado') join public.lineas_planta$a$, $a$t.estado <> 'aprobado' join public.lineas_planta$a$],
    array['public.turnos_02b_preparacion()', $a$l.his_ext_registro_desde <= t.abierto_en and t.estado <> 'cancelado' and t.abierto_en > now() - interval '30 days'$a$, $a$l.his_ext_registro_desde <= t.abierto_en and t.abierto_en > now() - interval '30 days'$a$],
    array['public.his_ext_conciliacion()', $a$where t.linea_id = l.id and t.estado <> 'cancelado' and t.abierto_en >= l.his_ext_registro_desde order by$a$, $a$where t.linea_id = l.id and t.abierto_en >= l.his_ext_registro_desde order by$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: revise la migración que la cambió.', r[1]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;

-- El tiempo parado vuelve a salir solo de la bitácora.
create or replace function public.paradas_equipo_min(p_turno uuid, p_equipo uuid, p_desde timestamptz, p_hasta timestamptz) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with e as (select x.parada_inicio as ini, least(coalesce(x.parada_fin, p_hasta), p_hasta) as fin, x.minutos
               from public.eventos_turno x
              where x.turno_id = p_turno and x.tipo = 'parada' and x.anulado_en is null and (x.equipo_id = p_equipo or x.equipo_id is null))
  select coalesce((select sum(extract(epoch from upper(r) - lower(r)) / 60)
                     from unnest((select range_agg(tstzrange(greatest(e.ini, p_desde), e.fin)) from e where e.ini is not null and e.fin > greatest(e.ini, p_desde))) r), 0)
       + coalesce((select sum(e.minutos) from e where e.ini is null), 0)
$$;
commit;
