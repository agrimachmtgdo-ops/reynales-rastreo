-- =============================================================================
-- C5 · Cierre del turno sin señal: un reintento no se registra dos veces
-- =============================================================================
-- La tableta de planta guarda en su cola el envasado, la transferencia y el cierre
-- cuando no hay señal, y los envía solos al volver. Envasar y transferir ya respetan
-- su identificador (uid): un envío repetido devuelve el registro existente.
-- El cierre no lo tenía: si la respuesta se perdía y la tableta reintentaba, la base
-- respondía «El turno ya está cerrado» y el reintento quedaba como error.
--
-- Cambios:
--  * turnos_planta.cierre_uid: identificador del envío que cerró el turno.
--  * cerrar_turno(…, p_uid uuid default null, p_en_proceso jsonb default null): si el turno ya se cerró
--    con ese mismo uid, responde «ok» sin volver a cerrar ni pedir el PIN. Sin uid funciona como antes.
--  * El «en proceso al cerrar» se guarda DENTRO del cierre (después de verificar el PIN y solo si el turno
--    sigue abierto). Antes el panel lo guardaba aparte y antes de cerrar: un cierre en cola que llegaba
--    tarde, con el turno ya cerrado por otro equipo, reescribía el «en proceso» de ese turno.
--
-- No modifica datos existentes.
-- Reversión: supabase/revertir/20270731000100_cierre_turno_uid.sql
-- =============================================================================

alter table public.turnos_planta add column if not exists cierre_uid uuid;
create unique index if not exists turnos_planta_cierre_uid on public.turnos_planta (cierre_uid) where cierre_uid is not null;
comment on column public.turnos_planta.cierre_uid is
  'Identificador del envío que cerró el turno (lo genera la tableta). Un reintento con el mismo uid no se registra dos veces.';

drop function if exists public.cerrar_turno(uuid, uuid, text, text, jsonb);

drop function if exists public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid);

create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                               p_uid uuid default null, p_en_proceso jsonb default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  t public.turnos_planta;
  v_pin jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- C5: el mismo envío llegó dos veces (se perdió la respuesta y la tableta reintentó).
  if p_uid is not null and t.cierre_uid = p_uid then
    return jsonb_build_object('estado', 'ok', 'turno_id', t.id, 'repetido', true);
  end if;
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if length(coalesce(p_novedades, '')) > 1000 then
    raise exception 'Las novedades van hasta 1.000 letras.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno que cierra.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lo que queda dentro de la línea pasa como «en proceso al abrir» del turno siguiente (T1b).
  if p_en_proceso is not null then
    perform public.guardar_en_proceso(t.id, 'cierre', p_en_proceso);
  end if;
  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), ''),
         cierre_uid = p_uid
   where id = t.id;
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id);
end $function$;

revoke execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) from public, anon;
grant execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) to authenticated;
