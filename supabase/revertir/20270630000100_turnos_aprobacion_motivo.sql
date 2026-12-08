-- Reversión de 20270630000100_turnos_aprobacion_motivo.sql: vuelve a las funciones de antes.
-- Los motivos de aprobación y el historial de cambios se pierden (copiarlos antes si hacen falta).
drop function if exists public.aprobar_turno(uuid, text);
create or replace function public.aprobar_turno(p_turno uuid)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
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
  if public.registro_turno(t.id) then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción.' using errcode = '42501';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now() where id = t.id;
end $$;
revoke execute on function public.aprobar_turno(uuid) from public, anon;
grant execute on function public.aprobar_turno(uuid) to authenticated;

create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void
language plpgsql security definer set search_path = public
as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia reabren turnos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se reabre el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno está abierto: se corrige ahí mismo.'; end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno ya está en corrección hasta las %.', to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  update public.turnos_planta
     set estado = 'cerrado', aprobado_en = null, aprobado_por = null,
         correccion_hasta = now() + interval '2 hours',
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = left(btrim(p_motivo), 300)
   where id = t.id;
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', aprobado_en, 'aprobado_por', aprobado_por,
                        'novedades', to_jsonb(novedades), 'copia', copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(),
                        'motivo', left('Se reabrió un turno: ' || btrim(p_motivo), 300))
   where fecha = t.fecha and estado = 'aprobado';
end $$;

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
end $$;

drop function if exists public.diferencia_turno(uuid);
drop function if exists public.config_numero(text, numeric);
drop table if exists public.turnos_historial;
alter table public.turnos_planta drop column if exists motivo_aprobacion, drop column if exists aprobado_fuera_tolerancia;
delete from public.configuracion where clave in ('turnos_tolerancia_pct', 'turnos_parada_ambar_min', 'turnos_merma_alerta_pct');
