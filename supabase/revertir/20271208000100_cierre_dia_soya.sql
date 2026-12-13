-- Revierte 20271208000100_cierre_dia_soya (Turnos · E1, cierre del día).
-- Se detiene si hay cierres del día vigentes (registrados o aprobados): anúlelos primero desde el panel, así sus
-- consumos y mermas repartidos vuelven a los silos. Los cierres anulados y sus registros anulados se borran.
do $$
declare
  n integer;
begin
  select count(*) into n from public.cierres_dia_planta where estado <> 'anulado';
  if n > 0 then
    raise exception 'Hay % cierre(s) del día vigente(s): anúlelos antes de revertir.', n;
  end if;
end $$;

drop trigger if exists eventos_turno_cierre_dia on public.eventos_turno;
drop function if exists public.eventos_turno_cierre_dia();
drop function if exists public.registrar_cierre_dia(uuid, date, uuid, jsonb, uuid, text, text, uuid);
drop function if exists public.anular_cierre_dia(uuid, text);
drop function if exists public.aprobar_cierre_dia(uuid, text);
drop function if exists public.repartir_kg(numeric, numeric[]);

-- Los registros anulados de cierres anulados dejan de apuntar al cierre (se conservan como anulados).
update public.eventos_turno set cierre_dia_id = null where cierre_dia_id is not null;
drop index if exists public.eventos_turno_cierre_dia_idx;
alter table public.eventos_turno drop column if exists cierre_dia_id;
drop table if exists public.cierres_dia_planta;

alter table public.lineas_planta drop constraint if exists lineas_planta_cierre_dia;
alter table public.lineas_planta drop column if exists cierre_dia_desde, drop column if exists registro_consumo;

-- aprobar_turno vuelve a la versión de 20271206000100 (antes que linea_cierre_dia, que la usaba).
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_fuera boolean;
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
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera,
         motivo_aprobacion = case when v_fuera or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $$;
revoke execute on function public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.aprobar_turno(uuid, text) to authenticated;

drop function if exists public.linea_cierre_dia(uuid, date);
