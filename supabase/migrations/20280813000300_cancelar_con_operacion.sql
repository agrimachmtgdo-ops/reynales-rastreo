-- Cancelar un turno tiene en cuenta la operación de turno (20280813000100 y 20280813000200).
-- Un turno con marcha, controles, entrega firmada, consumos retenidos o una tableta sin enviar no se cancela como si estuviera vacío.
-- No cambia ningún turno al aplicarse y no mueve existencias.

-- Registros vigentes de un turno, en palabras. Uso interno.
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
  union all
  select m.id, m.registrado_en, u.nombre, false,
         'Marcha · ' || q.nombre || ' · ' || case m.accion when 'inicio' then 'inicio' when 'continua' then 'continúa' when 'parada' then 'parada' when 'reanudacion' then 'reanudación' when 'fin' then 'fin' else 'entrega en marcha' end
    from public.turno_marcha m join public.equipos_planta q on q.id = m.equipo_id left join public.usuarios u on u.id = m.registrado_por
   where m.turno_id = p_turno and m.anulado_en is null
  union all
  select k.id, k.registrado_en, u.nombre, false, 'Control · ' || c.nombre || format(' · %s %s', replace(trim_scale(k.valor)::text, '.', ','), c.unidad)
    from public.turno_controles k join public.controles_tecnicos c on c.id = k.control_id left join public.usuarios u on u.id = k.registrado_por
   where k.turno_id = p_turno and k.anulado_en is null
$$;

-- Por qué no se puede cancelar un turno, o nulo si se puede. La misma regla para la pantalla y para cancelar. Uso interno.
create or replace function public.turno_cancelar_impide(t public.turnos_planta) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare v_n int; v_calc int; v_lista text;
begin
  if t.estado = 'cancelado' then return 'El turno ya está cancelado.'; end if;
  if t.estado = 'aprobado' then return 'El turno ya está aprobado: no se cancela.'; end if;
  -- Lo firmado y lo que espera una decisión no se anula aquí: se resuelve en su propia pantalla.
  if exists (select 1 from public.turno_relevos where turno_id = t.id and anulado_en is null) then
    return 'El turno ya se entregó con la firma del jefe: ciérrelo.';
  end if;
  if exists (select 1 from public.turno_relevos where continua_turno_id = t.id and anulado_en is null) then
    return 'El jefe firmó que continuaba en este turno: ciérrelo.';
  end if;
  if exists (select 1 from public.turno_por_regularizar where turno_id = t.id and decision is null) then
    return 'El turno tiene consumos o mermas anteriores a un conteo, sin decidir: resuélvalos antes de cancelarlo.';
  end if;
  if exists (select 1 from public.turno_por_regularizar where turno_id = t.id and decision = 'incluido') then
    return 'El conteo físico ya incluyó un consumo o merma de este turno: ciérrelo.';
  end if;
  if exists (select 1 from public.turno_colas where turno_id = t.id and pendientes > 0 and descartado_en is null) then
    return 'Una tableta tiene registros de este turno sin enviar: espere a que lleguen o descártela con su motivo.';
  end if;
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

-- Producto en proceso y revisión de apertura no mueven existencias: como el personal o las lecturas, dejan de contar y quedan en la historia.
create function public.turno_cancelado_operacion() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  update public.turno_en_proceso set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Turno cancelado' where turno_id = new.id and anulado_en is null;
  update public.turno_lista_apertura set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = 'Turno cancelado' where turno_id = new.id and anulado_en is null;
  return null;
end $$;
revoke all on function public.turno_cancelado_operacion() from public, anon, authenticated;
create trigger turnos_planta_cancelado_operacion after update of estado on public.turnos_planta
  for each row when (new.estado = 'cancelado' and old.estado <> 'cancelado') execute function public.turno_cancelado_operacion();

-- Nadie registra en un turno cancelado, tampoco si otro equipo lo hace en ese instante.
do $$
declare x text;
begin
  foreach x in array array['turno_marcha', 'turno_en_proceso', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_por_regularizar'] loop
    execute format('create trigger %I before insert on public.%I for each row execute function public.turno_cancelado_no_admite()', x || '_turno_cancelado', x);
  end loop;
end $$;

-- Un turno cancelado no pide una excepción de HIS-EXT, no cuenta entre los entregados sin declararlo ni es el último turno de la línea (corrección estructural, 20280812000100).
do $do$
declare r text[]; v text;
begin
  foreach r slice 1 in array array[
    array['public.his_ext_excepciones_pendientes()', $a$t.estado <> 'aprobado' join public.lineas_planta$a$, $a$t.estado not in ('aprobado', 'cancelado') join public.lineas_planta$a$],
    array['public.turnos_02b_preparacion()', $a$l.his_ext_registro_desde <= t.abierto_en and t.abierto_en > now() - interval '30 days'$a$, $a$l.his_ext_registro_desde <= t.abierto_en and t.estado <> 'cancelado' and t.abierto_en > now() - interval '30 days'$a$],
    array['public.his_ext_conciliacion()', $a$where t.linea_id = l.id and t.abierto_en >= l.his_ext_registro_desde order by$a$, $a$where t.linea_id = l.id and t.estado <> 'cancelado' and t.abierto_en >= l.his_ext_registro_desde order by$a$]] loop
    v := pg_get_functiondef(r[1]::regprocedure);
    if (length(v) - length(replace(v, r[2], ''))) <> length(r[2]) then raise exception '% no es la esperada: revise la migración que la cambió.', r[1]; end if;
    execute replace(v, r[2], r[3]);
  end loop;
end $do$;

-- La parada declarada en la marcha también es tiempo parado: la ficha, el cierre y el revisor calculan las mismas horas que la
-- operación de turno. Se une a las paradas de la bitácora sin contar dos veces el mismo rato. Sin marcha anotada, nada cambia.
create or replace function public.paradas_equipo_min(p_turno uuid, p_equipo uuid, p_desde timestamptz, p_hasta timestamptz) returns numeric
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  with e as (select x.parada_inicio as ini, least(coalesce(x.parada_fin, p_hasta), p_hasta) as fin, x.minutos
               from public.eventos_turno x
              where x.turno_id = p_turno and x.tipo = 'parada' and x.anulado_en is null and (x.equipo_id = p_equipo or x.equipo_id is null)
             union all
             select m.ocurrido_en, least(coalesce(m.sigue, p_hasta), p_hasta), null
               from (select z.accion, z.ocurrido_en, lead(z.ocurrido_en) over (order by z.ocurrido_en) as sigue from public.turno_marcha z where z.turno_id = p_turno and z.equipo_id = p_equipo and z.anulado_en is null) m
              where m.accion = 'parada' or (m.accion = 'fin' and m.sigue is not null))
  select coalesce((select sum(extract(epoch from upper(r) - lower(r)) / 60)
                     from unnest((select range_agg(tstzrange(greatest(e.ini, p_desde), e.fin)) from e where e.ini is not null and e.fin > greatest(e.ini, p_desde))) r), 0)
       + coalesce((select sum(e.minutos) from e where e.ini is null), 0)
$$;
