-- Reversión de 20270731000100_cierre_turno_uid: vuelve cerrar_turno de 5 argumentos y quita cierre_uid.
-- El panel con C5 llama con p_uid: revertir junto con el PR (o antes de publicar el panel anterior).
drop function if exists public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb);
drop function if exists public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid);
CREATE OR REPLACE FUNCTION public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_pin jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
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

  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), '')
   where id = t.id;
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id);
end $function$

;
revoke execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb) from public, anon;
grant execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb) to authenticated;
drop index if exists public.turnos_planta_cierre_uid;
alter table public.turnos_planta drop column if exists cierre_uid;
