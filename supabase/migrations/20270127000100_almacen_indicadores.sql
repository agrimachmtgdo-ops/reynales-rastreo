-- =============================================================================
-- Almacén · Fase D1: ajustes del reporte de almacén (metas y turnos)
-- (diseño Fase D aprobado por Ronald el 2026-12-02: metas y turnos ajustables, con valores iniciales)
--
--  * almacen_metas: puerta a puerta (h), salidas el día programado (%), lotes fuera de
--    tolerancia (%), lotes sin liberar despachados y cierres sin muestra testigo (cantidades).
--  * almacen_turnos: hora en que empieza el turno de día y el de noche (hora de Bolivia).
--  * fijar_ajustes_almacen: solo el administrador.
--
-- No crea tablas ni cambia datos. Reversión: supabase/revertir/20270127000100_almacen_indicadores.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('almacen_metas', '{"puerta_horas": 3, "a_tiempo_pct": 95, "lotes_fuera_pct": 2, "sin_liberar": 0, "sin_muestra": 0}'::jsonb),
  ('almacen_turnos', '{"dia": "06:00", "noche": "18:00"}'::jsonb)
on conflict (clave) do nothing;

create or replace function public.fijar_ajustes_almacen(
  p_puerta_horas numeric, p_a_tiempo_pct numeric, p_lotes_fuera_pct numeric, p_sin_liberar integer, p_sin_muestra integer,
  p_turno_dia text, p_turno_noche text
) returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia las metas y los turnos.' using errcode = '42501';
  end if;
  if p_puerta_horas is null or p_puerta_horas not between 0.5 and 48 then raise exception 'La meta de puerta a puerta va de 0,5 a 48 horas.'; end if;
  if p_a_tiempo_pct is null or p_a_tiempo_pct not between 1 and 100 then raise exception 'La meta de salidas a tiempo va de 1 %% a 100 %%.'; end if;
  if p_lotes_fuera_pct is null or p_lotes_fuera_pct not between 0 and 100 then raise exception 'La meta de lotes fuera de tolerancia va de 0 %% a 100 %%.'; end if;
  if p_sin_liberar is null or p_sin_liberar not between 0 and 1000 or p_sin_muestra is null or p_sin_muestra not between 0 and 1000 then
    raise exception 'Las metas de lotes sin liberar y cierres sin muestra son cantidades de 0 a 1.000.';
  end if;
  if coalesce(p_turno_dia, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or coalesce(p_turno_noche, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception 'Escriba las horas de los turnos como 06:00.';
  end if;
  if p_turno_dia >= p_turno_noche then raise exception 'El turno de día debe empezar antes que el de noche.'; end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('almacen_metas', jsonb_build_object('puerta_horas', p_puerta_horas, 'a_tiempo_pct', p_a_tiempo_pct, 'lotes_fuera_pct', p_lotes_fuera_pct,
                                         'sin_liberar', p_sin_liberar, 'sin_muestra', p_sin_muestra), now()),
    ('almacen_turnos', jsonb_build_object('dia', p_turno_dia, 'noche', p_turno_noche), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

revoke execute on function public.fijar_ajustes_almacen(numeric, numeric, numeric, integer, integer, text, text) from public, anon;
grant execute on function public.fijar_ajustes_almacen(numeric, numeric, numeric, integer, integer, text, text) to authenticated;
