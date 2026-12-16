-- Revierte la fase 3 del ERP (pagos, caja y bancos). Borra solo lo que agregó la fase 3: sus tablas (con lo registrado en
-- ellas), sus funciones, sus columnas en erp_pagos y sus parámetros. Devuelve la firma y la marca de pagado de la fase 1
-- a como estaban. No toca la fase 1 ni la 2 ni las tablas existentes.
-- Se detiene si ya hay personas con el cargo «contadora» (asígneles otro cargo antes de revertir).
do $$
begin
  if exists (select 1 from public.erp_cargos where cargo = 'contadora') then
    raise exception 'Hay usuarios con el cargo contadora: cámbielos antes de revertir la fase 3.';
  end if;
end $$;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname in (
              'erp_concilia', 'erp__dia_pagos', 'erp__caja_cobros', 'erp_cuenta_propia_guardar',
              'erp_saldo_inicial_registrar', 'erp_saldo_inicial_decidir', 'erp_traspaso_registrar', 'erp_cambio_decidir',
              'erp_cambio_hecho', 'erp_traspaso_anular', 'erp_mov_banco_registrar', 'erp_mov_banco_anular',
              'erp_propuesta_crear', 'erp_propuesta_pagos', 'erp_propuesta_presentar', 'erp_propuesta_firmar', 'erp_pago_urgente',
              'erp_pago_hacer', 'erp_pagos_fase3', 'erp_propuestas_lista', 'erp__es_custodio', 'erp_cc_gasto_registrar',
              'erp_cc_gasto_anular', 'erp_cc_rendir', 'erp_cc_rendicion_decidir', 'erp_arqueo_registrar', 'erp_arqueo_decidir',
              'erp__conciliado', 'erp__movimientos', 'erp__saldo_cuenta', 'erp_cuentas_propias', 'erp_movimientos_cuenta',
              'erp_traspasos_lista', 'erp_cc_estado', 'erp_cc_gastos_lista', 'erp_cc_rendiciones_lista', 'erp_arqueos_lista',
              'erp_conciliacion_abrir', 'erp_conciliacion_guardar', 'erp_conciliacion_pendiente', 'erp__conciliado_hasta',
              'erp_conciliacion_cerrar', 'erp_conciliacion_ver', 'erp_conciliaciones_lista', 'erp_conciliacion_pendientes_lista',
              'erp_pendientes_caja', 'erp_yo_caja', 'erp_dia_pagos_fijar', 'erp_usuarios_activos', 'erp_pago_pagado'
            ) loop
    execute format('drop function %s cascade', r.f);
  end loop;
end $$;

-- Marca de pagado y firma de la fase 1, como estaban.
alter function public.erp__pago_pagado(uuid, text) rename to erp_pago_pagado;
grant execute on function public.erp_pago_pagado(uuid, text) to authenticated;

create or replace function public.erp_pago_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
  v_cuenta uuid;
begin
  select * into g from public.erp_pagos where id = p_id for update;
  if not found or g.estado <> 'registrado' then raise exception 'Ese pago ya fue decidido.'; end if;
  if not public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por) then
    raise exception 'No le corresponde aprobar este pago (desde Bs 20.000 aprueba el Gerente General; nadie aprueba lo que registró).';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_pagos set estado = 'rechazado', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
    return;
  end if;
  if g.medio in ('transferencia', 'deposito') then
    select id into v_cuenta from public.erp_cuentas_bancarias where tercero_id = g.beneficiario_id and vigente;
    if v_cuenta is null then raise exception 'El beneficiario no tiene cuenta bancaria registrada.'; end if;
  end if;
  update public.erp_pagos set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), cuenta_id = v_cuenta where id = p_id;
end $$;

alter table public.erp_pagos drop column propuesta_id, drop column urgente, drop column urgente_motivo, drop column cuenta_salida_id;

drop table if exists public.erp_conciliacion_pendientes, public.erp_conciliacion_marcas, public.erp_conciliaciones, public.erp_arqueos,
                     public.erp_cc_gastos, public.erp_cc_rendiciones, public.erp_propuestas_pago, public.erp_movimientos_banco,
                     public.erp_traspasos, public.erp_saldos_iniciales;

alter table public.erp_cargos drop constraint erp_cargos_cargo_check;
alter table public.erp_cargos add constraint erp_cargos_cargo_check
  check (cargo in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'despacho', 'comercial'));

delete from public.configuracion where clave in ('erp_dia_pagos', 'erp_caja_cobros');
