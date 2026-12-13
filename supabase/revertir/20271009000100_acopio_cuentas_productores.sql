-- Reversión de 20271009000100_acopio_cuentas_productores.sql (Fase 1 · D · cuentas por pagar a productores, anticipos y
-- pagos). Se detiene sin cambiar nada si ya hay pagos o anticipos registrados (aunque estén anulados): son registros de
-- dinero con su historia (quien de verdad quiera revertir los borra antes a mano, sabiendo lo que pierde).
-- Quita las cuentas por pagar (se vuelven a crear solas desde las liquidaciones aprobadas si se aplica otra vez), la
-- historia de las cuentas, el contador de comprobantes, el disparador que crea la cuenta al aprobar y las tres opciones
-- nuevas de la configuración del acopio (antes avisa el plazo de pago y las reglas de los pagos que se pierden).
-- anular_liquidacion_acopio y acopio_alerta_liquidacion vuelven a ser las de 20271008000100.
-- Las liquidaciones, boletas y microlotes de las Partes A, B y C no se tocan. Para revertir también la Parte C,
-- primero esta y después supabase/revertir/20271008000100_acopio_precios_liquidacion.sql.
begin;

-- Nadie registra un pago ni aprueba o anula una liquidación mientras se cuenta y se borra.
lock table public.pagos_acopio, public.aplicaciones_pago_acopio, public.cuentas_pagar_acopio, public.acopio_pagos_eventos,
  public.acopio_pagos_numeracion, public.liquidaciones_acopio in access exclusive mode;

do $revertir$
declare
  n integer;
  v_plazo smallint;
  v_tol numeric;
  v_atras smallint;
begin
  select count(*) into n from public.pagos_acopio;
  if n > 0 then
    raise exception 'Hay % pago(s) o anticipo(s) a productores registrados: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.aplicaciones_pago_acopio;
  if n > 0 then
    raise exception 'Hay % aplicación(es) de pagos a liquidaciones: la reversión se detiene para no perderlas.', n;
  end if;
  select pago_plazo_dias, tc_manual_tolerancia_pct, pago_fecha_atras_dias into v_plazo, v_tol, v_atras from public.acopio_configuracion where id;
  select count(*) into n from public.cuentas_pagar_acopio;
  raise notice 'Se quitan % cuenta(s) por pagar sin pagos (vuelven a crearse desde las liquidaciones aprobadas si se aplica otra vez), el plazo de pago (%), la banda del tipo de cambio escrito (% %%) y los días hacia atrás de tesorería (%): anótelos si se va a volver a aplicar la migración.',
    n, coalesce(v_plazo || ' días', 'sin plazo'), v_tol, v_atras;
end
$revertir$;

drop trigger if exists acopio_cuenta_de_liquidacion on public.liquidaciones_acopio;
drop function if exists public.acopio_cuenta_de_liquidacion();
drop function if exists public.tipo_cambio_pago_acopio(date);
drop function if exists public.cuentas_pagar_productor_acopio(uuid);
drop function if exists public.saldos_productores_acopio();
drop function if exists public.guardar_reglas_pagos_acopio(jsonb);
drop function if exists public.guardar_plazo_pago_acopio(jsonb);
drop function if exists public.fijar_tipo_cambio_pago_acopio(uuid, jsonb);
drop function if exists public.anular_aplicacion_acopio(bigint, text);
drop function if exists public.anular_pago_acopio(uuid, text);
drop function if exists public.aplicar_pago_acopio(uuid, jsonb);
drop function if exists public.registrar_pago_acopio(jsonb);
drop function if exists public.acopio_aplicar(public.pagos_acopio, jsonb, boolean);
drop function if exists public.acopio_tc_pago(date, text, numeric, text, boolean);
drop function if exists public.acopio_monto_cts(text, text);
drop function if exists public.acopio_avisos_cuenta(uuid);
drop function if exists public.acopio_disponible_pago(uuid);
drop function if exists public.acopio_saldo_cuenta(uuid);
drop table if exists public.acopio_pagos_eventos;
drop table if exists public.aplicaciones_pago_acopio;
drop table if exists public.pagos_acopio;
drop table if exists public.cuentas_pagar_acopio;
drop table if exists public.acopio_pagos_numeracion;
drop function if exists public.acopio_texto_comprobante(integer);
drop function if exists public.acopio_texto_cts(bigint, text);
drop function if exists public.acopio_convertir_cts(bigint, text, text, numeric);
drop function if exists public.acopio_registra_pagos();
drop function if exists public.acopio_ve_pagos();
alter table public.acopio_configuracion drop column if exists pago_plazo_dias, drop column if exists tc_manual_tolerancia_pct,
  drop column if exists pago_fecha_atras_dias;

-- acopio_alerta_liquidacion como en 20271008000100 (sin bloquear la liquidación: ya no hay pagos con los que cruzarse).
create or replace function public.acopio_alerta_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  r record;
  v_texto text;
  v_cuando text;
begin
  for r in select l.id, l.estado, li.estado_microlote, m.codigo
             from public.lineas_liquidacion_acopio li
             join public.liquidaciones_acopio l on l.id = li.liquidacion_id and l.estado in ('en_revision', 'aprobada')
             join public.microlotes_acopio m on m.id = li.microlote_id
            where li.microlote_id = new.microlote_id and li.activa loop
    if new.evento = 'laboratorio' or new.estado is distinct from r.estado_microlote then
      v_cuando := case r.estado when 'aprobada' then 'después de aprobar' else 'después de enviar a revisión' end;
      if new.estado is distinct from r.estado_microlote then
        v_texto := format('Microlote %s cambió a %s %s.', r.codigo, replace(new.estado, '_', ' '), v_cuando);
      else
        v_texto := format('Microlote %s recibió un resultado de laboratorio (%s ppb, %s) %s; sigue %s.', r.codigo,
          coalesce(public.acopio_texto_numero((new.detalle ->> 'ppb')::numeric), '—'),
          case new.detalle ->> 'dictamen' when 'fuera_limite' then 'fuera de límite' else 'dentro del límite' end, v_cuando,
          replace(new.estado, '_', ' '));
      end if;
      insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo,
                                                       estado_liquidacion, texto, detalle)
      values (r.id, new.microlote_id, new.evento, r.estado_microlote, new.estado, r.estado, v_texto,
              jsonb_build_object('evento_microlote_id', new.id, 'motivo', new.motivo));
      insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
      values (r.id, 'alerta', r.estado, v_texto, jsonb_build_object('microlote_id', new.microlote_id, 'evento_microlote', new.evento), new.usuario);
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.acopio_alerta_liquidacion() from public, anon, authenticated;

-- anular_liquidacion_acopio como en 20271008000100 (sin la negativa por pagos, que ya no existen).
create or replace function public.anular_liquidacion_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_motivo text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion() or public.acopio_decide(),
    'Las liquidaciones las anulan producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado = 'anulada' then raise exception 'La liquidación ya está anulada.'; end if;
  if l.estado = 'aprobada' then
    perform public.exigir_permiso(public.acopio_decide(), 'Una liquidación aprobada la anulan gerencia o el administrador.');
    -- TODO (Parte D · pagos): una liquidación aprobada con pagos registrados NO se anula (primero se revierten los
    -- pagos). Hoy no hay pagos; la Parte D agrega aquí esa negativa.
  end if;
  update public.liquidaciones_acopio
     set estado = 'anulada', estado_al_anular = l.estado, anulada_por = auth.uid(), anulada_en = now(), anulada_motivo = v_motivo
   where id = l.id;
  update public.lineas_liquidacion_acopio set activa = false where liquidacion_id = l.id;
  perform public.acopio_resolver_alertas(l.id, 'anulada', 'Liquidación anulada: ' || left(v_motivo, 270));
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
  values (l.id, 'anulada', 'anulada', v_motivo, jsonb_build_object('estado_antes', l.estado, 'total', l.total), auth.uid());
end $$;
revoke all on function public.anular_liquidacion_acopio(uuid, text) from public, anon;
grant execute on function public.anular_liquidacion_acopio(uuid, text) to authenticated;

commit;
