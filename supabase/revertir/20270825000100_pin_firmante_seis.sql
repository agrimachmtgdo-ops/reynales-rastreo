-- Revierte E13: el PIN de firmante vuelve a 4 números y el bloqueo a 15 minutos fijos.
-- Los PIN de 6 números guardados quedan, pero ya no sirven para firmar (la función vuelve a pedir 4): el
-- administrador debe borrarlos (quitar_pin_firmante) para que cada firmante ponga uno de 4.
set search_path = public, extensions;

create or replace function public.firmar_contrato_reynales(p_contrato uuid, p_pin text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  k  public.contratos;
  f  public.firmantes_empresa;
  s  public.firmantes_secretos;
begin
  select * into k from public.contratos where id = p_contrato for update;
  if k.id is null or not public.puede_ver_precio((select cliente_id from public.cotizaciones where id = k.cotizacion_id)) then
    raise exception 'El contrato no existe.';
  end if;
  if k.estado = 'anulado' then raise exception 'El contrato está anulado.'; end if;
  if k.estado <> 'generado' then raise exception 'Reynales ya firmó este contrato.'; end if;
  select * into f from public.firmantes_empresa where usuario_id = auth.uid() and activo;
  if f.id is null then
    raise exception 'Solo el titular o el suplente registrados firman por Reynales.' using errcode = '42501';
  end if;
  select * into s from public.firmantes_secretos where firmante_id = f.id for update;
  if s.firmante_id is null or s.firma_png is null then return jsonb_build_object('estado', 'sin_firma'); end if;
  if s.pin_hash is null then return jsonb_build_object('estado', 'sin_pin'); end if;
  if s.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', s.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' or crypt(p_pin, s.pin_hash) <> s.pin_hash then
    if s.pin_intentos + 1 >= 3 then
      update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = now() + interval '15 minutes' where firmante_id = f.id;
      perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre, 'bloqueado', true));
      return jsonb_build_object('estado', 'bloqueado', 'hasta', now() + interval '15 minutes');
    end if;
    update public.firmantes_secretos set pin_intentos = s.pin_intentos + 1 where firmante_id = f.id;
    perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre));
    return jsonb_build_object('estado', 'pin_incorrecto', 'quedan', 3 - (s.pin_intentos + 1));
  end if;
  update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = null where firmante_id = f.id;
  perform public.contrato_firmar_reynales(k.id, f.id, 'pin');
  return jsonb_build_object('estado', 'ok');
end $$;

create or replace function public.fijar_pin_firmante(p_pin_actual text, p_pin_nuevo text)
returns boolean language plpgsql security definer
set search_path = public, extensions as $$
declare
  f public.firmantes_empresa;
  s public.firmantes_secretos;
begin
  select * into f from public.firmantes_empresa where usuario_id = auth.uid();
  if f.id is null then raise exception 'Usted no está registrado como firmante de Reynales.' using errcode = '42501'; end if;
  if p_pin_nuevo is null or p_pin_nuevo !~ '^[0-9]{4}$' then raise exception 'El PIN tiene 4 números.'; end if;
  if p_pin_nuevo in ('0000', '1111', '2222', '3333', '4444', '5555', '6666', '7777', '8888', '9999', '1234', '4321') then
    raise exception 'Elija un PIN menos fácil de adivinar.';
  end if;
  select * into s from public.firmantes_secretos where firmante_id = f.id for update;
  if s.pin_hash is not null then
    if s.pin_bloqueado_hasta > now() then raise exception 'PIN bloqueado por intentos fallidos. Espere 15 minutos.'; end if;
    if p_pin_actual is null or crypt(p_pin_actual, s.pin_hash) <> s.pin_hash then
      update public.firmantes_secretos
         set pin_intentos = case when pin_intentos + 1 >= 3 then 0 else pin_intentos + 1 end,
             pin_bloqueado_hasta = case when pin_intentos + 1 >= 3 then now() + interval '15 minutes' else pin_bloqueado_hasta end
       where firmante_id = f.id;
      return false;
    end if;
  end if;
  insert into public.firmantes_secretos (firmante_id, pin_hash) values (f.id, crypt(p_pin_nuevo, gen_salt('bf', 8)))
  on conflict (firmante_id) do update set pin_hash = excluded.pin_hash, pin_intentos = 0, pin_bloqueado_hasta = null;
  update public.firmantes_empresa set tiene_pin = true, actualizado_en = now(), actualizado_por = auth.uid() where id = f.id;
  return true;
end $$;

create or replace function public.quitar_pin_firmante(p_firmante uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador borra un PIN.' using errcode = '42501'; end if;
  update public.firmantes_secretos set pin_hash = null, pin_intentos = 0, pin_bloqueado_hasta = null where firmante_id = p_firmante;
  update public.firmantes_empresa set tiene_pin = false, actualizado_en = now(), actualizado_por = auth.uid() where id = p_firmante;
end $$;

drop function if exists public.firmante_pin_espera(integer);
drop function if exists public.firmante_pin_espera_texto(integer);
alter table public.firmantes_secretos drop column if exists pin_bloqueos;
alter table public.firmantes_empresa drop column if exists pin_seis;
