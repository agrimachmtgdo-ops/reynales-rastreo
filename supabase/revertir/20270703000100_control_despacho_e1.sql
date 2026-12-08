-- Reversión de 20270703000100_control_despacho_e1.sql. No borra datos: los envíos creados con
-- «Dividir envío» y los camiones agregados quedan como están.
begin;
drop trigger if exists asignaciones_solicitud_auto on public.asignaciones;
drop trigger if exists asignaciones_envio_completo on public.asignaciones;
drop function if exists public.trg_asignacion_solicitud_auto();
drop function if exists public.trg_asignacion_envio_completo();
drop function if exists public.envios_con_cupo(uuid);
drop function if exists public.dividir_envio(uuid, date, date, text, text);
drop function if exists public.unir_camion_solicitud(uuid, uuid);
drop function if exists public.agregar_camion_extra(uuid, uuid, uuid, uuid, text, numeric);
drop function if exists public.pasar_solicitud_a_envio(uuid, uuid);
drop function if exists public.agregar_camion_solicitud(uuid, uuid, uuid, text);
drop function if exists public.ampliar_envio_un_camion(uuid, text);
drop function if exists public.cupo_envio(uuid);

create or replace function public.agregar_camion_solicitud(p_solicitud uuid, p_conductor uuid, p_vehiculo uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  s public.solicitudes_camiones;
  v_mision uuid;
  v_id uuid;
begin
  select * into s from public.solicitudes_camiones where id = p_solicitud for update;
  if s.id is null then raise exception 'No existe ese pedido de camiones.'; end if;
  perform public.envio_para_camiones(s.envio_id);
  if s.estado <> 'confirmado' then
    raise exception 'Primero registre cuántos camiones confirmó el transportista.';
  end if;
  if (select count(*) from public.asignaciones where solicitud_id = s.id and etapa <> 'cancelado') >= s.camiones_confirmados then
    raise exception 'Ya están cargados los % camiones que confirmó este transportista.', s.camiones_confirmados;
  end if;
  if not exists (select 1 from public.conductores where id = p_conductor and transportista_id = s.transportista_id) then
    raise exception 'El chofer no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  if not exists (select 1 from public.vehiculos where id = p_vehiculo and transportista_id = s.transportista_id) then
    raise exception 'El camión no pertenece a ese transportista (regístrelo en Catálogos).';
  end if;
  v_mision := public.mision_de_envio(s.envio_id);
  if v_mision is null then raise exception 'Primero cree la misión del envío.'; end if;
  if s.tramo = 2 then perform public.asegurar_tramo_transbordo(s.envio_id); end if;
  if exists (select 1 from public.asignaciones
              where mision_id = v_mision and etapa <> 'cancelado' and (vehiculo_id = p_vehiculo or conductor_id = p_conductor)) then
    raise exception 'Ese chofer o ese camión ya está en este envío.';
  end if;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, solicitud_id)
  values (v_mision, s.transportista_id, p_conductor, p_vehiculo, s.tramo, s.id)
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.agregar_camion_solicitud(uuid, uuid, uuid) from public, anon;
grant execute on function public.agregar_camion_solicitud(uuid, uuid, uuid) to authenticated;
commit;
