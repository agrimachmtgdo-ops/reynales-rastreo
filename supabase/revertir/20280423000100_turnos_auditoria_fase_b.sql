-- Reversión de 20280423000100_turnos_auditoria_fase_b.sql: «Terminar corrección» y aprobar vuelven a pedir solo horas y
-- aditivos; el turno atrasado vuelve a tomar hoy si no trae fecha y no se controla el cruce de horario; el consumo vuelve
-- a salir de cualquier silo activo y el aditivo no puede pasar el saldo. Los eventos ya guardados no se tocan.
do $$
begin
  if to_regprocedure('public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text)') is not null then
    drop function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text);
    alter function public.abrir_turno_base(uuid, uuid, date, uuid, text, jsonb, boolean, text) rename to abrir_turno;
  end if;
  if to_regprocedure('public.registrar_evento_turno_base(uuid, jsonb)') is not null then
    drop function public.registrar_evento_turno(uuid, jsonb);
    alter function public.registrar_evento_turno_base(uuid, jsonb) rename to registrar_evento_turno;
  end if;
end $$;
revoke all on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) from public, anon;
grant execute on function public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean, text) to authenticated;
revoke all on function public.registrar_evento_turno(uuid, jsonb) from public, anon;
grant execute on function public.registrar_evento_turno(uuid, jsonb) to authenticated;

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
  perform public.exigir_datos_reales_turno(t.id, 'terminar la corrección');
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
  insert into public.turnos_historial (turno_id, accion) values (t.id, 'terminar_correccion');
end $$;

create or replace function public.turnos_planta_aprobar_con_datos()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    perform public.exigir_datos_reales_turno(new.id, 'aprobar el turno');
  end if;
  return new;
end $$;
revoke execute on function public.turnos_planta_aprobar_con_datos() from public, anon, authenticated;

drop function if exists public.exigir_controles_turno(uuid, text);
drop function if exists public.controles_pendientes_turno(uuid);
delete from public.configuracion where clave = 'turnos_fase_b_desde';
