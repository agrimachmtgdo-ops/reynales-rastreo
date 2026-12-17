-- Reversión de 20280326000100_produccion_auditoria_f1: «Terminar corrección» y la aprobación ya no piden horas ni
-- aditivos, el cierre del día vuelve a solo avisar si la soya sale de otro silo, y el silo de la línea de leche y los
-- nombres de SI-01 y SI-02 vuelven a lo respaldado (los respaldos quedan en el esquema respaldos).
drop trigger if exists turnos_planta_aprobar_con_datos on public.turnos_planta;
drop function if exists public.turnos_planta_aprobar_con_datos();
drop trigger if exists cierres_dia_silo_de_linea on public.cierres_dia_planta;
drop function if exists public.cierres_dia_silo_de_linea();

create or replace function public.terminar_correccion(p_turno uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
begin
  if not (public.opera_planta() or public.tiene_perfil('gerencia')) then
    raise exception 'Solo planta, producción, gerencia o el administrador terminan la corrección.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if not coalesce(t.correccion_hasta > now(), false) then raise exception 'El turno no está en corrección.'; end if;
  update public.turnos_planta set correccion_hasta = now() where id = t.id;
  insert into public.turnos_historial (turno_id, accion) values (t.id, 'terminar_correccion');
end $$;

drop function if exists public.exigir_datos_reales_turno(uuid, text);

do $$
begin
  if to_regclass('respaldos.auditoria_f1_20261217_lineas') is not null then
    update public.lineas_planta l set silo_materia_prima_id = r.silo_materia_prima_id
      from respaldos.auditoria_f1_20261217_lineas r
     where r.id = l.id and l.id = '658787c8-f0f2-4dc9-9c60-d468c60bfe56'
       and l.silo_materia_prima_id is distinct from r.silo_materia_prima_id;
  end if;
  if to_regclass('respaldos.auditoria_f1_20261217_silos') is not null then
    update public.silos s set nombre = r.nombre
      from respaldos.auditoria_f1_20261217_silos r
     where r.id = s.id and s.nombre is distinct from r.nombre;
  end if;
end $$;
