-- =============================================================================
-- Fase 0 · Cierre de las pantallas anteriores de dinero (Tesorería, Finanzas anterior, Cobranzas anterior y los
-- pagos de estiba de Almacén).
--
-- Qué hace
--   1. Quita el permiso de EJECUTAR a public, anon y authenticated en 114 funciones que solo usan esas pantallas
--      para escribir (registrar, aprobar, pagar, anular…). service_role lo conserva (se vuelve a dar aquí de forma
--      explícita) y el dueño (postgres) también.
--   2. Quita INSERT, UPDATE, DELETE y TRUNCATE a public, anon y authenticated en las 45 tablas propias de esas
--      pantallas. La LECTURA (SELECT) se mantiene: los datos se siguen viendo (por ejemplo cxc_cuotas).
--   No borra funciones, tablas ni datos. Se puede aplicar dos veces sin error (revocar algo que no está no falla).
--
-- Por qué
--   El dinero ya se registra en el ERP nuevo. Con las pantallas anteriores abiertas se podía pagar la estiba dos
--   veces (pagos_estiba / anticipos_estiba por Almacén y erp_estiba por el ERP, sin cruce entre ellas) y cambiar la
--   cuenta bancaria del proveedor por fuera del Jefe administrativo financiero (terceros_cuentas por Finanzas
--   anterior). Las pantallas quedan en el código; al usarlas, la base responde «permiso denegado».
--   En producción (Yacuiba) authenticated ya solo tiene SELECT en esas tablas: la parte 2 no cambia nada allí y
--   sirve para que la base de prueba y una base nueva queden igual.
--
-- Qué NO se cierra (se comparte con otras pantallas o con el ERP)
--   · solicitar_credito_pedido, resolver_credito_pedido y guardar_limite_credito: el control de crédito al
--     confirmar un pedido (disparador cxc_credito_al_confirmar → cxc_control_pedido) usa cxc_limites_credito y
--     cxc_credito_aprobaciones; sin ellas un pedido que pasa el límite no podría pedir ni recibir la aprobación.
--   · Lecturas: abonos_parecidos, tipo_cambio_del_dia y todas las consultas.
--   · Estiba de Almacén (calcular, cerrar, aprobar y reabrir la semana, cuadrillas, tarifas, ajustes y cierre de
--     carga): Almacén sigue calculando la estiba; solo el pago y el anticipo salen de aquí.
--   · Tablas compartidas: terceros, cuentas_bancarias, unidades_negocio, pagos_acopio, cxc_limites_credito,
--     cxc_credito_aprobaciones, cxc_bitacora, liquidaciones_estiba e historial_liquidacion_estiba.
--   Las funciones que se cierran y que otras llaman por dentro (aplicar_abono, pagar_cuotas_cxp,
--   registrar_documento_cxp, registrar_pago_estiba, registrar_anticipo_estiba) son SECURITY DEFINER: siguen
--   funcionando cuando las llama otra función del sistema. Los disparadores no dependen del permiso de ejecutar.
--
-- Efecto visible fuera de las pantallas anteriores
--   En la ficha del pedido, los botones «Generar cuotas» y «Unir saldo inicial» (generar_cuotas_pedido y
--   unir_saldo_inicial) también quedan cerrados. guardar_unidad, guardar_cuenta_dinero, guardar_tercero y
--   unir_terceros se cierran: en el ERP se usan erp_tercero_guardar, erp_duplicado y erp_cuenta_propia_guardar.
--
-- Cómo revertir (si hiciera falta reabrir una función)
--   grant execute on function public.<nombre>(<argumentos>) to authenticated;
--   Por ejemplo: grant execute on function public.registrar_pago_estiba_libro(date, uuid, date, text, text, text,
--   text, text, text, uuid) to authenticated;
--   Para reabrir todas: el mismo bloque de abajo con «grant execute … to authenticated» en lugar del revoke.
--   La parte de tablas no necesita reversión en producción (allí authenticated nunca tuvo INSERT/UPDATE/DELETE).
-- =============================================================================
do $$
declare
  v_funciones text[] := array[
    -- Tesorería · catálogos y saldos de apertura
    'cargar_saldo_apertura', 'guardar_centro_costo', 'guardar_concepto', 'guardar_cuenta_dinero',
    'guardar_fecha_corte', 'guardar_tercero', 'guardar_unidad', 'marcar_terceros_distintos',
    'revisar_saldo_apertura', 'unir_terceros',
    -- Tesorería · operaciones y movimientos
    'anular_operacion_tesoreria', 'aprobar_operacion_tesoreria', 'asignar_cuenta_pago_tesoreria',
    'guardar_limites_tesoreria', 'marcar_llegada_tesoreria', 'rechazar_operacion_tesoreria',
    'reclasificar_movimiento_tesoreria', 'registrar_movimiento_tesoreria',
    'registrar_transferencia_tesoreria', 'revisar_operacion_tesoreria',
    -- Tesorería · libro, conciliación y arqueo
    'agregar_partida_banco', 'anular_conciliacion', 'cerrar_partida_banco', 'guardar_conciliacion',
    'guardar_plazos_tesoreria', 'registrar_arqueo', 'registrar_partida_libro', 'resolver_arqueo',
    'revisar_conciliacion',
    -- Tesorería · cuentas por pagar (documentos, cuotas y pagos)
    'anular_documento_cxp', 'anular_pago_cxp', 'aprobar_documento_cxp', 'corregir_documento_cxp',
    'disputa_documento_cxp', 'guardar_retencion_cxp', 'observar_documento_cxp', 'pagar_cuotas_cxp',
    'prioridad_cuota_cxp', 'registrar_documento_cxp', 'reprogramar_cuota_cxp',
    -- Tesorería · fondos a rendir y caja chica
    'anular_fondo_rendir', 'anular_gasto_caja', 'aprobar_fondo_rendir', 'aprobar_rendicion_caja',
    'aprobar_rendicion_fondo', 'corregir_gasto_caja', 'devolver_rendicion_caja', 'enviar_rendicion_caja',
    'enviar_rendicion_fondo', 'guardar_caja_chica_config', 'guardar_gasto_fondo', 'observar_gasto_caja',
    'observar_rendicion_fondo', 'pagar_reintegro_fondo', 'quitar_gasto_fondo', 'rechazar_fondo_rendir',
    'registrar_fondo_rendir', 'registrar_gasto_caja',
    -- Tesorería · anticipos a proveedores
    'anular_anticipo_cxp', 'anular_devolucion_anticipo_cxp', 'aplicar_anticipo_cxp', 'aprobar_anticipo_cxp',
    'devolver_anticipo_cxp', 'quitar_aplicacion_anticipo_cxp', 'rechazar_anticipo_cxp',
    'registrar_anticipo_cxp',
    -- Finanzas anterior · órdenes de compra
    'registrar_factura_oc', 'registrar_orden_compra', 'firmar_orden_compra', 'cerrar_orden_compra',
    'anular_orden_compra', 'registrar_recepcion_oc', 'anular_recepcion_oc',
    -- Finanzas anterior · propuestas de pago y cuenta bancaria del proveedor
    'fin_propuesta_anular', 'fin_propuesta_crear', 'fin_propuesta_firmar', 'fin_propuesta_pagar',
    'fin_tercero_cuenta_guardar', 'fin_propuesta_anular_firmas',
    -- Cobranzas anterior · cuotas, abonos y cierre de mes
    'anular_abono', 'aplicar_abono', 'armar_cuotas_con_saldo', 'cargar_saldo_favor_inicial',
    'cargar_saldo_inicial', 'cerrar_mes_cxc', 'confirmar_abono', 'confirmar_abono_banco',
    'generar_cuotas_pedido', 'guardar_cuotas_pedido', 'mover_aplicacion', 'proponer_ajuste_cxc',
    'reabrir_mes_cxc', 'rechazar_abono', 'registrar_abono', 'registrar_factura_cuota', 'resolver_ajuste_cxc',
    'unir_saldo_inicial',
    -- Cobranzas anterior · facturas y notas de crédito
    'anular_factura_venta', 'completar_factura_venta', 'registrar_factura_venta', 'registrar_nota_credito',
    'resolver_nota_credito',
    -- Cobranzas anterior · gestiones
    'cerrar_gestion_cobranza', 'registrar_gestion_cobranza',
    -- Almacén · pagos y anticipos de estiba (el dinero de la estiba va por el ERP)
    'registrar_pago_estiba_libro', 'registrar_anticipo_estiba_libro', 'registrar_pago_estiba',
    'registrar_anticipo_estiba', 'aprobar_anticipo_estiba', 'rechazar_anticipo_estiba',
    'subir_comprobante_estiba', 'fijar_anticipo_aprobar_desde', 'anular_anticipo_estiba', 'anular_pago_estiba'  ];
  v_tablas text[] := array[
    -- Tesorería
    'tesoreria_aprobaciones', 'tesoreria_arqueos', 'tesoreria_bitacora', 'tesoreria_conciliaciones',
    'tesoreria_movimientos', 'tesoreria_operaciones', 'tesoreria_partidas_banco',
    -- Cuentas por pagar y anticipos
    'cxp_anticipo_aplicaciones', 'cxp_anticipo_aprobaciones', 'cxp_anticipo_devoluciones', 'cxp_anticipos',
    'cxp_aplicaciones', 'cxp_aprobaciones', 'cxp_cuotas', 'cxp_documentos', 'cxp_pagos',
    -- Fondos, caja chica y catálogos
    'caja_chica_gastos', 'caja_chica_rendiciones', 'fondos_rendir', 'fondos_rendir_aprobaciones',
    'fondos_rendir_gastos', 'saldos_apertura', 'terceros_cuentas', 'terceros_distintos', 'compensaciones',
    'centros_costo', 'conceptos_financieros',
    -- Cobranzas anterior
    'cxc_abonos', 'cxc_ajustes', 'cxc_aplicaciones', 'cxc_cuotas', 'cxc_gestiones', 'cxc_meses',
    -- Finanzas anterior (compras, propuestas, facturas)
    'ordenes_compra', 'oc_facturado', 'oc_firmas', 'oc_lineas', 'oc_recepciones', 'propuestas_pago',
    'propuesta_firmas', 'propuesta_lineas', 'ventas_documentos', 'ventas_documento_envios',
    -- Estiba (pagos y anticipos)
    'pagos_estiba', 'anticipos_estiba'  ];
  v_nombre text;
  v_firma regprocedure;
  v_hay boolean;
begin
  foreach v_nombre in array v_funciones loop
    v_hay := false;
    for v_firma in
      select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = v_nombre
    loop
      v_hay := true;
      execute format('revoke execute on function %s from public, anon, authenticated', v_firma);
      execute format('grant execute on function %s to service_role', v_firma);
    end loop;
    if not v_hay then
      raise exception 'Fase 0: no existe la función public.%; revise antes de aplicar.', v_nombre;
    end if;
  end loop;

  foreach v_nombre in array v_tablas loop
    if to_regclass(format('public.%I', v_nombre)) is null then
      raise exception 'Fase 0: no existe la tabla public.%; revise antes de aplicar.', v_nombre;
    end if;
    execute format('revoke insert, update, delete, truncate on table public.%I from public, anon, authenticated', v_nombre);
  end loop;

  -- Comprobación: nada quedó abierto para anon o authenticated (ni por public).
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname = 'public' and p.proname = any (v_funciones)
                and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))) then
    raise exception 'Fase 0: alguna función anterior sigue ejecutable por anon o authenticated.';
  end if;
  if exists (select 1 from unnest(v_tablas) t
              where has_table_privilege('authenticated', format('public.%I', t), 'insert, update, delete, truncate')
                 or has_table_privilege('anon', format('public.%I', t), 'insert, update, delete, truncate')) then
    raise exception 'Fase 0: alguna tabla anterior sigue con escritura para anon o authenticated.';
  end if;
end $$;
