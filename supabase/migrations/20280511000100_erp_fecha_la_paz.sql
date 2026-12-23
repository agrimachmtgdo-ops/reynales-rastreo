-- La base trabaja en hora universal: entre las 20:00 y la medianoche de La Paz, «hoy» ya era mañana y una compra, un pago o su asiento
-- quedaban con la fecha del día siguiente. Desde aquí el ERP toma el día de La Paz. No cambia ningún registro anterior.
do $$
declare f record; n int := 0;
begin
  for f in select p.oid, pg_get_functiondef(p.oid) as d from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname = any (array['erp__pago_pagado', 'erp_cambio_hecho', 'erp_cc_gasto_registrar', 'erp_cc_rendicion_decidir', 'erp_compra_anular', 'erp_compra_recibir', 'erp_compra_registrar', 'erp_conciliacion_pendiente', 'erp_estiba_decidir', 'erp_flete_decidir', 'erp_mov_banco_registrar', 'erp_pago_registrar', 'erp_soya_ajuste_decidir', 'erp_soya_decidir_precio', 'erp_traspaso_registrar', 'fin_pagos_semana', 'fin_propuesta_crear', 'fin_sinc_cuenta_acopio', 'fin_sinc_cxc_abono', 'fin_sinc_cxc_ajuste', 'fin_sinc_cxc_cuota', 'fin_sinc_cxp_anticipo', 'fin_sinc_cxp_anticipo_aplicacion', 'fin_sinc_cxp_anticipo_devolucion', 'fin_sinc_cxp_cuota', 'fin_sinc_cxp_pago', 'fin_sinc_pago_acopio']) loop
    if position('current_date' in f.d) = 0 then raise exception 'No toma la fecha del servidor: %', f.oid::regprocedure; end if;
    execute replace(f.d, 'current_date', '(now() at time zone ''America/La_Paz'')::date');
    n := n + 1;
  end loop;
  if n <> 27 then raise exception 'Se esperaban 27 funciones y hay %.', n; end if;
end $$;
alter table public.erp_compras alter column fecha set default (now() at time zone 'America/La_Paz')::date;
alter table public.erp_pagos alter column fecha set default (now() at time zone 'America/La_Paz')::date;
alter table public.erp_arqueos alter column fecha set default (now() at time zone 'America/La_Paz')::date;
-- El cierre del mes incluye cada caja y banco desde su día de La Paz: una cuenta creada la última noche del mes no pasa al siguiente.
do $$
declare d text := pg_get_functiondef('public.erp__cierre_control'::regproc);
begin
  if position('c.creado_en::date' in d) = 0 then raise exception 'El control del cierre no tiene el texto esperado.'; end if;
  execute replace(d, 'c.creado_en::date', '(c.creado_en at time zone ''America/La_Paz'')::date');
end $$;
