-- Reversión de 20271206000100_turnos_aprobar_propio: aprobar_turno vuelve a la versión de 20270630000100.
create or replace function public.aprobar_turno(p_turno uuid, p_motivo text default null)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_fuera boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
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
  if public.registro_turno(t.id) then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción.' using errcode = '42501';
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
         motivo_aprobacion = case when v_fuera then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera then left(v_motivo, 300) end, (d ->> 'diferencia_pct')::numeric);
end $$;
revoke execute on function public.aprobar_turno(uuid, text) from public, anon;
grant execute on function public.aprobar_turno(uuid, text) to authenticated;
