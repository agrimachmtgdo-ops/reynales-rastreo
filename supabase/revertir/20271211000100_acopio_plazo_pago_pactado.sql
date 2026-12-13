-- Reversión de 20271211000100_acopio_plazo_pago_pactado.sql (plazo de pago pactado con cada productor y plazo en cada
-- liquidación). Se detiene sin cambiar nada si hay plazos pactados, historia de pactados, o una liquidación con plazo
-- pactado o cambiado a mano (o con cambios de plazo en su historia): son condiciones de pago negociadas con su historia.
-- Las cuentas por pagar ya creadas no se tocan (guardan su vencimiento). acopio_cuenta_de_liquidacion vuelve a ser la
-- de 20271204000100 (vence con el plazo general del momento de aprobar).
begin;

lock table public.acopio_plazos_pago_pactados, public.liquidaciones_acopio, public.liquidaciones_acopio_eventos, public.acopio_pagos_eventos
  in access exclusive mode;

do $revertir$
declare
  n integer;
begin
  select count(*) into n from public.acopio_plazos_pago_pactados;
  if n > 0 then
    raise exception 'Hay % plazo(s) de pago pactado(s) con productores: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.acopio_pagos_eventos where evento = 'plazo_pactado';
  if n > 0 then
    raise exception 'Hay % cambio(s) de plazos pactados en la historia: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.liquidaciones_acopio where pago_plazo_origen <> 'general';
  if n > 0 then
    raise exception 'Hay % liquidación(es) con plazo de pago pactado o cambiado a mano: la reversión se detiene para no perderlo.', n;
  end if;
  select count(*) into n from public.liquidaciones_acopio_eventos where evento = 'plazo';
  if n > 0 then
    raise exception 'Hay % cambio(s) del plazo de pago en la historia de las liquidaciones: la reversión se detiene para no perderlos.', n;
  end if;
end
$revertir$;

drop function if exists public.cerrar_plazo_pago_pactado_acopio(uuid, date, text);
drop function if exists public.guardar_plazo_pago_pactado_acopio(jsonb);
drop function if exists public.cambiar_plazo_pago_liquidacion_acopio(uuid, jsonb);
drop trigger if exists acopio_liquidacion_plazo_pago on public.liquidaciones_acopio;
drop function if exists public.acopio_liquidacion_plazo_pago();

-- La de 20271204000100 tal como era.
create or replace function public.acopio_cuenta_de_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_plazo smallint;
  v_cuenta public.cuentas_pagar_acopio;
  v_aplicado bigint;
begin
  if new.estado = 'aprobada' and (tg_op = 'INSERT' or old.estado is distinct from 'aprobada') then
    if new.total > 0 then
      select pago_plazo_dias into v_plazo from public.acopio_configuracion where id;
      insert into public.cuentas_pagar_acopio (liquidacion_id, proveedor_id, numero, fecha, moneda, monto_cts, aprobada_en, vence_el)
      values (new.id, new.proveedor_id, new.numero, new.fecha, new.moneda, round(new.total * 100)::bigint, coalesce(new.aprobado_en, now()),
              ((coalesce(new.aprobado_en, now()) at time zone 'America/La_Paz')::date) + v_plazo)
      on conflict (liquidacion_id) do nothing
      returning * into v_cuenta;
      if v_cuenta.id is not null then
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, detalle, usuario)
        values ('cuenta_creada', new.proveedor_id, v_cuenta.id,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', new.moneda, 'vence_el', v_cuenta.vence_el),
                auth.uid());
      end if;
    end if;
  elsif tg_op = 'UPDATE' and old.estado = 'aprobada' and new.estado is distinct from 'aprobada' then
    select * into v_cuenta from public.cuentas_pagar_acopio where liquidacion_id = new.id for update;
    if v_cuenta.id is not null then
      select coalesce(sum(monto_cts), 0) into v_aplicado from public.aplicaciones_pago_acopio where cuenta_id = v_cuenta.id and anulada_en is null;
      if v_aplicado > 0 then
        raise exception 'La liquidación % tiene pagos o anticipos aplicados por %: no se anula. Primero gerencia anula esos pagos o aplicaciones (Acopio → Cuentas de productores).',
          new.numero, public.acopio_texto_cts(v_aplicado, v_cuenta.moneda) using errcode = '23503';
      end if;
      if v_cuenta.estado = 'vigente' then
        update public.cuentas_pagar_acopio set estado = 'anulada', anulada_en = now() where id = v_cuenta.id;
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, motivo, detalle, usuario)
        values ('cuenta_anulada', new.proveedor_id, v_cuenta.id, new.anulada_motivo,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', v_cuenta.moneda), auth.uid());
      end if;
    end if;
  end if;
  return null;
end $$;
revoke all on function public.acopio_cuenta_de_liquidacion() from public, anon, authenticated;

alter table public.liquidaciones_acopio drop constraint liquidaciones_acopio_plazo_origen;
alter table public.liquidaciones_acopio
  drop column pago_plazo_motivo, drop column pago_plazo_pactado_id, drop column pago_plazo_origen, drop column pago_plazo_dias;
drop function if exists public.acopio_plazo_pago_vigente(uuid, date);

drop trigger if exists acopio_plazos_pago_pactados_sin_solape on public.acopio_plazos_pago_pactados;
drop table public.acopio_plazos_pago_pactados;
drop function if exists public.acopio_plazos_pago_pactados_sin_solape();

alter table public.liquidaciones_acopio_eventos drop constraint liquidaciones_acopio_eventos_evento_check;
alter table public.liquidaciones_acopio_eventos add constraint liquidaciones_acopio_eventos_evento_check
  check (evento in ('preparada', 'recalculada', 'enviada', 'devuelta', 'aprobada', 'anulada', 'alerta', 'alerta_resuelta'));
alter table public.acopio_pagos_eventos drop constraint acopio_pagos_eventos_evento_check;
alter table public.acopio_pagos_eventos add constraint acopio_pagos_eventos_evento_check
  check (evento in ('cuenta_creada', 'cuenta_anulada', 'pago', 'anticipo', 'aplicacion', 'pago_anulado', 'aplicacion_anulada', 'plazo', 'reglas',
                    'tipo_cambio'));
comment on column public.acopio_configuracion.pago_plazo_dias is
  'Días desde la aprobación de una liquidación hasta su vencimiento (vacío = sin plazo). Vale para las cuentas que se crean después del cambio.';

commit;
