-- E13 · PIN de firmante de 6 dígitos y bloqueo creciente (revisión del módulo de cotización del 12-dic-2026).
--  * El PIN de quien firma por Reynales pasa a tener 6 números (antes 4). Se rechazan los muy fáciles
--    (todos iguales, 123456, 654321 y parecidos).
--  * Los PIN de 4 números ya guardados NO se borran, pero ya no sirven para firmar: el firmante los usa como
--    «PIN actual» para poner uno nuevo de 6 en Cotizaciones → Firmantes (firmar devuelve «cambiar_pin»).
--    firmantes_empresa.pin_seis indica si el PIN ya es de 6 números.
--  * Tras 3 intentos fallidos la firma se bloquea 15 minutos; si vuelve a bloquearse, 1 hora; desde la tercera
--    vez, 24 horas. El contador de bloqueos (firmantes_secretos.pin_bloqueos) vuelve a cero al firmar o al
--    cambiar el PIN correctamente, o cuando el administrador borra el PIN.
-- Reversión: supabase/revertir/20270825000100_pin_firmante_seis.sql
set search_path = public, extensions;

alter table public.firmantes_empresa add column if not exists pin_seis boolean not null default false;
comment on column public.firmantes_empresa.pin_seis is 'E13: el PIN guardado es de 6 números (los de 4 deben cambiarse antes de firmar).';
alter table public.firmantes_secretos add column if not exists pin_bloqueos integer not null default 0 check (pin_bloqueos >= 0);
comment on column public.firmantes_secretos.pin_bloqueos is 'E13: bloqueos seguidos por PIN incorrecto (15 min, 1 h, 24 h). Vuelve a 0 con un PIN correcto.';

-- Espera del bloqueo según cuántos hubo antes: 15 minutos, 1 hora, 24 horas.
create or replace function public.firmante_pin_espera(p_bloqueos integer)
returns interval language sql immutable
set search_path = public as $$
  select case when coalesce(p_bloqueos, 0) <= 0 then interval '15 minutes'
              when p_bloqueos = 1 then interval '1 hour'
              else interval '24 hours' end
$$;
create or replace function public.firmante_pin_espera_texto(p_bloqueos integer)
returns text language sql immutable
set search_path = public as $$
  select case when coalesce(p_bloqueos, 0) <= 0 then '15 minutos' when p_bloqueos = 1 then '1 hora' else '24 horas' end
$$;
revoke all on function public.firmante_pin_espera(integer), public.firmante_pin_espera_texto(integer) from public, anon;
grant execute on function public.firmante_pin_espera(integer), public.firmante_pin_espera_texto(integer) to authenticated;

-- Devuelve {estado: ok | pin_incorrecto (quedan, espera) | bloqueado (hasta, espera) | sin_pin | cambiar_pin | sin_firma}.
-- No lanza error en un PIN equivocado: así el intento fallido queda contado.
create or replace function public.firmar_contrato_reynales(p_contrato uuid, p_pin text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  k  public.contratos;
  f  public.firmantes_empresa;
  s  public.firmantes_secretos;
  v_hasta timestamptz;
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
  if not f.pin_seis then return jsonb_build_object('estado', 'cambiar_pin'); end if;
  if s.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', s.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{6}$' or crypt(p_pin, s.pin_hash) <> s.pin_hash then
    if s.pin_intentos + 1 >= 3 then
      v_hasta := now() + public.firmante_pin_espera(s.pin_bloqueos);
      update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = v_hasta, pin_bloqueos = s.pin_bloqueos + 1
       where firmante_id = f.id;
      perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre, 'bloqueado', true,
                                     'espera', public.firmante_pin_espera_texto(s.pin_bloqueos)));
      return jsonb_build_object('estado', 'bloqueado', 'hasta', v_hasta, 'espera', public.firmante_pin_espera_texto(s.pin_bloqueos));
    end if;
    update public.firmantes_secretos set pin_intentos = s.pin_intentos + 1 where firmante_id = f.id;
    perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre));
    return jsonb_build_object('estado', 'pin_incorrecto', 'quedan', 3 - (s.pin_intentos + 1),
                              'espera', public.firmante_pin_espera_texto(s.pin_bloqueos));
  end if;
  update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = null, pin_bloqueos = 0 where firmante_id = f.id;
  perform public.contrato_firmar_reynales(k.id, f.id, 'pin');
  return jsonb_build_object('estado', 'ok');
end $$;

-- El PIN lo pone solo el propio firmante; si ya tenía uno (de 4 o de 6), pide el actual. Devuelve false si el
-- actual no coincide (sin error, para que el intento quede contado, con el mismo bloqueo creciente).
create or replace function public.fijar_pin_firmante(p_pin_actual text, p_pin_nuevo text)
returns boolean language plpgsql security definer
set search_path = public, extensions as $$
declare
  f public.firmantes_empresa;
  s public.firmantes_secretos;
begin
  select * into f from public.firmantes_empresa where usuario_id = auth.uid();
  if f.id is null then raise exception 'Usted no está registrado como firmante de Reynales.' using errcode = '42501'; end if;
  if p_pin_nuevo is null or p_pin_nuevo !~ '^[0-9]{6}$' then raise exception 'El PIN tiene 6 números.'; end if;
  if p_pin_nuevo ~ '^([0-9])\1{5}$'
     or p_pin_nuevo in ('012345', '123456', '234567', '345678', '456789', '543210', '654321', '765432', '876543', '987654',
                        '123123', '112233', '121212', '696969') then
    raise exception 'Elija un PIN menos fácil de adivinar.';
  end if;
  select * into s from public.firmantes_secretos where firmante_id = f.id for update;
  if s.pin_hash is not null then
    if s.pin_bloqueado_hasta > now() then
      raise exception 'PIN bloqueado por intentos fallidos hasta las %.', to_char(s.pin_bloqueado_hasta at time zone 'America/La_Paz', 'HH24:MI');
    end if;
    if p_pin_actual is null or crypt(p_pin_actual, s.pin_hash) <> s.pin_hash then
      update public.firmantes_secretos
         set pin_intentos = case when pin_intentos + 1 >= 3 then 0 else pin_intentos + 1 end,
             pin_bloqueado_hasta = case when pin_intentos + 1 >= 3 then now() + public.firmante_pin_espera(pin_bloqueos) else pin_bloqueado_hasta end,
             pin_bloqueos = case when pin_intentos + 1 >= 3 then pin_bloqueos + 1 else pin_bloqueos end
       where firmante_id = f.id;
      return false;
    end if;
  end if;
  insert into public.firmantes_secretos (firmante_id, pin_hash) values (f.id, crypt(p_pin_nuevo, gen_salt('bf', 8)))
  on conflict (firmante_id) do update set pin_hash = excluded.pin_hash, pin_intentos = 0, pin_bloqueado_hasta = null, pin_bloqueos = 0;
  update public.firmantes_empresa set tiene_pin = true, pin_seis = true, actualizado_en = now(), actualizado_por = auth.uid() where id = f.id;
  return true;
end $$;

-- Si el firmante olvidó su PIN, el administrador lo borra y el firmante pone uno nuevo.
create or replace function public.quitar_pin_firmante(p_firmante uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador borra un PIN.' using errcode = '42501'; end if;
  update public.firmantes_secretos set pin_hash = null, pin_intentos = 0, pin_bloqueado_hasta = null, pin_bloqueos = 0 where firmante_id = p_firmante;
  update public.firmantes_empresa set tiene_pin = false, pin_seis = false, actualizado_en = now(), actualizado_por = auth.uid() where id = p_firmante;
end $$;
