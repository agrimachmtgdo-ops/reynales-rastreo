#!/usr/bin/env bash
# Prueba las migraciones en un PostgreSQL local con PostGIS (sin Supabase).
# Uso: bash supabase/tests/run-local.sh   (requiere psql y permisos de superusuario)
set -euo pipefail
# Las pruebas usan current_date como «hoy» de La Paz (la empresa trabaja en hora de Bolivia).
# Sin esto, entre 20:00 y 24:00 La Paz el servidor en UTC ya está en el día siguiente.
export PGTZ=${PGTZ:-America/La_Paz}
cd "$(dirname "$0")/.."
DB=${DB:-reynales_prueba}
PSQL=(psql -v ON_ERROR_STOP=1 -q -X)
"${PSQL[@]}" -d postgres -c "drop database if exists $DB" -c "create database $DB"
"${PSQL[@]}" -d "$DB" -f tests/00_simular_supabase.sql
for f in migrations/*.sql; do
  # Fase 0 · D (recepción configurable): se aplica al final, después de su prueba «antes».
  [[ "$f" == *20271003000100_recepcion_configurable.sql ]] && continue
  # Ciudad del cliente: se aplica al final, junto con sus pruebas (cambia cliente_faltantes_contrato de E5).
  [[ "$f" == *20271004000100_cliente_ciudad.sql ]] && continue
  # Estibaje de ventas locales: redefine funciones de estiba que las pruebas anteriores simulan; va al final, con su prueba.
  [[ "$f" == *20280603120000_estibaje_ventas_locales.sql ]] && continue
  # Fase 1 · A · Acopio (productores y boleta): usa los módulos de la base nueva (que se aplica al final); va después de ella.
  [[ "$f" == *20271201000100_acopio_productores_boleta.sql ]] && continue
  # Fase 1 · B · Acopio (calidad, microlotes y aflatoxina): se apoya en la Parte A; va después de ella, al final.
  [[ "$f" == *20271202000100_acopio_calidad_microlote.sql ]] && continue
  # Fase 1 · C · Acopio (precios y liquidación): se apoya en las Partes A y B; va después de ellas, al final.
  [[ "$f" == *20271203000100_acopio_precios_liquidacion.sql ]] && continue
  # Fase 1 · D · Acopio (cuentas por pagar a productores): se apoya en las Partes A, B y C; va después de ellas, al final.
  [[ "$f" == *20271204000100_acopio_cuentas_productores.sql ]] && continue
  # Fase 1 · E · Acopio (reportes, tablero y permisos): lee las Partes A a D; va después de ellas, al final.
  [[ "$f" == *20271205000100_acopio_reportes_roles.sql ]] && continue
  # Horario de la SUNAT: cambia la lista de tareas de la base nueva (que se aplica al final); va después de ella.
  [[ "$f" == *20271005000100_mercado_sunat_horario.sql ]] && continue
  # Atención comercial por WhatsApp (PR 1): se aplica al final, después de su prueba «antes» (corrección única de A1).
  [[ "$f" == *20271006000100_whatsapp_atencion_comercial.sql ]] && continue
  # Correcciones de la atención comercial: van después de la 20271006000100 y de sus pruebas.
  [[ "$f" == *20271011000100_atencion_correcciones.sql ]] && continue
  # Etapa 1 · PR 1 (equivalencias de marcas y participación por exportador): se aplica al final, con su prueba.
  [[ "$f" == *20271012000100_mercado_exportadores.sql ]] && continue
  # Etapa 1 · PR 2 (panel «Mercado» de WhatsApp): va después de la 20271012000100, con su prueba.
  [[ "$f" == *20271013000100_mercado_contexto_conversacion.sql ]] && continue
  # Correcciones del panel Mercado: van después de la 20271013000100, con su prueba.
  [[ "$f" == *20271207000100_mercado_correcciones.sql ]] && continue
  # Etapa 2 · Datos para el costo: redefine aprobar_turno; va al final, después de E0 y E1.
  [[ "$f" == *20271210000100_datos_costo.sql ]] && continue
  # Permiso de costo de planta: redefine funciones de la Etapa 2; va al final, después de ella.
  [[ "$f" == *20271215000100_permiso_costo_planta.sql ]] && continue
  # Etapa 3 · Capacidad medida por línea: lee turnos y líneas de planta; va al final, con su prueba.
  [[ "$f" == *20271220000100_capacidad_medida.sql ]] && continue
  # Etapa 2B · Costo de cierre: redefine capacidad_medida_lineas (Etapa 3) y lee cortes quincenales; va al final, con su prueba.
  [[ "$f" == *20271223000100_costo_cierre.sql ]] && continue
  # El envío completo (C3b) se aplica más abajo, junto con sus pruebas.
  [[ "$f" == *20261215000100_envio_completo.sql ]] && continue
  # Ubicaciones de cualquier país: cambia seguimiento_publico; se aplica al final, después de la reversión de Chile.
  [[ "$f" == *20270804000100_ubicacion_cualquier_pais.sql ]] && continue
  # I1 · Puerto de embarque: se aplica al final, junto con sus pruebas.
  [[ "$f" == *20270805000100_puerto_embarque.sql ]] && continue
  [[ "$f" == *20270806000100_lugar_carga.sql ]] && continue
  [[ "$f" == *20270808000100_embarques_parciales.sql ]] && continue
  [[ "$f" == *20270809000100_seguro_regla.sql ]] && continue
  [[ "$f" == *20270810000100_regla_maritima_mantener.sql ]] && continue
  [[ "$f" == *20270811000100_destino_puerto.sql ]] && continue
  [[ "$f" == *20270812000100_saldo_desde.sql ]] && continue
  [[ "$f" == *20270813000100_frontera_salida.sql ]] && continue
  # Recepción · seis controles: cambia registrar_entrada_recepcion, registrar_salida_recepcion y requisitos_liberar; va al final, con su prueba.
  [[ "$f" == *20280520000100_recepcion_controles.sql ]] && continue
  # Turnos históricos, dispositivos en pruebas y extrusión continua: redefinen funciones de turnos; van al final, con su prueba.
  [[ "$f" == *20280515000100_aprobacion_excepcional_turno.sql ]] && continue
  [[ "$f" == *20280517000100_dispositivos_en_servicio.sql ]] && continue
  [[ "$f" == *20280518000100_extrusion_continua.sql ]] && continue
  [[ "$f" == *20280519000100_soya_leche_balance.sql ]] && continue
  [[ "$f" == *20280521000100_his_ext_por_registro.sql ]] && continue
  [[ "$f" == *20280522000100_inventario_al_corte.sql ]] && continue
  [[ "$f" == *20280523000100_his_ext_provisional.sql ]] && continue
  [[ "$f" == *20280525000100_lote_vuelve_a_analisis.sql ]] && continue
  [[ "$f" == *20280526000100_origen_horas_produccion.sql ]] && continue
  [[ "$f" == *20280527000100_f01_salidas_reales.sql ]] && continue
  [[ "$f" == *20280528000100_silos_harina_conteo_reparto.sql ]] && continue
  [[ "$f" == *20280529000100_confiabilidad_planta.sql ]] && continue
  [[ "$f" == *20280529153000_f01b_porteria_logistica.sql ]] && continue
  [[ "$f" == *20280529184500_f03_proforma_venta.sql ]] && continue
  [[ "$f" == *20280531183000_f04_seguimiento_comercial.sql ]] && continue
  [[ "$f" == *20280601183000_f05_tablero_atencion.sql ]] && continue
  [[ "$f" == *20280602183000_f06_recuperacion.sql ]] && continue
  [[ "$f" == *20280604183000_comercial_f05a_demanda.sql ]] && continue
  # Cierre del día con cada concepto declarado: usa las funciones de turnos que se aplican al final; va al final, con su prueba.
  [[ "$f" == *20280607000100_cierre_dia_captura.sql ]] && continue
  [[ "$f" == *20280605183000_comercial_f05b_cobertura.sql ]] && continue
  [[ "$f" == *20280606183000_comercial_f05c_produccion.sql ]] && continue
  [[ "$f" == *20280530000100_calidad_rechazo_reproceso.sql ]] && continue
  [[ "$f" == *20280531000100_conteo_detallado.sql ]] && continue
  # Conteo físico, registros tardíos y responsables: consulta sobre los conteos; va al final, con su prueba.
  [[ "$f" == *20280730000100_conteo_registros_tardios.sql ]] && continue
  # Respaldo de ajustes, vaciado y corte: redefine una regla de los registros tardíos; va después, con su prueba.
  [[ "$f" == *20280801000100_respaldo_ajustes_vaciado_corte.sql ]] && continue
  # Depende del origen de la soya, de los ingredientes y de las revisiones de turno, que se aplican al final.
  [[ "$f" == *20280813000200_operacion_turno.sql ]] && continue
  # Existencias en silos de harina: consulta que lee los conteos y controles físicos; va después de ellos, con su prueba.
  [[ "$f" == *20280720000100_existencias_silos_harina.sql ]] && continue
  # Envasado con horario real: va después de las existencias, con su prueba.
  [[ "$f" == *20280722000100_envasado_horarios.sql ]] && continue
  # Espacio en silos para la planificación: lee los ensayos y los conteos; va al final, con su prueba.
  [[ "$f" == *20280731000100_silos_espacio_planificacion.sql ]] && continue
  # Corrección estructural de turnos (etapa 02-B): cambia funciones de las revisiones de turno y del origen de la soya; va al final, con su prueba.
  [[ "$f" == *20280812000100_turnos_correccion_estructural.sql ]] && continue
  [[ "$f" == *20280814000100_inventario_una_sola_vez.sql ]] && continue
  # Aviso de Calidad en Portería: ajusta funciones de F6; va al final, con su prueba.
  [[ "$f" == *20280816000100_porteria_aviso_calidad.sql ]] && continue
  # Finanzas 07 (saldos al corte y cobros simultáneos): cambia funciones de tesorería y del consolidado; va al final, con su prueba.
  [[ "$f" == *20280817000100_finanzas_saldos_al_corte.sql ]] && continue
  # Portería con el viaje iniciado se aplica al final: se prueba también su reversión.
  [[ "$f" == *20280818000100_porteria_calidad_viaje_iniciado.sql ]] && continue
  [[ "$f" == *20280819000100_turnos_respaldo_y_firma.sql ]] && continue
  # Excepciones de Calidad y salidas por regularizar: ajusta funciones de Calidad y Portería; va al final, con sus pruebas.
  [[ "$f" == *20280820000100_calidad_excepciones_y_salidas.sql ]] && continue
  # Reservas una sola vez y pedidos cerrados (3C), y peso real del último saco: van al final, con sus pruebas y su reversión.
  [[ "$f" == *20280821000100_reservas_y_pedidos_cerrados.sql ]] && continue
  [[ "$f" == *20280821000200_ultimo_saco_peso_real.sql ]] && continue
  # Decisión 7 (cobro rechazado de un período cerrado): continúa Finanzas 07; se aplica después, con su reversión.
  [[ "$f" == *20280822000100_cobro_rechazado_periodo_cerrado.sql ]] && continue
  # Cotizaciones · mes de las perdidas y vencidas: se aplica al final, con sus pruebas.
  [[ "$f" == *20280823000100_cotizaciones_vencidas.sql ]] && continue
  [[ "$f" == *20280824000100_conteo_y_registros_tardios.sql ]] && continue
  # Cuarta ronda · Calidad con una sola regla: continúa 20280820000100; se aplica al final, con su reversión.
  [[ "$f" == *20280825000100_calidad_regla_unica.sql ]] && continue
  # Cuarta ronda, ventas: último saco igual o superior, contado con cobro rechazado y conciliación por peso; van al final, con sus pruebas y su reversión.
  [[ "$f" == *20280826000100_ultimo_saco_igual_o_superior.sql ]] && continue
  [[ "$f" == *20280826000200_contado_rechazado_impago.sql ]] && continue
  [[ "$f" == *20280826000300_conciliacion_peso_venta.sql ]] && continue
  # Registros tardíos: compensación integral con revisión independiente; pedidos nuevos a partir de uno cancelado: al final, con sus pruebas.
  [[ "$f" == *20280827000100_conteo_tardio_revision_integral.sql ]] && continue
  [[ "$f" == *20280827000200_pedido_nuevo_desde_cancelado.sql ]] && continue
  # Evidencias fuera de Finanzas: cambia una regla de lectura; va al final, con su prueba.
  [[ "$f" == *20280828000100_evidencias_fuera_de_finanzas.sql ]] && continue
  [[ "$f" == *20280829000*.sql ]] && continue
  # Almacenes v2.0: va al final, con sus pruebas y su reversión.
  [[ "$f" == *20280901000100_almacenes_v2.sql ]] && continue
  [[ "$f" == *20280902000100_almacenes_v22.sql ]] && continue
  [[ "$f" == *20280903000100_analisis_an08.sql ]] && continue
  [[ "$f" == *20280904000100_analisis_an081.sql ]] && continue
  # INDREY IoT · paso 3 (horas y kWh del ESP32 al turno): redefine el resumen por minuto y la energía del turno; al final.
  [[ "$f" == *20280830000100_iot_horas_kwh_turno.sql ]] && continue
  # Módulo operativo de Calidad: va al final, con sus pruebas y su reversión.
  [[ "$f" == *20280831000100_calidad_operativa.sql ]] && continue
  # Llenado de los silos por rebalse, en simulación: solo consulta; va al final, con su prueba.
  [[ "$f" == *20280721000100_silos_rebalse_simulacion.sql ]] && continue
  # Capacidad medida de los silos: ensayos e historial; va al final, con su prueba.
  [[ "$f" == *20280723000100_silos_capacidad_medida.sql ]] && continue
  # Corregir la materia prima no mueve la harina: va después de la revisión de turnos, con su prueba.
  [[ "$f" == *20280723000200_harina_no_se_mueve_al_corregir.sql ]] && continue
  # De qué silo sale la soya de un turno: va después de la revisión de turnos de harina, con su prueba.
  [[ "$f" == *20280724000100_origen_soya_turno.sql ]] && continue
  # Cancelar un turno abierto por error: después de todo lo que define las funciones que ajusta, con su prueba.
  [[ "$f" == *20280813000100_cancelar_turno.sql ]] && continue
  [[ "$f" == *20280813000300_cancelar_con_operacion.sql ]] && continue
  # Turnos por línea: se aplica al final, junto con sus pruebas (las anteriores crean turnos generales que se pisan).
  [[ "$f" == *20270815000100_turnos_por_linea.sql ]] && continue
  [[ "$f" == *20271206000100_turnos_aprobar_propio.sql ]] && continue
  [[ "$f" == *20271208000100_cierre_dia_soya.sql ]] && continue
  [[ "$f" == *20280531230000_salida_local_calidad.sql ]] && continue
  # Turnos · E2 (medida por altura y cierre de lote): redefine conteo_silos de T3a; se aplica al final, con su prueba.
  [[ "$f" == *20271209000100_silos_altura_cierre_lote.sql ]] && continue
  # Turnos · E3a (harina estimada por horas de extrusora): se aplica al final, con su prueba.
  [[ "$f" == *20271211000100_harina_estimado_e3a.sql ]] && continue
  [[ "$f" == *20271212000100_harina_silos_e3b.sql ]] && continue
  [[ "$f" == *20271216000100_harina_corte_quincenal_e4.sql ]] && continue
  [[ "$f" == *20280531210000_carga_local_disponible.sql ]] && continue
  # Turnos · E1 de la prueba de punta a punta (existencias de harina y silos): después de E4, con su prueba.
  [[ "$f" == *20271221000100_turnos_e1_existencias.sql ]] && continue
  [[ "$f" == *20271222000100_turnos_e2_balance_harina.sql ]] && continue
  [[ "$f" == *20271224000100_turnos_e3_entradas.sql ]] && continue
  [[ "$f" == *20271225000100_turnos_e4_orden.sql ]] && continue
  # Harina: horómetro, energía por potencia, aditivos pesados y envasado desde silo: al final, con su prueba.
  [[ "$f" == *20271226000100_harina_horometro_envasado.sql ]] && continue
  # Producción v2 · P1: resumen por período (solo lectura), al final con sus pruebas de cuadre.
  [[ "$f" == *20271227000100_resumen_produccion.sql ]] && continue
  [[ "$f" == *20271228000100_reportes_paradas.sql ]] && continue
  # Producción v2 · P4: silos de harina en cascada, metas, conciliación y factor del corte desde 0,30. Al final.
  [[ "$f" == *20271229000100_produccion_p4.sql ]] && continue
  # Centro de alarmas: «Importaciones de SUNAT sin semana nueva» (copia la fuente de 20271006000100): al final, con su prueba.
  [[ "$f" == *20271231000100_alarma_sunat_sin_semana.sql ]] && continue
  # Cobranzas K1: redefine funciones de R2 (que se aplican más abajo); va al final, con su prueba.
  [[ "$f" == *20280101000100_cobranzas_k1.sql ]] && continue
  [[ "$f" == *20280102000100_cobranzas_k3.sql ]] && continue
  # ERP · E1 (una sola empresa: plantas, centros, conceptos, terceros, cuentas y cajas): amplía cuentas_bancarias de Cobranzas; al final, con su prueba.
  [[ "$f" == *20280201000100_erp_e1_base.sql ]] && continue
  # ERP · E2a (libro de tesorería): depende de E1; al final, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280202000100_erp_e2a_libro.sql ]] && continue
  # ERP · E2b (módulos al libro): depende de E2a; al final, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280203000100_erp_e2b_modulos.sql ]] && continue
  # ERP · E3 (arqueo y conciliación): depende de E2b; al final, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280204000100_erp_e3_arqueo_conciliacion.sql ]] && continue
  # ERP · E4a (facturas, notas de crédito y libro de ventas): después de E3, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280205000100_erp_e4a_facturas.sql ]] && continue
  [[ "$f" == *20280206000100_erp_e4b_credito_gestion.sql ]] && continue
  # ERP · E5a (cuentas por pagar generales): después de E4b, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280207000100_erp_e5a_cxp.sql ]] && continue
  [[ "$f" == *20280208000100_erp_e5b_pagos_cxp.sql ]] && continue
  [[ "$f" == *20280209000100_erp_e6a_anticipos.sql ]] && continue
  # ERP · E6b (fondos por rendir y caja chica): después de E6a, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280220000100_erp_e6b_fondos_caja_chica.sql ]] && continue
  # Finanzas · F1 (tercero obligatorio y libro de partidas): después de E6b, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280225000100_fin_f1_partidas.sql ]] && continue
  [[ "$f" == *20280225000200_fin_f1_consultas.sql ]] && continue
  [[ "$f" == *20280226000100_fin_f2_compras.sql ]] && continue
  [[ "$f" == *20280227000100_fin_f3_ventas.sql ]] && continue
  [[ "$f" == *20280228000100_fin_f4_pagos.sql ]] && continue
  [[ "$f" == *20280221000100_analisis_fotos_opcionales.sql ]] && continue
  [[ "$f" == *20280222000100_certificado_opcional.sql ]] && continue
  [[ "$f" == *20280229000100_sacos_heredan_silo.sql ]] && continue
  # Ajuste de envasado controlado (auditoría del cárdex de harina): redefine envasar_desde_silo y asentar_estimado_turno; va al final.
  [[ "$f" == *20280301000100_ajuste_envasado_controlado.sql ]] && continue
  [[ "$f" == *20280303000100_erp_fase1_compras_deudas.sql ]] && continue
  [[ "$f" == *20280304000100_erp_fase2_ventas_cobros.sql ]] && continue
  [[ "$f" == *20280305000100_horas_efectivas_extrusora.sql ]] && continue
  [[ "$f" == *20280310000100_erp_fase3_pagos_caja_bancos.sql ]] && continue
  [[ "$f" == *20280311000100_erp_fase4_posicion_cierre.sql ]] && continue
  # INDREY IoT · E1: se aplica al final, con su prueba y la ida y vuelta de la reversión.
  [[ "$f" == *20280312000100_iot_e1_telemetria.sql ]] && continue
  [[ "$f" == *20280316000100_erp_menu_contadora_cxc_inicial.sql ]] && continue
  [[ "$f" == *20280317000100_iot_paradas.sql ]] && continue
  [[ "$f" == *20280318000100_iot_datos_confiables.sql ]] && continue
  [[ "$f" == *20280319000100_iot_mantenimiento_horometro.sql ]] && continue
  [[ "$f" == *20280320000100_erp_correcciones_punta_a_punta.sql ]] && continue
  [[ "$f" == *20280321000100_iot_paradas_solo_lectura.sql ]] && continue
  # Camión sin registro en planta · E1 (barra de etapas y alarmas): copia alarmas_fuentes de 20280319; al final.
  [[ "$f" == *20280322000100_etapas_camion.sql ]] && continue
  # Camión sin registro en planta · E2 (Portería): va después de la 20280322000100, al final.
  [[ "$f" == *20280323000100_porteria.sql ]] && continue
  # Jefe de turno J1 (personal y equipos de turno): se aplica al final, con su prueba y su reversión.
  [[ "$f" == *20280324000100_personal_equipos_turno.sql ]] && continue
  # Camión sin registro en planta · E3 (registro tardío, salida a mano, app del chofer): después de la 20280323000100.
  [[ "$f" == *20280325000100_registro_tardio.sql ]] && continue
  # Auditoría de producción · Fase 1: redefine terminar_correccion y usa los turnos y el cierre del día; va al final.
  [[ "$f" == *20280326000100_produccion_auditoria_f1.sql ]] && continue
  # Auditoría de producción · Fase 2: redefine registrar_cierre_lote_silo y usa envasar_desde_silo; va al final.
  [[ "$f" == *20280330000100_produccion_auditoria_f2.sql ]] && continue
  # Venta local · VL1 (notas de venta, caja por planta, carga y portería): va al final, después del ERP, con su prueba.
  [[ "$f" == *20280328000100_venta_local_vl1.sql ]] && continue
  # Venta local · corrección de presentación (texto libre → código): redefine funciones de VL1; va justo después de ella.
  [[ "$f" == *20280401000100_vl_presentacion_codigo_fix.sql ]] && continue
  # ERP · recepción parcial de compras (producción) y firma de conciliaciones (Gerente General): después de las correcciones del ERP.
  [[ "$f" == *20280329000100_erp_recepcion_parcial_firma_conciliacion.sql ]] && continue
  # Proformas · Fase 1 (sin piso y exportación pasan por gerencia): redefine funciones de cotizaciones; va al final.
  [[ "$f" == *20280331000100_proformas_fase1.sql ]] && continue
  # Fase 0 · cierre de las pantallas anteriores de dinero: muchas pruebas usan esas funciones; va al final, con su prueba.
  [[ "$f" == *20280402000100_fase0_cierre_pantallas_anteriores.sql ]] && continue
  # Jefe de turno J2a (equipo, asistencia y horas del turno): usa equipos_turno de J1; al final, con su prueba y su reversión.
  [[ "$f" == *20280403000100_turno_personal_j2a.sql ]] && continue
  # Jefe de turno J2b (controles del cierre, cierre tardío, aviso de envasado): va después de J2a, al final.
  [[ "$f" == *20280404000100_turno_controles_j2b.sql ]] && continue
  # Jefe de turno J2c (devolver al jefe, aprobación del supervisor por gerencia): va después de J2b, al final.
  [[ "$f" == *20280405000100_turno_aprobacion_j2c.sql ]] && continue
  # Jefe de turno J3 (borrador de mermas y reparto del peso del día): redefine controles_cierre_turno y el cierre del día; al final.
  [[ "$f" == *20280406000100_mermas_borrador_j3.sql ]] && continue
  [[ "$f" == *20280407000100_mano_obra_j4.sql ]] && continue
  # IA1 · Revisor del cierre de turno: redefine controles_cierre_turno (J3) y turnos_alarmas_fuentes (J2c); al final.
  [[ "$f" == *20280420000100_revisor_turno_ia1.sql ]] && continue
  # Auditoría de turnos · Fase A (asiento solo con horas, horas en corrección, cierre con horas): al final, después de J4.
  [[ "$f" == *20280410000100_turnos_auditoria_fase_a.sql ]] && continue
  # INDREY IoT · auditoría (48 h, límite de lotes, paradas de turnos cerrados): al final, con su prueba y su reversión.
  [[ "$f" == *20280411000100_iot_ingesta_auditoria.sql ]] && continue
  # Fase 0 · seguridad de seis lecturas y orden de las alarmas: redefine funciones de migraciones que van al final; al final.
  [[ "$f" == *20280421000100_fase0_seguridad_alarmas.sql ]] && continue
  # Conteo semanal de los silos de harina: redefine conteo_silos, registrar_conteo_silo y alarmas_fuentes; al final.
  [[ "$f" == *20280422000100_conteo_silos_harina.sql ]] && continue
  # Auditoría de turnos · Fase B (renombra abrir_turno y registrar_evento_turno, controles al aprobar): al final.
  [[ "$f" == *20280423000100_turnos_auditoria_fase_b.sql ]] && continue
  # INDREY IoT · auditoría del 21-dic (parada abierta al cerrar el turno, lecturas sin tensión): al final, después de 20280411.
  [[ "$f" == *20280424000100_iot_paradas_abiertas_medidor.sql ]] && continue
  # Plan Maestro · F0-B (seguimiento de camiones): ajusta alarmas_fuentes de la 20280422; va al final, con su prueba.
  [[ "$f" == *20280425000100_seguimiento_camiones.sql ]] && continue
  # Plan Maestro · F0-D (integridad de operaciones): ajusta alarmas_fuentes de la 20280422; va al final, con su prueba.
  [[ "$f" == *20280426000100_integridad_operaciones.sql ]] && continue
  [[ "$f" == *20280430000100_f2_apertura_consolidacion.sql ]] && continue
  [[ "$f" == *20280501000100_f3_ciclo_comercial.sql ]] && continue
  # Documentos antes de cargar: cambia los requisitos del pedido que revisan pruebas anteriores; va al final, con su prueba.
  [[ "$f" == *20280503000100_documentos_antes_de_cargar.sql ]] && continue
  # Plan Maestro · F0-E (accesos): va después de F2, al final, con su prueba.
  [[ "$f" == *20280502000100_accesos_f0e.sql ]] && continue
  [[ "$f" == *20280505000100_f4_compras_acopio.sql ]] && continue
  [[ "$f" == *20280506000100_control_exportaciones.sql ]] && continue
  [[ "$f" == *20280507000100_control_documental_pagos.sql ]] && continue
  [[ "$f" == *20280511000100_erp_fecha_la_paz.sql ]] && continue
  [[ "$f" == *20280508000100_f5_existencias_reservas.sql ]] && continue
  [[ "$f" == *20280509000100_f6_liquidacion_unica.sql ]] && continue
  [[ "$f" == *20280514000100_regularizacion_pedidos.sql ]] && continue
  # Venta local a crédito por aprobar: redefine funciones de la 20280519000100; va al final.
  [[ "$f" == *20280524000100_venta_credito_por_aprobar.sql ]] && continue
  [[ "$f" == *20280510000100_f6_salida_con_controles.sql ]] && continue
  [[ "$f" == *20280512000100_f7_prevision_prestamos.sql ]] && continue
  # Gestión documental GD-01: usa los módulos de la base nueva y la planta de F2; va al final, con su prueba.
  [[ "$f" == *_gd_base.sql || "$f" == *_gd_deposito.sql || "$f" == *_gd_expediente.sql || "$f" == *_gd_facturas_lineas.sql || "$f" == *_gd_correcciones.sql || "$f" == *_caipj_*.sql || "$f" == *_perfil_comercio_exterior.sql ]] && continue
  [[ "$f" == *_revision_turno_hise.sql ]] && continue
  # Producción · Fase 1 (medir en lugar de deducir): consumo medido, punto de rechazo, factor por turno. Al final, con su prueba.
  [[ "$f" == *20280210000100_produccion_f1_medicion.sql ]] && continue
  [[ "$f" == *20280211000100_produccion_f2_controles.sql ]] && continue
  [[ "$f" == *20280212000100_produccion_f3_trazabilidad_seguridad.sql ]] && continue
  # Plan de producción · Fase 1 (números confiables): al final, con su prueba y la ida y vuelta de su reversión.
  [[ "$f" == *20280213000100_plan_produccion_f1.sql ]] && continue
  # Plan de producción · Fase 2 (plan aprobado, congelado y cumplimiento): al final, con su prueba y la ida y vuelta.
  [[ "$f" == *20280214000100_plan_produccion_f2.sql ]] && continue
  [[ "$f" == *20280215000100_plan_produccion_f3.sql ]] && continue
  # Registro del turno en planta (encargo A): redefine funciones de la fase 1-3; va después de ellas, con su prueba.
  [[ "$f" == *20280216000100_produccion_turno_planta.sql ]] && continue
  [[ "$f" == *20280217000100_produccion_turno_aprobacion.sql ]] && continue
  # Envasado desde silo con tope, código PT, lotes y trazabilidad (obs. 44-60): va después de la fase 3, con su prueba.
  [[ "$f" == *20280218000100_produccion_envasado_lotes.sql ]] && continue
  # E2 · Facultades de los contactos: se aplica al final, junto con sus pruebas.
  [[ "$f" == *20270816000100_contactos_facultades.sql ]] && continue
  [[ "$f" == *20270817000100_contrato_datos_completos.sql ]] && continue
  # E3 · Identidad al firmar: se aplica al final, junto con sus pruebas (la prueba 232 firma sin código).
  [[ "$f" == *20270818000100_firma_identidad.sql ]] && continue
  # E6 · Requisitos del pedido: se aplica al final, junto con sus pruebas.
  [[ "$f" == *20270819000100_requisitos_pedido.sql ]] && continue
  [[ "$f" == *20270820000100_acepto_tras_consulta.sql ]] && continue
  [[ "$f" == *20270821000100_respuesta_por_boton.sql ]] && continue
  [[ "$f" == *20270822000100_aprobacion_otro_dia_constancia.sql ]] && continue
  [[ "$f" == *20270823000100_enlace_vence_despacho.sql ]] && continue
  [[ "$f" == *20270824000100_contrato_compara_cotizacion.sql ]] && continue
  # Estiba · control y pagos (PR 1): se aplica al final, junto con sus pruebas.
  [[ "$f" == *20270901000100_estiba_control.sql ]] && continue
  # Estiba · PR 2 (anticipo y pago en dos pasos): se aplica al final, después del PR 1, junto con sus pruebas.
  [[ "$f" == *20270902000100_estiba_pagos_firma.sql ]] && continue
  [[ "$f" == *20270825000100_pin_firmante_seis.sql ]] && continue
  [[ "$f" == *20270826000100_saldo_vence.sql ]] && continue
  [[ "$f" == *20270827000100_documentos_modo.sql ]] && continue
  [[ "$f" == *20270828000100_anticipo_plazo.sql ]] && continue
  [[ "$f" == *20270829000100_cuotas_segun_condiciones.sql ]] && continue
  [[ "$f" == *20270830000100_carta_credito.sql ]] && continue
  [[ "$f" == *20270831000100_seguimiento_responsable.sql ]] && continue
  # C0 · Crudos de la SUNAT: se aplica al final, junto con sus pruebas (cambia alarmas_fuentes de M3c).
  [[ "$f" == *20270826000300_mercado_crudos.sql ]] && continue
  # E1 · Plantilla vigente para firmar solo: se aplica al final, junto con sus pruebas.
  [[ "$f" == *20270807000100_contrato_plantilla_vigente.sql ]] && continue
  [[ "$f" == *20270731000100_cierre_turno_uid.sql ]] && continue
  [[ "$f" == *20270202000100_rutas_encadenadas.sql ]] && continue
  [[ "$f" == *20270203000100_adopcion_piloto.sql ]] && continue
  # El catálogo de productos se aplica al final, junto con sus pruebas.
  [[ "$f" == *20261216000100_productos.sql ]] && continue
  [[ "$f" == *20261217000100_lotes_balanza.sql ]] && continue
  [[ "$f" == *20261218000100_inspeccion_precinto.sql ]] && continue
  [[ "$f" == *20261219000100_requisitos_documentos.sql ]] && continue
  [[ "$f" == *20261220000100_prueba_entrega.sql ]] && continue
  [[ "$f" == *20261222000100_seguimiento_pedido.sql ]] && continue
  [[ "$f" == *20261223000100_seguimiento_documentos.sql ]] && continue
  [[ "$f" == *20261224000100_conteo_transbordo.sql ]] && continue
  [[ "$f" == *20261225000100_llegada_destino.sql ]] && continue
  [[ "$f" == *20261229000100_rutas_referencia.sql ]] && continue
  [[ "$f" == *20270101000100_alerta_desvio.sql ]] && continue
  [[ "$f" == *20270101000200_aduana_frontera.sql ]] && continue
  [[ "$f" == *20270102000100_varios_perfiles.sql ]] && continue
  [[ "$f" == *20270101000300_eta_ventana.sql ]] && continue
  [[ "$f" == *20270102000200_costo_flete.sql ]] && continue
  [[ "$f" == *20270103000100_costo_viaje.sql ]] && continue
  [[ "$f" == *20261230000100_rutas_renovacion.sql ]] && continue
  [[ "$f" == *20261231000100_avance_ruta.sql ]] && continue
  [[ "$f" == *20261231000200_rutas_en_curso.sql ]] && continue
  [[ "$f" == *20261231000300_estelas_en_vivo.sql ]] && continue
  [[ "$f" == *20270104000100_politica_v2.sql ]] && continue
  [[ "$f" == *20270105000100_salud_telefono.sql ]] && continue
  [[ "$f" == *20270106000100_avisar_demora.sql ]] && continue
  [[ "$f" == *20270109000100_como_llegar.sql ]] && continue
  [[ "$f" == *20270110000100_avisos_despacho.sql ]] && continue
  [[ "$f" == *20270212000100_conexion_chofer.sql ]] && continue
  [[ "$f" == *20270111000100_pedir_hasta.sql ]] && continue
  [[ "$f" == *20270112000100_tipos_tarifa.sql ]] && continue
  [[ "$f" == *20270113000100_respuesta_tarifa.sql ]] && continue
  [[ "$f" == *20270114000100_seguridad_datos.sql ]] && continue
  [[ "$f" == *20270115000100_tareas_con_clave.sql ]] && continue
  [[ "$f" == *20270116000100_crear_mision_completa.sql ]] && continue
  [[ "$f" == *20270117000100_enlace_app_chofer.sql ]] && continue
  [[ "$f" == *20270118000100_fotos_inspeccion_opcionales.sql ]] && continue
  [[ "$f" == *20270120000100_almacen_patio.sql ]] && continue
  [[ "$f" == *20270121000100_lotes_producidos.sql ]] && continue
  [[ "$f" == *20270122000100_calidad_lotes.sql ]] && continue
  [[ "$f" == *20270416000100_mercado_lugar.sql ]] && continue
  [[ "$f" == *20270416000200_lugar_frontera.sql ]] && continue
  [[ "$f" == *20270417000100_turnos_t0.sql ]] && continue
  [[ "$f" == *20270630000100_turnos_aprobacion_motivo.sql ]] && continue
  [[ "$f" == *20270720000100_turnos_plazo_24h.sql ]] && continue
  [[ "$f" == *20270721000100_mermas_m1_grupos.sql ]] && continue
  [[ "$f" == *20270722000100_mermas_m2_silos.sql ]] && continue
  [[ "$f" == *20270723000100_cobranzas_c1a.sql ]] && continue
  [[ "$f" == *20270724000100_turnos_atrasado_recibe.sql ]] && continue
  [[ "$f" == *20270725000100_cobranzas_r1.sql ]] && continue
  [[ "$f" == *20270726000100_cobranzas_r2.sql ]] && continue
  [[ "$f" == *20270727000100_seguridad_funciones.sql ]] && continue
  [[ "$f" == *20270801000100_llegada_estimada.sql ]] && continue
  [[ "$f" == *20270730000100_recepcion_decision_entrada.sql ]] && continue
  [[ "$f" == *20270728000100_seguridad_wa_avisos.sql ]] && continue
  [[ "$f" == *20270729000100_piso_bolivianos.sql ]] && continue
  [[ "$f" == *20270803000100_cobranzas_r4.sql ]] && continue
  [[ "$f" == *20270420000100_whatsapp_w11.sql ]] && continue
  [[ "$f" == *20270421000100_balance_t1a.sql ]] && continue
  [[ "$f" == *20270422000100_whatsapp_w2a.sql ]] && continue
  [[ "$f" == *20270424000100_whatsapp_w2b.sql ]] && continue
  [[ "$f" == *20270425000100_whatsapp_w2c.sql ]] && continue
  [[ "$f" == *20270427000100_whatsapp_w2d.sql ]] && continue
  [[ "$f" == *20270423000100_balance_t1b.sql ]] && continue
  [[ "$f" == *20270426000100_turnos_t2a.sql ]] && continue
  [[ "$f" == *20270428000100_alergenos_t2b.sql ]] && continue
  [[ "$f" == *20270429000100_paradas_oee_t2c.sql ]] && continue
  [[ "$f" == *20270430000100_prospectos_w3a.sql ]] && continue
  [[ "$f" == *20270503000100_whatsapp_w3b.sql ]] && continue
  [[ "$f" == *20270505000100_tareas_w3c.sql ]] && continue
  [[ "$f" == *20270501000100_conteo_silos_t3a.sql ]] && continue
  [[ "$f" == *20270502000100_mantenimiento_t3b.sql ]] && continue
  [[ "$f" == *20270504000100_arreglos_t3c.sql ]] && continue
  [[ "$f" == *20270506000100_sin_alergenos.sql ]] && continue
  [[ "$f" == *20270507000100_codigo_lote_unico.sql ]] && continue
  [[ "$f" == *20270508000100_proforma_pdf_w4a.sql ]] && continue
  [[ "$f" == *20270509000100_proforma_whatsapp_w4b.sql ]] && continue
  [[ "$f" == *20270515000100_castigos_santa_cruz.sql ]] && continue
  [[ "$f" == *20270705000100_compradores_f1a.sql ]] && continue
  [[ "$f" == *20270711000100_mercado_productos.sql ]] && continue
  [[ "$f" == *20270714000100_compradores_periodo.sql ]] && continue
  [[ "$f" == *20270715000100_compradores_vendemos.sql ]] && continue
  # C0 parte B · el análisis de la IA cubre todos los productos (depende de 20270711, se prueba en su bloque)
  [[ "$f" == *20270827000300_mercado_analisis_productos.sql ]] && continue
  [[ "$f" == *20270516000100_contrato_w5a.sql ]] && continue
  [[ "$f" == *20270517000100_contrato_numero.sql ]] && continue
  [[ "$f" == *20270519000100_contrato_w5b.sql ]] && continue
  [[ "$f" == *20270520000100_centro_alarmas.sql ]] && continue
  [[ "$f" == *20270521000100_centro_alarmas_e2.sql ]] && continue
  [[ "$f" == *20270527000100_centro_alarmas_e3.sql ]] && continue
  [[ "$f" == *20270528000100_whatsapp_p1.sql ]] && continue
  [[ "$f" == *20270529000100_control_ajustes_lote.sql ]] && continue
  [[ "$f" == *20270530000100_whatsapp_a1.sql ]] && continue
  [[ "$f" == *20270531000100_nave_al_liberar.sql ]] && continue
  [[ "$f" == *20270601000100_whatsapp_a1b.sql ]] && continue
  [[ "$f" == *20270602000100_whatsapp_a1c.sql ]] && continue
  [[ "$f" == *20270603000100_aditivo_sin_certificado.sql ]] && continue
  [[ "$f" == *20270604000100_whatsapp_a2.sql ]] && continue
  [[ "$f" == *20270606000100_whatsapp_a3.sql ]] && continue
  [[ "$f" == *20270607000100_envio_persona_correcta.sql ]] && continue
  [[ "$f" == *20270607000200_telefonos_contactos.sql ]] && continue
  [[ "$f" == *20270608000100_seguimiento_automatico.sql ]] && continue
  [[ "$f" == *20270609000100_aviso_lugar.sql ]] && continue
  [[ "$f" == *20270610000100_programa_e1.sql ]] && continue
  [[ "$f" == *20270611000100_pedidos_e1.sql ]] && continue
  [[ "$f" == *20270612000100_programa_e2.sql ]] && continue
  [[ "$f" == *20270614000100_programa_e3.sql ]] && continue
  [[ "$f" == *20270613000100_whatsapp_transportista.sql ]] && continue
  [[ "$f" == *20270615000100_pedidos_e2.sql ]] && continue
  [[ "$f" == *20270616000100_misiones_m1.sql ]] && continue
  [[ "$f" == *20270618000100_misiones_m2.sql ]] && continue
  [[ "$f" == *20270619000100_misiones_m3a.sql ]] && continue
  [[ "$f" == *20270702000100_misiones_m3b.sql ]] && continue
  [[ "$f" == *20270710000100_misiones_m3c.sql ]] && continue
  [[ "$f" == *20270620000100_whatsapp_avisos_confiables.sql ]] && continue
  [[ "$f" == *20270623000100_pedidos_desde_cotizacion.sql ]] && continue
  [[ "$f" == *20270624000100_whatsapp_bandeja_v3.sql ]] && continue
  [[ "$f" == *20270701000100_whatsapp_limpieza.sql ]] && continue
  [[ "$f" == *20270628000100_reportes_r1.sql ]] && continue
  [[ "$f" == *20270706000100_reportes_r2a.sql ]] && continue
  [[ "$f" == *20270707000100_reportes_r2b.sql ]] && continue
  [[ "$f" == *20270712000100_reportes_r3a.sql ]] && continue
  [[ "$f" == *20270713000100_reportes_r3b.sql ]] && continue
  [[ "$f" == *20270625000100_pedidos_calendario.sql ]] && continue
  [[ "$f" == *20270518000100_recepcion_bruto_70000.sql ]] && continue
  [[ "$f" == *20270704000100_recepcion_bruto_75000.sql ]] && continue
  [[ "$f" == *20270123000100_carga_lotes_producidos.sql ]] && continue
  [[ "$f" == *20270124000100_precintos_muestra.sql ]] && continue
  [[ "$f" == *20270125000100_peso_sacos.sql ]] && continue
  [[ "$f" == *20270126000100_lista_empaque_cliente.sql ]] && continue
  [[ "$f" == *20270127000100_almacen_indicadores.sql ]] && continue
  [[ "$f" == *20270128000100_estiba.sql ]] && continue
  [[ "$f" == *20270129000100_estiba_relevo.sql ]] && continue
  [[ "$f" == *20270130000100_prioridad_pedido.sql ]] && continue
  [[ "$f" == *20270205000100_estiba_trabajos.sql ]] && continue
  [[ "$f" == *20270206000100_estiba_cierre.sql ]] && continue
  [[ "$f" == *20270207000100_tipo_cambio_diario.sql ]] && continue
  [[ "$f" == *20270321000100_tipo_cambio_bcb.sql ]] && continue
  [[ "$f" == *20270325000100_precios_propuestas.sql ]] && continue
  [[ "$f" == *20270405000100_mercado_sunat.sql ]] && continue
  [[ "$f" == *20270406000100_balance_por_tipo.sql ]] && continue
  [[ "$f" == *20270407000100_recepcion_correcciones.sql ]] && continue
  [[ "$f" == *20270408000100_recepcion_dos_pesadas.sql ]] && continue
  [[ "$f" == *20270410000100_mercado_analisis.sql ]] && continue
  [[ "$f" == *20270415000100_precios_lugar.sql ]] && continue
  [[ "$f" == *20270208000100_estiba_pago.sql ]] && continue
  [[ "$f" == *20270209000100_estiba_anticipos.sql ]] && continue
  [[ "$f" == *20270210000100_comercial_pedido.sql ]] && continue
  [[ "$f" == *20270211000100_cotizaciones.sql ]] && continue
  [[ "$f" == *20270213000100_precios_vigencia.sql ]] && continue
  [[ "$f" == *20270214000100_fichas_especificacion.sql ]] && continue
  [[ "$f" == *20270215000100_calidad_soya_ficha.sql ]] && continue
  [[ "$f" == *20270217000100_whatsapp_conexion.sql ]] && continue
  [[ "$f" == *20270218000100_coa_lote.sql ]] && continue
  [[ "$f" == *20270219000100_coa_cliente.sql ]] && continue
  [[ "$f" == *20270220000100_composicion_tamano.sql ]] && continue
  [[ "$f" == *20270226000100_cotizaciones_controles.sql ]] && continue
  [[ "$f" == *20270227000100_producto_nombre_documentos.sql ]] && continue
  [[ "$f" == *20270131000100_producto_base.sql ]] && continue
  [[ "$f" == *20270201000100_plan_produccion.sql ]] && continue
  [[ "$f" == *20270301000100_planta_catalogos.sql ]] && continue
  [[ "$f" == *20270302000100_recepcion_soya.sql ]] && continue
  [[ "$f" == *20270310000100_plantilla_contrato_v2.sql ]] && continue
  [[ "$f" == *20270320000100_cotizacion_lineas.sql ]] && continue
  [[ "$f" == *20270303000100_recepcion_aditivos.sql ]] && continue
  [[ "$f" == *20270311000100_proveedores_planta.sql ]] && continue
  [[ "$f" == *20270312000100_turnos_planta.sql ]] && continue
  [[ "$f" == *20270313000100_eventos_turno.sql ]] && continue
  [[ "$f" == *20270314000100_envasado_turno.sql ]] && continue
  [[ "$f" == *20270326000100_balance_planta.sql ]] && continue
  [[ "$f" == *20270327000100_parte_diario.sql ]] && continue
  [[ "$f" == *20270328000100_tipos_recepcion.sql ]] && continue
  [[ "$f" == *20270524000100_metas_recepcion.sql ]] && continue
  [[ "$f" == *20270525000100_aflatoxina_opcional.sql ]] && continue
  [[ "$f" == *20270526000100_parada_inicio_libre.sql ]] && continue
  # Fase 0 · C · Base nueva: se aplica al final (reprograma las tareas de todas las migraciones anteriores).
  [[ "$f" == *20271002000100_base_nueva.sql ]] && continue
  # Fase 0 B · Datos de la empresa: se aplica al final (lee el exportador y cambia funciones de migraciones posteriores).
  [[ "$f" == *20271001000100_empresa.sql ]] && continue
  # Control de despacho E1 se aplica al final, junto con sus pruebas (sus disparadores cambian el alta de camiones).
  [[ "$f" == *20270703000100_control_despacho_e1.sql ]] && continue
  echo "→ $f"
  "${PSQL[@]}" -d "$DB" -f "$f"
done
echo "→ seed.sql"
"${PSQL[@]}" -d "$DB" -f seed.sql
echo "→ pruebas"
"${PSQL[@]}" -d "$DB" -f tests/10_flujo_viaje.sql
"${PSQL[@]}" -d "$DB" -f tests/20_transbordo.sql
"${PSQL[@]}" -d "$DB" -f tests/30_operador_transbordo.sql
"${PSQL[@]}" -d "$DB" -f tests/40_documentos_mision.sql
"${PSQL[@]}" -d "$DB" -f tests/50_reporte_entregas.sql
"${PSQL[@]}" -d "$DB" -f tests/60_destino_chile.sql
echo "→ ida y vuelta de la reversión de Chile (se detiene si hay datos CL)"
"${PSQL[@]}" -d "$DB" -c "delete from public.documentos where mision_id in (select m.id from public.misiones m join public.ubicaciones u on u.id = m.destino_id where u.pais = 'CL')" -c "delete from public.misiones where destino_id in (select id from public.ubicaciones where pais = 'CL')" -c "delete from public.ubicaciones where pais = 'CL'" -c "delete from public.clientes where pais = 'CL'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20261208000100_destino_chile.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261208000100_destino_chile.sql
"${PSQL[@]}" -d "$DB" -f tests/70_roles_comercial.sql
echo "→ ida y vuelta de la reversión de roles"
"${PSQL[@]}" -d "$DB" -f revertir/20261209000100_roles_comercial.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261209000100_roles_comercial.sql
"${PSQL[@]}" -d "$DB" -f tests/80_pedidos.sql
echo "→ ida y vuelta de la reversión de pedido y programa (con datos)"
"${PSQL[@]}" -d "$DB" -f revertir/20261211000100_pedido_programa.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261211000100_pedido_programa.sql
echo "→ ida y vuelta de la reversión de pedidos"
"${PSQL[@]}" -d "$DB" -f revertir/20261213000100_fecha_carga.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261212000100_requerimiento_unidades.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261211000100_pedido_programa.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261210000100_pedidos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261210000100_pedidos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261211000100_pedido_programa.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261212000100_requerimiento_unidades.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261213000100_fecha_carga.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261215000100_envio_completo.sql
"${PSQL[@]}" -d "$DB" -f tests/90_requerimiento_unidades.sql
echo "→ ida y vuelta de la reversión de la fecha de carga (con datos)"
"${PSQL[@]}" -d "$DB" -f revertir/20261213000100_fecha_carga.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261213000100_fecha_carga.sql
echo "→ ida y vuelta de la reversión del requerimiento de unidades (con datos)"
"${PSQL[@]}" -d "$DB" -f revertir/20261215000100_envio_completo.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261212000100_requerimiento_unidades.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261212000100_requerimiento_unidades.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261215000100_envio_completo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261214000100_cumplimiento.sql
"${PSQL[@]}" -d "$DB" -f tests/95_cumplimiento.sql
echo "→ ida y vuelta de la reversión del cumplimiento"
"${PSQL[@]}" -d "$DB" -f revertir/20261214000100_cumplimiento.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261214000100_cumplimiento.sql
"${PSQL[@]}" -d "$DB" -f tests/96_envio_completo.sql
echo "→ ida y vuelta de la reversión del envío completo"
"${PSQL[@]}" -d "$DB" -f revertir/20261215000100_envio_completo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261215000100_envio_completo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261216000100_productos.sql
"${PSQL[@]}" -d "$DB" -f tests/97_productos.sql
echo "→ ida y vuelta de la reversión del catálogo de productos (con datos)"
"${PSQL[@]}" -d "$DB" -f revertir/20261216000100_productos.sql
"${PSQL[@]}" -d "$DB" -c "select 1 from public.misiones where tipo_carga = 'Torta de soya 97'" | grep -q 1
"${PSQL[@]}" -d "$DB" -f migrations/20261216000100_productos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261217000100_lotes_balanza.sql
"${PSQL[@]}" -d "$DB" -f tests/98_lotes_balanza.sql
echo "→ ida y vuelta de la reversión de lotes y balanza (con datos)"
"${PSQL[@]}" -d "$DB" -f revertir/20261217000100_lotes_balanza.sql
"${PSQL[@]}" -d "$DB" -c "select 1 from public.asignaciones where toneladas_cargadas = 29.4" | grep -q 1
"${PSQL[@]}" -d "$DB" -f migrations/20261217000100_lotes_balanza.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261218000100_inspeccion_precinto.sql
"${PSQL[@]}" -d "$DB" -f tests/99_inspeccion_precinto.sql
echo "→ ida y vuelta de la reversión de inspección y precinto (con datos)"
"${PSQL[@]}" -d "$DB" -c "update public.usuarios set area = null where area = 'almacen'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20261218000100_inspeccion_precinto.sql
"${PSQL[@]}" -d "$DB" -c "select 1 from public.asignaciones where precinto = 'P-77'" | grep -q 1
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('guardar_lote','quitar_lote','registrar_balanza') and prosrc like '%puede_editar()%'" | grep -qx 3
"${PSQL[@]}" -d "$DB" -f migrations/20261218000100_inspeccion_precinto.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261219000100_requisitos_documentos.sql
"${PSQL[@]}" -d "$DB" -f tests/100_requisitos_documentos.sql
echo "→ ida y vuelta de la reversión de requisitos de documentos (se detiene si hay documentos nuevos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20261219000100_requisitos_documentos.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "update public.documentos set etiqueta = 'lista_empaque' where etiqueta not in ('lista_empaque')" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20261219000100_requisitos_documentos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261219000100_requisitos_documentos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261220000100_prueba_entrega.sql
"${PSQL[@]}" -d "$DB" -f tests/101_prueba_entrega.sql
echo "→ ida y vuelta de la reversión de la prueba de entrega (se detiene si hay pruebas)"
if "${PSQL[@]}" -d "$DB" -f revertir/20261220000100_prueba_entrega.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.pruebas_entrega" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20261220000100_prueba_entrega.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'reporte_cumplimiento' and prosrc like '%recibido%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20261220000100_prueba_entrega.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261221000100_metas_reportes.sql
"${PSQL[@]}" -d "$DB" -f tests/102_metas_reportes.sql
echo "→ ida y vuelta de la reversión de metas de reportes"
"${PSQL[@]}" -d "$DB" -f revertir/20261221000100_metas_reportes.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave like 'meta\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave = 'otif_meta_pct'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20261221000100_metas_reportes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261222000100_seguimiento_pedido.sql
"${PSQL[@]}" -d "$DB" -f tests/103_seguimiento_pedido.sql
echo "→ ida y vuelta de la reversión del seguimiento del pedido"
"${PSQL[@]}" -d "$DB" -f revertir/20261222000100_seguimiento_pedido.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261222000100_seguimiento_pedido.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261223000100_seguimiento_documentos.sql
"${PSQL[@]}" -d "$DB" -f tests/104_seguimiento_documentos.sql
echo "→ ida y vuelta de la reversión de documentos del cliente"
"${PSQL[@]}" -d "$DB" -f revertir/20261223000100_seguimiento_documentos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.documentos where nombre_original = 'Factura 104.pdf'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20261223000100_seguimiento_documentos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261224000100_conteo_transbordo.sql
"${PSQL[@]}" -d "$DB" -f tests/105_conteo_transbordo.sql
echo "→ ida y vuelta de la reversión del conteo en el transbordo (se detiene si hay conteos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20261224000100_conteo_transbordo.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.recepciones_transbordo; delete from public.conteos_transbordo; delete from public.cargas_lote where asignacion_id in (select id from public.asignaciones where coalesce(tramo, 1) > 1)" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20261224000100_conteo_transbordo.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'carga_esperada' and prosrc like '%conteos_transbordo%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20261224000100_conteo_transbordo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261225000100_llegada_destino.sql
"${PSQL[@]}" -d "$DB" -f tests/107_llegada_destino.sql
echo "→ ida y vuelta de la reversión de la llegada a destino (la llegada se recalcula de las ubicaciones)"
"${PSQL[@]}" -d "$DB" -f revertir/20261225000100_llegada_destino.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261225000100_llegada_destino.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.asignaciones a join public.vehiculos v on v.id = a.vehiculo_id where v.placa in ('1060ABC', '1062ABC') and a.llegada_destino is not null and a.llegada_destino > now() - interval '2 hours'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -f migrations/20261229000100_rutas_referencia.sql
"${PSQL[@]}" -d "$DB" -f tests/106_rutas_referencia.sql
echo "→ ida y vuelta de la reversión de rutas de referencia"
"${PSQL[@]}" -d "$DB" -f revertir/20261229000100_rutas_referencia.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'rutas'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20261229000100_rutas_referencia.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261230000100_rutas_renovacion.sql
"${PSQL[@]}" -d "$DB" -f tests/108_rutas_renovacion.sql
echo "→ ida y vuelta de la reversión de la renovación de rutas"
"${PSQL[@]}" -d "$DB" -f revertir/20261230000100_rutas_renovacion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'rutas' and column_name in ('trazado_en', 'trazado_vencido')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f tests/106_rutas_referencia.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261230000100_rutas_renovacion.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261231000100_avance_ruta.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261231000200_rutas_en_curso.sql
"${PSQL[@]}" -d "$DB" -f tests/109_avance_ruta.sql
echo "→ ida y vuelta de la reversión del avance sobre la ruta y del tablero"
"${PSQL[@]}" -d "$DB" -f revertir/20261231000200_rutas_en_curso.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261231000100_avance_ruta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('ruta_mision', 'rutas_en_curso')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20261231000100_avance_ruta.sql
"${PSQL[@]}" -d "$DB" -f migrations/20261231000200_rutas_en_curso.sql
echo "→ estela del tablero (M3) e ida y vuelta de su reversión"
"${PSQL[@]}" -d "$DB" -f migrations/20261231000300_estelas_en_vivo.sql
"${PSQL[@]}" -d "$DB" -f tests/111_estelas_en_vivo.sql
"${PSQL[@]}" -d "$DB" -f revertir/20261231000300_estelas_en_vivo.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'estelas_en_vivo'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20261231000300_estelas_en_vivo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270101000100_alerta_desvio.sql
"${PSQL[@]}" -d "$DB" -f tests/110_alerta_desvio.sql
echo "→ ida y vuelta de la reversión de la alerta de desvío (las alertas registradas se conservan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270101000100_alerta_desvio.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'asignaciones' and column_name = 'desvio_desde'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) > 0 from public.eventos where detalle ->> 'motivo' = 'desvio_ruta'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270101000100_alerta_desvio.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270101000200_aduana_frontera.sql
"${PSQL[@]}" -d "$DB" -f tests/112_aduana_frontera.sql
echo "→ ida y vuelta de la reversión de aduana y frontera"
"${PSQL[@]}" -d "$DB" -f revertir/20270101000200_aduana_frontera.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'pasos_frontera'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270101000200_aduana_frontera.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270102000100_varios_perfiles.sql
"${PSQL[@]}" -d "$DB" -f tests/113_varios_perfiles.sql
echo "→ ida y vuelta de la reversión de varios perfiles (queda el perfil principal)"
"${PSQL[@]}" -d "$DB" -f revertir/20270102000100_varios_perfiles.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'usuarios' and column_name = 'perfiles'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select public.perfil_de(rol, area) from public.usuarios u join auth.users a on a.id = u.id where a.email = 'comalm12@reynales.test'" | grep -qx comercial
"${PSQL[@]}" -d "$DB" -f migrations/20270102000100_varios_perfiles.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270101000300_eta_ventana.sql
"${PSQL[@]}" -d "$DB" -f tests/114_eta_ventana.sql
echo "→ ida y vuelta de la reversión de llegada estimada y OTIF por hora"
"${PSQL[@]}" -d "$DB" -f revertir/20270101000300_eta_ventana.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'clientes' and column_name = 'ventana_desde'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('parametros_eta', 'seguimiento_eta_publico')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.reporte_cumplimiento(date, date, uuid, text)'::regprocedure))" | grep -qx 1d27121a443c2b6e9273c287426cf64b
"${PSQL[@]}" -d "$DB" -f migrations/20270101000300_eta_ventana.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270102000200_costo_flete.sql
"${PSQL[@]}" -d "$DB" -f tests/115_costo_flete.sql
echo "→ ida y vuelta de la reversión del costo del flete"
"${PSQL[@]}" -d "$DB" -f revertir/20270102000200_costo_flete.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.tables where table_name = 'costos_ajuste'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('reporte_costos', 'fijar_ajuste_costo', 'tipo_cambio_usd')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) > 0 from public.solicitudes_camiones where tarifa is not null" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270102000200_costo_flete.sql
MD5_COSTOS=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.reporte_costos(date, date)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270103000100_costo_viaje.sql
"${PSQL[@]}" -d "$DB" -f tests/116_costo_viaje.sql
echo "→ ida y vuelta de la reversión del costo de cada viaje"
"${PSQL[@]}" -d "$DB" -f revertir/20270103000100_costo_viaje.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.tables where table_name = 'costos_viaje'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('viajes_costos', 'fijar_costo_viaje', 'costos_camiones')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.reporte_costos(date, date)'::regprocedure))" | grep -qx "$MD5_COSTOS"
"${PSQL[@]}" -d "$DB" -f migrations/20270103000100_costo_viaje.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270104000100_politica_v2.sql
"${PSQL[@]}" -d "$DB" -f tests/117_politica_v2.sql
echo "→ la reversión de la política v2 se niega si la v2 ya está publicada"
! "${PSQL[@]}" -d "$DB" -f revertir/20270104000100_politica_v2.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.politicas_rastreo where version = '2026-12-v2'" | grep -qx 1
echo "→ ida y vuelta de la reversión de la política v2 (sin publicar)"
"${PSQL[@]}" -d "$DB" -c "alter table public.politicas_rastreo disable trigger politicas_proteger" -c "delete from public.consentimientos where version_politica = '2026-12-v2'" -c "update public.politicas_rastreo set vigente = false where version = '2026-12-v2'" -c "update public.politicas_rastreo set vigente = true where version = '2026-11-v1'" -c "update public.politicas_rastreo set publicada_en = null where version = '2026-12-v2'" -c "alter table public.politicas_rastreo enable trigger politicas_proteger" >/dev/null
MD5_VIAJE=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_viaje(uuid)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f revertir/20270104000100_politica_v2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'politicas_rastreo' and column_name = 'resumen'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.politicas_rastreo where version = '2026-12-v2'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('publicar_politica', 'guardar_politica_borrador', 'fotos_entrega_vencidas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select (public.resumen_viaje(id) -> 'politica' ->> 'version') from public.asignaciones limit 1" | grep -qx 2026-11-v1
"${PSQL[@]}" -d "$DB" -f migrations/20270104000100_politica_v2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_viaje(uuid)'::regprocedure))" | grep -qx "$MD5_VIAJE"
"${PSQL[@]}" -d "$DB" -f migrations/20270105000100_salud_telefono.sql
"${PSQL[@]}" -d "$DB" -f tests/118_salud_telefono.sql
echo "→ ida y vuelta de la reversión del estado del teléfono"
"${PSQL[@]}" -d "$DB" -f revertir/20270105000100_salud_telefono.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'asignaciones' and column_name like 'tel\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'registrar_posiciones_v2'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270105000100_salud_telefono.sql
MD5_DESVIO=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.trg_alerta_desvio()'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270106000100_avisar_demora.sql
"${PSQL[@]}" -d "$DB" -f tests/119_avisar_demora.sql
echo "→ ida y vuelta de la reversión de «Avisar demora»"
"${PSQL[@]}" -d "$DB" -f revertir/20270106000100_avisar_demora.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'asignaciones' and column_name like 'demora\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('avisar_demora', 'foto_demora_subida', 'fotos_demora_vencidas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.trg_alerta_desvio()'::regprocedure))" | grep -qx "$MD5_DESVIO"
"${PSQL[@]}" -d "$DB" -f migrations/20270106000100_avisar_demora.sql
"${PSQL[@]}" -d "$DB" -f tests/120_vehiculo_datos.sql
echo "→ ida y vuelta de la reversión de los datos del camión"
"${PSQL[@]}" -d "$DB" -f revertir/20270107000100_vehiculo_datos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'vehiculos' and column_name in ('tipo', 'color', 'modelo')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270107000100_vehiculo_datos.sql
MD5_VIAJE2=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_viaje(uuid)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270109000100_como_llegar.sql
"${PSQL[@]}" -d "$DB" -f tests/122_como_llegar.sql
echo "→ ida y vuelta de la reversión de «Cómo llegar»"
"${PSQL[@]}" -d "$DB" -f revertir/20270109000100_como_llegar.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_viaje(uuid)'::regprocedure))" | grep -qx "$MD5_VIAJE2"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'tramos' and column_name = 'ubicacion_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270109000100_como_llegar.sql
MD5_V2=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.registrar_posiciones_v2(uuid, jsonb, jsonb)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270110000100_avisos_despacho.sql
"${PSQL[@]}" -d "$DB" -f tests/123_avisos_despacho.sql
echo "→ ida y vuelta de la reversión de los avisos de despacho"
"${PSQL[@]}" -d "$DB" -f revertir/20270110000100_avisos_despacho.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.registrar_posiciones_v2(uuid, jsonb, jsonb)'::regprocedure))" | grep -qx "$MD5_V2"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'avisos_chofer'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270110000100_avisos_despacho.sql
MD5_RP=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_programa(date, date, uuid)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270111000100_pedir_hasta.sql
"${PSQL[@]}" -d "$DB" -f tests/124_pedir_hasta.sql
echo "→ la reversión de «va hasta» se detiene con pedidos del tramo 2"
if "${PSQL[@]}" -d "$DB" -f revertir/20270111000100_pedir_hasta.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.asignaciones where solicitud_id in (select id from public.solicitudes_camiones where tramo = 2)" -c "delete from public.solicitudes_camiones where tramo = 2"
echo "→ ida y vuelta de la reversión de «va hasta»"
"${PSQL[@]}" -d "$DB" -f revertir/20270111000100_pedir_hasta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.resumen_programa(date, date, uuid)'::regprocedure))" | grep -qx "$MD5_RP"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'solicitudes_camiones' and column_name in ('tramo', 'hasta_id')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270111000100_pedir_hasta.sql
MD5_CC=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.costos_camiones(numeric)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270112000100_tipos_tarifa.sql
"${PSQL[@]}" -d "$DB" -f tests/125_tipos_tarifa.sql
echo "→ la reversión de las formas de cobro se detiene con cobros por bolsa o quintal"
if "${PSQL[@]}" -d "$DB" -f revertir/20270112000100_tipos_tarifa.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.costos_viaje where tarifa_tipo not in ('viaje', 'tonelada')" -c "update public.solicitudes_camiones set tarifa_tipo = 'viaje' where tarifa_tipo not in ('viaje', 'tonelada')"
echo "→ ida y vuelta de la reversión de las formas de cobro"
"${PSQL[@]}" -d "$DB" -f revertir/20270112000100_tipos_tarifa.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.costos_camiones(numeric)'::regprocedure))" | grep -qx "$MD5_CC"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('tipos_tarifa', 'tarifas_ruta')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270112000100_tipos_tarifa.sql
MD5_RS=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.responder_solicitud(uuid, integer, numeric, text)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270113000100_respuesta_tarifa.sql
"${PSQL[@]}" -d "$DB" -f tests/126_respuesta_tarifa.sql
echo "→ ida y vuelta de la reversión de la respuesta con forma de cobro"
"${PSQL[@]}" -d "$DB" -f revertir/20270113000100_respuesta_tarifa.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.responder_solicitud(uuid, integer, numeric, text)'::regprocedure))" | grep -qx "$MD5_RS"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'solicitudes_camiones' and column_name = 'nota_respuesta'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270113000100_respuesta_tarifa.sql
MD5_SDP=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.seguimiento_documentos_publico(text, text)'::regprocedure))")
MD5_POL=$("${PSQL[@]}" -d "$DB" -tA -c "select md5(string_agg(policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' order by schemaname, tablename, policyname)) from pg_policies")
"${PSQL[@]}" -d "$DB" -f migrations/20270114000100_seguridad_datos.sql
"${PSQL[@]}" -d "$DB" -f tests/127_seguridad_datos.sql
echo "→ ida y vuelta de la reversión de seguridad de datos"
"${PSQL[@]}" -d "$DB" -f revertir/20270114000100_seguridad_datos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select md5(pg_get_functiondef('public.seguimiento_documentos_publico(text, text)'::regprocedure))" | grep -qx "$MD5_SDP"
"${PSQL[@]}" -d "$DB" -tA -c "select md5(string_agg(policyname || coalesce(qual, '') || coalesce(with_check, ''), '|' order by schemaname, tablename, policyname)) from pg_policies" | grep -qx "$MD5_POL"
"${PSQL[@]}" -d "$DB" -f migrations/20270114000100_seguridad_datos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270115000100_tareas_con_clave.sql
"${PSQL[@]}" -d "$DB" -f tests/128_tareas_con_clave.sql
echo "→ ida y vuelta de la reversión de tareas con clave"
"${PSQL[@]}" -d "$DB" -f revertir/20270115000100_tareas_con_clave.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'clave_tarea_valida'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270115000100_tareas_con_clave.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270116000100_crear_mision_completa.sql
"${PSQL[@]}" -d "$DB" -f tests/129_crear_mision_completa.sql
echo "→ ida y vuelta de la reversión de crear misión en un paso"
"${PSQL[@]}" -d "$DB" -f revertir/20270116000100_crear_mision_completa.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'crear_mision_completa'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270116000100_crear_mision_completa.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270117000100_enlace_app_chofer.sql
"${PSQL[@]}" -d "$DB" -f tests/130_enlace_app_chofer.sql
echo "→ enlace de instalación para iPhone"
"${PSQL[@]}" -d "$DB" -f tests/515_enlace_app_chofer_ios.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280302000100_enlace_app_chofer_ios.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('enlace_app_chofer_ios', 'fijar_enlace_app_chofer_ios')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'enlace_app_chofer'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20280302000100_enlace_app_chofer_ios.sql
echo "→ ida y vuelta de la reversión del enlace de la app"
"${PSQL[@]}" -d "$DB" -f revertir/20270117000100_enlace_app_chofer.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('enlace_app_chofer', 'fijar_enlace_app_chofer')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270117000100_enlace_app_chofer.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270118000100_fotos_inspeccion_opcionales.sql
"${PSQL[@]}" -d "$DB" -f tests/131_fotos_inspeccion_opcionales.sql
echo "→ ida y vuelta de la reversión de fotos opcionales"
"${PSQL[@]}" -d "$DB" -f revertir/20270118000100_fotos_inspeccion_opcionales.sql
"${PSQL[@]}" -d "$DB" -tA -c "select position('al menos 2 fotos' in pg_get_functiondef('public.registrar_inspeccion(uuid,jsonb,text,text,text,text[])'::regprocedure)) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270118000100_fotos_inspeccion_opcionales.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270119000100_recorrido_por_tramos.sql
"${PSQL[@]}" -d "$DB" -f tests/132_recorrido_por_tramos.sql
echo "→ ida y vuelta de la reversión del recorrido por tramos"
"${PSQL[@]}" -d "$DB" -f revertir/20270119000100_recorrido_por_tramos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('recorrido_por_tramos', 'tramo_recorrido_json')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select position('tramos' in pg_get_functiondef('public.estelas_en_vivo(numeric,numeric)'::regprocedure)) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270119000100_recorrido_por_tramos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270120000100_almacen_patio.sql
"${PSQL[@]}" -d "$DB" -f tests/133_almacen_patio.sql
echo "→ ida y vuelta de la reversión del patio de almacén"
"${PSQL[@]}" -d "$DB" -f revertir/20270120000100_almacen_patio.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'fijar_espera_almacen'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select position('puede_editar' in pg_get_functiondef('public.registrar_llegada(uuid,timestamptz)'::regprocedure)) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270120000100_almacen_patio.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270121000100_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -f tests/134_lotes_producidos.sql
echo "→ ida y vuelta de la reversión de lotes producidos"
"${PSQL[@]}" -d "$DB" -f revertir/20270121000100_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('lotes_producidos', 'movimientos_lote')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select position('produccion' in pg_get_functiondef('public.guardar_personal(uuid,text,text[],boolean)'::regprocedure)) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270121000100_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -c "insert into public.productos (nombre) values ('Soya en grano')"
"${PSQL[@]}" -d "$DB" -f migrations/20270122000100_calidad_lotes.sql
"${PSQL[@]}" -d "$DB" -f tests/135_calidad_lotes.sql
echo "→ ida y vuelta de la reversión de calidad de lotes"
"${PSQL[@]}" -d "$DB" -f revertir/20270122000100_calidad_lotes.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('parametros_analisis', 'pruebas_rojo_fenol', 'analisis_lote', 'cambios_estado_lote')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'productos' and column_name like 'control_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270122000100_calidad_lotes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270123000100_carga_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -f tests/136_carga_lotes_producidos.sql
echo "→ ida y vuelta de la reversión de carga desde el inventario"
"${PSQL[@]}" -d "$DB" -f revertir/20270123000100_carga_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'cargas_lote' and column_name = 'lote_producido_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270123000100_carga_lotes_producidos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270124000100_precintos_muestra.sql
"${PSQL[@]}" -d "$DB" -f tests/137_precintos_muestra.sql
echo "→ ida y vuelta de la reversión de precintos y muestra"
"${PSQL[@]}" -d "$DB" -f revertir/20270124000100_precintos_muestra.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('precintos', 'talonarios_precinto')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'cerrar_carga'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270124000100_precintos_muestra.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270125000100_peso_sacos.sql
"${PSQL[@]}" -d "$DB" -f tests/138_peso_sacos.sql
echo "→ ida y vuelta de la reversión de peso y sacos"
"${PSQL[@]}" -d "$DB" -f revertir/20270125000100_peso_sacos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('vehiculos', 'asignaciones') and column_name in ('configuracion', 'peso_bruto_max_kg', 'sacos_contados')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('tara_habitual', 'registrar_conteo_sacos', 'trg_alertas_balanza')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270125000100_peso_sacos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270126000100_lista_empaque_cliente.sql
"${PSQL[@]}" -d "$DB" -f tests/139_lista_empaque_cliente.sql
echo "→ ida y vuelta de la reversión de la lista de empaque del cliente"
"${PSQL[@]}" -d "$DB" -f revertir/20270126000100_lista_empaque_cliente.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'seguimiento_documentos_publico' and prosrc like '%empaques%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270126000100_lista_empaque_cliente.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270127000100_almacen_indicadores.sql
"${PSQL[@]}" -d "$DB" -f tests/140_almacen_indicadores.sql
echo "→ ida y vuelta de la reversión de los ajustes del reporte de almacén"
"${PSQL[@]}" -d "$DB" -f revertir/20270127000100_almacen_indicadores.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave in ('almacen_metas', 'almacen_turnos')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270127000100_almacen_indicadores.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270128000100_estiba.sql
"${PSQL[@]}" -d "$DB" -f tests/141_estiba.sql
echo "→ ida y vuelta de la reversión de la estiba"
"${PSQL[@]}" -d "$DB" -f revertir/20270128000100_estiba.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('cuadrillas', 'tarifas_estiba', 'ajustes_estiba', 'pagos_estiba')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'asignaciones' and column_name = 'cuadrilla_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270128000100_estiba.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270131000100_producto_base.sql
"${PSQL[@]}" -d "$DB" -f tests/142_producto_base.sql
echo "→ ida y vuelta de la reversión del producto base"
"${PSQL[@]}" -d "$DB" -f revertir/20270131000100_producto_base.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'productos' and column_name = 'producto_base_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270131000100_producto_base.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270201000100_plan_produccion.sql
"${PSQL[@]}" -d "$DB" -f tests/143_plan_produccion.sql
echo "→ ida y vuelta de la reversión del plan de producción"
"${PSQL[@]}" -d "$DB" -f revertir/20270201000100_plan_produccion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'paradas_planta'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'productos' and column_name = 'capacidad_kg_dia'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270201000100_plan_produccion.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270202000100_rutas_encadenadas.sql
"${PSQL[@]}" -d "$DB" -f tests/144_rutas_encadenadas.sql
echo "→ ida y vuelta de la reversión de rutas encadenadas"
"${PSQL[@]}" -d "$DB" -f revertir/20270202000100_rutas_encadenadas.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'ruta_del_camion'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select position('ruta_del_camion' in pg_get_functiondef('public.ruta_mision(uuid,numeric)'::regprocedure)) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270202000100_rutas_encadenadas.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270203000100_adopcion_piloto.sql
"${PSQL[@]}" -d "$DB" -f tests/145_adopcion_piloto.sql
echo "→ ida y vuelta de la reversión del tablero de adopción"
"${PSQL[@]}" -d "$DB" -f revertir/20270203000100_adopcion_piloto.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('adopcion_piloto', 'metas_adopcion', 'fijar_metas_adopcion')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave like 'meta_adopcion_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270203000100_adopcion_piloto.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270204000100_seguimiento_avance_pedido.sql
"${PSQL[@]}" -d "$DB" -tA -c "select position('camiones_necesarios' in pg_get_functiondef('public.seguimiento_pedido_publico(text)'::regprocedure)) > 0" | grep -qx t
echo "→ ida y vuelta de la reversión del avance del pedido en seguimiento"
"${PSQL[@]}" -d "$DB" -f revertir/20270204000100_seguimiento_avance_pedido.sql
"${PSQL[@]}" -d "$DB" -tA -c "select position('camiones_necesarios' in pg_get_functiondef('public.seguimiento_pedido_publico(text)'::regprocedure)) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270204000100_seguimiento_avance_pedido.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270129000100_estiba_relevo.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270205000100_estiba_trabajos.sql
"${PSQL[@]}" -d "$DB" -f tests/146_estiba_trabajos.sql
echo "→ ida y vuelta de la reversión de tarifas con fecha y trabajos adicionales (se detiene si hay trabajos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270205000100_estiba_trabajos.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.trabajos_camion" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270205000100_estiba_trabajos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('trabajos_estiba', 'tarifas_estiba_vigencia', 'trabajos_camion')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select position('trabajos_camion' in pg_get_functiondef('public.calcular_estiba(date)'::regprocedure)) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270205000100_estiba_trabajos.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270206000100_estiba_cierre.sql
"${PSQL[@]}" -d "$DB" -f tests/147_estiba_cierre.sql
echo "→ ida y vuelta de la reversión del cierre de semana (se detiene si hay semanas cerradas)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270206000100_estiba_cierre.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.diferencias_estiba; delete from public.liquidaciones_estiba" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270206000100_estiba_cierre.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('liquidaciones_estiba', 'lineas_estiba', 'diferencias_estiba')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270206000100_estiba_cierre.sql
echo "→ fletes solo en Bs y tipo de cambio diario"
# Las pruebas anteriores dejaron fletes en dólares: en producción solo existe el de Jordy Garzón.
"${PSQL[@]}" -d "$DB" -c "delete from public.costos_ajuste where moneda = 'USD'; delete from public.costos_viaje where moneda = 'USD'; update public.solicitudes_camiones set moneda = 'BOB' where moneda = 'USD'; update public.tarifas_ruta set moneda = 'BOB' where moneda = 'USD'" >/dev/null
"${PSQL[@]}" -d "$DB" -f migrations/20270207000100_tipo_cambio_diario.sql
"${PSQL[@]}" -d "$DB" -f tests/148_tipo_cambio_diario.sql
echo "→ ida y vuelta de la reversión del tipo de cambio diario"
"${PSQL[@]}" -d "$DB" -f revertir/20270207000100_tipo_cambio_diario.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'tipos_cambio'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select (valor #>> '{}')::numeric = 7 from public.configuracion where clave = 'tipo_cambio_usd'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270207000100_tipo_cambio_diario.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270208000100_estiba_pago.sql
"${PSQL[@]}" -d "$DB" -f tests/149_estiba_pago.sql
echo "→ ida y vuelta de la reversión del registro de pago (se detiene si hay pagos con recibo)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270208000100_estiba_pago.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.pagos_estiba; delete from public.historial_liquidacion_estiba where accion = 'anulada'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270208000100_estiba_pago.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'pagos_estiba' and column_name in ('numero', 'anulado_en')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_pago_estiba', 'anular_pago_estiba', 'pago_estiba_json')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'pagar_estiba'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270208000100_estiba_pago.sql
echo "→ anticipos, descuentos por tipo y saldo de estiba"
"${PSQL[@]}" -d "$DB" -f migrations/20270209000100_estiba_anticipos.sql
"${PSQL[@]}" -d "$DB" -f tests/150_estiba_anticipos.sql
echo "→ ida y vuelta de la reversión de anticipos (se detiene si hay anticipos o saldos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270209000100_estiba_anticipos.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.pagos_estiba; delete from public.anticipos_estiba; update public.liquidaciones_estiba set saldo_llevado_a = null; delete from public.diferencias_estiba; delete from public.liquidaciones_estiba" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270209000100_estiba_anticipos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'anticipos_estiba'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('ajustes_estiba', 'liquidaciones_estiba') and column_name in ('tipo', 'saldo_bs', 'anticipos_bs')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select pronargs from pg_proc where proname = 'agregar_ajuste_estiba'" | grep -qx 4
"${PSQL[@]}" -d "$DB" -f migrations/20270209000100_estiba_anticipos.sql
echo "→ flujo comercial V0: condiciones y documentos del pedido"
"${PSQL[@]}" -d "$DB" -f migrations/20270210000100_comercial_pedido.sql
"${PSQL[@]}" -d "$DB" -f tests/151_comercial_pedido.sql
echo "→ ida y vuelta de la reversión de V0 (se detiene si hay datos)"
"${PSQL[@]}" -d "$DB" -c "insert into public.condiciones_pedido (pedido_id, precio_t, terminos_pago, medio_pago) select id, 1, 'anticipado', 'transferencia' from public.pedidos limit 1" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20270210000100_comercial_pedido.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.condiciones_pedido" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270210000100_comercial_pedido.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('condiciones_pedido', 'documentos_comerciales', 'historial_condiciones_pedido')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from storage.buckets where id = 'comercial'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270210000100_comercial_pedido.sql
echo "→ flujo comercial V1a: cotizaciones"
"${PSQL[@]}" -d "$DB" -f migrations/20270211000100_cotizaciones.sql
"${PSQL[@]}" -d "$DB" -f tests/152_cotizaciones.sql
echo "→ ida y vuelta de la reversión de V1a (se detiene si hay cotizaciones)"
"${PSQL[@]}" -d "$DB" -c "insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago) select (select id from public.clientes limit 1), (select id from public.productos limit 1), 1, 'FCA', (select id from public.ubicaciones limit 1), current_date, 1, 'anticipado', 'transferencia'" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20270211000100_cotizaciones.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cotizaciones" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270211000100_cotizaciones.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('cotizaciones', 'feriados', 'precios_referencia', 'fichas_tecnicas', 'plantillas_contrato')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('pedidos', 'documentos_comerciales') and column_name = 'cotizacion_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270211000100_cotizaciones.sql
echo "→ alertas de conexión del chofer (puntos atrasados, sin contacto 4 h)"
"${PSQL[@]}" -d "$DB" -f migrations/20270212000100_conexion_chofer.sql
"${PSQL[@]}" -d "$DB" -f tests/153_conexion_chofer.sql
echo "→ ida y vuelta de la reversión de alertas de conexión"
"${PSQL[@]}" -d "$DB" -f revertir/20270212000100_conexion_chofer.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'asignaciones' and column_name in ('tel_lote_puntos', 'tel_ahorro')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('revisar_sin_contacto', 'fijar_minutos_sin_contacto')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270212000100_conexion_chofer.sql
echo "→ lista de precios con vigencia (producto e Incoterm)"
"${PSQL[@]}" -d "$DB" -f migrations/20270213000100_precios_vigencia.sql
"${PSQL[@]}" -d "$DB" -f tests/154_precios_vigencia.sql
echo "→ ida y vuelta de la reversión de precios con vigencia (se detiene si hay precios)"
"${PSQL[@]}" -d "$DB" -c "insert into public.precios_referencia (producto_id, incoterm, precio_lista, vigente_desde) select id, 'FCA', 1, current_date from public.productos limit 1" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20270213000100_precios_vigencia.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.precios_referencia" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270213000100_precios_vigencia.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'precios_referencia' and column_name = 'vigente_desde'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('precio_vigente', 'cerrar_precio_referencia', 'quitar_precio_referencia')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270213000100_precios_vigencia.sql
echo "→ ficha técnica propia (especificaciones con versiones)"
"${PSQL[@]}" -d "$DB" -f migrations/20270214000100_fichas_especificacion.sql
"${PSQL[@]}" -d "$DB" -f tests/155_fichas_especificacion.sql
echo "→ ida y vuelta de la reversión de fichas técnicas"
"${PSQL[@]}" -d "$DB" -f revertir/20270214000100_fichas_especificacion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.tables where table_name = 'fichas_especificacion'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('clientes', 'cotizaciones') and column_name in ('direccion', 'ficha_id')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270214000100_fichas_especificacion.sql
echo "→ calidad de la soya según la ficha (plantilla del base, rechazo/evaluación, 3 muestras)"
"${PSQL[@]}" -d "$DB" -f tests/156_calidad_soya_ficha.sql
echo "→ ida y vuelta de la reversión de calidad de la soya"
"${PSQL[@]}" -d "$DB" -f revertir/20270215000100_calidad_soya_ficha.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('analisis_lote', 'productos') and column_name in ('etapa', 'fuera_rechazo', 'muestreo_tres_etapas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'producto_plantilla'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270215000100_calidad_soya_ficha.sql
echo "→ WhatsApp comercial W1 (avisos, tiempos de respuesta, visibilidad)"
"${PSQL[@]}" -d "$DB" -f migrations/20270217000100_whatsapp_conexion.sql
"${PSQL[@]}" -d "$DB" -f tests/157_whatsapp_conexion.sql
echo "→ ida y vuelta de la reversión de WhatsApp (se detiene si hay conversaciones)"
"${PSQL[@]}" -d "$DB" -c "select public.wa_registrar_evento('{\"entry\":[{\"changes\":[{\"value\":{\"messages\":[{\"id\":\"x1\",\"from\":\"59170000001\",\"type\":\"text\",\"text\":{\"body\":\"hola\"}}]}}]}]}'::jsonb)" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20270217000100_whatsapp_conexion.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.wa_conversaciones" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270217000100_whatsapp_conexion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.tables where table_name like 'wa\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave like 'whatsapp\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270217000100_whatsapp_conexion.sql
echo "→ número del certificado de análisis (COA) al liberar"
"${PSQL[@]}" -d "$DB" -f migrations/20270218000100_coa_lote.sql
"${PSQL[@]}" -d "$DB" -f tests/158_coa_lote.sql
echo "→ ida y vuelta de la reversión del número del COA"
"${PSQL[@]}" -d "$DB" -f revertir/20270218000100_coa_lote.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'coa_lotes'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('asignar_coa', 'coa_al_liberar')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270218000100_coa_lote.sql
echo "→ el cliente ve el COA con su PIN"
"${PSQL[@]}" -d "$DB" -f migrations/20270219000100_coa_cliente.sql
"${PSQL[@]}" -d "$DB" -f tests/159_coa_cliente.sql
echo "→ ida y vuelta de la reversión del COA del cliente"
"${PSQL[@]}" -d "$DB" -f revertir/20270219000100_coa_cliente.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'seguimiento_documentos_publico' and prosrc like '%coas%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'seguimiento_documentos_publico' and prosrc like '%empaques%'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270219000100_coa_cliente.sql
echo "→ composición por tamaño del lote y reclasificación (ficha de la soya, fase 2b)"
"${PSQL[@]}" -d "$DB" -f tests/160_composicion_tamano.sql
echo "→ ida y vuelta de la reversión de la composición por tamaño"
"${PSQL[@]}" -d "$DB" -f revertir/20270220000100_composicion_tamano.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where column_name = 'clase_tamano'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('reclasificar_lote', 'clases_tamano', 'composicion_lote')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'seguimiento_documentos_publico' and prosrc like '%coas%'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270220000100_composicion_tamano.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.parametros_analisis where clase_tamano is not null and activo" | grep -qx 3
echo "→ controles de la cotización: piso, fechas, aprobación real, requisitos del pedido"
"${PSQL[@]}" -d "$DB" -f migrations/20270226000100_cotizaciones_controles.sql
"${PSQL[@]}" -d "$DB" -f tests/161_cotizaciones_controles.sql
echo "→ ida y vuelta de la reversión de los controles de la cotización"
"${PSQL[@]}" -d "$DB" -f revertir/20270226000100_cotizaciones_controles.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'cotizacion_eventos'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'aprobar_cotizacion' and pronargs = 3" | grep -qx 1
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'cotizaciones' and column_name = 'autorizacion_origen'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270226000100_cotizaciones_controles.sql
echo "→ nombre del producto en documentos (proforma v3)"
"${PSQL[@]}" -d "$DB" -f migrations/20270227000100_producto_nombre_documentos.sql
"${PSQL[@]}" -d "$DB" -f tests/163_producto_nombre_documentos.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270227000100_producto_nombre_documentos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'productos' and column_name = 'nombre_documentos'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270227000100_producto_nombre_documentos.sql
echo "→ control de producción F1a: catálogos de planta"
"${PSQL[@]}" -d "$DB" -f migrations/20270301000100_planta_catalogos.sql
"${PSQL[@]}" -d "$DB" -f tests/162_planta_catalogos.sql
echo "→ ida y vuelta de la reversión de los catálogos de planta"
"${PSQL[@]}" -d "$DB" -f revertir/20270301000100_planta_catalogos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('productores','silos','lineas_planta','etapas_planta','equipos_planta','motivos_planta','turnos_plantilla')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'productos' and column_name in ('tipo_material','alergeno')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270301000100_planta_catalogos.sql
echo "→ control de producción F1b: recepción de soya"
"${PSQL[@]}" -d "$DB" -f migrations/20270302000100_recepcion_soya.sql
"${PSQL[@]}" -d "$DB" -f tests/163_recepcion_soya.sql
echo "→ ida y vuelta de la reversión de la recepción de soya"
"${PSQL[@]}" -d "$DB" -f revertir/20270302000100_recepcion_soya.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'recepciones_planta'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'lotes_producidos' and column_name in ('clase','silo_id')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270302000100_recepcion_soya.sql
echo "→ control de producción F1c: aditivos en cuarentena y lotes de apertura"
"${PSQL[@]}" -d "$DB" -f migrations/20270303000100_recepcion_aditivos.sql
"${PSQL[@]}" -d "$DB" -f tests/164_recepcion_aditivos.sql
echo "→ ida y vuelta de la reversión de aditivos y aperturas"
"${PSQL[@]}" -d "$DB" -f revertir/20270303000100_recepcion_aditivos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('rechazar_aditivo', 'registrar_lote_apertura')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'registrar_recepcion' and prosrc like '%aditivo activo%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270303000100_recepcion_aditivos.sql
echo "→ plantilla del contrato v2 (entrega de documentos)"
"${PSQL[@]}" -d "$DB" -f migrations/20270310000100_plantilla_contrato_v2.sql
"${PSQL[@]}" -d "$DB" -f tests/190_plantilla_contrato_v2.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270310000100_plantilla_contrato_v2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.plantillas_contrato where version = 2" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270310000100_plantilla_contrato_v2.sql
echo "→ control de producción: proveedores unificados con tipos"
"${PSQL[@]}" -d "$DB" -f migrations/20270311000100_proveedores_planta.sql
"${PSQL[@]}" -d "$DB" -f tests/165_proveedores_planta.sql
echo "→ ida y vuelta de la reversión de proveedores"
"${PSQL[@]}" -d "$DB" -f revertir/20270311000100_proveedores_planta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('proveedores','tipos_proveedor','proveedores_tipos')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'recepciones_planta' and column_name in ('productor_id','proveedor')" | grep -qx 2
"${PSQL[@]}" -d "$DB" -f migrations/20270311000100_proveedores_planta.sql
echo "→ control de producción F2a: turno por línea"
"${PSQL[@]}" -d "$DB" -f migrations/20270312000100_turnos_planta.sql
"${PSQL[@]}" -d "$DB" -f tests/166_turnos_planta.sql
echo "→ ida y vuelta de la reversión de turnos"
"${PSQL[@]}" -d "$DB" -f revertir/20270312000100_turnos_planta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('turnos_planta','jefes_turno','lecturas_energia_turno')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('abrir_turno','opera_planta','lee_planta')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270312000100_turnos_planta.sql
echo "→ control de producción F2b: registro por evento"
"${PSQL[@]}" -d "$DB" -f migrations/20270313000100_eventos_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/167_eventos_turno.sql
echo "→ ida y vuelta de la reversión de eventos"
"${PSQL[@]}" -d "$DB" -f revertir/20270313000100_eventos_turno.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'eventos_turno'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('movimientos_lote','lineas_planta') and column_name in ('evento_turno_id','producto_id')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270313000100_eventos_turno.sql
echo "→ control de producción F2c: envasado y transferencias"
"${PSQL[@]}" -d "$DB" -f migrations/20270314000100_envasado_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/168_envasado_turno.sql
echo "→ ida y vuelta de la reversión de envasado"
"${PSQL[@]}" -d "$DB" -f revertir/20270314000100_envasado_turno.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name = 'lotes_producidos' and column_name = 'turno_id') or (table_name = 'eventos_turno' and column_name in ('jefe_id','unidades'))" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.productos where codigo like 'SP-%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270314000100_envasado_turno.sql
echo "→ cotización con varios productos"
"${PSQL[@]}" -d "$DB" -f migrations/20270320000100_cotizacion_lineas.sql
"${PSQL[@]}" -d "$DB" -f tests/191_cotizacion_lineas.sql
echo "→ ida y vuelta de la reversión (se niega con varias líneas; sin ellas, vuelve)"
! "${PSQL[@]}" -d "$DB" -f revertir/20270320000100_cotizacion_lineas.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "delete from public.cotizacion_lineas where orden > 1"
"${PSQL[@]}" -d "$DB" -f revertir/20270320000100_cotizacion_lineas.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'cotizacion_lineas'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'guardar_cotizacion' and pronargs = 3" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270320000100_cotizacion_lineas.sql
echo "→ módulo de tipo de cambio: lectura automática del BCB"
"${PSQL[@]}" -d "$DB" -f migrations/20270321000100_tipo_cambio_bcb.sql
"${PSQL[@]}" -d "$DB" -f tests/192_tipo_cambio_bcb.sql
echo "→ ida y vuelta de la reversión (los valores guardados se conservan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270321000100_tipo_cambio_bcb.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('tipos_cambio_bitacora','tipos_cambio_lecturas','tipos_cambio_revision')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) > 0 from public.tipos_cambio" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'tipos_cambio' and column_name in ('fuente','valor_bcb')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270321000100_tipo_cambio_bcb.sql
echo "→ precios fase 2: propuestas del comercial"
"${PSQL[@]}" -d "$DB" -f migrations/20270325000100_precios_propuestas.sql
"${PSQL[@]}" -d "$DB" -f tests/193_precios_propuestas.sql
echo "→ ida y vuelta de la reversión (los precios aprobados quedan)"
n_antes=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.precios_referencia")
"${PSQL[@]}" -d "$DB" -f revertir/20270325000100_precios_propuestas.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'precios_propuestas'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.precios_referencia" | grep -qx "$n_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20270325000100_precios_propuestas.sql
echo "→ control de producción F3a: balance del turno y del día"
"${PSQL[@]}" -d "$DB" -f migrations/20270326000100_balance_planta.sql
"${PSQL[@]}" -d "$DB" -f tests/169_balance_planta.sql
echo "→ ida y vuelta de la reversión del balance (turnos y eventos quedan)"
n_ev=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno")
"${PSQL[@]}" -d "$DB" -f revertir/20270326000100_balance_planta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('balance_turno','balance_dia','calcular_balance_planta','semaforo_turnos','guardar_balance_linea')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name = 'lineas_planta' and column_name in ('tolerancia_balance_pct','observacion_hasta','base_seca')) or (table_name = 'etapas_planta' and column_name = 'humedad_salida')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno" | grep -qx "$n_ev"
"${PSQL[@]}" -d "$DB" -f migrations/20270326000100_balance_planta.sql
echo "→ control de producción F3b: parte diario"
"${PSQL[@]}" -d "$DB" -f migrations/20270327000100_parte_diario.sql
"${PSQL[@]}" -d "$DB" -f tests/170_parte_diario.sql
echo "→ ida y vuelta de la reversión (se niega con partes; sin ellos, vuelve)"
! "${PSQL[@]}" -d "$DB" -f revertir/20270327000100_parte_diario.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "delete from public.partes_diarios"
"${PSQL[@]}" -d "$DB" -f revertir/20270327000100_parte_diario.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'partes_diarios'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270327000100_parte_diario.sql
echo "→ control de producción R1: tipo de producto en la recepción"
"${PSQL[@]}" -d "$DB" -f migrations/20270328000100_tipos_recepcion.sql
"${PSQL[@]}" -d "$DB" -f tests/171_tipos_recepcion.sql
echo "→ ida y vuelta de la reversión (las recepciones quedan con su descuento)"
n_rec=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta")
"${PSQL[@]}" -d "$DB" -f revertir/20270328000100_tipos_recepcion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename in ('descuentos_recepcion','lineas_materia_prima')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta" | grep -qx "$n_rec"
"${PSQL[@]}" -d "$DB" -f migrations/20270328000100_tipos_recepcion.sql
echo "→ precios → mercado M1: datos de importación de la SUNAT"
"${PSQL[@]}" -d "$DB" -f migrations/20270405000100_mercado_sunat.sql
"${PSQL[@]}" -d "$DB" -f tests/194_mercado_sunat.sql
echo "→ ida y vuelta de la reversión"
"${PSQL[@]}" -d "$DB" -f revertir/20270405000100_mercado_sunat.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename like 'mercado\_%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave = 'mercado_aduanas'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270405000100_mercado_sunat.sql
echo "→ control de producción R2: balance por tipo de producto"
"${PSQL[@]}" -d "$DB" -f migrations/20270406000100_balance_por_tipo.sql
"${PSQL[@]}" -d "$DB" -f tests/172_balance_por_tipo.sql
echo "→ ida y vuelta de la reversión (el balance vuelve a la versión por clase)"
"${PSQL[@]}" -d "$DB" -f revertir/20270406000100_balance_por_tipo.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'tipo_no_marcado'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'calcular_balance_planta' and prosrc like '%por_tipo%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select public.calcular_balance_planta(linea_id, array[id]) ? 'consumos' and not public.calcular_balance_planta(linea_id, array[id]) ? 'por_tipo' from public.turnos_planta where fecha = '2030-02-10' limit 1" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270406000100_balance_por_tipo.sql
echo "→ control de producción RC0: correcciones de la recepción"
"${PSQL[@]}" -d "$DB" -f migrations/20270407000100_recepcion_correcciones.sql
"${PSQL[@]}" -d "$DB" -f tests/195_recepcion_correcciones.sql
echo "→ ida y vuelta de la reversión (las recepciones se conservan)"
n_rec=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta")
"${PSQL[@]}" -d "$DB" -f revertir/20270407000100_recepcion_correcciones.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'descuentos_recepcion_versiones'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('silo_rechaza_producto','sugerir_codigo_recepcion','trg_silo_con_saldo')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.movimientos_lote where tipo = 'rechazo'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta" | grep -qx "$n_rec"
"${PSQL[@]}" -d "$DB" -f migrations/20270407000100_recepcion_correcciones.sql
echo "→ control de producción RC1: recepción en dos pesadas"
"${PSQL[@]}" -d "$DB" -f migrations/20270408000100_recepcion_dos_pesadas.sql
"${PSQL[@]}" -d "$DB" -f tests/196_recepcion_dos_pesadas.sql
echo "→ ida y vuelta de la reversión (los camiones en planta se borran, las cerradas se conservan)"
n_cer=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta where estado = 'cerrada'")
"${PSQL[@]}" -d "$DB" -f revertir/20270408000100_recepcion_dos_pesadas.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_entrada_recepcion','registrar_salida_recepcion','alertas_salida_recepcion','tara_habitual_placa','guardar_ajustes_recepcion')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'recepciones_planta' and column_name in ('estado','ticket_entrada','alertas_salida')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.recepciones_planta" | grep -qx "$n_cer"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270408000100_recepcion_dos_pesadas.sql
echo "→ precios → mercado M2: indicadores y análisis con IA"
"${PSQL[@]}" -d "$DB" -f migrations/20270410000100_mercado_analisis.sql
"${PSQL[@]}" -d "$DB" -f tests/196_mercado_analisis.sql
echo "→ ida y vuelta de la reversión (los datos de la SUNAT quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270410000100_mercado_analisis.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'mercado_analisis'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_tables where tablename = 'mercado_importaciones'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'mercado_subpartidas' and column_name = 'producto_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270410000100_mercado_analisis.sql
echo "→ precios M4a: la lista de precios lleva el lugar de entrega"
"${PSQL[@]}" -d "$DB" -f migrations/20270415000100_precios_lugar.sql
"${PSQL[@]}" -d "$DB" -f tests/197_precios_lugar.sql
echo "→ ida y vuelta de la reversión (los precios quedan, sin lugar)"
n_pr=$("${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.precios_referencia")
"${PSQL[@]}" -d "$DB" -f revertir/20270415000100_precios_lugar.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('precios_referencia','precios_propuestas') and column_name = 'lugar_id'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('lugar_precio_habitual','validar_lugar_precio')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('fijar_precio_referencia','precio_vigente','proponer_precio')" | grep -qx 3
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.precios_referencia" | grep -qx "$n_pr"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.ubicaciones where nombre = 'Desaguadero (Perú)'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270415000100_precios_lugar.sql
echo "→ precios → mercado M4b: mercado solo de Desaguadero y comparación por lugar"
"${PSQL[@]}" -d "$DB" -f migrations/20270416000100_mercado_lugar.sql
"${PSQL[@]}" -d "$DB" -f tests/198_mercado_lugar.sql
echo "→ ida y vuelta de la reversión (vuelve el análisis reemplazado; la SUNAT queda)"
"${PSQL[@]}" -d "$DB" -f revertir/20270416000100_mercado_lugar.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'mercado_analisis' and column_name in ('version','lecturas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('mercado_flete_t','mercado_norm')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select estado from public.mercado_analisis where semana_hasta = '2031-03-11'" | grep -qx revisado
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.mercado_importaciones where anio = '31'" | grep -qx 7
"${PSQL[@]}" -d "$DB" -f migrations/20270416000100_mercado_lugar.sql
echo "→ M4b corrección: la frontera de Desaguadero se encuentra aunque esté cargada con país PE"
"${PSQL[@]}" -d "$DB" -f migrations/20270416000200_lugar_frontera.sql
"${PSQL[@]}" -d "$DB" -tA -c "begin; update public.ubicaciones set pais = 'PE' where tipo = 'frontera' and nombre ilike '%desaguadero%'; select public.lugar_precio_habitual('FOB') is not null; rollback;" | grep -qx t
"${PSQL[@]}" -d "$DB" -f revertir/20270416000200_lugar_frontera.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270416000200_lugar_frontera.sql
echo "→ turnos T0: datos confiables (turno vencido, abrir en hora, consumo sin pasarse, balance incompleto)"
"${PSQL[@]}" -d "$DB" -f migrations/20270417000100_turnos_t0.sql
"${PSQL[@]}" -d "$DB" -f tests/199_turnos_t0.sql
echo "→ dos consumos del mismo silo a la vez: el segundo espera y se rechaza (no se recorta en silencio)"
T0_CLAIMS=$("${PSQL[@]}" -d "$DB" -tA -c "select json_build_object('sub', tab, 'role', 'authenticated') from public._prueba_t0")
T0_TURNO=$("${PSQL[@]}" -d "$DB" -tA -c "select turno from public._prueba_t0")
T0_SILO=$("${PSQL[@]}" -d "$DB" -tA -c "select silo from public._prueba_t0")
T0_SQL="select set_config('request.jwt.claims', '$T0_CLAIMS', true); set local role authenticated; select public.registrar_evento_turno('$T0_TURNO', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 3000, 'silo_id', '$T0_SILO', 'clase', 'materia_prima')) ->> 'estado'"
"${PSQL[@]}" -d "$DB" -tA -c "begin; $T0_SQL; select pg_sleep(2); commit;" > /tmp/t0_a.txt 2>&1 &
T0_PID=$!
sleep 0.7
if "${PSQL[@]}" -d "$DB" -tA -c "begin; $T0_SQL; commit;" > /tmp/t0_b.txt 2>&1; then echo "FALLÓ: el segundo consumo pasó"; cat /tmp/t0_b.txt; exit 1; fi
wait $T0_PID
grep -q "ok" /tmp/t0_a.txt
grep -q "tiene 1.000 kg disponibles" /tmp/t0_b.txt
"${PSQL[@]}" -d "$DB" -tA -c "select saldo_kg from public.lotes_producidos where id = (select lote from public._prueba_t0)" | grep -qx "1000.0"
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t0"
echo "→ ida y vuelta de la reversión (vuelven las funciones anteriores; los datos quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270417000100_turnos_t0.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('turno_rechaza_eventos','fin_turno_planta')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_functiondef('public.abrir_turno(uuid,uuid,date,uuid,text,jsonb)'::regprocedure) like '%no corresponde a esta hora%'" | grep -qx f
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.lotes_producidos where kg_producidos = 0" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270417000100_turnos_t0.sql
echo "→ W1.1 WhatsApp: historial mal importado (con funciones de W1), migración y limpieza"
"${PSQL[@]}" -d "$DB" -f tests/200a_whatsapp_w11_antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270420000100_whatsapp_w11.sql
"${PSQL[@]}" -d "$DB" -f tests/200_whatsapp_w11.sql
echo "→ ida y vuelta de la reversión de W1.1 (vuelven origen, espera y tiempos del respaldo)"
"${PSQL[@]}" -d "$DB" -f revertir/20270420000100_whatsapp_w11.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('wa_conversaciones', 'wa_mensajes') and column_name in ('bsuid', 'archivada', 'media_estado', 'edita_a')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_mensajes where wa_id in ('wamid.V4', 'wamid.V5', 'wamid.V8') and origen <> 'historial'" | grep -qx 3
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono = '59172222222'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -tA -c "select texto is null from public.wa_mensajes where wa_id = 'wamid.V3'" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('wa_guardar_seguro', 'wa_media_pendientes', 'wa_media_resultado')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270420000100_whatsapp_w11.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_mensajes where wa_id in ('wamid.V4', 'wamid.V5', 'wamid.V8') and origen = 'historial'" | grep -qx 3
echo "→ T1a balance: humedad del turno y ponderada, merma con destino, tres tolerancias, error de datos, quién aprueba y quién ve"
"${PSQL[@]}" -d "$DB" -f migrations/20270421000100_balance_t1a.sql
"${PSQL[@]}" -d "$DB" -f tests/201_balance_t1a.sql
echo "→ ida y vuelta de la reversión de T1a (vuelve la tolerancia única; los turnos quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270421000100_balance_t1a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name, column_name) in (('eventos_turno', 'destino'), ('etapas_planta', 'humedad_entrada'), ('lineas_planta', 'tolerancia_dia_pct'))" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('ve_balance_planta', 'registro_turno')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select public.calcular_balance_planta(t.linea_id, array[t.id]) ->> 'linea' from public.turnos_planta t where t.id = (select turno from public._prueba_t1a)" | grep -qx "Línea 201 A"
"${PSQL[@]}" -d "$DB" -f migrations/20270421000100_balance_t1a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno e join public._prueba_t1a p on p.turno = e.turno_id where e.tipo = 'merma' and e.destino is not null" | grep -qx 3
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t1a"
echo "→ W2a WhatsApp: turnos, asignación, notas, alertas 15/45 y respuesta útil"
"${PSQL[@]}" -d "$DB" -f tests/202a_whatsapp_w2a_antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270422000100_whatsapp_w2a.sql
"${PSQL[@]}" -d "$DB" -f tests/202_whatsapp_w2a.sql
echo "→ ida y vuelta de la reversión de W2a"
"${PSQL[@]}" -d "$DB" -c "insert into public.wa_notas (conversacion_id, texto) select id, 'nota' from public.wa_conversaciones limit 1"
if "${PSQL[@]}" -d "$DB" -f revertir/20270422000100_whatsapp_w2a.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con notas"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.wa_notas"
"${PSQL[@]}" -d "$DB" -f revertir/20270422000100_whatsapp_w2a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name in ('wa_conversaciones', 'wa_tiempos') and column_name in ('tipo_contacto', 'util_en')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('wa_revisar_alertas', 'wa_tomar', 'wa_es_util')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select valor #>> '{}' from public.configuracion where clave = 'whatsapp_escalar_min'" | grep -qx 30
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_resumen_tiempos(current_date - 400, current_date + 400)" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270422000100_whatsapp_w2a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_turnos" | grep -qx 6
echo "→ W2b WhatsApp: equipo, estado del turno y esperas para la bandeja"
"${PSQL[@]}" -d "$DB" -f migrations/20270424000100_whatsapp_w2b.sql
"${PSQL[@]}" -d "$DB" -f tests/204_whatsapp_w2b.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270424000100_whatsapp_w2b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('wa_equipo', 'wa_estado_bandeja', 'wa_esperas', 'wa_ultimos_mensajes')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270424000100_whatsapp_w2b.sql
echo "→ W2c WhatsApp: modo de envío, respuesta desde el panel y mensaje fuera de horario"
"${PSQL[@]}" -d "$DB" -f migrations/20270425000100_whatsapp_w2c.sql
"${PSQL[@]}" -d "$DB" -f tests/205_whatsapp_w2c.sql
"${PSQL[@]}" -d "$DB" -c "update public.wa_mensajes set plantilla = 'x' where wa_id = 'wamid.W2C3'"
if "${PSQL[@]}" -d "$DB" -f revertir/20270425000100_whatsapp_w2c.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con plantillas"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "update public.wa_mensajes set plantilla = null where wa_id = 'wamid.W2C3'"
"${PSQL[@]}" -d "$DB" -f revertir/20270425000100_whatsapp_w2c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('wa_puede_enviar', 'wa_registrar_envio', 'wa_fuera_horario_pendientes')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select public.wa_estado_bandeja() is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.wa_mensajes where wa_id like 'wamid.W2C%'" | grep -qx 3
"${PSQL[@]}" -d "$DB" -f migrations/20270425000100_whatsapp_w2c.sql
echo "→ T1b balance: producto en proceso, peso real del envasado, muestra de 5 sacos, rendimiento en tres cifras, balance oficial"
"${PSQL[@]}" -d "$DB" -f migrations/20270423000100_balance_t1b.sql
"${PSQL[@]}" -d "$DB" -f tests/203_balance_t1b.sql
echo "→ ida y vuelta de la reversión de T1b (vuelve el balance de T1a; los envasados quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270423000100_balance_t1b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name, column_name) in (('eventos_turno', 'peso_origen'), ('productos', 'rendimiento_teorico_kg_t'))" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('balance_oficial', 'en_proceso_kg', 'envasado_balance', 'registrar_muestra_sacos', 'guardar_en_proceso', 'guardar_teorico_producto')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.en_proceso_turno') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select (public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'envasado_kg')::numeric from public.turnos_planta t where t.id = (select turno from public._prueba_t1b)" | grep -qx "7390.0"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno e join public._prueba_t1b p on p.turno = e.turno_id where e.tipo = 'envasado'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -f migrations/20270423000100_balance_t1b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno e join public._prueba_t1b p on p.turno = e.turno_id where e.tipo = 'envasado' and e.peso_origen = 'nominal'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t1b"
echo "→ T2a turnos: recibir la línea, corrección de 2 horas, firma de 30 minutos, desbloqueo del PIN, lote con año"
"${PSQL[@]}" -d "$DB" -f migrations/20270426000100_turnos_t2a.sql
"${PSQL[@]}" -d "$DB" -f tests/206_turnos_t2a.sql
echo "→ ida y vuelta de la reversión de T2a (los turnos y lotes quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270426000100_turnos_t2a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name, column_name) in (('turnos_planta', 'correccion_hasta'), ('turnos_planta', 'recibido_por'), ('jefes_turno', 'pin_desbloqueado_en'))" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('terminar_correccion', 'desbloquear_pin_jefe', 'verificar_firma_jefe', 'turno_por_recibir')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.firmas_jefe') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select pronargs from pg_proc where proname = 'abrir_turno'" | grep -qx 6
"${PSQL[@]}" -d "$DB" -tA -c "select estado from public.turnos_planta where id = (select turno from public._prueba_t2a)" | grep -qx cerrado
"${PSQL[@]}" -d "$DB" -f migrations/20270426000100_turnos_t2a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno where turno_id = (select turno from public._prueba_t2a) and tipo = 'envasado'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t2a"
echo "→ W2d WhatsApp: respuestas rápidas, prospecto rápido y reglas de atención"
"${PSQL[@]}" -d "$DB" -f migrations/20270427000100_whatsapp_w2d.sql
"${PSQL[@]}" -d "$DB" -f tests/207_whatsapp_w2d.sql
if "${PSQL[@]}" -d "$DB" -f revertir/20270427000100_whatsapp_w2d.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con prospectos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.wa_prospectos"
"${PSQL[@]}" -d "$DB" -f revertir/20270427000100_whatsapp_w2d.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('wa_prospectos', 'wa_respuestas_rapidas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270427000100_whatsapp_w2d.sql
echo "→ T2b alérgenos: bloqueo sin limpieza, purga, lote retenido y pasos en catálogos"
"${PSQL[@]}" -d "$DB" -f migrations/20270428000100_alergenos_t2b.sql
"${PSQL[@]}" -d "$DB" -f tests/208_alergenos_t2b.sql
echo "→ ida y vuelta de la reversión de T2b (los lotes y la merma quedan)"
"${PSQL[@]}" -d "$DB" -f revertir/20270428000100_alergenos_t2b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.limpiezas_alergeno') is null and to_regclass('public.pasos_limpieza_alergeno') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('alergeno_pendiente_linea', 'limpieza_alergeno_turno', 'registrar_limpieza_alergeno', 'guardar_paso_limpieza', 'guardar_sacos_retenidos')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'lineas_planta' and column_name = 'sacos_retenidos_alergeno'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.motivos_planta where nombre = 'Purga de alérgeno'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270428000100_alergenos_t2b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno where turno_id = (select turno from public._prueba_t2b) and tipo = 'envasado'" | grep -qx 7
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t2b"
echo "→ T2c paradas con hora, capacidad de la línea y OEE"
"${PSQL[@]}" -d "$DB" -f migrations/20270429000100_paradas_oee_t2c.sql
"${PSQL[@]}" -d "$DB" -f tests/209_paradas_oee_t2c.sql
echo "→ ida y vuelta de la reversión de T2c (las paradas quedan con minutos)"
"${PSQL[@]}" -d "$DB" -f revertir/20270429000100_paradas_oee_t2c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where (table_name, column_name) in (('eventos_turno', 'parada_inicio'), ('eventos_turno', 'parada_tipo'), ('lineas_planta', 'capacidad_kg_h'))" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('oee_turnos', 'terminar_parada', 'paradas_turno', 'guardar_capacidad_linea', 'hora_en_turno', 'validar_parada', 'cerrar_paradas_abiertas')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno where turno_id = (select turno from public._prueba_t2c) and tipo = 'parada' and minutos >= 10" | grep -qx 4
"${PSQL[@]}" -d "$DB" -f migrations/20270429000100_paradas_oee_t2c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.eventos_turno where turno_id = (select turno from public._prueba_t2c) and tipo = 'parada' and parada_tipo = 'no_planificada'" | grep -qx 4
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t2c"
echo "→ W3a prospectos: embudo, contactos, duplicados, Cotizar crea el cliente y revisión diaria"
"${PSQL[@]}" -d "$DB" -c "insert into public.wa_prospectos (conversacion_id, empresa, temperatura) select id, 'Copiada W2d', 'caliente' from public.wa_conversaciones where cliente_id is null and telefono is not null order by creado_en desc limit 1"
"${PSQL[@]}" -d "$DB" -f migrations/20270430000100_prospectos_w3a.sql
"${PSQL[@]}" -d "$DB" -f tests/210_prospectos_w3a.sql
echo "→ ida y vuelta de la reversión de W3a (se detiene con prospectos nuevos; los clientes creados quedan)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270430000100_prospectos_w3a.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con prospectos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.prospectos where conversacion_id is null or conversacion_id not in (select conversacion_id from public.wa_prospectos)"
"${PSQL[@]}" -d "$DB" -f revertir/20270430000100_prospectos_w3a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('prospectos', 'prospectos_contactos', 'prospectos_historial')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname like 'prospecto%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%insert into public.wa_prospectos%' from pg_proc where proname = 'wa_guardar_prospecto'" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.clientes where razon_social = 'Molinos del Sur (prueba)'" | grep -qx 1
"${PSQL[@]}" -d "$DB" -f migrations/20270430000100_prospectos_w3a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select (select count(*) from public.prospectos) = (select count(*) from public.wa_prospectos)" | grep -qx t
echo "→ T3a conteo semanal de silos con ajuste aprobado"
"${PSQL[@]}" -d "$DB" -f migrations/20270501000100_conteo_silos_t3a.sql
"${PSQL[@]}" -d "$DB" -f tests/211_conteo_silos_t3a.sql
echo "→ ida y vuelta de la reversión de T3a (los ajustes quedan en los lotes)"
"${PSQL[@]}" -d "$DB" -f revertir/20270501000100_conteo_silos_t3a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname = 'conteos_silo'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('conteo_silos', 'registrar_conteo_silo', 'aprobar_ajuste_silo', 'pedir_recontar_silo', 'saldo_silo', 'lunes_de', 'tolerancia_conteo_silo')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select saldo_kg from public.lotes_producidos where codigo = 'SY-211-V'" | grep -qx 27000.0
"${PSQL[@]}" -d "$DB" -f migrations/20270501000100_conteo_silos_t3a.sql
echo "→ T3b mantenimiento preventivo por horas de marcha o días"
"${PSQL[@]}" -d "$DB" -f migrations/20270502000100_mantenimiento_t3b.sql
"${PSQL[@]}" -d "$DB" -f tests/212_mantenimiento_t3b.sql
echo "→ ida y vuelta de la reversión de T3b"
"${PSQL[@]}" -d "$DB" -f revertir/20270502000100_mantenimiento_t3b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_class where relname in ('tareas_mantenimiento', 'mantenimientos_hechos')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('minutos_marcha_linea', 'estado_tarea_mantenimiento', 'mantenimiento_planta', 'mantenimiento_vencido_linea', 'historial_mantenimiento', 'paradas_planificadas_equipo', 'guardar_tarea_mantenimiento', 'registrar_mantenimiento')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270502000100_mantenimiento_t3b.sql
echo "→ W3b contactos del cliente, unión automática por número, clasificar y archivar"
"${PSQL[@]}" -d "$DB" -f migrations/20270503000100_whatsapp_w3b.sql
"${PSQL[@]}" -d "$DB" -f tests/213_whatsapp_w3b.sql
echo "→ ida y vuelta de la reversión de W3b (se detiene con contactos cargados; las uniones quedan)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270503000100_whatsapp_w3b.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con contactos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.clientes_contactos where origen <> 'catalogo'"
"${PSQL[@]}" -d "$DB" -f revertir/20270503000100_whatsapp_w3b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.clientes_contactos') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('wa_clasificar', 'wa_archivar', 'wa_archivar_inactivas', 'wa_unir_por_contacto', 'cliente_contacto_guardar')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select cliente_id is not null from public.wa_conversaciones where telefono = '59170099887'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270503000100_whatsapp_w3b.sql
echo "→ T3c arreglos: tolerancia por etapa fuera, retenido al anular, aviso de PIN desbloqueado"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.etapas_planta where tolerancia_pct is not null" > /tmp/t3c_tol
"${PSQL[@]}" -d "$DB" -f migrations/20270504000100_arreglos_t3c.sql
"${PSQL[@]}" -d "$DB" -f tests/214_arreglos_t3c.sql
echo "→ ida y vuelta de la reversión de T3c (vuelve la columna con sus valores)"
"${PSQL[@]}" -d "$DB" -f revertir/20270504000100_arreglos_t3c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.etapas_planta where tolerancia_pct is not null" | grep -qx "$(cat /tmp/t3c_tol)"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('pin_desbloqueado_turno', 'trg_retenido_al_anular')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270504000100_arreglos_t3c.sql
"${PSQL[@]}" -d "$DB" -c "drop table public._prueba_t3c"
echo "→ W3c tareas de seguimiento comercial"
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set proximo_seguimiento = now() - interval '1 day', comercial_id = coalesce(comercial_id, (select id from public.usuarios where nombre = 'Isabel Paredes')) where id = (select id from public.cotizaciones where estado in ('borrador', 'pendiente_aprobacion', 'enviada') order by creado_en limit 1)"
"${PSQL[@]}" -d "$DB" -f migrations/20270505000100_tareas_w3c.sql
"${PSQL[@]}" -d "$DB" -f tests/215_tareas_w3c.sql
echo "→ ida y vuelta de la reversión de W3c (se detiene con tareas del equipo)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270505000100_tareas_w3c.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con tareas"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tareas_comerciales where origen <> 'cotizacion' or estado = 'hecha'"
"${PSQL[@]}" -d "$DB" -f revertir/20270505000100_tareas_w3c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.tareas_comerciales') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname like 'tarea%'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_trigger where tgname = 'tareas_desde_cotizacion'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270505000100_tareas_w3c.sql
echo "→ Sin alérgenos: los productos son para consumo animal"
"${PSQL[@]}" -d "$DB" -tA -c "select (select count(*) from public.productos where alergeno <> 'ninguno') || '/' || (select count(*) from public.limpiezas_alergeno) || '/' || (select count(*) from public.silos where admite_alergeno)" > /tmp/sin_alerg
"${PSQL[@]}" -d "$DB" -f migrations/20270506000100_sin_alergenos.sql
"${PSQL[@]}" -d "$DB" -f tests/216_sin_alergenos.sql
echo "→ ida y vuelta de la reversión (vuelven columnas, valores, limpiezas y funciones)"
"${PSQL[@]}" -d "$DB" -f revertir/20270506000100_sin_alergenos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select (select count(*) from public.productos where alergeno <> 'ninguno') || '/' || (select count(*) from public.limpiezas_alergeno) || '/' || (select count(*) from public.silos where admite_alergeno)" | grep -qx "$(cat /tmp/sin_alerg)"
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('alergeno_pendiente_linea', 'limpieza_alergeno_turno', 'registrar_limpieza_alergeno', 'guardar_paso_limpieza', 'guardar_sacos_retenidos', 'trg_retenido_al_anular')" | grep -qx 6
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.respaldo_alergenos') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270506000100_sin_alergenos.sql
echo "→ Código de lote con un solo formato (AAMMDD)"
"${PSQL[@]}" -d "$DB" -f migrations/20270507000100_codigo_lote_unico.sql
"${PSQL[@]}" -d "$DB" -f tests/217_codigo_lote_unico.sql
echo "→ ida y vuelta de la reversión (vuelven los formatos anteriores)"
"${PSQL[@]}" -d "$DB" -f revertir/20270507000100_codigo_lote_unico.sql
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%DDMMYY%' from pg_proc where proname = 'sugerir_codigo_recepcion'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270507000100_codigo_lote_unico.sql
echo "→ W4a PDF de la proforma (copia fija)"
"${PSQL[@]}" -d "$DB" -f migrations/20270508000100_proforma_pdf_w4a.sql
"${PSQL[@]}" -d "$DB" -f tests/218_proforma_pdf_w4a.sql
echo "→ ida y vuelta de la reversión de W4a (se detiene con PDF registrados)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270508000100_proforma_pdf_w4a.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con PDF"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.documentos_comerciales where tipo = 'proforma_emitida'"
"${PSQL[@]}" -d "$DB" -f revertir/20270508000100_proforma_pdf_w4a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname = 'registrar_proforma_emitida'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_constraintdef(oid) like '%proforma_emitida%' from pg_constraint where conname = 'documentos_comerciales_tipo_check'" | grep -qx f
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%proforma_emitida%' from pg_proc where proname = 'registrar_documento_cotizacion'" | grep -qx f
"${PSQL[@]}" -d "$DB" -f migrations/20270508000100_proforma_pdf_w4a.sql
echo "→ W4b proforma por WhatsApp (Acepto / Consulta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270509000100_proforma_whatsapp_w4b.sql
"${PSQL[@]}" -d "$DB" -f tests/219_proforma_whatsapp_w4b.sql
echo "→ ida y vuelta de la reversión de W4b (se detiene con envíos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270509000100_proforma_whatsapp_w4b.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con envíos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tareas_comerciales where origen = 'whatsapp'; update public.cotizaciones set aprobacion_tipo = 'telefono', aprobacion_nota = 'Prueba W4b' where aprobacion_tipo = 'whatsapp'; delete from public.cotizacion_envios_wa"
"${PSQL[@]}" -d "$DB" -f revertir/20270509000100_proforma_whatsapp_w4b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.cotizacion_envios_wa') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_trigger where tgname = 'wa_proforma_respuesta'" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_constraintdef(oid) like '%whatsapp%' from pg_constraint where conname = 'cotizaciones_aprobacion_tipo_check'" | grep -qx f
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%ya está registrado%' from pg_proc where proname = 'registrar_proforma_emitida'" | grep -qx f
"${PSQL[@]}" -d "$DB" -f migrations/20270509000100_proforma_whatsapp_w4b.sql
# Castigos con la tabla local de Santa Cruz: grado y peso líquido (prueba, reversión y vuelta).
"${PSQL[@]}" -d "$DB" -f migrations/20270515000100_castigos_santa_cruz.sql
"${PSQL[@]}" -d "$DB" -f tests/230_castigos_santa_cruz.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270515000100_castigos_santa_cruz.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('grado_recepcion', 'castigo_rubro', 'problemas_recepcion')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from information_schema.columns where table_name = 'recepciones_planta' and column_name in ('grado', 'decision')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%danado_pct%' and prosrc not like '%inmaduro%' from pg_proc where proname = 'registrar_entrada_recepcion'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270515000100_castigos_santa_cruz.sql
echo "→ W5a contrato con huella y firma de Reynales"
"${PSQL[@]}" -d "$DB" -f migrations/20270516000100_contrato_w5a.sql
"${PSQL[@]}" -d "$DB" -f tests/231_contrato_w5a.sql
echo "→ ida y vuelta de la reversión de W5a (se detiene con contratos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270516000100_contrato_w5a.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con contratos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.contratos"
"${PSQL[@]}" -d "$DB" -f revertir/20270516000100_contrato_w5a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.contratos') is null and to_regclass('public.firmantes_secretos') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('emitir_contrato', 'verificar_contrato')" | grep -qx 0
"${PSQL[@]}" -d "$DB" -f migrations/20270516000100_contrato_w5a.sql
echo "→ W5a.1 número del contrato como la proforma (140/26)"
"${PSQL[@]}" -d "$DB" -f migrations/20270517000100_contrato_numero.sql
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%c.anio % 100%' from pg_proc where proname = 'emitir_contrato'" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select lpad(140::text, 3, '0') || '/' || lpad((2026 % 100)::text, 2, '0') = '140/26' and lpad(7::text, 3, '0') || '/' || lpad((2030 % 100)::text, 2, '0') = '007/30'" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select has_function_privilege('authenticated', 'public.emitir_contrato(uuid, jsonb)', 'execute') and not has_function_privilege('anon', 'public.emitir_contrato(uuid, jsonb)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f revertir/20270517000100_contrato_numero.sql
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%c.anio % 100%' from pg_proc where proname = 'emitir_contrato'" | grep -qx f
"${PSQL[@]}" -d "$DB" -f migrations/20270517000100_contrato_numero.sql
echo "→ recepción: peso bruto máximo 70.000 kg"
"${PSQL[@]}" -d "$DB" -f migrations/20270518000100_recepcion_bruto_70000.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_entrada_recepcion','registrar_recepcion') and prosrc like '%v_bruto > 70000%' and prosrc like '%y 70.000 kg%' and prosrc not like '%60000%'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_constraintdef(oid) like '%70000%' from pg_constraint where conname = 'recepciones_planta_bruto_kg_check'" | grep -qx t
echo "→ ida y vuelta de la reversión (vuelve a 60.000 kg)"
"${PSQL[@]}" -d "$DB" -f revertir/20270518000100_recepcion_bruto_70000.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_entrada_recepcion','registrar_recepcion') and prosrc like '%v_bruto > 60000%' and prosrc like '%y 60.000 kg%'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -f migrations/20270518000100_recepcion_bruto_70000.sql
echo "→ W5b firma del cliente, papel y copia final"
"${PSQL[@]}" -d "$DB" -f migrations/20270519000100_contrato_w5b.sql
"${PSQL[@]}" -d "$DB" -f tests/232_contrato_w5b.sql
echo "→ ida y vuelta de la reversión de W5b (se detiene con firmas del cliente)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270519000100_contrato_w5b.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con firmas"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.contrato_firmas_cliente"
"${PSQL[@]}" -d "$DB" -f revertir/20270519000100_contrato_w5b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.contrato_enlaces') is null and not exists (select 1 from information_schema.columns where table_name = 'contratos' and column_name = 'firma_cliente_en')" | grep -qx t
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc not like '%from public.contratos%' from pg_proc where proname = 'cotizacion_requisitos_pedido'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270519000100_contrato_w5b.sql
echo "→ Centro de alarmas E1"
"${PSQL[@]}" -d "$DB" -f migrations/20270520000100_centro_alarmas.sql
"${PSQL[@]}" -d "$DB" -f tests/233_centro_alarmas.sql
echo "→ ida y vuelta de la reversión del centro de alarmas"
"${PSQL[@]}" -d "$DB" -f revertir/20270520000100_centro_alarmas.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.alarmas') is null and to_regclass('public.alarma_tipos') is null and not exists (select 1 from pg_proc where proname like 'alarma%')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270520000100_centro_alarmas.sql
echo "→ Centro de alarmas E2 (escalada, resumen, fuera de oficina, reglas)"
"${PSQL[@]}" -d "$DB" -f migrations/20270521000100_centro_alarmas_e2.sql
"${PSQL[@]}" -d "$DB" -f tests/234_centro_alarmas_e2.sql
echo "→ ida y vuelta de la reversión de E2 (vuelve a E1)"
"${PSQL[@]}" -d "$DB" -f revertir/20270521000100_centro_alarmas_e2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select (select count(*) from public.alarma_tipos) = 8 and to_regclass('public.alarma_resumenes') is null and exists (select 1 from pg_proc where proname = 'alarmas_sincronizar' and pronargs = 0)" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270521000100_centro_alarmas_e2.sql
echo "→ RR1 metas de recepción"
"${PSQL[@]}" -d "$DB" -f migrations/20270524000100_metas_recepcion.sql
"${PSQL[@]}" -d "$DB" -f tests/236_metas_recepcion.sql
echo "→ ida y vuelta de la reversión de metas de recepción"
"${PSQL[@]}" -d "$DB" -f revertir/20270524000100_metas_recepcion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select not exists (select 1 from pg_proc where proname in ('metas_recepcion','fijar_metas_recepcion')) and not exists (select 1 from public.configuracion where clave like 'meta_recepcion_%')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270524000100_metas_recepcion.sql
echo "→ Aflatoxinas de la soya: una muestra por lote y opcional (ida y vuelta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270525000100_aflatoxina_opcional.sql
"${PSQL[@]}" -d "$DB" -tA -c "select not exists (select 1 from public.productos where nombre = 'Soya en grano' and producto_base_id is null and muestreo_tres_etapas)" | grep -qx t
"${PSQL[@]}" -d "$DB" -f revertir/20270525000100_aflatoxina_opcional.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270525000100_aflatoxina_opcional.sql
echo "→ Parada con hora de inicio libre (ida y vuelta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270526000100_parada_inicio_libre.sql
"${PSQL[@]}" -d "$DB" -f tests/237_parada_inicio_libre.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270526000100_parada_inicio_libre.sql
"${PSQL[@]}" -d "$DB" -tA -c "select prosrc like '%antes de que se abriera%' from pg_proc where proname = 'validar_parada'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270526000100_parada_inicio_libre.sql
echo "→ Centro de alarmas E3 (avisos al celular, silencio, tiempo de respuesta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270527000100_centro_alarmas_e3.sql
"${PSQL[@]}" -d "$DB" -f tests/235_centro_alarmas_e3.sql
echo "→ ida y vuelta de la reversión de E3 (vuelve a E2)"
"${PSQL[@]}" -d "$DB" -f revertir/20270527000100_centro_alarmas_e3.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.alarma_push') is null and not exists (select 1 from pg_proc where proname = 'alarmas_en_silencio') and not (public.alarmas_campana() is not null and public.alarmas_campana() ? 'silencio')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270527000100_centro_alarmas_e3.sql
echo "→ WhatsApp P1 (solo lo que de verdad espera respuesta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270528000100_whatsapp_p1.sql
"${PSQL[@]}" -d "$DB" -f tests/238_whatsapp_p1.sql
echo "→ ida y vuelta de la reversión de P1"
"${PSQL[@]}" -d "$DB" -f revertir/20270528000100_whatsapp_p1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.wa_sin_respuesta') is null and not exists (select 1 from pg_proc where proname in ('wa_es_cierre','wa_no_requiere_respuesta','wa_proxima_apertura'))" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270528000100_whatsapp_p1.sql
echo "→ Lotes L1: control de ajustes (límite, aprobación, corregir movimiento)"
"${PSQL[@]}" -d "$DB" -f migrations/20270529000100_control_ajustes_lote.sql
"${PSQL[@]}" -d "$DB" -f tests/239_control_ajustes_lote.sql
echo "→ ida y vuelta de la reversión de L1 (las correcciones quedan como ajustes «otro» y en el respaldo)"
"${PSQL[@]}" -d "$DB" -f revertir/20270529000100_control_ajustes_lote.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.ajustes_lote_solicitudes') is null and not exists (select 1 from pg_proc where proname in ('corregir_movimiento_lote','aprobar_ajuste_lote')) and not exists (select 1 from public.movimientos_lote where tipo = 'correccion') and (select count(*) from public.respaldo_correcciones_lote_l1) >= 3" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270529000100_control_ajustes_lote.sql
echo "→ WhatsApp A1 (horario con almuerzo y análisis 24/7)"
"${PSQL[@]}" -d "$DB" -f migrations/20270530000100_whatsapp_a1.sql
"${PSQL[@]}" -d "$DB" -f tests/240_whatsapp_a1.sql
echo "→ ida y vuelta de la reversión de A1"
"${PSQL[@]}" -d "$DB" -f revertir/20270530000100_whatsapp_a1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.wa_analisis') is null and not exists (select 1 from pg_proc where proname in ('wa_tramos_horario','wa_analisis_tomar')) and public.minutos_laborales(('2026-12-07 11:00')::timestamp at time zone 'America/La_Paz', ('2026-12-07 15:00')::timestamp at time zone 'America/La_Paz') = 240" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270530000100_whatsapp_a1.sql
echo "→ Lotes L4: nave obligatoria al liberar"
"${PSQL[@]}" -d "$DB" -f migrations/20270531000100_nave_al_liberar.sql
"${PSQL[@]}" -d "$DB" -f tests/241_nave_al_liberar.sql
echo "→ ida y vuelta de la reversión de L4"
"${PSQL[@]}" -d "$DB" -f revertir/20270531000100_nave_al_liberar.sql
"${PSQL[@]}" -d "$DB" -tA -c "select exists (select 1 from pg_proc where proname = 'decidir_lote' and pronargs = 3) and not exists (select 1 from pg_proc where proname = 'decidir_lote' and pronargs = 4) and exists (select 1 from pg_proc where proname = 'reclasificar_lote' and pronargs = 4)" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270531000100_nave_al_liberar.sql
echo "→ WhatsApp A1b (fotos, PDF y audios en el análisis)"
"${PSQL[@]}" -d "$DB" -f migrations/20270601000100_whatsapp_a1b.sql
"${PSQL[@]}" -d "$DB" -f tests/242_whatsapp_a1b.sql
echo "→ ida y vuelta de la reversión de A1b"
"${PSQL[@]}" -d "$DB" -f revertir/20270601000100_whatsapp_a1b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select not exists (select 1 from information_schema.columns where table_name = 'wa_mensajes' and column_name in ('media_lectura','transcripcion')) and to_regproc('public.wa_mensaje_transcripcion') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270601000100_whatsapp_a1b.sql
echo "→ WhatsApp A1c (solo clientes, prospectos y sin clasificar)"
"${PSQL[@]}" -d "$DB" -f migrations/20270602000100_whatsapp_a1c.sql
"${PSQL[@]}" -d "$DB" -f tests/243_whatsapp_a1c.sql
echo "→ ida y vuelta de la reversión de A1c"
"${PSQL[@]}" -d "$DB" -f revertir/20270602000100_whatsapp_a1c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_functiondef('public.wa_analisis_candidatas'::regproc) like '%is distinct from ''interno''%'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270602000100_whatsapp_a1c.sql
echo "→ Aditivos sin certificado"
"${PSQL[@]}" -d "$DB" -f migrations/20270603000100_aditivo_sin_certificado.sql
"${PSQL[@]}" -d "$DB" -f tests/244_aditivo_sin_certificado.sql
echo "→ ida y vuelta de la reversión (aditivos sin certificado)"
"${PSQL[@]}" -d "$DB" -f revertir/20270603000100_aditivo_sin_certificado.sql
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_functiondef('public.requisitos_liberar(uuid)'::regprocedure) not like '%se libera sin certificado%'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270603000100_aditivo_sin_certificado.sql
echo "→ WhatsApp A2 (aviso urgente al celular)"
"${PSQL[@]}" -d "$DB" -f migrations/20270604000100_whatsapp_a2.sql
"${PSQL[@]}" -d "$DB" -f tests/245_whatsapp_a2.sql
echo "→ ida y vuelta de la reversión de A2"
"${PSQL[@]}" -d "$DB" -f revertir/20270604000100_whatsapp_a2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_urgentes_encolar') is null and not exists (select 1 from public.alarma_tipos where tipo = 'whatsapp_urgente') and pg_get_functiondef('public.alarmas_encolar_push'::regproc) not like '%whatsapp_urgente%'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270604000100_whatsapp_a2.sql
echo "→ WhatsApp A3 (resumen de la mañana)"
"${PSQL[@]}" -d "$DB" -f migrations/20270606000100_whatsapp_a3.sql
"${PSQL[@]}" -d "$DB" -f tests/246_whatsapp_a3.sql
echo "→ ida y vuelta de la reversión de A3"
"${PSQL[@]}" -d "$DB" -f revertir/20270606000100_whatsapp_a3.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_resumen_manana') is null and not exists (select 1 from public.alarma_tipos where tipo = 'whatsapp_resumen')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270606000100_whatsapp_a3.sql
echo "→ Corrección 1 (enviar a la persona correcta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270607000100_envio_persona_correcta.sql
"${PSQL[@]}" -d "$DB" -f tests/247_envio_persona_correcta.sql
echo "→ corrección única de teléfonos de contactos (con reporte)"
"${PSQL[@]}" -d "$DB" -f migrations/20270607000200_telefonos_contactos.sql
"${PSQL[@]}" -d "$DB" -f tests/248_telefonos_contactos.sql
echo "→ ida y vuelta de las reversiones de la Corrección 1"
"${PSQL[@]}" -d "$DB" -f revertir/20270607000200_telefonos_contactos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.contactos_telefono_correccion') is null and exists (select 1 from public.clientes_contactos where nombre = 'Sin código 247' and telefono = '76000250')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f revertir/20270607000100_envio_persona_correcta.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.contacto_telefono') is null and to_regproc('public.wa_contacto_agregar') is null and not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name = 'contacto_id')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270607000100_envio_persona_correcta.sql
echo "→ Corrección 2 (el seguimiento avanza solo)"
"${PSQL[@]}" -d "$DB" -f migrations/20270608000100_seguimiento_automatico.sql
"${PSQL[@]}" -d "$DB" -f tests/249_seguimiento_automatico.sql
echo "→ ida y vuelta de la reversión de la Corrección 2"
"${PSQL[@]}" -d "$DB" -f revertir/20270608000100_seguimiento_automatico.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.cotizacion_anular') is null and not exists (select 1 from information_schema.columns where table_name = 'tareas_comerciales' and column_name = 'tipo')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270608000100_seguimiento_automatico.sql
echo "→ Corrección 3 (aviso de lugar)"
"${PSQL[@]}" -d "$DB" -f migrations/20270609000100_aviso_lugar.sql
"${PSQL[@]}" -d "$DB" -f tests/250_aviso_lugar.sql
echo "→ ida y vuelta de la reversión de la Corrección 3"
"${PSQL[@]}" -d "$DB" -f revertir/20270609000100_aviso_lugar.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.cotizacion_lugar') is null and not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name = 'lugar_pedido')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270609000100_aviso_lugar.sql
echo "→ Programa · Entrega 1 (seguridad y peso real)"
"${PSQL[@]}" -d "$DB" -f migrations/20270610000100_programa_e1.sql
"${PSQL[@]}" -d "$DB" -f tests/251_programa_e1.sql
echo "→ ida y vuelta de la reversión de la Entrega 1 del Programa"
"${PSQL[@]}" -d "$DB" -f revertir/20270610000100_programa_e1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.cerrar_envio_peso_previsto') is null and not exists (select 1 from information_schema.columns where table_name = 'programa_envios' and column_name = 'cierre_previsto_en') and has_table_privilege('authenticated', 'public.asignaciones', 'UPDATE')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270610000100_programa_e1.sql
echo "→ Pedidos · Entrega 1 (ajustar y cerrar el pedido)"
"${PSQL[@]}" -d "$DB" -f migrations/20270611000100_pedidos_e1.sql
"${PSQL[@]}" -d "$DB" -f tests/252_pedidos_e1.sql
echo "→ ida y vuelta de la reversión de la Entrega 1 de Pedidos"
"${PSQL[@]}" -d "$DB" -f revertir/20270611000100_pedidos_e1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.ajustar_pedido') is null and to_regclass('public.cambios_pedido') is null and (select count(*) from pg_proc where proname = 'reprogramar_envio') = 1" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270611000100_pedidos_e1.sql
echo "→ Programa · Entrega 2 (semáforo confiable)"
"${PSQL[@]}" -d "$DB" -f migrations/20270612000100_programa_e2.sql
"${PSQL[@]}" -d "$DB" -f tests/253_programa_e2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select position('solo_clientes_propios' in prosrc) > 0 from pg_proc where proname = 'resumen_programa'" | grep -qx t
echo "→ ida y vuelta de la reversión de la Entrega 2 del Programa"
"${PSQL[@]}" -d "$DB" -f revertir/20270612000100_programa_e2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_function_result('public.cambiar_fecha_carga(uuid,date,text,text)'::regprocedure) = 'void' and position('solo_clientes_propios' in (select prosrc from pg_proc where proname = 'resumen_programa')) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270612000100_programa_e2.sql
echo "→ Bandeja v2 ordenada (transportista, vínculo con el catálogo, historial de la asignación automática)"
"${PSQL[@]}" -d "$DB" -f migrations/20270613000100_whatsapp_transportista.sql
"${PSQL[@]}" -d "$DB" -f tests/254_whatsapp_transportista.sql
echo "→ ida y vuelta de la reversión de la bandeja v2"
"${PSQL[@]}" -d "$DB" -f revertir/20270613000100_whatsapp_transportista.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_vincular_transportista') is null and not exists (select 1 from information_schema.columns where table_name = 'wa_conversaciones' and column_name = 'transportista_id') and (select tgattr::text <> '' from pg_trigger where tgname = 'wa_conversacion_despues')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270613000100_whatsapp_transportista.sql
echo "→ Programa · Entrega 3 (validaciones y cálculo)"
"${PSQL[@]}" -d "$DB" -f migrations/20270614000100_programa_e3.sql
"${PSQL[@]}" -d "$DB" -f tests/255_programa_e3.sql
echo "→ ida y vuelta de la reversión de la Entrega 3 del Programa"
"${PSQL[@]}" -d "$DB" -f revertir/20270614000100_programa_e3.sql
"${PSQL[@]}" -d "$DB" -tA -c "select public.camiones_estimados(150) = 5 and to_regprocedure('public.guardar_programa(uuid,jsonb)') is not null and to_regprocedure('public.guardar_programa(uuid,jsonb,timestamptz,text)') is null and to_regproc('public.ultimo_tramo_envio') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270614000100_programa_e3.sql
echo "→ Prioridad del pedido (M3: antes no se probaba)"
"${PSQL[@]}" -d "$DB" -f migrations/20270130000100_prioridad_pedido.sql
echo "→ Pedidos · Entrega 2 (tolerancia del pedido, orden de compra, cartera, validaciones)"
"${PSQL[@]}" -d "$DB" -f migrations/20270615000100_pedidos_e2.sql
"${PSQL[@]}" -d "$DB" -f tests/256_pedidos_e2.sql
echo "→ ida y vuelta de la reversión de la Entrega 2 de Pedidos"
"${PSQL[@]}" -d "$DB" -f revertir/20270615000100_pedidos_e2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.reasignar_cartera') is null and to_regproc('public.anotar_orden_compra') is null and not exists (select 1 from information_schema.columns where table_name = 'pedidos' and column_name = 'tolerancia_pct') and (select count(*) from pg_proc where proname = 'confirmar_pedido') = 1 and position('Prof.' in (select prosrc from pg_proc where proname = 'generar_pedido_cotizacion')) > 0 and position('1.03' in (select prosrc from pg_proc where proname = 'guardar_programa')) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270615000100_pedidos_e2.sql
echo "→ Misiones · Entrega M1 (seguridad e integridad)"
"${PSQL[@]}" -d "$DB" -f migrations/20270616000100_misiones_m1.sql
"${PSQL[@]}" -d "$DB" -f tests/257_misiones_m1.sql
echo "→ ida y vuelta de la reversión de la Entrega M1 de Misiones"
"${PSQL[@]}" -d "$DB" -f revertir/20270616000100_misiones_m1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.validar_mision_abierta') is null and to_regproc('public.consentimiento_viaje') is null and not exists (select 1 from information_schema.columns where table_name = 'misiones' and column_name in ('clave_alta', 'fuera_programa_motivo')) and position('consentimiento_viaje' in (select prosrc from pg_proc where proname = 'registrar_posiciones')) = 0 and has_column_privilege('authenticated', 'public.misiones', 'etapa', 'UPDATE')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270616000100_misiones_m1.sql
echo "→ Misiones · Entrega M2 (app del chofer confiable)"
"${PSQL[@]}" -d "$DB" -f migrations/20270618000100_misiones_m2.sql
"${PSQL[@]}" -d "$DB" -f tests/259_misiones_m2.sql
echo "→ ida y vuelta de la reversión de la Entrega M2 de Misiones"
"${PSQL[@]}" -d "$DB" -f revertir/20270618000100_misiones_m2.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.telefono_del_viaje') is null and to_regproc('public.aviso_cierre_viaje') is null and to_regprocedure('public.reportar_emergencia(uuid,text,double precision,double precision)') is not null and to_regprocedure('public.reportar_emergencia(uuid,text,double precision,double precision,integer)') is null and position('48 hours' in (select prosrc from pg_proc where proname = 'registrar_posiciones')) > 0 and has_function_privilege('authenticated', 'public.reportar_emergencia(uuid,text,double precision,double precision)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270618000100_misiones_m2.sql
echo "→ Misiones · Entrega M3a (transbordo confiable)"
"${PSQL[@]}" -d "$DB" -f migrations/20270619000100_misiones_m3a.sql
"${PSQL[@]}" -d "$DB" -f tests/260_misiones_m3a.sql
echo "→ ida y vuelta de la reversión de la Entrega M3a de Misiones"
"${PSQL[@]}" -d "$DB" -f revertir/20270619000100_misiones_m3a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.registrar_recepcion_despacho') is null and to_regproc('public.chofer_llegue_transbordo') is null and to_regproc('public.registrar_recepcion_transbordo') is null and not exists (select 1 from information_schema.columns where column_name in ('llegada_transbordo', 'precinto_estado', 'conforme_chofer')) and position('marque la novedad' in (select prosrc from pg_proc where proname = 'operador_registrar_recepcion')) > 0 and position('es_ultimo_tramo' in (select prosrc from pg_proc where proname = 'marcar_etapa_chofer')) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270619000100_misiones_m3a.sql
echo "→ WhatsApp avisos confiables (entrega 1)"
"${PSQL[@]}" -d "$DB" -f migrations/20270620000100_whatsapp_avisos_confiables.sql
"${PSQL[@]}" -d "$DB" -f tests/261_whatsapp_avisos_confiables.sql
echo "→ ida y vuelta de la reversión de la entrega 1"
"${PSQL[@]}" -d "$DB" -f revertir/20270620000100_whatsapp_avisos_confiables.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_ia_vigilar') is null and not exists (select 1 from public.alarma_tipos where tipo = 'whatsapp_ia_fallos') and pg_get_functiondef('public.alarmas_encolar_push'::regproc) not like '%wa_ia_vigilar%'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270620000100_whatsapp_avisos_confiables.sql
echo "→ Nuevo pedido · paso 2 (desde la cotización, presentación, vincular)"
"${PSQL[@]}" -d "$DB" -f migrations/20270623000100_pedidos_desde_cotizacion.sql
"${PSQL[@]}" -d "$DB" -f tests/263_pedidos_desde_cotizacion.sql
echo "→ ida y vuelta de la reversión del paso 2 de Nuevo pedido"
"${PSQL[@]}" -d "$DB" -f revertir/20270623000100_pedidos_desde_cotizacion.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.vincular_pedido_cotizacion') is null and to_regproc('public.presentacion_codigo') is null and to_regprocedure('public.generar_pedido_cotizacion(uuid)') is not null and to_regprocedure('public.generar_pedido_cotizacion(uuid,date)') is null and not exists (select 1 from information_schema.columns where table_name = 'pedidos' and column_name = 'presentacion') and has_function_privilege('authenticated', 'public.generar_pedido_cotizacion(uuid)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270623000100_pedidos_desde_cotizacion.sql
echo "→ WhatsApp bandeja v3 (sin dueño a la hora, chats de prueba)"
"${PSQL[@]}" -d "$DB" -f migrations/20270624000100_whatsapp_bandeja_v3.sql
"${PSQL[@]}" -d "$DB" -f tests/264_whatsapp_bandeja_v3.sql
echo "→ ida y vuelta de la reversión de la bandeja v3"
"${PSQL[@]}" -d "$DB" -f revertir/20270624000100_whatsapp_bandeja_v3.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_es_prueba') is null and (select valor #>> '{}' from public.configuracion where clave = 'whatsapp_escalar_min') = '30' and position('wa_suplente_del_dia' in pg_get_functiondef('public.wa_escalada_destinos(uuid,numeric,timestamptz)'::regprocedure)) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270624000100_whatsapp_bandeja_v3.sql
echo "→ Producción · Turnos: diferencia, aprobar con motivo, Corregir e historial"
"${PSQL[@]}" -d "$DB" -f migrations/20270630000100_turnos_aprobacion_motivo.sql
"${PSQL[@]}" -d "$DB" -f tests/265_turnos_aprobacion_motivo.sql
echo "→ ida y vuelta de la reversión de Turnos v3"
"${PSQL[@]}" -d "$DB" -f revertir/20270630000100_turnos_aprobacion_motivo.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.diferencia_turno') is null and to_regclass('public.turnos_historial') is null and to_regprocedure('public.aprobar_turno(uuid)') is not null and to_regprocedure('public.aprobar_turno(uuid,text)') is null and not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'motivo_aprobacion') and position('gerencia' in (select prosrc from pg_proc where proname = 'reabrir_turno')) > 0 and has_function_privilege('authenticated', 'public.aprobar_turno(uuid)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270630000100_turnos_aprobacion_motivo.sql
echo "→ WhatsApp entrega 2 «limpieza» (horario único, reintentos, no comerciales, gasto real)"
"${PSQL[@]}" -d "$DB" -f migrations/20270701000100_whatsapp_limpieza.sql
"${PSQL[@]}" -d "$DB" -f tests/269_whatsapp_limpieza.sql
echo "→ ida y vuelta de la reversión de la entrega 2"
"${PSQL[@]}" -d "$DB" -f revertir/20270701000100_whatsapp_limpieza.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.wa_analisis_reintentar') is null and to_regproc('public.wa_horario_texto') is null and to_regprocedure('public.wa_analisis_error(uuid,text,integer,integer)') is not null and to_regprocedure('public.wa_mensaje_transcripcion(uuid,text,text)') is not null and not exists (select 1 from information_schema.columns where table_name = 'wa_mensajes' and column_name = 'transcripcion_costo_usd') and has_function_privilege('authenticated', 'public.wa_guardar_reglas(jsonb,integer,integer,uuid,text,boolean)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270701000100_whatsapp_limpieza.sql
echo "→ Reportes R1 (comercial solo sus clientes, llegada al transbordo, OTIF al cumplirse el envío)"
"${PSQL[@]}" -d "$DB" -f migrations/20270628000100_reportes_r1.sql
"${PSQL[@]}" -d "$DB" -f tests/268_reportes_r1.sql
echo "→ ida y vuelta de la reversión de Reportes R1"
"${PSQL[@]}" -d "$DB" -f revertir/20270628000100_reportes_r1.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270628000100_reportes_r1.sql
echo "→ Reportes R2a (salida, frontera, llegada estimada, toneladas comprometidas, expediente, costo por salida)"
"${PSQL[@]}" -d "$DB" -f migrations/20270706000100_reportes_r2a.sql
"${PSQL[@]}" -d "$DB" -f tests/274_reportes_r2a.sql
echo "→ ida y vuelta de la reversión de Reportes R2a"
"${PSQL[@]}" -d "$DB" -f revertir/20270706000100_reportes_r2a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.salida_camion') is null and to_regproc('public.eta_al_salir') is null and not exists (select 1 from pg_trigger where tgname = 'asignaciones_eta_al_salir') and position('salida_camion' in (select prosrc from pg_proc where proname = 'reporte_costos')) = 0 and has_function_privilege('authenticated', 'public.reporte_costos(date,date)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270706000100_reportes_r2a.sql
echo "→ Reportes R2b (causa con responsable, exclusiones de gerencia, punto de medición)"
"${PSQL[@]}" -d "$DB" -f migrations/20270707000100_reportes_r2b.sql
"${PSQL[@]}" -d "$DB" -f tests/275_reportes_r2b.sql
echo "→ ida y vuelta de la reversión de Reportes R2b"
"${PSQL[@]}" -d "$DB" -f revertir/20270707000100_reportes_r2b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.causas_falla') is null and to_regproc('public.fijar_punto_medicion') is null and not exists (select 1 from information_schema.columns where table_name = 'pedidos' and column_name = 'punto_medicion') and position('punto_medicion' in (select prosrc from pg_proc where proname = 'reporte_cumplimiento')) = 0 and position('salida_camion' in (select prosrc from pg_proc where proname = 'reporte_cumplimiento')) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270707000100_reportes_r2b.sql
echo "→ Reportes R3a (responsable de la novedad, llegada estimada al transbordo, costo por tramo)"
"${PSQL[@]}" -d "$DB" -f migrations/20270712000100_reportes_r3a.sql
"${PSQL[@]}" -d "$DB" -f tests/279_reportes_r3a.sql
echo "→ ida y vuelta de la reversión de Reportes R3a"
"${PSQL[@]}" -d "$DB" -f revertir/20270712000100_reportes_r3a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.responsables_novedad') is null and to_regproc('public.novedades_entrega') is null and position('tramo_destino' in (select prosrc from pg_proc where proname = 'viajes_costos')) = 0 and position('ultimo_tramo' in (select prosrc from pg_proc where proname = 'trg_eta_al_salir')) > 0 and has_function_privilege('authenticated', 'public.viajes_costos(date,date,uuid,text)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270712000100_reportes_r3a.sql
echo "→ Control de despacho · Entrega 1 (envío completo, dividir envío, solicitud automática)"
"${PSQL[@]}" -d "$DB" -f migrations/20270703000100_control_despacho_e1.sql
"${PSQL[@]}" -d "$DB" -f tests/271_control_despacho_e1.sql
echo "→ ida y vuelta de la reversión de la Entrega 1 de Control de despacho"
"${PSQL[@]}" -d "$DB" -f revertir/20270703000100_control_despacho_e1.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.dividir_envio') is null and to_regproc('public.envios_con_cupo') is null and to_regprocedure('public.agregar_camion_solicitud(uuid,uuid,uuid)') is not null and to_regprocedure('public.agregar_camion_solicitud(uuid,uuid,uuid,text)') is null and not exists (select 1 from pg_trigger where tgname in ('asignaciones_envio_completo', 'asignaciones_solicitud_auto')) and has_function_privilege('authenticated', 'public.agregar_camion_solicitud(uuid,uuid,uuid)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270703000100_control_despacho_e1.sql
echo "→ Nuevo pedido · paso 3 (feriados por país, días de recepción, días de viaje, plazo)"
"${PSQL[@]}" -d "$DB" -f migrations/20270625000100_pedidos_calendario.sql
"${PSQL[@]}" -d "$DB" -f tests/266_pedidos_calendario.sql
echo "→ ida y vuelta de la reversión del paso 3 de Nuevo pedido"
"${PSQL[@]}" -d "$DB" -f revertir/20270625000100_pedidos_calendario.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.plazo_pedido') is null and to_regprocedure('public.fijar_feriado(date,text,boolean)') is not null and not exists (select 1 from information_schema.columns where (table_name, column_name) in (('feriados','pais'),('clientes','dias_recepcion'),('rutas','dias_transito'))) and position('pais' in (select prosrc from pg_proc where proname = 'sumar_dias_habiles')) = 0 and has_function_privilege('authenticated', 'public.fijar_feriado(date,text,boolean)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270625000100_pedidos_calendario.sql
echo "→ Recepción: peso bruto máximo 75.000 kg (ida y vuelta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270704000100_recepcion_bruto_75000.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_entrada_recepcion','registrar_recepcion') and prosrc like '%v_bruto > 75000%' and prosrc like '%y 75.000 kg%' and prosrc not like '%70000%'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -tA -c "select pg_get_constraintdef(oid) like '%75000%' from pg_constraint where conname = 'recepciones_planta_bruto_kg_check'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f revertir/20270704000100_recepcion_bruto_75000.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from pg_proc where proname in ('registrar_entrada_recepcion','registrar_recepcion') and prosrc like '%v_bruto > 70000%'" | grep -qx 2
"${PSQL[@]}" -d "$DB" -f migrations/20270704000100_recepcion_bruto_75000.sql
echo "→ Misiones · Entrega M3b (cambiar chofer y pasar la carga a otro camión)"
"${PSQL[@]}" -d "$DB" -f migrations/20270702000100_misiones_m3b.sql
"${PSQL[@]}" -d "$DB" -f tests/270_misiones_m3b.sql
echo "→ ida y vuelta de la reversión de la Entrega M3b de Misiones"
"${PSQL[@]}" -d "$DB" -f revertir/20270702000100_misiones_m3b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regproc('public.cambiar_camion') is null and to_regclass('public.cambios_camion') is null and position('cambio_del_telefono' in (select prosrc from pg_proc where proname = 'registrar_posiciones')) = 0 and position('cambios_camion' in (select prosrc from pg_proc where proname = 'precintos_camion')) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270702000100_misiones_m3b.sql
echo "→ Comercial · Compradores del Perú F1a (todas las aduanas, lista, ficha, oportunidades)"
"${PSQL[@]}" -d "$DB" -f migrations/20270705000100_compradores_f1a.sql
"${PSQL[@]}" -d "$DB" -f tests/272_compradores_f1a.sql
echo "→ ida y vuelta de la reversión de Compradores F1a"
"${PSQL[@]}" -d "$DB" -f revertir/20270705000100_compradores_f1a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.mercado_oportunidades') is null and to_regproc('public.mercado_compradores') is null and to_regproc('public.mercado_ruc') is null and (select valor #>> '{0}' from public.configuracion where clave = 'mercado_aduanas') = '262' and not exists (select 1 from public.mercado_importaciones where aduana <> '262') and position('aduana = ''262''' in pg_get_functiondef('public.mercado_resumen(integer)'::regprocedure)) = 0 and position('mercado_detectar' in pg_get_functiondef('public.mercado_terminar_carga_inicial()'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.mercado_resumen(integer)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270705000100_compradores_f1a.sql
echo "→ Misiones · Entrega M3c (bloqueos de ruta)"
"${PSQL[@]}" -d "$DB" -f migrations/20270710000100_misiones_m3c.sql
"${PSQL[@]}" -d "$DB" -f tests/277_misiones_m3c.sql
echo "→ ida y vuelta de la reversión de la Entrega M3c de Misiones"
"${PSQL[@]}" -d "$DB" -f revertir/20270710000100_misiones_m3c.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.bloqueos') is null and to_regproc('public.alarmas_fuentes_base') is null and to_regproc('public.alarmas_fuentes') is not null and position('bloqueo_id' in (select prosrc from pg_proc where proname = 'trg_alerta_desvio')) = 0 and position('bloqueo_id' in (select prosrc from pg_proc where proname = 'revisar_sin_contacto')) = 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270710000100_misiones_m3c.sql
echo "→ Reportes R3b (eventos y liquidación de transportistas)"
"${PSQL[@]}" -d "$DB" -f migrations/20270713000100_reportes_r3b.sql
"${PSQL[@]}" -d "$DB" -f tests/280_reportes_r3b.sql
echo "→ ida y vuelta de la reversión de Reportes R3b"
"${PSQL[@]}" -d "$DB" -f revertir/20270713000100_reportes_r3b.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.reglas_liquidacion') is null and to_regclass('public.eventos_liquidacion') is null and to_regproc('public.eventos_transportistas') is null and to_regproc('public.fijar_regla_liquidacion') is null" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270713000100_reportes_r3b.sql
echo "→ Mercado · más productos vigilados (torta, aceites, maní, ajonjolí, chía, porotos)"
"${PSQL[@]}" -d "$DB" -f migrations/20270711000100_mercado_productos.sql
"${PSQL[@]}" -d "$DB" -f tests/278_mercado_productos.sql
echo "→ ida y vuelta de la reversión de productos vigilados"
"${PSQL[@]}" -d "$DB" -f revertir/20270711000100_mercado_productos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select (select count(*) from public.mercado_subpartidas) = 2 and to_regproc('public.mercado_precio_valido') is null and to_regprocedure('public.mercado_resumen(integer)') is not null and to_regprocedure('public.mercado_resumen(integer,boolean)') is null and position('150 and 1500' in pg_get_functiondef('public.mercado_compradores_filas(text,text,date,date)'::regprocedure)) > 0 and has_function_privilege('authenticated', 'public.mercado_resumen(integer)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270711000100_mercado_productos.sql
echo "→ Compradores · periodo de semanas completas y tendencia dentro del periodo"
"${PSQL[@]}" -d "$DB" -f migrations/20270714000100_compradores_periodo.sql
"${PSQL[@]}" -d "$DB" -f tests/281_compradores_periodo.sql
echo "→ ida y vuelta de la reversión del periodo de Compradores"
"${PSQL[@]}" -d "$DB" -f revertir/20270714000100_compradores_periodo.sql
"${PSQL[@]}" -d "$DB" -tA -c "select position('p_hasta - 59 and p_hasta - 30' in pg_get_functiondef('public.mercado_compradores_filas(text,text,date,date)'::regprocedure)) > 0 and position('7 * p_semanas - 1' in pg_get_functiondef('public.mercado_compradores(text,text,integer)'::regprocedure)) > 0 and has_function_privilege('authenticated', 'public.mercado_compradores(text,text,integer)', 'execute') and not has_function_privilege('anon', 'public.mercado_comprador(text,text,integer)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270714000100_compradores_periodo.sql
echo "→ Compradores · aceite de maní y oportunidades solo en lo que vendemos"
"${PSQL[@]}" -d "$DB" -c "insert into public.mercado_oportunidades (tipo, ruc, importador, subpartida, semana, detalle) values ('crece', '20888888282', 'AJONJOLI SAC', '1207409000', current_date, 'siembra 282')"
"${PSQL[@]}" -d "$DB" -f migrations/20270715000100_compradores_vendemos.sql
"${PSQL[@]}" -d "$DB" -f tests/282_compradores_vendemos.sql
echo "→ ida y vuelta de la reversión de «vendemos»"
"${PSQL[@]}" -d "$DB" -f revertir/20270715000100_compradores_vendemos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select not exists (select 1 from information_schema.columns where table_name = 'mercado_subpartidas' and column_name = 'vendemos') and not exists (select 1 from public.mercado_subpartidas where subpartida like '1508%') and position('Primera compra registrada' in pg_get_functiondef('public.mercado_detectar_oportunidades()'::regprocedure)) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270715000100_compradores_vendemos.sql
echo "→ C0 · el análisis de la IA cubre todos los productos (resumen por producto, costo, comparación de modelos)"
"${PSQL[@]}" -d "$DB" -f migrations/20270827000300_mercado_analisis_productos.sql
"${PSQL[@]}" -d "$DB" -f tests/329_mercado_analisis_productos.sql
echo "→ ida y vuelta de la reversión del análisis por producto"
"${PSQL[@]}" -d "$DB" -f revertir/20270827000300_mercado_analisis_productos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regprocedure('public.mercado_resumen_productos(integer, date)') is null and to_regprocedure('public.mercado_reservar_comparacion(text, text, integer)') is null and to_regclass('public.mercado_comparaciones_modelos') is null and to_regprocedure('public.mercado_resumen(integer, boolean, date)') is null and to_regprocedure('public.mercado_resumen(integer, boolean)') is not null and has_function_privilege('authenticated', 'public.mercado_resumen(integer, boolean)', 'execute') and not exists (select 1 from information_schema.columns where (table_name = 'mercado_analisis' and column_name in ('productos', 'costo_usd', 'costo_completo', 'costo_detalle', 'prueba_grupo')) or (table_name = 'mercado_subpartidas' and column_name = 'en_analisis_productos')) and (select count(*) from public.mercado_subpartidas where en_analisis) = 2 and position('costo_usd' in pg_get_functiondef('public.mercado_guardar_analisis(jsonb)'::regprocedure)) = 0 and not has_function_privilege('authenticated', 'public.mercado_guardar_analisis(jsonb)', 'execute')" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270827000300_mercado_analisis_productos.sql
echo "→ Turnos · plazo de 24 h, turno atrasado y Corregir para producción"
"${PSQL[@]}" -d "$DB" -f migrations/20270720000100_turnos_plazo_24h.sql
"${PSQL[@]}" -d "$DB" -f tests/287_turnos_plazo_24h.sql
echo "→ ida y vuelta de la reversión del plazo de 24 h"
"${PSQL[@]}" -d "$DB" -f revertir/20270720000100_turnos_plazo_24h.sql
"${PSQL[@]}" -d "$DB" -tA -c "select not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'registro_tardio') and exists (select 1 from pg_proc where proname = 'abrir_turno' and pronargs = 7)" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270720000100_turnos_plazo_24h.sql
echo "→ Mermas M1 · tres grupos fijos por motivo"
"${PSQL[@]}" -d "$DB" -f migrations/20270721000100_mermas_m1_grupos.sql
"${PSQL[@]}" -d "$DB" -f tests/288_mermas_m1_grupos.sql
echo "→ ida y vuelta de la reversión de mermas M1"
"${PSQL[@]}" -d "$DB" -f revertir/20270721000100_mermas_m1_grupos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.mermas_m1_respaldo') is null and exists (select 1 from public.motivos_planta where tipo = 'merma' and nombre = 'Polvo' and destino = 'descarte') and not exists (select 1 from public.eventos_turno where destino in ('his_ext', 'partido')) and position('alimento_animal' in pg_get_functiondef('public.registrar_evento_turno(uuid, jsonb)'::regprocedure)) > 0" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270721000100_mermas_m1_grupos.sql
echo "→ Mermas M2 · lo aprovechado entra a su silo como lote"
"${PSQL[@]}" -d "$DB" -f migrations/20270722000100_mermas_m2_silos.sql
"${PSQL[@]}" -d "$DB" -f tests/289_mermas_m2_silos.sql
echo "→ ida y vuelta de la reversión de mermas M2"
"${PSQL[@]}" -d "$DB" -f revertir/20270722000100_mermas_m2_silos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regprocedure('public.merma_a_silo(public.turnos_planta, public.motivos_planta, numeric, uuid)') is null and not exists (select 1 from information_schema.columns where table_name = 'motivos_planta' and column_name = 'silo_id') and not exists (select 1 from public.silos where codigo in ('HIS-01', 'DES-01')) and not exists (select 1 from public.eventos_turno where tipo = 'merma' and lote_id is not null) and to_regclass('public.mermas_m2_respaldo') is null and (select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo') = 'his_ext'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270722000100_mermas_m2_silos.sql
"${PSQL[@]}" -d "$DB" -tA -c "select count(*) from public.lotes_producidos l join public.silos s on s.id = l.silo_id join public.turnos_planta t on t.id = l.turno_id join public.lineas_planta li on li.id = t.linea_id where s.codigo = 'HIS-01' and li.codigo = 't_dos_ocho_nueve' and l.saldo_kg = 200" | grep -qx 1
echo "→ Cobranzas C1a · cuentas bancarias, cuotas del pedido, abonos y ajustes"
"${PSQL[@]}" -d "$DB" -f migrations/20270723000100_cobranzas_c1a.sql
"${PSQL[@]}" -d "$DB" -f tests/290_cobranzas_c1a.sql
echo "→ ida y vuelta de la reversión de Cobranzas C1a (se detiene si hay datos de cobranza)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270723000100_cobranzas_c1a.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cxc_bitacora" -c "delete from public.cxc_aplicaciones" -c "delete from public.cxc_ajustes" -c "delete from public.cxc_abonos" -c "delete from public.cxc_cuotas" -c "update public.usuarios set perfiles = '{gerencia}' where 'tesoreria' = any(perfiles)" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270723000100_cobranzas_c1a.sql
"${PSQL[@]}" -d "$DB" -tA -c "select to_regclass('public.cxc_abonos') is null and to_regclass('public.cuentas_bancarias') is null and to_regprocedure('public.gestiona_cobranzas()') is null and pg_get_constraintdef((select oid from pg_constraint where conname = 'usuarios_perfiles_validos')) not like '%tesoreria%'" | grep -qx t
"${PSQL[@]}" -d "$DB" -f migrations/20270723000100_cobranzas_c1a.sql
# Turno atrasado recién terminado sin «recibo la línea»: aplicar, probar, revertir (vuelve a pedir la casilla) y reaplicar.
"${PSQL[@]}" -d "$DB" -f migrations/20270724000100_turnos_atrasado_recibe.sql
"${PSQL[@]}" -d "$DB" -f tests/291_turnos_atrasado_recibe.sql
"${PSQL[@]}" -d "$DB" -f revertir/20270724000100_turnos_atrasado_recibe.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('v_motivo is not null and now() > v_fin' in pg_get_functiondef('public.abrir_turno(uuid,uuid,date,uuid,text,jsonb,boolean,text)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró abrir_turno"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270724000100_turnos_atrasado_recibe.sql
# Cobranzas R1 (seguridad y cifras): aplicar, probar, revertir (vuelven las funciones de C1a) y reaplicar.
echo "→ Cobranzas R1 · seguridad y cifras"
"${PSQL[@]}" -d "$DB" -f migrations/20270725000100_cobranzas_r1.sql
"${PSQL[@]}" -d "$DB" -f tests/292_cobranzas_r1.sql
echo "→ ida y vuelta de la reversión de Cobranzas R1"
"${PSQL[@]}" -d "$DB" -f revertir/20270725000100_cobranzas_r1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cxc_consumo(numeric,text,text,numeric)') is null and position('por_confirmar' in pg_get_functiondef('public.semaforo_pago_pedido(uuid)'::regprocedure)) = 0 and position('c.comercial_id is null' in pg_get_functiondef('public.ve_cobranzas(uuid)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró Cobranzas C1a"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270725000100_cobranzas_r1.sql
# Cobranzas R2 (pedidos y cuotas unidos): aplicar, probar, revertir (vuelven los disparadores de R1) y reaplicar.
echo "→ Cobranzas R2 · pedidos y cuotas siempre unidos"
"${PSQL[@]}" -d "$DB" -f migrations/20270726000100_cobranzas_r2.sql
"${PSQL[@]}" -d "$DB" -f tests/293_cobranzas_r2.sql
echo "→ ida y vuelta de la reversión de Cobranzas R2"
"${PSQL[@]}" -d "$DB" -f revertir/20270726000100_cobranzas_r2.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cxc_cuadrar_pedido(uuid)') is null and to_regprocedure('public.cxc_valor_pedido(uuid)') is null and exists (select 1 from pg_trigger where tgname = 'cxc_pedido_confirmado') and not exists (select 1 from pg_trigger where tgname = 'cxc_pedido_cambio')" | grep -qx t || { echo "FALLÓ: la reversión no restauró Cobranzas R1"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270726000100_cobranzas_r2.sql
# Seguridad de funciones: permisos como en producción, aplicar, probar (sesión anónima vs personal), revertir y reaplicar.
echo "→ Seguridad de funciones · sesión anónima sin acceso a funciones internas"
"${PSQL[@]}" -d "$DB" -f tests/294_pre_permisos_produccion.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270727000100_seguridad_funciones.sql
"${PSQL[@]}" -d "$DB" -f tests/294_seguridad_funciones.sql
echo "→ ida y vuelta de la reversión de la seguridad de funciones"
"${PSQL[@]}" -d "$DB" -f revertir/20270727000100_seguridad_funciones.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.exigir_permiso(boolean,text)') is null and has_function_privilege('authenticated', 'public.wa_unir_por_contacto(uuid)', 'execute') and position('exigir_permiso' in pg_get_functiondef('public.config_comercial(text)'::regprocedure)) = 0 and position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) = 0 and (select qual from pg_policies where policyname = 'contrato_reglas_leer') = 'true'" | grep -qx t || { echo "FALLÓ: la reversión no restauró las funciones"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270727000100_seguridad_funciones.sql
"${PSQL[@]}" -d "$DB" -f tests/294_seguridad_funciones.sql > /dev/null
# Corrección: en producción wa_avisos_estado() tiene saltos \r\n y quedó sin control; se reproduce y se corrige.
echo "→ Seguridad · wa_avisos_estado con saltos de línea de Windows"
"${PSQL[@]}" -d "$DB" -f tests/295_pre_wa_avisos_crlf.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270728000100_seguridad_wa_avisos.sql
"${PSQL[@]}" -d "$DB" -f tests/295_seguridad_wa_avisos.sql
"${PSQL[@]}" -d "$DB" -f tests/294_seguridad_funciones.sql > /dev/null
echo "→ ida y vuelta de la reversión de wa_avisos_estado"
"${PSQL[@]}" -d "$DB" -f revertir/20270728000100_seguridad_wa_avisos.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó el control"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270728000100_seguridad_wa_avisos.sql
"${PSQL[@]}" -d "$DB" -f tests/295_seguridad_wa_avisos.sql > /dev/null
# (incluido cerrar ese camión antiguo en la salida), se revierte y se reaplica.
echo "→ C2 · recepción de grano: decisión antes de descargar"
"${PSQL[@]}" -d "$DB" -f tests/297_pre_recepcion_antigua.sql
"${PSQL[@]}" -d "$DB" -f migrations/20270730000100_recepcion_decision_entrada.sql
"${PSQL[@]}" -d "$DB" -f tests/297_recepcion_decision_entrada.sql
echo "→ ida y vuelta de la reversión de la decisión antes de descargar"
"${PSQL[@]}" -d "$DB" -f revertir/20270730000100_recepcion_decision_entrada.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cambiar_decision_recepcion(uuid,text,text)') is null and position('v_rechaza' in pg_get_functiondef('public.registrar_entrada_recepcion(jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró la recepción"; exit 1; }
# La reversión no borra el historial, las columnas de la decisión ni los rechazados sin silo.
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.recepciones_decisiones') is not null and (select count(*) > 0 from public.recepciones_decisiones) and exists (select 1 from public.recepciones_planta where silo_id is null and estado = 'rechazada') and exists (select 1 from pg_attribute where attrelid = 'public.recepciones_planta'::regclass and attname = 'decision_momento' and not attisdropped)" | grep -qx t || { echo "FALLÓ: la reversión borró datos de la decisión"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270730000100_recepcion_decision_entrada.sql
# C5 · cierre del turno con identificador (cola sin señal): aplicar, probar, revertir y reaplicar.
echo "→ C5 · cierre del turno sin duplicar al reintentar"
"${PSQL[@]}" -d "$DB" -f migrations/20270731000100_cierre_turno_uid.sql
"${PSQL[@]}" -d "$DB" -f tests/298_cierre_turno_uid.sql
echo "→ ida y vuelta de la reversión del cierre con identificador"
"${PSQL[@]}" -d "$DB" -f revertir/20270731000100_cierre_turno_uid.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cerrar_turno(uuid,uuid,text,text,jsonb)') is not null and to_regprocedure('public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'cierre_uid')" | grep -qx t || { echo "FALLÓ: la reversión no restauró cerrar_turno"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270731000100_cierre_turno_uid.sql
# Llegada estimada (C6): aplicar, probar (mismos km que la ficha, quién ve qué), revertir y reaplicar.
echo "→ Llegada estimada · datos para todas las pantallas en una sola consulta"
"${PSQL[@]}" -d "$DB" -f migrations/20270801000100_llegada_estimada.sql
"${PSQL[@]}" -d "$DB" -f tests/299_llegada_estimada.sql
echo "→ ida y vuelta de la reversión de la llegada estimada"
"${PSQL[@]}" -d "$DB" -f revertir/20270801000100_llegada_estimada.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.llegada_estimada_datos(uuid[],boolean)') is null" | grep -qx t || { echo "FALLÓ: la reversión no quitó llegada_estimada_datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270801000100_llegada_estimada.sql
# C2 · Recepción: decidir antes de descargar. Un camión entra como antes (sin decisión), se aplica, se prueba
# Clientes de cualquier país: aplicar, probar, la reversión se niega con un cliente de Colombia, revertir y reaplicar.
echo "→ Clientes de cualquier país"
"${PSQL[@]}" -d "$DB" -f migrations/20270802000100_cliente_cualquier_pais.sql
"${PSQL[@]}" -d "$DB" -f tests/300_cliente_cualquier_pais.sql
echo "→ la reversión se niega si hay clientes de otros países"
"${PSQL[@]}" -d "$DB" -c "insert into public.clientes (razon_social, pais) values ('Cliente CO 300', 'CO')" >/dev/null
! "${PSQL[@]}" -d "$DB" -f revertir/20270802000100_cliente_cualquier_pais.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "delete from public.clientes where razon_social = 'Cliente CO 300'" >/dev/null
echo "→ ida y vuelta de la reversión de clientes de cualquier país"
"${PSQL[@]}" -d "$DB" -f revertir/20270802000100_cliente_cualquier_pais.sql
"${PSQL[@]}" -d "$DB" -tAc "select pg_get_constraintdef(oid) like '%''CL''%' from pg_constraint where conname = 'clientes_pais_check'" | grep -qx t || { echo "FALLÓ: la reversión no restauró la regla del país"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270802000100_cliente_cualquier_pais.sql
# C1 · Piso también en bolivianos: aplicar, probar, revertir (vuelve el piso solo en USD) y reaplicar.
echo "→ C1 · precio piso también en bolivianos"
"${PSQL[@]}" -d "$DB" -f migrations/20270729000100_piso_bolivianos.sql
"${PSQL[@]}" -d "$DB" -f tests/296_piso_bolivianos.sql
echo "→ ida y vuelta de la reversión del piso en bolivianos"
"${PSQL[@]}" -d "$DB" -f revertir/20270729000100_piso_bolivianos.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('SIN_TC' in pg_get_functiondef('public.emitir_cotizacion(uuid,text)'::regprocedure)) = 0 and position('when c.moneda = ''USD'' then' in pg_get_functiondef('public.fijar_emision_cotizacion(uuid)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró la emisión"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270729000100_piso_bolivianos.sql
# Cobranzas R4 (tesorería): aplicar, probar, la reversión se niega con datos de R4, revertir y reaplicar.
echo "→ Cobranzas R4 · tesorería y cierre de mes"
"${PSQL[@]}" -d "$DB" -f migrations/20270803000100_cobranzas_r4.sql
"${PSQL[@]}" -d "$DB" -f tests/301_cobranzas_r4.sql
echo "→ la reversión de Cobranzas R4 se niega si hay meses cerrados"
"${PSQL[@]}" -d "$DB" -c "insert into public.cxc_meses (mes) values ('2020-01-01')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20270803000100_cobranzas_r4.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cxc_meses" >/dev/null
echo "→ ida y vuelta de la reversión de Cobranzas R4"
"${PSQL[@]}" -d "$DB" -f revertir/20270803000100_cobranzas_r4.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cxc_meses') is null and to_regprocedure('public.rechazar_abono(uuid,text)') is null and pg_get_constraintdef((select oid from pg_constraint where conname = 'cxc_abonos_estado_check')) not like '%rechazado%' and position('rechazado' in pg_get_functiondef('public.registrar_abono(jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró Cobranzas R2"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270803000100_cobranzas_r4.sql
# Ubicaciones de cualquier país: aplicar, probar, la reversión se niega con un destino en Colombia, revertir y reaplicar.
echo "→ Ubicaciones de cualquier país"
"${PSQL[@]}" -d "$DB" -f migrations/20270804000100_ubicacion_cualquier_pais.sql
"${PSQL[@]}" -d "$DB" -f tests/301_ubicacion_cualquier_pais.sql
echo "→ la reversión se niega si hay ubicaciones de otros países"
"${PSQL[@]}" -d "$DB" -c "insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Buenaventura CO 301', 'Buenaventura', 'CO', 'destino', 3.88, -77.03, 2000)" >/dev/null
! "${PSQL[@]}" -d "$DB" -f revertir/20270804000100_ubicacion_cualquier_pais.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "delete from public.ubicaciones where nombre = 'Buenaventura CO 301'" >/dev/null
echo "→ ida y vuelta de la reversión de ubicaciones de cualquier país"
MD5_SEGUIMIENTO=$("${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.seguimiento_publico(text)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f revertir/20270804000100_ubicacion_cualquier_pais.sql
"${PSQL[@]}" -d "$DB" -tAc "select pg_get_constraintdef(oid) like '%''CL''%' and public.zona_de_pais('CO') = 'America/La_Paz' and position('America/Santiago' in pg_get_functiondef('public.seguimiento_publico(text)'::regprocedure)) > 0 from pg_constraint where conname = 'ubicaciones_pais_check'" | grep -qx t || { echo "FALLÓ: la reversión no restauró las ubicaciones"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270804000100_ubicacion_cualquier_pais.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.seguimiento_publico(text)'::regprocedure))" | grep -qx "$MD5_SEGUIMIENTO" || { echo "FALLÓ: reaplicar cambió seguimiento_publico"; exit 1; }
# I1 · Puerto de embarque: aplicar, probar, la reversión se niega con un puerto guardado, revertir y reaplicar.
echo "→ I1 · Puerto de embarque"
"${PSQL[@]}" -d "$DB" -f migrations/20270805000100_puerto_embarque.sql
"${PSQL[@]}" -d "$DB" -f tests/302_puerto_embarque.sql
echo "→ la reversión del puerto de embarque se niega si hay puertos guardados"
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set puerto_embarque_id = (select id from public.ubicaciones limit 1) where id = (select id from public.cotizaciones limit 1)" >/dev/null
! "${PSQL[@]}" -d "$DB" -f revertir/20270805000100_puerto_embarque.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set puerto_embarque_id = null" >/dev/null
echo "→ ida y vuelta de la reversión del puerto de embarque"
"${PSQL[@]}" -d "$DB" -f revertir/20270805000100_puerto_embarque.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name = 'puerto_embarque_id') and to_regprocedure('public.cotizacion_entrega(uuid,jsonb)') is null" | grep -qx t || { echo "FALLÓ: la reversión no quitó el puerto de embarque"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270805000100_puerto_embarque.sql
# I6 · Lugar de carga por cotización: aplicar, probar, la reversión se niega con un lugar guardado, revertir y reaplicar.
echo "→ I6 · Lugar de carga por cotización"
MD5_PEDIDO=$("${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270806000100_lugar_carga.sql
"${PSQL[@]}" -d "$DB" -f tests/303_lugar_carga.sql
echo "→ la reversión del lugar de carga se niega si hay lugares guardados"
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set lugar_carga_id = (select id from public.ubicaciones where tipo = 'fabrica' limit 1) where id = (select id from public.cotizaciones limit 1)" >/dev/null
! "${PSQL[@]}" -d "$DB" -f revertir/20270806000100_lugar_carga.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set lugar_carga_id = null" >/dev/null
echo "→ ida y vuelta de la reversión del lugar de carga"
"${PSQL[@]}" -d "$DB" -f revertir/20270806000100_lugar_carga.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure))" | grep -qx "$MD5_PEDIDO" || { echo "FALLÓ: la reversión no restauró generar_pedido_cotizacion"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name in ('cotizaciones', 'pedidos') and column_name = 'lugar_carga_id') and to_regprocedure('public.cotizacion_entrega(uuid,jsonb)') is not null" | grep -qx t || { echo "FALLÓ: la reversión no quitó el lugar de carga"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270806000100_lugar_carga.sql
# E1 · Sin firma automática con plantilla en borrador: aplicar, probar, revertir (funciones idénticas) y reaplicar.
echo "→ E1 · Sin firma automática con plantilla en borrador"
MD5_CONTRATO=$("${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure) || pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure))")
"${PSQL[@]}" -d "$DB" -f migrations/20270807000100_contrato_plantilla_vigente.sql
"${PSQL[@]}" -d "$DB" -f tests/304_contrato_plantilla_vigente.sql
echo "→ ida y vuelta de la reversión de E1"
"${PSQL[@]}" -d "$DB" -f revertir/20270807000100_contrato_plantilla_vigente.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure) || pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure))" | grep -qx "$MD5_CONTRATO" || { echo "FALLÓ: la reversión no restauró las funciones del contrato"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name = 'contratos' and column_name = 'plantilla_vigente')" | grep -qx t || { echo "FALLÓ: la reversión no quitó plantilla_vigente"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270807000100_contrato_plantilla_vigente.sql
# I7 · Embarques parciales: aplicar, probar, la reversión se niega con datos en emitidas, revertir y reaplicar.
echo "→ I7 · Embarques parciales"
"${PSQL[@]}" -d "$DB" -f migrations/20270808000100_embarques_parciales.sql
"${PSQL[@]}" -d "$DB" -f tests/305_embarques_parciales.sql
echo "→ la reversión de embarques parciales se niega si hay emitidas con el dato"
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set embarques_parciales = true where id = (select id from public.cotizaciones where emitida_en is not null limit 1)" >/dev/null
! "${PSQL[@]}" -d "$DB" -f revertir/20270808000100_embarques_parciales.sql 2>/dev/null
"${PSQL[@]}" -d "$DB" -c "update public.cotizaciones set embarques_parciales = null where emitida_en is not null" >/dev/null
echo "→ ida y vuelta de la reversión de embarques parciales"
"${PSQL[@]}" -d "$DB" -f revertir/20270808000100_embarques_parciales.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name like 'embarques_parciales%') and to_regprocedure('public.cotizacion_entrega(uuid,jsonb)') is not null" | grep -qx t || { echo "FALLÓ: la reversión no quitó los embarques parciales"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270808000100_embarques_parciales.sql
# I3 · Seguro coherente con la regla: aplicar, probar, revertir y reaplicar.
echo "→ I3 · Seguro coherente con la regla"
"${PSQL[@]}" -d "$DB" -f migrations/20270809000100_seguro_regla.sql
"${PSQL[@]}" -d "$DB" -f tests/306_seguro_regla.sql
echo "→ ida y vuelta de la reversión del seguro por regla"
"${PSQL[@]}" -d "$DB" -f revertir/20270809000100_seguro_regla.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_seguro_regla()') is null" | grep -qx t || { echo "FALLÓ: la reversión no quitó la regla del seguro"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270809000100_seguro_regla.sql
# I4 · «Mantener» regla marítima con carga en el interior: aplicar, probar, revertir y reaplicar.
echo "→ I4 · Aviso de regla marítima con carga en planta"
"${PSQL[@]}" -d "$DB" -f migrations/20270810000100_regla_maritima_mantener.sql
"${PSQL[@]}" -d "$DB" -f tests/307_regla_maritima_mantener.sql
echo "→ ida y vuelta de la reversión de la decisión de regla marítima"
"${PSQL[@]}" -d "$DB" -f revertir/20270810000100_regla_maritima_mantener.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_regla_mantener(uuid,boolean)') is null and not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name like 'regla_mantenida%')" | grep -qx t || { echo "FALLÓ: la reversión no quitó la decisión de regla marítima"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270810000100_regla_maritima_mantener.sql
# O1 · Destino del camión en reglas marítimas: aplicar, probar, revertir y reaplicar.
echo "→ O1 · Destino del camión al puerto de embarque"
"${PSQL[@]}" -d "$DB" -f migrations/20270811000100_destino_puerto.sql
"${PSQL[@]}" -d "$DB" -f tests/308_destino_puerto.sql
echo "→ ida y vuelta de la reversión del destino al puerto"
"${PSQL[@]}" -d "$DB" -f revertir/20270811000100_destino_puerto.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name = 'pedidos' and column_name = 'lugar_incoterm_id') and position('puerto_embarque_id else c.lugar_id' in pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no devolvió el destino al lugar Incoterm"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270811000100_destino_puerto.sql
# O2 · Saldo con fecha de referencia: aplicar, probar, revertir y reaplicar.
echo "→ O2 · Saldo con fecha de referencia"
"${PSQL[@]}" -d "$DB" -f migrations/20270812000100_saldo_desde.sql
"${PSQL[@]}" -d "$DB" -f tests/309_saldo_desde.sql
echo "→ ida y vuelta de la reversión del saldo con fecha de referencia"
"${PSQL[@]}" -d "$DB" -f revertir/20270812000100_saldo_desde.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_saldo_desde(uuid,text)') is null and not exists (select 1 from information_schema.columns where table_name = 'cotizaciones' and column_name = 'saldo_desde')" | grep -qx t || { echo "FALLÓ: la reversión no quitó el saldo con fecha de referencia"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270812000100_saldo_desde.sql
# O4 · Frontera de salida: aplicar, probar, revertir y reaplicar.
echo "→ O4 · Frontera de salida"
"${PSQL[@]}" -d "$DB" -f migrations/20270813000100_frontera_salida.sql
"${PSQL[@]}" -d "$DB" -f tests/311_frontera_salida.sql
echo "→ ida y vuelta de la reversión de la frontera de salida"
"${PSQL[@]}" -d "$DB" -f revertir/20270813000100_frontera_salida.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_frontera_salida(uuid,uuid)') is null and position('frontera_salida_id' in pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where column_name = 'frontera_salida_id' and table_name in ('cotizaciones', 'pedidos'))" | grep -qx t || { echo "FALLÓ: la reversión no quitó la frontera de salida"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270813000100_frontera_salida.sql
# Turnos propios por línea: aplicar, probar, la reversión se niega con un turno de línea, revertir y reaplicar.
echo "→ Turnos propios por línea"
"${PSQL[@]}" -d "$DB" -f migrations/20270815000100_turnos_por_linea.sql
"${PSQL[@]}" -d "$DB" -f tests/310_turnos_por_linea.sql
echo "→ la reversión de turnos por línea se niega con un turno que tiene línea"
"${PSQL[@]}" -d "$DB" -c "insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, linea_id, orden) select 'Reversion310', '01:00', '02:00', id, 999 from public.lineas_planta order by orden limit 1"
if "${PSQL[@]}" -d "$DB" -f revertir/20270815000100_turnos_por_linea.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.turnos_plantilla where nombre = 'Reversion310'"
echo "→ ida y vuelta de la reversión de turnos por línea"
"${PSQL[@]}" -d "$DB" -f revertir/20270815000100_turnos_por_linea.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.turnos_de_linea(uuid)') is null and not exists (select 1 from information_schema.columns where table_schema = 'public' and ((table_name = 'turnos_plantilla' and column_name = 'linea_id') or (table_name = 'turnos_planta' and column_name in ('hora_inicio', 'hora_fin'))))" | grep -qx t || { echo "FALLÓ: la reversión no quitó los turnos por línea"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270815000100_turnos_por_linea.sql
# E2 · Contactos que pueden aprobar y firmar: aplicar, probar, revertir y reaplicar.
echo "→ E2 · Contactos que pueden aprobar y firmar"
"${PSQL[@]}" -d "$DB" -f migrations/20270816000100_contactos_facultades.sql
"${PSQL[@]}" -d "$DB" -f tests/312_contactos_facultades.sql
echo "→ ida y vuelta de la reversión de facultades de contactos"
"${PSQL[@]}" -d "$DB" -f revertir/20270816000100_contactos_facultades.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cliente_contacto_facultades(uuid,boolean,boolean)') is null and not exists (select 1 from information_schema.columns where table_name = 'clientes_contactos' and column_name in ('puede_aprobar', 'puede_firmar')) and position('v_aprueba' in pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure)) = 0 and position('puede_firmar' in pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure)) = 0 and position('e.contacto_cargo' in pg_get_functiondef('public.contrato_enlace_registrar(uuid,text,text,uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó las facultades de contactos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270816000100_contactos_facultades.sql
# E5 · Contrato solo con datos completos del cliente: aplicar, probar, revertir y reaplicar.
echo "→ E5 · Contrato solo con datos completos del cliente"
"${PSQL[@]}" -d "$DB" -f migrations/20270817000100_contrato_datos_completos.sql
"${PSQL[@]}" -d "$DB" -f tests/313_contrato_datos_completos.sql
echo "→ ida y vuelta de la reversión de datos completos del contrato"
"${PSQL[@]}" -d "$DB" -f revertir/20270817000100_contrato_datos_completos.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cliente_faltantes_contrato(uuid)') is null and position('E5' in pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó la revisión de datos del contrato"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270817000100_contrato_datos_completos.sql
# E3 · Identidad al firmar: aplicar, probar, revertir y reaplicar.
echo "→ E3 · Identidad al firmar"
"${PSQL[@]}" -d "$DB" -f migrations/20270818000100_firma_identidad.sql
"${PSQL[@]}" -d "$DB" -f tests/314_firma_identidad.sql
echo "→ ida y vuelta de la reversión de identidad al firmar"
"${PSQL[@]}" -d "$DB" -f revertir/20270818000100_firma_identidad.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.contrato_codigo_verificar(text,text)') is null and to_regprocedure('public.firmar_contrato_cliente(text,text,text,text)') is not null and not exists (select 1 from information_schema.columns where table_name in ('contrato_enlaces', 'contrato_firmas_cliente') and column_name in ('codigo_hash', 'documento'))" | grep -qx t || { echo "FALLÓ: la reversión no quitó la identidad al firmar"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270818000100_firma_identidad.sql
# E6 · Requisitos del pedido: aplicar, probar, revertir y reaplicar.
echo "→ E6 · Requisitos del pedido"
"${PSQL[@]}" -d "$DB" -f migrations/20270819000100_requisitos_pedido.sql
"${PSQL[@]}" -d "$DB" -f tests/315_requisitos_pedido.sql
echo "→ ida y vuelta de la reversión de requisitos del pedido"
"${PSQL[@]}" -d "$DB" -f revertir/20270819000100_requisitos_pedido.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.anticipo_registrar(uuid,numeric,date)') is null and position('exportacion' in pg_get_functiondef('public.cotizacion_requisitos_pedido(uuid)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'documentos_comerciales' and column_name like 'anticipo_%')" | grep -qx t || { echo "FALLÓ: la reversión no quitó los requisitos del pedido"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270819000100_requisitos_pedido.sql
# E7 · «Acepto» después de «Tengo una consulta»: aplicar, probar, revertir y reaplicar.
echo "→ E7 · Acepto después de una consulta"
"${PSQL[@]}" -d "$DB" -f migrations/20270820000100_acepto_tras_consulta.sql
"${PSQL[@]}" -d "$DB" -f tests/316_acepto_tras_consulta.sql
echo "→ ida y vuelta de la reversión de E7"
"${PSQL[@]}" -d "$DB" -f revertir/20270820000100_acepto_tras_consulta.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('E7' in pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó E7"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270820000100_acepto_tras_consulta.sql
# E8 · Respuesta a la proforma por el identificador del botón: aplicar, probar, revertir y reaplicar.
echo "→ E8 · Respuesta por el identificador del botón"
"${PSQL[@]}" -d "$DB" -f migrations/20270821000100_respuesta_por_boton.sql
"${PSQL[@]}" -d "$DB" -f tests/317_respuesta_por_boton.sql
echo "→ ida y vuelta de la reversión de E8"
"${PSQL[@]}" -d "$DB" -f revertir/20270821000100_respuesta_por_boton.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('E8' in pg_get_functiondef('public.wa_proforma_respuesta()'::regprocedure)) = 0 and position('boton_id' in pg_get_functiondef('public.wa_guardar_mensaje(jsonb,text,text,text,text,text)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'wa_mensajes' and column_name = 'boton_id')" | grep -qx t || { echo "FALLÓ: la reversión no quitó E8"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270821000100_respuesta_por_boton.sql
# E10 · Aprobación con fecha de otro día exige constancia: aplicar, probar, revertir y reaplicar.
echo "→ E10 · Aprobación de otro día con constancia"
"${PSQL[@]}" -d "$DB" -f migrations/20270822000100_aprobacion_otro_dia_constancia.sql
"${PSQL[@]}" -d "$DB" -f tests/318_aprobacion_otro_dia.sql
echo "→ ida y vuelta de la reversión de E10"
"${PSQL[@]}" -d "$DB" -f revertir/20270822000100_aprobacion_otro_dia_constancia.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('E10' in pg_get_functiondef('public.aprobar_cotizacion(uuid,text,text,timestamptz)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó E10"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270822000100_aprobacion_otro_dia_constancia.sql
# E11 · El enlace de firma vence al fin del plazo de despacho: aplicar, probar, revertir y reaplicar.
echo "→ E11 · Vencimiento del enlace de firma"
"${PSQL[@]}" -d "$DB" -f migrations/20270823000100_enlace_vence_despacho.sql
"${PSQL[@]}" -d "$DB" -f tests/319_enlace_vence_despacho.sql
echo "→ ida y vuelta de la reversión de E11"
"${PSQL[@]}" -d "$DB" -f revertir/20270823000100_enlace_vence_despacho.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('E11' in pg_get_functiondef('public.contrato_enlace_preparar(uuid,uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó E11"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270823000100_enlace_vence_despacho.sql
# E12 · El contrato se compara con la cotización antes de congelarlo: aplicar, probar, revertir y reaplicar.
# (Va al final: después de esta migración, emitir_contrato exige el bloque «datos» en el contenido.)
echo "→ E12 · Contrato comparado con la cotización"
"${PSQL[@]}" -d "$DB" -f migrations/20270824000100_contrato_compara_cotizacion.sql
"${PSQL[@]}" -d "$DB" -f tests/320_contrato_compara_cotizacion.sql
echo "→ ida y vuelta de la reversión de E12"
"${PSQL[@]}" -d "$DB" -f revertir/20270824000100_contrato_compara_cotizacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('E12' in pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure)) = 0 and to_regprocedure('public.contrato_diferencias_cotizacion(uuid,jsonb)') is null" | grep -qx t || { echo "FALLÓ: la reversión no quitó E12"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270824000100_contrato_compara_cotizacion.sql
# E13 · PIN de 6 números y bloqueo creciente: aplicar, probar, revertir y reaplicar.
echo "→ E13 · PIN de firmante de 6 números"
"${PSQL[@]}" -d "$DB" -f migrations/20270825000100_pin_firmante_seis.sql
"${PSQL[@]}" -d "$DB" -f tests/321_pin_firmante_seis.sql
echo "→ ida y vuelta de la reversión de E13"
"${PSQL[@]}" -d "$DB" -f revertir/20270825000100_pin_firmante_seis.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.firmante_pin_espera(integer)') is null and not exists (select 1 from information_schema.columns where (table_name = 'firmantes_empresa' and column_name = 'pin_seis') or (table_name = 'firmantes_secretos' and column_name = 'pin_bloqueos')) and position('{4}' in pg_get_functiondef('public.firmar_contrato_reynales(uuid,text)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó E13"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270825000100_pin_firmante_seis.sql
# F1 · ¿Cuándo paga el saldo?: aplicar, probar, revertir y reaplicar.
echo "→ F1 · Cuándo paga el saldo"
"${PSQL[@]}" -d "$DB" -f migrations/20270826000100_saldo_vence.sql
"${PSQL[@]}" -d "$DB" -f tests/322_saldo_vence.sql
echo "→ ida y vuelta de la reversión de F1"
"${PSQL[@]}" -d "$DB" -f revertir/20270826000100_saldo_vence.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.pago_saldo_dias(text,integer,jsonb)') is null and not exists (select 1 from information_schema.columns where column_name in ('saldo_vence', 'saldo_fecha')) and position('F1' in pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure)) = 0 and position('F1' in pg_get_functiondef('public.guardar_condiciones_pedido(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F1"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270826000100_saldo_vence.sql
# F2 · Cómo recibe el cliente los documentos: aplicar, probar, revertir y reaplicar.
echo "→ F2 · Cómo recibe los documentos"
"${PSQL[@]}" -d "$DB" -f migrations/20270827000100_documentos_modo.sql
"${PSQL[@]}" -d "$DB" -f tests/323_documentos_modo.sql
echo "→ ida y vuelta de la reversión de F2"
"${PSQL[@]}" -d "$DB" -f revertir/20270827000100_documentos_modo.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.pago_documentos_modo(text,jsonb)') is null and not exists (select 1 from information_schema.columns where column_name = 'documentos_modo') and position('F2' in pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure)) = 0 and position('F2' in pg_get_functiondef('public.guardar_condiciones_pedido(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F2"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270827000100_documentos_modo.sql
# F3 · Anticipo con plazo, punto de partida y medio propio: aplicar, probar, revertir y reaplicar.
echo "→ F3 · Plazo y medio del anticipo"
"${PSQL[@]}" -d "$DB" -f migrations/20270828000100_anticipo_plazo.sql
"${PSQL[@]}" -d "$DB" -f tests/324_anticipo_plazo.sql
echo "→ ida y vuelta de la reversión de F3"
"${PSQL[@]}" -d "$DB" -f revertir/20270828000100_anticipo_plazo.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.pago_anticipo_campos(text,jsonb)') is null and not exists (select 1 from information_schema.columns where column_name in ('anticipo_vence', 'anticipo_medio', 'saldo_medio')) and position('F3' in pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure)) = 0 and position('F3' in pg_get_functiondef('public.guardar_condiciones_pedido(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F3"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270828000100_anticipo_plazo.sql
# F6 · Cuotas de cobro según las condiciones: aplicar (las cuotas existentes no cambian), probar, revertir y reaplicar.
echo "→ F6 · Cuotas según las condiciones"
CUOTAS_ANTES=$("${PSQL[@]}" -d "$DB" -tAc "select md5(coalesce(string_agg(to_jsonb(q)::text, '|' order by id), '')) from public.cxc_cuotas q")
"${PSQL[@]}" -d "$DB" -f migrations/20270829000100_cuotas_segun_condiciones.sql
CUOTAS_DESPUES=$("${PSQL[@]}" -d "$DB" -tAc "select md5(coalesce(string_agg(to_jsonb(q)::text, '|' order by id), '')) from public.cxc_cuotas q")
[[ "$CUOTAS_ANTES" == "$CUOTAS_DESPUES" ]] || { echo "FALLÓ: la migración F6 cambió cuotas existentes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f tests/325_cuotas_segun_condiciones.sql
echo "→ ida y vuelta de la reversión de F6"
"${PSQL[@]}" -d "$DB" -f revertir/20270829000100_cuotas_segun_condiciones.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cxc_cuotas_segun_condiciones(uuid)') is null and position('F6' in pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F6"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270829000100_cuotas_segun_condiciones.sql
# F4 · Carta de crédito como forma de pago: aplicar, probar, revertir y reaplicar.
echo "→ F4 · Carta de crédito"
"${PSQL[@]}" -d "$DB" -f migrations/20270830000100_carta_credito.sql
"${PSQL[@]}" -d "$DB" -f tests/326_carta_credito.sql
echo "→ ida y vuelta de la reversión de F4"
"${PSQL[@]}" -d "$DB" -f revertir/20270830000100_carta_credito.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.pago_lc_campos(text,jsonb)') is null and not exists (select 1 from information_schema.columns where column_name in ('lc_plazo', 'lc_banco_emisor')) and position('F4' in pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure)) = 0 and position('F4' in pg_get_functiondef('public.guardar_condiciones_pedido(uuid,jsonb)'::regprocedure)) = 0 and position('F4' in pg_get_functiondef('public.cxc_crear_cuotas_pedido(uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F4"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270830000100_carta_credito.sql
# F7 + F8 · Seguimiento con responsable y canal, contacto de la lista: aplicar, probar, revertir y reaplicar.
echo "→ F7 · Responsable y canal del seguimiento"
"${PSQL[@]}" -d "$DB" -f migrations/20270831000100_seguimiento_responsable.sql
"${PSQL[@]}" -d "$DB" -f tests/327_seguimiento_responsable.sql
echo "→ ida y vuelta de la reversión de F7"
"${PSQL[@]}" -d "$DB" -f revertir/20270831000100_seguimiento_responsable.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_seguimiento_campos(uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where column_name in ('seguimiento_responsable', 'seguimiento_canal')) and position('F7' in pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó F7"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270831000100_seguimiento_responsable.sql
# Fase 0 B · Datos de la empresa: el aviso fuera de horario y la verificación de contratos dan lo mismo que antes;
# probar, revertir (vuelve el texto de antes) y reaplicar.
echo "→ Fase 0 B · Datos de la empresa"
WA_ANTES=$("${PSQL[@]}" -d "$DB" -tAc "select md5(public.wa_fuera_horario_texto(null)) || md5((select valor::text from public.configuracion where clave = 'whatsapp_fuera_horario')) || md5(coalesce((select string_agg(public.verificar_contrato(codigo)::text, '|' order by codigo) from public.contratos), ''))")
"${PSQL[@]}" -d "$DB" -f migrations/20271001000100_empresa.sql
WA_DESPUES=$("${PSQL[@]}" -d "$DB" -tAc "select md5(public.wa_fuera_horario_texto(null)) || md5((select valor::text from public.configuracion where clave = 'whatsapp_fuera_horario')) || md5(coalesce((select string_agg(public.verificar_contrato(codigo)::text, '|' order by codigo) from public.contratos), ''))")
[[ "$WA_ANTES" == "$WA_DESPUES" ]] || { echo "FALLÓ: el aviso fuera de horario o la verificación de contratos cambió en la base actual"; exit 1; }
"${PSQL[@]}" -d "$DB" -f tests/400_empresa.sql
WA_DESPUES=$("${PSQL[@]}" -d "$DB" -tAc "select md5(public.wa_fuera_horario_texto(null)) || md5((select valor::text from public.configuracion where clave = 'whatsapp_fuera_horario')) || md5(coalesce((select string_agg(public.verificar_contrato(codigo)::text, '|' order by codigo) from public.contratos), ''))")
[[ "$WA_ANTES" == "$WA_DESPUES" ]] || { echo "FALLÓ: la prueba 400 no dejó el aviso como estaba"; exit 1; }
echo "→ ida y vuelta de la reversión de la Parte B"
"${PSQL[@]}" -d "$DB" -f revertir/20271001000100_empresa.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.empresa') is null and to_regprocedure('public.empresa_publica()') is null and to_regprocedure('public.guardar_empresa(jsonb)') is null and position('empresa_' in pg_get_functiondef('public.verificar_contrato(text)'::regprocedure)) = 0 and position('empresa_' in pg_get_functiondef('public.wa_fuera_horario_texto(jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó la Parte B"; exit 1; }
WA_REVERTIDO=$("${PSQL[@]}" -d "$DB" -tAc "select md5(public.wa_fuera_horario_texto(null)) || md5((select valor::text from public.configuracion where clave = 'whatsapp_fuera_horario')) || md5(coalesce((select string_agg(public.verificar_contrato(codigo)::text, '|' order by codigo) from public.contratos), ''))")
[[ "$WA_ANTES" == "$WA_REVERTIDO" ]] || { echo "FALLÓ: la reversión no devolvió el aviso de antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271001000100_empresa.sql
# Fase 0 · D · Recepción configurable por producto: escenario de soya con las funciones de hoy, aplicar,
# comprobar que la soya da lo mismo, probar rubros, clases y báscula de plataforma, revertir (ida y vuelta) y reaplicar.
echo "→ Fase 0 · D · recepción configurable por producto"
"${PSQL[@]}" -d "$DB" -f tests/420_escenario_recepcion.sql
"${PSQL[@]}" -d "$DB" -f migrations/20271003000100_recepcion_configurable.sql
"${PSQL[@]}" -d "$DB" -f tests/421_recepcion_soya_igual.sql
"${PSQL[@]}" -d "$DB" -f tests/422_rubros_clases_producto.sql
"${PSQL[@]}" -d "$DB" -f tests/423_recepcion_plataforma.sql
echo "→ ida y vuelta de la reversión de la recepción configurable"
# Con recepciones en sacos o con rubros nuevos, la reversión se detiene sin cambiar nada.
if "${PSQL[@]}" -d "$DB" -f revertir/20271003000100_recepcion_configurable.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con recepciones en plataforma"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.rubros_recepcion') is not null and exists (select 1 from public.pesadas_recepcion) and not exists (select 1 from public.recepciones_planta where tipo = 'soya')" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió algo"; exit 1; }
# Sin esas recepciones, todavía se detiene por la tabla de castigos con rubros propios (aflatoxina).
"${PSQL[@]}" -d "$DB" -c "delete from public.recepciones_planta where pesaje <> 'camion' or sacos is not null or clase_id is not null or calidad <> '{}'"
if "${PSQL[@]}" -d "$DB" -f revertir/20271003000100_recepcion_configurable.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con castigos de rubros propios"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.rubros_recepcion') is not null and exists (select 1 from public.castigos_recepcion where rubro = 'aflatoxina') and (select data_type from information_schema.columns where table_name = 'castigos_recepcion' and column_name = 'maximo') = 'numeric' and (select numeric_scale from information_schema.columns where table_name = 'castigos_recepcion' and column_name = 'maximo') is null" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió la tabla de castigos"; exit 1; }
# Sin esas recepciones ni esos castigos (solo existen en la prueba), la reversión deja todo como antes.
"${PSQL[@]}" -d "$DB" -c "delete from public.castigos_recepcion where rubro not in ('humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades')"
"${PSQL[@]}" -d "$DB" -f revertir/20271003000100_recepcion_configurable.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.rubros_recepcion') is null and to_regclass('public.clases_producto') is null and to_regclass('public.pesadas_recepcion') is null and to_regclass('public.tipos_recepcion') is null and to_regprocedure('public.guardar_rubros_recepcion(uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_name = 'recepciones_planta' and column_name in ('pesaje', 'sacos', 'clase_id', 'calidad')) and position('plataforma' in pg_get_functiondef('public.registrar_entrada_recepcion(jsonb)'::regprocedure)) = 0 and not exists (select 1 from public.recepciones_planta where tipo = 'materia_prima') and not exists (select 1 from public.tipos_proveedor where recepcion = 'materia_prima') and to_regprocedure('public.numero_recepcion(text,text)') is null and to_regprocedure('public.sobre_maximo_recepcion(public.recepciones_planta)') is null and (select numeric_precision = 4 and numeric_scale = 1 from information_schema.columns where table_name = 'castigos_recepcion' and column_name = 'maximo') and position('rubros_de_recepcion' in pg_get_functiondef('public.guardar_descuentos_recepcion(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó la recepción configurable"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from prueba420.filas_antes a left join public.recepciones_planta r on r.id = a.id where r.id is null or r.tipo is distinct from a.tipo or to_jsonb(r) - 'tipo' <> a.fila) and not exists (select 1 from prueba420.tipos_proveedor_antes a join public.tipos_proveedor t using (id) where t.recepcion is distinct from a.recepcion)" | grep -qx t || { echo "FALLÓ: la ida y vuelta cambió recepciones o tipos de proveedor que ya existían"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271003000100_recepcion_configurable.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from public.recepciones_planta where tipo = 'soya') and (select count(*) from public.rubros_recepcion) > 0 and (select count(*) from public.clases_producto) > 0" | grep -qx t || { echo "FALLÓ: la recepción configurable no se reaplicó"; exit 1; }
# C0 · Archivos crudos de la SUNAT: aplicar, probar, revertir y reaplicar.
echo "→ C0 · Crudos de la SUNAT guardados"
# Como en Supabase: storage.buckets y storage.objects tienen un disparador de sentencia (protect_delete)
# que rechaza cualquier DELETE directo por SQL, aunque no encuentre filas. (Aquí la prueba lo puede
# saltar con el ajuste prueba.permitir_borrar_storage, solo para limpiar.)
"${PSQL[@]}" -d "$DB" <<'SQL'
create function storage.protect_delete() returns trigger language plpgsql as $$
begin
  if coalesce(current_setting('prueba.permitir_borrar_storage', true), '') <> 'si' then
    raise exception 'Direct deletion from storage tables is not allowed. Use the Storage API instead.' using errcode = '42501';
  end if;
  return null;
end $$;
create trigger protect_buckets_delete before delete on storage.buckets for each statement execute function storage.protect_delete();
create trigger protect_objects_delete before delete on storage.objects for each statement execute function storage.protect_delete();
SQL
if "${PSQL[@]}" -d "$DB" -c "delete from storage.buckets where false" >/dev/null 2>&1; then echo "FALLÓ: la simulación de protect_delete no frena el DELETE"; exit 1; fi
"${PSQL[@]}" -d "$DB" -f migrations/20270826000300_mercado_crudos.sql
"${PSQL[@]}" -d "$DB" -f tests/328_mercado_crudos.sql
echo "→ ida y vuelta de la reversión de C0 (crudos), con protect_delete"
"${PSQL[@]}" -d "$DB" -f revertir/20270826000300_mercado_crudos.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.mercado_crudos') is null and to_regclass('public.mercado_crudo_fallos') is null and to_regprocedure('public.mercado_crudo_atraso()') is null and to_regprocedure('public.mercado_crudo_fallo(text,text,text,text)') is null and exists (select 1 from storage.buckets where id = 'mercado-crudo') and not exists (select 1 from public.alarma_tipos where tipo in ('mercado_crudo_atrasado', 'mercado_crudo_fallido')) and not exists (select 1 from public.configuracion where clave like 'mercado_crudo%') and position('mercado_crudo' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) = 0 and position('bloqueo_largo' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) > 0 and position('crudos' in pg_get_functiondef('public.estado_mercado()'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó los crudos (o borró el almacenamiento)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270826000300_mercado_crudos.sql
echo "→ la reversión conserva el almacenamiento y la tabla mercado_crudos con filas"
"${PSQL[@]}" -d "$DB" -c "insert into storage.objects (bucket_id, name, owner, owner_id) values ('mercado-crudo', 'SUNAT_PE/2026/23291126/ma23291126.zip', null, null)" >/dev/null
"${PSQL[@]}" -d "$DB" -c "set role service_role; select public.mercado_crudo_registrar('23291126', 'ma23291126.zip', 'ma', 22000000, repeat('7', 64), 'SUNAT_PE/2026/23291126/ma23291126.zip')" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270826000300_mercado_crudos.sql
"${PSQL[@]}" -d "$DB" -tAc "select exists (select 1 from storage.buckets where id = 'mercado-crudo') and exists (select 1 from storage.objects where bucket_id = 'mercado-crudo') and (select count(*) from public.mercado_crudos) = 1 and to_regprocedure('public.mercado_crudo_registrar(text,text,text,bigint,text,text,text)') is null and to_regclass('public.mercado_crudo_fallos') is null" | grep -qx t || { echo "FALLÓ: la reversión borró el almacenamiento o el índice de crudos con filas"; exit 1; }
echo "→ volver a aplicar la migración sobre la tabla que quedó"
"${PSQL[@]}" -d "$DB" -f migrations/20270826000300_mercado_crudos.sql
"${PSQL[@]}" -d "$DB" -tAc "select (select count(*) from public.mercado_crudos) = 1 and exists (select 1 from pg_policies where tablename = 'mercado_crudos' and policyname = 'mercado_crudos_leer') and to_regprocedure('public.mercado_crudo_registrar(text,text,text,bigint,text,text,text)') is not null and to_regclass('public.mercado_crudo_fallos') is not null" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar C0 sobre la tabla que quedó"; exit 1; }
# Fase 0 · C · Base nueva sin rastros de la actual: aplicar, probar, revertir y reaplicar.
echo "→ Fase 0 · C · Base nueva (módulos, tareas programadas y dirección de la base)"
"${PSQL[@]}" -d "$DB" -f migrations/20271002000100_base_nueva.sql
"${PSQL[@]}" -d "$DB" -f tests/410_base_nueva.sql
echo "→ preparar.sql se niega en una base con datos"
if "${PSQL[@]}" -d "$DB" -f nueva-base/preparar.sql >/dev/null 2>&1; then echo "FALLÓ: preparar.sql debía negarse en una base con datos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select count(*) from public.configuracion_modulos where activo" | grep -qx 7 || { echo "FALLÓ: preparar.sql cambió los módulos de una base con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f tests/416_preparar_base_con_datos.sql
echo "→ ida y vuelta de la reversión de la base nueva"
"${PSQL[@]}" -d "$DB" -f revertir/20271002000100_base_nueva.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.configuracion_modulos') is null and to_regclass('public.tareas_programadas') is null and to_regprocedure('public.url_proyecto()') is null and to_regprocedure('public.programar_tareas()') is null and to_regprocedure('public.base_con_datos_de_trabajo()') is null and position('tareas_programadas' in pg_get_functiondef('public.mercado_terminar_carga_inicial()'::regprocedure)) = 0 and position('tareas_programadas' in pg_get_functiondef('public.mercado_crudo_terminar_barrido()'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó la base nueva"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271002000100_base_nueva.sql
echo "→ base en uso (cron y vault simulados), base recién creada y preparar.sql"
DB="$DB" bash tests/415_base_nueva.sh
# Horario de la SUNAT (martes cada 2 horas y rezago el miércoles): aplicar, probar, revertir y reaplicar.
echo "→ Horario de la lectura semanal de la SUNAT"
"${PSQL[@]}" -d "$DB" -f migrations/20271005000100_mercado_sunat_horario.sql
"${PSQL[@]}" -d "$DB" -f tests/424_mercado_sunat_horario.sql
echo "→ ida y vuelta de la reversión del horario de la SUNAT"
"${PSQL[@]}" -d "$DB" -f revertir/20271005000100_mercado_sunat_horario.sql
"${PSQL[@]}" -d "$DB" -tAc "select (select horario from public.tareas_programadas where nombre = 'mercado-sunat') = '0 12,16,22 * * 2' and not exists (select 1 from public.tareas_programadas where nombre = 'mercado-sunat-rezago') and (select count(*) from public.tareas_programadas) = 21" | grep -qx t || { echo "FALLÓ: la reversión no dejó el horario de la SUNAT como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271005000100_mercado_sunat_horario.sql
"${PSQL[@]}" -d "$DB" -tAc "select count(*) from public.tareas_programadas where nombre in ('mercado-sunat', 'mercado-sunat-rezago') and horario in ('0 12-22/2 * * 2', '0 12,18 * * 3')" | grep -qx 2 || { echo "FALLÓ: no se pudo volver a aplicar el horario de la SUNAT"; exit 1; }
echo "→ ninguna migración nueva trae la dirección de la base actual"
bash tests/419_guardia_direccion.sh
# Estiba · control y pagos (PR 1): aplicar, probar, revertir (con datos) y reaplicar.
echo "→ Estiba · control y pagos"
"${PSQL[@]}" -d "$DB" -f migrations/20270901000100_estiba_control.sql
"${PSQL[@]}" -d "$DB" -f tests/329_estiba_control.sql
echo "→ ida y vuelta de la reversión de Estiba · control (se detiene si una cuadrilla cambió de tipo)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270901000100_estiba_control.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cuadrillas_tipo_historial where anterior is not null" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270901000100_estiba_control.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.puede_dinero_estiba()') is null and to_regclass('public.cuadrillas_tipo_historial') is null and position('puede_ver_costos' in pg_get_functiondef('public.cerrar_estiba(date,uuid)'::regprocedure)) > 0 and position('puede_ver_costos' in pg_get_functiondef('public.registrar_pago_estiba(date,uuid,date,text,text,text,text,text,text)'::regprocedure)) > 0 and not exists (select 1 from public.alarma_tipos where tipo like 'estiba_sin%')" | grep -qx t || { echo "FALLÓ: la reversión no dejó la estiba como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270901000100_estiba_control.sql
# Estiba · PR 2: aplicar, probar, revertir (se detiene con anticipos sin comprobante) y reaplicar.
echo "→ Estiba · anticipo y pago en dos pasos"
"${PSQL[@]}" -d "$DB" -f migrations/20270902000100_estiba_pagos_firma.sql
"${PSQL[@]}" -d "$DB" -f tests/331_estiba_pagos_firma.sql
echo "→ ida y vuelta de la reversión de Estiba · PR 2 (se detiene si hay anticipos sin comprobante o por aprobar)"
if "${PSQL[@]}" -d "$DB" -f revertir/20270902000100_estiba_pagos_firma.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "update public.anticipos_estiba set comprobante = coalesce(comprobante, semana || '/' || cuadrilla_id || '/prueba.jpg'), aprobado_en = case when por_aprobar then coalesce(aprobado_en, now()) end" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20270902000100_estiba_pagos_firma.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.pendientes_estiba()') is null and to_regclass('public.estiba_firma_respaldo') is null and not exists (select 1 from information_schema.columns where table_name = 'anticipos_estiba' and column_name = 'por_aprobar') and position('Suba la foto del recibo firmado o el comprobante del anticipo' in pg_get_functiondef('public.registrar_anticipo_estiba(uuid,date,numeric,text,text,text,text,text,text,boolean)'::regprocedure)) > 0 and (select attnotnull from pg_attribute where attrelid = 'public.anticipos_estiba'::regclass and attname = 'comprobante')" | grep -qx t || { echo "FALLÓ: la reversión no dejó los anticipos y pagos como estaban"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20270902000100_estiba_pagos_firma.sql
# Ficha del cliente con ciudad: aplicar, probar, revertir y reaplicar.
echo "→ Ciudad del cliente"
"${PSQL[@]}" -d "$DB" -f migrations/20271004000100_cliente_ciudad.sql
"${PSQL[@]}" -d "$DB" -f tests/330_cliente_ciudad.sql
echo "→ ida y vuelta de la reversión de la ciudad del cliente"
"${PSQL[@]}" -d "$DB" -f revertir/20271004000100_cliente_ciudad.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name = 'clientes' and column_name = 'ciudad') and position('después de una coma' in pg_get_functiondef('public.cliente_faltantes_contrato(uuid)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión no quitó la ciudad del cliente"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271004000100_cliente_ciudad.sql
# Atención comercial por WhatsApp (PR 1): datos «antes», aplicar, probar, revertir (se detiene con llamadas) y reaplicar.
echo "→ Atención comercial por WhatsApp"
"${PSQL[@]}" -d "$DB" -f tests/425a_atencion_antes.sql
ESCALAR_ANTES=$("${PSQL[@]}" -d "$DB" -tAc "select coalesce(valor::text, 'null') from public.configuracion where clave = 'whatsapp_escalar_min'")
"${PSQL[@]}" -d "$DB" -f migrations/20271006000100_whatsapp_atencion_comercial.sql
"${PSQL[@]}" -d "$DB" -f tests/425_atencion_respuesta.sql
"${PSQL[@]}" -d "$DB" -f tests/426_atencion_solicitudes.sql
"${PSQL[@]}" -d "$DB" -f tests/427_atencion_avisos.sql
"${PSQL[@]}" -d "$DB" -f tests/428_atencion_llamadas_tablero.sql
echo "→ ida y vuelta de la reversión de la atención comercial (se detiene si hay llamadas registradas)"
"${PSQL[@]}" -d "$DB" -c "insert into public.llamadas_comerciales (tipo, nombre) values ('recibida', 'Reversión 425')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271006000100_whatsapp_atencion_comercial.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.llamadas_comerciales where nombre = 'Reversión 425'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20271006000100_whatsapp_atencion_comercial.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.wa_solicitudes') is null and to_regclass('public.wa_aut_respaldo_tiempos') is null and to_regprocedure('public.wa_mi_turno(uuid)') is null and position('wa_control_apertura' in pg_get_functiondef('public.wa_revisar_alertas(timestamptz)'::regprocedure)) = 0 and (select pendiente_desde is null from public.wa_conversaciones where telefono = '59170425001') and (select count(*) = 3 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono in ('59170425001', '59170425002', '59170425003')) and (select coalesce(valor::text, 'null') = '$ESCALAR_ANTES' from public.configuracion where clave = 'whatsapp_escalar_min')" | grep -qx t || { echo "FALLÓ: la reversión no dejó la bandeja de WhatsApp como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271006000100_whatsapp_atencion_comercial.sql
"${PSQL[@]}" -d "$DB" -tAc "select (select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170425001') and to_regclass('public.wa_solicitudes') is not null" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar la atención comercial"; exit 1; }
# Correcciones C1–C6 (20271011000100): aplicar, probar (429), revertir y reaplicar.
echo "→ correcciones de la atención comercial"
"${PSQL[@]}" -d "$DB" -f migrations/20271011000100_atencion_correcciones.sql
"${PSQL[@]}" -d "$DB" -f tests/429_atencion_correcciones.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271011000100_atencion_correcciones.sql
"${PSQL[@]}" -d "$DB" -tAc "select has_function_privilege('authenticated', 'public.wa_solicitud_exigir(uuid)', 'execute') and position('Corrección' in pg_get_functiondef('public.alarmas_encolar_push()'::regprocedure)) = 0 and position('resuelta_en' in pg_get_indexdef('public.wa_alertas_precio'::regclass)) = 0 and position('pais text' in pg_get_function_result('public.wa_tablero_casos(date, date, uuid, text)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.wa_tablero_casos(date, date, uuid, text)', 'execute') and not has_function_privilege('anon', 'public.wa_tablero_casos(date, date, uuid, text)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de las correcciones no dejó todo como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271011000100_atencion_correcciones.sql
# Etapa 1 · PR 1 (20271012000100): equivalencias de marcas y participación por exportador; aplicar, probar (440), revertir y reaplicar.
echo "→ Mercado · equivalencias de marcas y participación por exportador"
"${PSQL[@]}" -d "$DB" -f migrations/20271012000100_mercado_exportadores.sql
"${PSQL[@]}" -d "$DB" -f tests/440_mercado_exportadores.sql
echo "→ ida y vuelta de la reversión de las equivalencias de marcas"
"${PSQL[@]}" -d "$DB" -f revertir/20271012000100_mercado_exportadores.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.mercado_marcas') is null and to_regprocedure('public.mercado_exportador(text)') is null and to_regprocedure('public.mercado_participacion(text,date,date,text)') is null and position('mercado_exportador' in pg_get_functiondef('public.mercado_compradores_filas(text,text,date,date)'::regprocedure)) = 0 and position('mercado_marcas_propias' in pg_get_functiondef('public.mercado_compradores_filas(text,text,date,date)'::regprocedure)) > 0 and has_function_privilege('authenticated', 'public.mercado_compradores(text,text,integer)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de las equivalencias no dejó Compradores como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271012000100_mercado_exportadores.sql
# Etapa 1 · PR 2 (20271013000100): panel «Mercado» de WhatsApp; aplicar, probar (441), revertir y reaplicar.
echo "→ Mercado · panel de la conversación de WhatsApp"
"${PSQL[@]}" -d "$DB" -f migrations/20271013000100_mercado_contexto_conversacion.sql
"${PSQL[@]}" -d "$DB" -f tests/441_mercado_contexto_conversacion.sql
echo "→ ida y vuelta de la reversión del panel Mercado de WhatsApp"
"${PSQL[@]}" -d "$DB" -f revertir/20271013000100_mercado_contexto_conversacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.mercado_contexto_conversacion(uuid)') is null and to_regprocedure('public.mercado_unir_importador(uuid,text)') is null and to_regprocedure('public.mercado_participacion(text,date,date,text)') is not null" | grep -qx t || { echo "FALLÓ: la reversión del panel Mercado no quitó sus funciones"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271013000100_mercado_contexto_conversacion.sql
# Correcciones del panel Mercado (20271207000100): marcas por peso, comprador en todas las aduanas, FOB atípico; aplicar, probar (443), revertir y reaplicar.
echo "→ Mercado · correcciones del panel (peso por serie, todas las aduanas, FOB atípico)"
"${PSQL[@]}" -d "$DB" -f migrations/20271207000100_mercado_correcciones.sql
"${PSQL[@]}" -d "$DB" -f tests/443_mercado_correcciones.sql
echo "→ ida y vuelta de la reversión de las correcciones del panel Mercado"
"${PSQL[@]}" -d "$DB" -f revertir/20271207000100_mercado_correcciones.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.mercado_series_aduanas(text,date,date,boolean)') is null and position('mercado_toneladas' in pg_get_functiondef('public.mercado_compradores_filas(text,text,date,date)'::regprocedure)) > 0 and position('otras_aduanas' in pg_get_functiondef('public.mercado_contexto_conversacion(uuid)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.mercado_contexto_conversacion(uuid)', 'execute') and not has_function_privilege('authenticated', 'public.mercado_series_exportador(text,date,date)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de las correcciones del panel Mercado no dejó todo como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271207000100_mercado_correcciones.sql
# Fase 1 · A · Acopio de maní: productores y boleta de acopio. Aplicar, probar apagado (como en Yacuiba) y prendido,
# revertir (se detiene con boletas o municipios; ida y vuelta) y reaplicar.
echo "→ Fase 1 · A · Acopio: productores y boleta de acopio"
"${PSQL[@]}" -d "$DB" -f migrations/20271201000100_acopio_productores_boleta.sql
"${PSQL[@]}" -d "$DB" -f tests/430_acopio_apagado.sql
"${PSQL[@]}" -d "$DB" -f tests/431_acopio_encendido.sql
echo "→ ida y vuelta de la reversión del acopio (se detiene si hay boletas o municipios)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271201000100_acopio_productores_boleta.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con boletas"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.boletas_acopio') is not null and (select count(*) from public.boletas_acopio) = 2 and exists (select 1 from information_schema.columns where table_name = 'proveedores' and column_name = 'municipio')" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió algo"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "delete from public.boletas_acopio" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271201000100_acopio_productores_boleta.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con municipios"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "update public.proveedores set municipio = null" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20271201000100_acopio_productores_boleta.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.boletas_acopio') is null and to_regclass('public.pesadas_boleta_acopio') is null and to_regclass('public.acopio_configuracion') is null and to_regprocedure('public.registrar_boleta_acopio(jsonb)') is null and to_regprocedure('public.acopio_activo()') is null and to_regprocedure('public.acopio_importar_productores(jsonb)') is null and not exists (select 1 from information_schema.columns where table_name = 'proveedores' and column_name = 'municipio') and position('municipio' in pg_get_functiondef('public.guardar_proveedor(uuid,jsonb,uuid[])'::regprocedure)) = 0 and (select count(*) from public.proveedores where codigo in ('PM-0001', 'PR-X1')) = 2" | grep -qx t || { echo "FALLÓ: la reversión no quitó el acopio (o borró los productores cargados)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271201000100_acopio_productores_boleta.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.boletas_acopio') is not null and (select count(*) from public.acopio_configuracion) = 1 and not public.acopio_activo()" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar el acopio"; exit 1; }
# Fase 1 · B · Acopio de maní: calidad, microlotes y aflatoxina. Aplicar, probar apagado (como en Yacuiba) y prendido,
# revertir (se detiene con análisis o microlotes; ida y vuelta) y reaplicar.
echo "→ Fase 1 · B · Acopio: calidad, microlotes y aflatoxina"
"${PSQL[@]}" -d "$DB" -f migrations/20271202000100_acopio_calidad_microlote.sql
"${PSQL[@]}" -d "$DB" -f tests/432_acopio_calidad_apagado.sql
"${PSQL[@]}" -d "$DB" -f tests/433_acopio_calidad_encendido.sql
echo "→ ida y vuelta de la reversión de la calidad del acopio (se detiene si hay análisis o microlotes)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271202000100_acopio_calidad_microlote.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con análisis"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.microlotes_acopio') is not null and (select count(*) from public.microlotes_acopio) = 6 and (select count(*) from public.analisis_calidad_acopio) = 5 and (select count(*) from public.resultados_aflatoxina_acopio) = 9 and (select count(*) from public.acopio_destinos) = 5 and exists (select 1 from information_schema.columns where table_name = 'acopio_configuracion' and column_name = 'aflatoxina_obligatoria')" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió algo"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "delete from public.analisis_calidad_acopio" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271202000100_acopio_calidad_microlote.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con microlotes"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.microlotes_acopio" >/dev/null
# Antes de quitar los destinos avisa cuántos son (sus límites los vuelve a cargar el administrador).
"${PSQL[@]}" -d "$DB" -f revertir/20271202000100_acopio_calidad_microlote.sql 2>&1 | grep "Se quitan 5 destino(s) con su límite de aflatoxina" >/dev/null || { echo "FALLÓ: la reversión no avisó cuántos destinos quita"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.microlotes_acopio') is null and to_regclass('public.microlotes_acopio_eventos') is null and to_regclass('public.analisis_calidad_acopio') is null and to_regclass('public.valores_calidad_acopio') is null and to_regclass('public.calibres_calidad_acopio') is null and to_regclass('public.acopio_destinos') is null and to_regclass('public.resultados_aflatoxina_acopio') is null and to_regclass('public.acopio_calidad_cambios') is null and to_regprocedure('public.acopio_decide()') is null and to_regprocedure('public.crear_microlotes_acopio(jsonb)') is null and to_regprocedure('public.registrar_calidad_acopio(jsonb)') is null and to_regprocedure('public.acopio_rubros(uuid)') is null and not exists (select 1 from information_schema.columns where table_name = 'acopio_configuracion' and column_name in ('aflatoxina_obligatoria', 'calibres_tolerancia_pct')) and position('microlotes' in pg_get_functiondef('public.anular_boleta_acopio(uuid,text)'::regprocedure)) = 0 and (select count(*) from public.boletas_acopio) = 2 and to_regprocedure('public.registrar_boleta_acopio(jsonb)') is not null" | grep -qx t || { echo "FALLÓ: la reversión no quitó la calidad del acopio (o tocó la Parte A)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271202000100_acopio_calidad_microlote.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.microlotes_acopio') is not null and (select aflatoxina_obligatoria and calibres_tolerancia_pct = 0 from public.acopio_configuracion) and position('microlotes' in pg_get_functiondef('public.anular_boleta_acopio(uuid,text)'::regprocedure)) > 0 and not public.acopio_activo()" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar la calidad del acopio"; exit 1; }
# Fase 1 · C · Acopio de maní: precios de compra y liquidación a productores. Aplicar, probar apagado (como en Yacuiba) y
# prendido, revertir (se detiene con liquidaciones, precios o historia de cambios; ida y vuelta) y reaplicar.
echo "→ Fase 1 · C · Acopio: precios de compra y liquidación a productores"
"${PSQL[@]}" -d "$DB" -f migrations/20271203000100_acopio_precios_liquidacion.sql
"${PSQL[@]}" -d "$DB" -f tests/434_acopio_liquidacion_apagado.sql
"${PSQL[@]}" -d "$DB" -f tests/435_acopio_liquidacion_encendido.sql
echo "→ ida y vuelta de la reversión de la liquidación del acopio (se detiene si hay liquidaciones, precios o historia de cambios)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271203000100_acopio_precios_liquidacion.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con liquidaciones"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.liquidaciones_acopio') is not null and (select count(*) from public.liquidaciones_acopio) = 4 and (select count(*) from public.lineas_liquidacion_acopio) = 12 and (select count(*) from public.liquidaciones_acopio_alertas) = 4 and (select count(*) from public.acopio_precios) = 6 and (select count(*) from public.acopio_liquidacion_cambios) > 0 and position('liquidación' in pg_get_functiondef('public.anular_microlote_acopio(uuid,text)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió algo"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "delete from public.liquidaciones_acopio" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271203000100_acopio_precios_liquidacion.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con precios"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.acopio_precios" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271203000100_acopio_precios_liquidacion.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con historia de cambios"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.acopio_liquidacion_cambios" >/dev/null
# Antes de quitar los límites de calibre y los descuentos avisa qué se pierde (los vuelve a cargar gerencia).
"${PSQL[@]}" -d "$DB" -f revertir/20271203000100_acopio_precios_liquidacion.sql 2>&1 | grep "Se quitan 5 límite(s) de calibre y los descuentos por calidad (Daño mayor > 10 → 0,1 USD/kg; Daño menor > 5 → 0,05 USD/kg; Impurezas críticas > 1 → 0,3 BOB/kg)" >/dev/null || { echo "FALLÓ: la reversión no avisó qué reglas quita"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.liquidaciones_acopio') is null and to_regclass('public.lineas_liquidacion_acopio') is null and to_regclass('public.liquidaciones_acopio_eventos') is null and to_regclass('public.acopio_precios') is null and to_regclass('public.acopio_descuentos') is null and to_regclass('public.acopio_calibres_liquidacion') is null and to_regclass('public.acopio_liquidacion_cambios') is null and to_regclass('public.acopio_precios_pactados') is null and to_regclass('public.liquidaciones_acopio_alertas') is null and to_regprocedure('public.acopio_alerta_liquidacion()') is null and not exists (select 1 from pg_trigger where tgname = 'acopio_alerta_liquidacion') and to_regprocedure('public.guardar_precio_pactado_acopio(uuid,jsonb)') is null and to_regprocedure('public.resolver_alerta_liquidacion_acopio(bigint,text)') is null and to_regprocedure('public.acopio_bloquear_para_calcular(uuid)') is null and to_regprocedure('public.preparar_liquidacion_acopio(jsonb)') is null and to_regprocedure('public.acopio_ve_liquidacion()') is null and to_regprocedure('public.acopio_redondeo_linea(numeric,numeric,text,numeric)') is null and to_regprocedure('public.acopio_precios_sin_solape()') is null and not exists (select 1 from information_schema.columns where table_name = 'acopio_configuracion' and column_name in ('reclasificacion_metodo', 'reclasificacion_tolerancia_pct', 'conteo_rubro', 'pendiente_bloquea', 'liquidacion_moneda', 'siguiente_liquidacion', 'tipo_cambio_max_dias')) and position('liquidación' in pg_get_functiondef('public.anular_microlote_acopio(uuid,text)'::regprocedure)) = 0 and (select count(*) from public.microlotes_acopio where codigo like 'ML-0030%') = 10 and (select count(*) from public.boletas_acopio where numero between 3001 and 3004) = 4 and to_regprocedure('public.crear_microlotes_acopio(jsonb)') is not null" | grep -qx t || { echo "FALLÓ: la reversión no quitó la liquidación del acopio (o tocó las Partes A y B)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271203000100_acopio_precios_liquidacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.liquidaciones_acopio') is not null and (select reclasificacion_metodo = 'conteo' and conteo_rubro is null and pendiente_bloquea and siguiente_liquidacion = 1 and tipo_cambio_max_dias = 7 from public.acopio_configuracion) and (select count(*) from public.acopio_descuentos where activo) = 1 and position('liquidación' in pg_get_functiondef('public.anular_microlote_acopio(uuid,text)'::regprocedure)) > 0 and not public.acopio_activo()" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar la liquidación del acopio"; exit 1; }
# Fase 1 · D · Acopio de maní: cuentas por pagar a productores, anticipos y pagos. Aplicar, probar apagado y prendido,
# revertir (se detiene con pagos o anticipos, aunque estén anulados; ida y vuelta) y reaplicar (las cuentas vuelven a
# nacer de las liquidaciones aprobadas).
echo "→ Fase 1 · D · Acopio: cuentas por pagar a productores, anticipos y pagos"
"${PSQL[@]}" -d "$DB" -f migrations/20271204000100_acopio_cuentas_productores.sql
"${PSQL[@]}" -d "$DB" -f tests/436_acopio_pagos_apagado.sql
"${PSQL[@]}" -d "$DB" -f tests/437_acopio_pagos_encendido.sql
echo "→ ida y vuelta de la reversión de las cuentas de productores (se detiene si hay pagos o anticipos)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271204000100_acopio_cuentas_productores.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con pagos"; exit 1; fi
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.pagos_acopio') is not null and (select count(*) from public.pagos_acopio) = 11 and (select count(*) from public.aplicaciones_pago_acopio) = 9 and (select count(*) from public.cuentas_pagar_acopio) = 5 and exists (select 1 from pg_trigger where tgname = 'acopio_cuenta_de_liquidacion') and to_regclass('public.acopio_pagos_numeracion') is not null and position('aplicaciones_pago_acopio' in pg_get_functiondef('public.anular_liquidacion_acopio(uuid,text)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión detenida cambió algo"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "delete from public.acopio_pagos_eventos where pago_id is not null or aplicacion_id is not null" -c "delete from public.aplicaciones_pago_acopio" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20271204000100_acopio_cuentas_productores.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con pagos sin aplicar"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.pagos_acopio" >/dev/null
# Antes de quitar las cuentas avisa cuántas son y el plazo de pago que se pierde.
"${PSQL[@]}" -d "$DB" -f revertir/20271204000100_acopio_cuentas_productores.sql 2>&1 | grep "Se quitan 5 cuenta(s) por pagar sin pagos" >/dev/null || { echo "FALLÓ: la reversión no avisó cuántas cuentas quita"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.pagos_acopio') is null and to_regclass('public.aplicaciones_pago_acopio') is null and to_regclass('public.cuentas_pagar_acopio') is null and to_regclass('public.acopio_pagos_eventos') is null and not exists (select 1 from pg_trigger where tgname = 'acopio_cuenta_de_liquidacion') and to_regprocedure('public.acopio_cuenta_de_liquidacion()') is null and to_regprocedure('public.registrar_pago_acopio(jsonb)') is null and to_regprocedure('public.acopio_ve_pagos()') is null and to_regprocedure('public.acopio_convertir_cts(bigint,text,text,numeric)') is null and to_regprocedure('public.saldos_productores_acopio()') is null and to_regclass('public.acopio_pagos_numeracion') is null and to_regprocedure('public.acopio_tc_pago(date,text,numeric,text,boolean)') is null and to_regprocedure('public.fijar_tipo_cambio_pago_acopio(uuid,jsonb)') is null and to_regprocedure('public.guardar_reglas_pagos_acopio(jsonb)') is null and to_regprocedure('public.acopio_texto_comprobante(integer)') is null and not exists (select 1 from information_schema.columns where table_name = 'acopio_configuracion' and column_name in ('pago_plazo_dias', 'tc_manual_tolerancia_pct', 'pago_fecha_atras_dias')) and position('aplicaciones_pago_acopio' in pg_get_functiondef('public.anular_liquidacion_acopio(uuid,text)'::regprocedure)) = 0 and position('for no key update' in pg_get_functiondef('public.acopio_alerta_liquidacion()'::regprocedure)) = 0 and exists (select 1 from pg_trigger where tgname = 'acopio_alerta_liquidacion') and (select count(*) from public.liquidaciones_acopio where estado = 'aprobada') = 4 and to_regprocedure('public.preparar_liquidacion_acopio(jsonb)') is not null" | grep -qx t || { echo "FALLÓ: la reversión no quitó las cuentas de productores (o tocó la Parte C)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271204000100_acopio_cuentas_productores.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.pagos_acopio') is not null and (select siguiente = 1 from public.acopio_pagos_numeracion) and (select pago_plazo_dias is null and tc_manual_tolerancia_pct = 2 and pago_fecha_atras_dias = 7 from public.acopio_configuracion) and (select count(*) = 4 and sum(monto_cts) = 309530 and bool_and(vence_el is null and estado = 'vigente') from public.cuentas_pagar_acopio) and (select count(*) from public.acopio_pagos_eventos where evento = 'cuenta_creada' and detalle ->> 'al_migrar' = 'true') = 4 and position('for no key update of l' in pg_get_functiondef('public.acopio_alerta_liquidacion()'::regprocedure)) > 0 and position('aplicaciones_pago_acopio' in pg_get_functiondef('public.anular_liquidacion_acopio(uuid,text)'::regprocedure)) > 0 and not public.acopio_activo()" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar las cuentas de productores"; exit 1; }
# Fase 1 · E · Acopio de maní: reportes, tablero y tabla de permisos (solo lecturas). Aplicar, probar apagado y prendido
# (cifras contra datos hechos a mano), revertir (no hay datos propios: quita las funciones y deja las Partes A a D) y
# reaplicar.
echo "→ Fase 1 · E · Acopio: reportes, tablero y permisos por perfil"
"${PSQL[@]}" -d "$DB" -f migrations/20271205000100_acopio_reportes_roles.sql
"${PSQL[@]}" -d "$DB" -f tests/438_acopio_reportes_apagado.sql
"${PSQL[@]}" -d "$DB" -f tests/439_acopio_reportes_encendido.sql
echo "→ ida y vuelta de la reversión de los reportes del acopio"
"${PSQL[@]}" -d "$DB" -f revertir/20271205000100_acopio_reportes_roles.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.acopio_permisos()') is null and to_regprocedure('public.tablero_acopio()') is null and to_regprocedure('public.opciones_reportes_acopio()') is null and to_regprocedure('public.reporte_acopio_recepcion(date,date,uuid,text,uuid)') is null and to_regprocedure('public.reporte_acopio_calidad(date,date,uuid,text,uuid)') is null and to_regprocedure('public.reporte_acopio_microlotes(date,date,uuid,text,uuid)') is null and to_regprocedure('public.reporte_acopio_liquidaciones(date,date,uuid,text,uuid)') is null and to_regprocedure('public.reporte_acopio_pagos(date,date,uuid,text,uuid)') is null and to_regprocedure('public.reporte_acopio_saldos(uuid,text)') is null and to_regprocedure('public.acopio_ve_reporte(text)') is null and to_regprocedure('public.acopio_exigir_reporte(text,date,date)') is null and to_regprocedure('public.acopio_zona_normal(text)') is null and to_regprocedure('public.resumen_reporte_acopio(text,date,date,uuid,text,uuid,text,integer)') is null and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname in ('acopio_filas_recepcion', 'acopio_filas_microlotes', 'acopio_filas_calidad', 'acopio_filas_liquidaciones', 'acopio_filas_pagos', 'acopio_filas_saldos', 'acopio_filas_json', 'acopio_resumen_recepcion', 'acopio_resumen_calidad', 'acopio_resumen_microlotes', 'acopio_resumen_liquidaciones', 'acopio_resumen_saldos', 'acopio_resumen_pagos', 'acopio_reporte_completo', 'acopio_max_filas_reporte', 'acopio_tramo_antiguedad', 'acopio_vencimiento', 'acopio_texto_zona')) and to_regprocedure('public.saldos_productores_acopio()') is not null and to_regprocedure('public.acopio_ve_pagos()') is not null and (select count(*) from public.pagos_acopio where numero between 943901 and 943903) = 3 and (select count(*) from public.boletas_acopio where numero between 943901 and 943904) = 4" | grep -qx t || { echo "FALLÓ: la reversión no quitó los reportes del acopio (o tocó las Partes A a D)"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271205000100_acopio_reportes_roles.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.acopio_permisos()') is not null and to_regprocedure('public.tablero_acopio()') is not null and to_regprocedure('public.reporte_acopio_saldos(uuid,text)') is not null and not public.acopio_activo() and not has_function_privilege('anon', 'public.reporte_acopio_recepcion(date,date,uuid,text,uuid)', 'execute') and not has_function_privilege('authenticated', 'public.acopio_exigir_reporte(text,date,date)', 'execute') and not has_function_privilege('authenticated', 'public.acopio_filas_recepcion(date,date,uuid,text,uuid)', 'execute') and not has_function_privilege('authenticated', 'public.acopio_reporte_completo(text,date,date,uuid,text,uuid)', 'execute') and has_function_privilege('authenticated', 'public.resumen_reporte_acopio(text,date,date,uuid,text,uuid,text,integer)', 'execute') and not has_function_privilege('anon', 'public.resumen_reporte_acopio(text,date,date,uuid,text,uuid,text,integer)', 'execute')" | grep -qx t || { echo "FALLÓ: no se pudo volver a aplicar los reportes del acopio"; exit 1; }
# Turnos · E0: el administrador aprueba con motivo lo que él registró; producción sigue sin aprobar lo propio.
# Va al final porque 20270630000100 se vuelve a aplicar más arriba y redefine aprobar_turno.
echo "→ Turnos · E0: aprobar un turno propio (solo administrador, con motivo)"
"${PSQL[@]}" -d "$DB" -f migrations/20271206000100_turnos_aprobar_propio.sql
"${PSQL[@]}" -d "$DB" -f tests/442_turnos_aprobar_propio.sql
echo "→ ida y vuelta de la reversión de Turnos · E0"
"${PSQL[@]}" -d "$DB" -f revertir/20271206000100_turnos_aprobar_propio.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('Aprobación propia' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0 and position('quien registró el turno no lo aprueba' in lower(pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure))) > 0 and has_function_privilege('authenticated', 'public.aprobar_turno(uuid,text)', 'execute') and not has_function_privilege('anon', 'public.aprobar_turno(uuid,text)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de Turnos · E0 no restauró aprobar_turno"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271206000100_turnos_aprobar_propio.sql
# Turnos · E1: Cierre del día (Soya para leche). Aplicar, probar, revertir (se detiene con cierres vigentes; ida y
# vuelta) y reaplicar. Después de E0, que también redefine aprobar_turno.
echo "→ Turnos · E1: cierre del día de la soya"
"${PSQL[@]}" -d "$DB" -f migrations/20271208000100_cierre_dia_soya.sql
"${PSQL[@]}" -d "$DB" -f tests/444_cierre_dia_soya.sql
echo "→ ida y vuelta de la reversión del cierre del día (se detiene con cierres vigentes)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271208000100_cierre_dia_soya.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse con cierres vigentes"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = 'adm444@reynales.test'), 'role', 'authenticated')::text, false)" -c "set role authenticated" -c "select public.anular_cierre_dia(id, 'Prueba de reversión') from public.cierres_dia_planta where estado <> 'anulado'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20271208000100_cierre_dia_soya.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cierres_dia_planta') is null and to_regprocedure('public.linea_cierre_dia(uuid,date)') is null and to_regprocedure('public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid)') is null and not exists (select 1 from information_schema.columns where (table_name = 'lineas_planta' and column_name in ('registro_consumo', 'cierre_dia_desde')) or (table_name = 'eventos_turno' and column_name = 'cierre_dia_id')) and position('Aprobación propia' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) > 0 and position('Cierre del día' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión del cierre del día no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271208000100_cierre_dia_soya.sql
# Turnos · E2: medida de silo por altura y cierre de lote. Después de T3a (que se revierte y reaplica más arriba).
echo "→ Turnos · E2: medida de silo por altura y cierre de lote"
"${PSQL[@]}" -d "$DB" -f migrations/20271209000100_silos_altura_cierre_lote.sql
"${PSQL[@]}" -d "$DB" -f tests/445_silos_altura_cierre_lote.sql
echo "→ ida y vuelta de la reversión de E2 (se detiene con cierres de lote vigentes)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271209000100_silos_altura_cierre_lote.sql 2>/dev/null; then echo "FALLÓ: la reversión de E2 debía detenerse con cierres vigentes"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = 'adm445@reynales.test'), 'role', 'authenticated')::text, false)" -c "set role authenticated" -c "select public.anular_cierre_lote_silo(id, 'Prueba de reversión') from public.cierres_lote_silo where anulado_en is null" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20271209000100_silos_altura_cierre_lote.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cierres_lote_silo') is null and to_regclass('public.silos_tabla_altura') is null and to_regprocedure('public.kg_por_altura(uuid,numeric)') is null and to_regprocedure('public.registrar_cierre_lote_silo(uuid,text)') is null and not exists (select 1 from information_schema.columns where (table_name = 'conteos_silo' and column_name in ('altura_m', 'solo_anotar')) or (table_name = 'movimientos_lote' and column_name = 'cierre_lote_id')) and position('altura' in pg_get_functiondef('public.registrar_conteo_silo(uuid,jsonb)'::regprocedure)) = 0 and position('cierre' in pg_get_functiondef('public.conteo_silos(date)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.conteo_silos(date)', 'execute') and not has_function_privilege('anon', 'public.registrar_conteo_silo(uuid,jsonb)', 'execute') and (select sum(saldo_kg) from public.lotes_producidos l join public.silos s on s.id = l.silo_id where s.codigo = 'T445-A') = 90000" | grep -qx t || { echo "FALLÓ: la reversión de E2 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271209000100_silos_altura_cierre_lote.sql
# Etapa 2 · Datos para el costo: control de rendimiento al aprobar y resumen por turno y lote. Va después de E0 y
# E1, que también redefinen aprobar_turno. Aplicar, probar, revertir (ida y vuelta) y reaplicar.
echo "→ Etapa 2: datos para el costo (rendimiento al aprobar, turno_datos_costo, lote_datos_costo)"
"${PSQL[@]}" -d "$DB" -f migrations/20271210000100_datos_costo.sql
"${PSQL[@]}" -d "$DB" -f tests/446_datos_costo.sql
echo "→ ida y vuelta de la reversión de los datos para el costo"
"${PSQL[@]}" -d "$DB" -f revertir/20271210000100_datos_costo.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.turno_datos_costo(uuid)') is null and to_regprocedure('public.lote_datos_costo(uuid)') is null and to_regprocedure('public.datos_costo_turnos(uuid[])') is null and to_regprocedure('public.rendimiento_turno(uuid)') is null and not exists (select 1 from information_schema.columns where table_name = 'lineas_planta' and column_name in ('rendimiento_min_pct', 'rendimiento_max_pct')) and position('rendimiento' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0 and position('Cierre del día' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) > 0 and position('rendimiento' in pg_get_functiondef('public.aprobar_parte_diario(date,text[],jsonb)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.aprobar_turno(uuid,text)', 'execute') and not has_function_privilege('anon', 'public.aprobar_parte_diario(date,text[],jsonb)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de los datos para el costo no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271210000100_datos_costo.sql
# Turnos · E3a: harina estimada por horas de extrusora (solo cálculo). Aplicar, probar, revertir y reaplicar.
echo "→ Turnos · E3a: harina estimada por horas de extrusora"
"${PSQL[@]}" -d "$DB" -f migrations/20271211000100_harina_estimado_e3a.sql
"${PSQL[@]}" -d "$DB" -f tests/447_harina_estimado_e3a.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271211000100_harina_estimado_e3a.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.estimado_turno(uuid)') is null and to_regprocedure('public.guardar_estimado_linea(uuid,text,numeric,numeric)') is null and not exists (select 1 from information_schema.columns where table_name = 'lineas_planta' and column_name in ('registro_produccion', 'factor_capacidad', 'aditivos_receta_pct'))" | grep -qx t || { echo "FALLÓ: la reversión de E3a no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271211000100_harina_estimado_e3a.sql
# Turnos · E3b: harina asentada por receta, silos de producto y envasado desde el silo (redefine cerrar_turno,
# anular_evento_turno, envasar_turno, opciones_envasado y estimado_turno). Después de E3a.
echo "→ Turnos · E3b: harina asentada por receta y silos de producto"
"${PSQL[@]}" -d "$DB" -f migrations/20271212000100_harina_silos_e3b.sql
"${PSQL[@]}" -d "$DB" -f tests/448_harina_silos_e3b.sql
echo "→ reversión de E3b (se detiene con llenados; sin ellos, deja todo como antes; se deshace con rollback)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271212000100_harina_silos_e3b.sql 2>/dev/null; then echo "FALLÓ: la reversión de E3b debía detenerse con llenados registrados"; exit 1; fi
{ echo "begin;"
  echo "set session_replication_role = replica;"
  echo "delete from public.movimientos_lote where lote_id in (select l.id from public.lotes_producidos l join public.silos s on s.id = l.silo_id where s.linea_id is not null) or evento_turno_id in (select id from public.eventos_turno where tipo = 'llenado' or asiento_estimado);"
  echo "delete from public.lotes_producidos where silo_id in (select id from public.silos where linea_id is not null);"
  echo "delete from public.eventos_turno where tipo = 'llenado' or asiento_estimado;"
  echo "set session_replication_role = origin;"
  cat revertir/20271212000100_harina_silos_e3b.sql
  echo "do \$\$ begin if not (to_regprocedure('public.asentar_estimado(uuid)') is null and to_regprocedure('public.calcular_estimado_turno(uuid)') is null and to_regprocedure('public.estimado_real_silo(uuid,uuid)') is null and to_regprocedure('public.estimado_turno(uuid)') is not null and not exists (select 1 from information_schema.columns where (table_name = 'eventos_turno' and column_name = 'asiento_estimado') or (table_name = 'silos' and column_name = 'linea_id') or (table_name = 'lineas_planta' and column_name in ('silo_llenado_id', 'silo_materia_prima_id'))) and position('asentar' in pg_get_functiondef('public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)'::regprocedure)) = 0 and position('silos_producto' in pg_get_functiondef('public.opciones_envasado(uuid)'::regprocedure)) = 0 and position('silo de producto' in pg_get_functiondef('public.envasar_turno(uuid,jsonb)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)', 'execute') and not has_function_privilege('anon', 'public.envasar_turno(uuid,jsonb)', 'execute')) then raise exception 'FALLÓ: la reversión de E3b no dejó todo como antes'; end if; end \$\$;"
  echo "rollback;"
} | "${PSQL[@]}" -d "$DB"
# Permiso de los datos de costo de planta (administrador y gerencia). Después de la Etapa 2 (usa los datos de la 446).
echo "→ permiso de los datos de costo de planta"
"${PSQL[@]}" -d "$DB" -f migrations/20271215000100_permiso_costo_planta.sql
"${PSQL[@]}" -d "$DB" -f tests/450_permiso_costo_planta.sql
echo "→ ida y vuelta de la reversión del permiso de costo de planta"
"${PSQL[@]}" -d "$DB" -f revertir/20271215000100_permiso_costo_planta.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.puede_ver_costo_planta()') is null and position('puede_ver_costos()' in pg_get_functiondef('public.turno_datos_costo(uuid)'::regprocedure)) > 0 and position('puede_ver_costos()' in pg_get_functiondef('public.lote_datos_costo(uuid)'::regprocedure)) > 0 and has_function_privilege('authenticated', 'public.turno_datos_costo(uuid)', 'execute') and not has_function_privilege('anon', 'public.lote_datos_costo(uuid)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión del permiso de costo de planta no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271215000100_permiso_costo_planta.sql
# Turnos · E4: corte quincenal de la harina y factor de capacidad propuesto. Después de E3b.
echo "→ Turnos · E4: corte quincenal de la harina"
"${PSQL[@]}" -d "$DB" -f migrations/20271216000100_harina_corte_quincenal_e4.sql
"${PSQL[@]}" -d "$DB" -f tests/451_harina_corte_quincenal_e4.sql
echo "→ reversión de E4 (se detiene con cortes aprobados; sin ellos, deja todo como antes; se deshace con rollback)"
if "${PSQL[@]}" -d "$DB" -f revertir/20271216000100_harina_corte_quincenal_e4.sql 2>/dev/null; then echo "FALLÓ: la reversión de E4 debía detenerse con cortes aprobados"; exit 1; fi
{ echo "begin;"
  echo "set session_replication_role = replica;"
  echo "delete from public.movimientos_lote where corte_quincena_id is not null;"
  echo "delete from public.cortes_quincena;"
  echo "set session_replication_role = origin;"
  cat revertir/20271216000100_harina_corte_quincenal_e4.sql
  echo "do \$\$ begin if not (to_regclass('public.cortes_quincena') is null and to_regprocedure('public.corte_quincena(uuid,date)') is null and to_regprocedure('public.quincena_de(date)') is null and to_regprocedure('public.calcular_corte_quincena(uuid,date,timestamptz)') is null and not exists (select 1 from information_schema.columns where table_name = 'movimientos_lote' and column_name = 'corte_quincena_id') and to_regprocedure('public.estimado_real_silo(uuid,uuid)') is not null) then raise exception 'FALLÓ: la reversión de E4 no dejó todo como antes'; end if; end \$\$;"
  echo "rollback;"
} | "${PSQL[@]}" -d "$DB"
# Etapa 3 · Capacidad medida por línea (toneladas libres a 30 días). Aplicar, probar (460), revertir y reaplicar.
echo "→ Etapa 3: capacidad medida por línea"
"${PSQL[@]}" -d "$DB" -f migrations/20271220000100_capacidad_medida.sql
"${PSQL[@]}" -d "$DB" -f tests/460_capacidad_medida.sql
echo "→ ida y vuelta de la reversión de la capacidad medida"
"${PSQL[@]}" -d "$DB" -f revertir/20271220000100_capacidad_medida.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.capacidad_medida_lineas()') is null" | grep -qx t || { echo "FALLÓ: la reversión de la capacidad medida no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271220000100_capacidad_medida.sql
# Turnos · E1 (prueba de punta a punta 13-dic): llenado parcial al envasar con el turno abierto, corte y conteo sin doble
# ajuste, aviso de silo lleno. Después de E4. Aplicar, probar (461), revertir (ida y vuelta) y reaplicar.
echo "→ Turnos · E1: existencias de harina y silos"
"${PSQL[@]}" -d "$DB" -f migrations/20271221000100_turnos_e1_existencias.sql
"${PSQL[@]}" -d "$DB" -f tests/461_turnos_e1_existencias.sql
echo "→ ida y vuelta de la reversión de E1 de Turnos"
"${PSQL[@]}" -d "$DB" -f revertir/20271221000100_turnos_e1_existencias.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.asentar_estimado_turno(uuid,boolean)') is null and to_regprocedure('public.asentar_estimado_turno(uuid)') is not null and position('asentar_estimado_turno' in pg_get_functiondef('public.envasar_turno(uuid,jsonb)'::regprocedure)) = 0 and position('Resuelto por el corte quincenal' in pg_get_functiondef('public.aprobar_corte_quincena(uuid,boolean,text)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de E1 de Turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271221000100_turnos_e1_existencias.sql
# Turnos · E2 (prueba de punta a punta 13-dic): balance de harina con el llenado, una sola tolerancia (la de la línea) y
# capacidad de la línea estimada = suma de extrusoras. Después de E1. Aplicar, probar (462), revertir y reaplicar.
echo "→ Turnos · E2: balance de harina"
"${PSQL[@]}" -d "$DB" -f migrations/20271222000100_turnos_e2_balance_harina.sql
"${PSQL[@]}" -d "$DB" -f tests/462_turnos_e2_balance_harina.sql
echo "→ ida y vuelta de la reversión de E2 de Turnos"
"${PSQL[@]}" -d "$DB" -f revertir/20271222000100_turnos_e2_balance_harina.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.capacidad_extrusoras(uuid)') is null and position('llenado' in pg_get_functiondef('public.diferencia_turno(uuid)'::regprocedure)) = 0 and position('v_llenado' in pg_get_functiondef('public.calcular_balance_planta(uuid,uuid[],text)'::regprocedure)) = 0 and not exists (select 1 from pg_trigger where tgname in ('lineas_planta_capacidad_estimada', 'equipos_planta_capacidad_linea'))" | grep -qx t || { echo "FALLÓ: la reversión de E2 de Turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271222000100_turnos_e2_balance_harina.sql
# Etapa 2B · Costo de cierre mensual y piso con respaldo. Aplicar, probar (463, en transacción revertida), revertir y reaplicar.
echo "→ Etapa 2B: costo de cierre"
"${PSQL[@]}" -d "$DB" -f migrations/20271223000100_costo_cierre.sql
"${PSQL[@]}" -d "$DB" -f tests/463_costo_cierre.sql
echo "→ ida y vuelta de la reversión del costo de cierre"
"${PSQL[@]}" -d "$DB" -f revertir/20271223000100_costo_cierre.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.costos_cierre') is null and to_regprocedure('public.cargar_costo_cierre(date,uuid,uuid,numeric,numeric,numeric,numeric,numeric,numeric,numeric,numeric,text)') is null and (select count(*) from information_schema.parameters where specific_schema = 'public' and specific_name like 'capacidad\_medida\_lineas\_%' and parameter_mode = 'OUT') = 9" | grep -qx t || { echo "FALLÓ: la reversión del costo de cierre no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271223000100_costo_cierre.sql
# Turnos · E3 (prueba de punta a punta 13-dic): hora real de marcha, aditivos por receta, factor de Silos desde el
# último corte, silo de soya por defecto y envasado imposible. Después de E2. Aplicar, probar (464), revertir y reaplicar.
echo "→ Turnos · E3: entradas del turno"
"${PSQL[@]}" -d "$DB" -f migrations/20271224000100_turnos_e3_entradas.sql
"${PSQL[@]}" -d "$DB" -f tests/464_turnos_e3_entradas.sql
echo "→ ida y vuelta de la reversión de E3 de Turnos"
"${PSQL[@]}" -d "$DB" -f revertir/20271224000100_turnos_e3_entradas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.fijar_marcha_turno(uuid,time)') is null and to_regprocedure('public.guardar_silo_aditivos(uuid,uuid)') is null and not exists (select 1 from information_schema.columns where table_schema='public' and ((table_name='turnos_planta' and column_name='marcha_desde') or (table_name='lineas_planta' and column_name='silo_aditivos_id')))" | grep -qx t || { echo "FALLÓ: la reversión de E3 de Turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271224000100_turnos_e3_entradas.sql
# Turnos · E4 (prueba de punta a punta 13-dic): rendimiento con lo recuperado, mermas por motivo, un lote por día y
# asiento vigente al cerrar. Después de E3. Aplicar, probar (465), revertir y reaplicar.
echo "→ Turnos · E4: orden y limpieza"
"${PSQL[@]}" -d "$DB" -f migrations/20271225000100_turnos_e4_orden.sql
"${PSQL[@]}" -d "$DB" -f tests/465_turnos_e4_orden.sql
echo "→ ida y vuelta de la reversión de E4 de Turnos"
"${PSQL[@]}" -d "$DB" -f revertir/20271225000100_turnos_e4_orden.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('con_recuperado' in pg_get_functiondef('public.calcular_balance_planta(uuid,uuid[],text)'::regprocedure)) = 0 and position('fecha_produccion = t.fecha' in pg_get_functiondef('public.asentar_estimado_turno(uuid,boolean)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de E4 de Turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271225000100_turnos_e4_orden.sql
# Harina (plan del 13-dic): horómetro, energía por potencia, aditivos pesados y envasado desde silo. Después de E4.
# La reversión se detiene con envasados registrados: ida y vuelta ANTES de la prueba (466).
echo "→ Harina: horómetro, energía y envasado desde silo"
"${PSQL[@]}" -d "$DB" -f migrations/20271226000100_harina_horometro_envasado.sql
echo "→ ida y vuelta de la reversión de horómetro y envasado desde silo"
"${PSQL[@]}" -d "$DB" -f revertir/20271226000100_harina_horometro_envasado.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.envasar_desde_silo(jsonb)') is null and to_regclass('public.lecturas_horometro_turno') is null and to_regclass('public.envasados_silo') is null and not exists (select 1 from information_schema.columns where table_schema='public' and table_name='equipos_planta' and column_name in ('potencia_kw','horometro')) and position('lecturas_energia_turno' in pg_get_functiondef('public.calcular_balance_planta(uuid,uuid[],text)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión de horómetro y envasado no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271226000100_harina_horometro_envasado.sql
"${PSQL[@]}" -d "$DB" -f tests/466_harina_horometro_envasado.sql
# Producción v2 · P1: resumen por período y línea, con las pruebas de cuadre sobre los datos de todas las pruebas.
echo "→ Producción: resumen por período y pruebas de cuadre"
"${PSQL[@]}" -d "$DB" -f migrations/20271227000100_resumen_produccion.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271227000100_resumen_produccion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.resumen_produccion(date,date,uuid)') is null and to_regprocedure('public.resumen_produccion_linea(uuid,date,date)') is null" | grep -qx t || { echo "FALLÓ: la reversión del resumen de producción no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271227000100_resumen_produccion.sql
"${PSQL[@]}" -d "$DB" -f tests/467_resumen_produccion.sql
# Producción v2 · P3: categoría de paradas, equipo en fallas y datos de los reportes por turno y de paradas.
echo "→ Producción: reportes por turno y paradas con categoría"
"${PSQL[@]}" -d "$DB" -f migrations/20271228000100_reportes_paradas.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271228000100_reportes_paradas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.turnos_produccion(date,date,uuid)') is null and to_regprocedure('public.paradas_produccion(date,date,uuid)') is null and to_regprocedure('public.exigir_equipo_falla()') is null and not exists (select 1 from information_schema.columns where table_schema='public' and table_name='motivos_planta' and column_name in ('categoria','parada_tipo'))" | grep -qx t || { echo "FALLÓ: la reversión de reportes y paradas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271228000100_reportes_paradas.sql
"${PSQL[@]}" -d "$DB" -f tests/468_reportes_paradas.sql
# Producción v2 · P4: llenado en cascada de los silos de harina, metas por línea, conciliación y factor del corte.
echo "→ Producción: silos en cascada, metas y conciliación"
"${PSQL[@]}" -d "$DB" -f migrations/20271229000100_produccion_p4.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271229000100_produccion_p4.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.metas_produccion()') is null and to_regclass('public.conciliacion_turnos') is null and to_regprocedure('public.silo_siguiente_llenado(uuid,uuid)') is null and position('cascada' in pg_get_functiondef('public.asentar_estimado_turno(uuid,boolean)'::regprocedure)) = 0 and position('envasados_silo' in pg_get_functiondef('public.calcular_corte_quincena(uuid,date,timestamptz)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de P4 de Producción no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271229000100_produccion_p4.sql
"${PSQL[@]}" -d "$DB" -f tests/469_produccion_p4.sql
# Centro de alarmas: «Importaciones de SUNAT sin semana nueva» (mercado_lecturas sin semana nueva o con error).
echo "→ Centro de alarmas: importaciones de SUNAT sin semana nueva"
"${PSQL[@]}" -d "$DB" -f migrations/20271231000100_alarma_sunat_sin_semana.sql
"${PSQL[@]}" -d "$DB" -f revertir/20271231000100_alarma_sunat_sin_semana.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from public.alarma_tipos where tipo = 'mercado_sunat_sin_semana') and not exists (select 1 from public.configuracion where clave = 'mercado_sunat_sin_semana_dias') and position('mercado_sunat_sin_semana' in pg_get_functiondef('public.alarmas_fuentes_base(boolean)'::regprocedure)) = 0 and position('ajuste_lote_por_aprobar' in pg_get_functiondef('public.alarmas_fuentes_base(boolean)'::regprocedure)) > 0 and not has_function_privilege('authenticated', 'public.alarmas_fuentes_base(boolean)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de la alarma de SUNAT no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20271231000100_alarma_sunat_sin_semana.sql
"${PSQL[@]}" -d "$DB" -f tests/480_alarma_sunat_sin_semana.sql
echo "→ Cobranzas K1 · saldo inicial parcial y pedidos sin cuotas"
"${PSQL[@]}" -d "$DB" -f migrations/20280101000100_cobranzas_k1.sql
"${PSQL[@]}" -d "$DB" -f tests/481_cobranzas_k1.sql
echo "→ la reversión de K1 se detiene si ya se armaron cuotas con un saldo parcial"
if "${PSQL[@]}" -d "$DB" -f revertir/20280101000100_cobranzas_k1.sql 2>/dev/null; then echo "FALLÓ: la reversión debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cxc_bitacora where accion = 'armar_con_saldo_inicial'"
"${PSQL[@]}" -d "$DB" -f revertir/20280101000100_cobranzas_k1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.armar_cuotas_con_saldo(uuid,uuid,jsonb)') is null and to_regprocedure('public.cxc_saldo_inicial_suelto(uuid)') is null and position('cxc_saldo_inicial_suelto' in pg_get_functiondef('public.cxc_cuadrar_pedido(uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión no restauró R2"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280101000100_cobranzas_k1.sql
echo "→ Cobranzas K3 · semáforo para Almacén y alarmas de cobranza"
"${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure))" > /tmp/k3_fuentes_antes
"${PSQL[@]}" -d "$DB" -f migrations/20280102000100_cobranzas_k3.sql
"${PSQL[@]}" -d "$DB" -f tests/487_cobranzas_k3.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280102000100_cobranzas_k3.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure))" | diff -q - /tmp/k3_fuentes_antes >/dev/null || { echo "FALLÓ: la reversión de K3 no restauró alarmas_fuentes"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cxc_alarmas_fuentes()') is null and to_regprocedure('public.pagos_pedidos_almacen(uuid[])') is null and not exists (select 1 from public.alarma_tipos where tipo like 'cxc\\_%') and not exists (select 1 from public.alarmas where tipo like 'cxc\\_%')" | grep -qx t || { echo "FALLÓ: la reversión de K3 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280102000100_cobranzas_k3.sql
# ERP · E1 (una sola empresa): plantas, centros de costo, conceptos, terceros, cuentas y cajas, saldos de apertura.
echo "→ ERP · E1 base de tesorería"
"${PSQL[@]}" -d "$DB" -f migrations/20280201000100_erp_e1_base.sql
"${PSQL[@]}" -d "$DB" -f tests/482_erp_e1_base.sql
echo "→ ida y vuelta de la reversión de E1 (se detiene si hay datos cargados en E1)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('cuenta', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280201000100_erp_e1_base.sql 2>/dev/null; then echo "FALLÓ: la reversión de E1 debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280201000100_erp_e1_base.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.terceros') is null and to_regclass('public.unidades_negocio') is null and not exists (select 1 from public.configuracion where clave = 'tesoreria_fecha_corte') and not exists (select 1 from information_schema.columns where table_name in ('cuentas_bancarias', 'clientes') and column_name in ('tercero_id', 'clase')) and (select is_nullable from information_schema.columns where table_name = 'cuentas_bancarias' and column_name = 'ultimos4') = 'NO'" | grep -qx t || { echo "FALLÓ: la reversión de E1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280201000100_erp_e1_base.sql
# ERP · E2a: libro de tesorería (movimientos, transferencias, aprobaciones, tránsito y reversa).
echo "→ ERP · E2a libro de tesorería"
"${PSQL[@]}" -d "$DB" -f migrations/20280202000100_erp_e2a_libro.sql
"${PSQL[@]}" -d "$DB" -f tests/483_erp_e2a_libro.sql
echo "→ ida y vuelta de la reversión de E2a (se detiene si hay datos en el libro)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('limites', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280202000100_erp_e2a_libro.sql 2>/dev/null; then echo "FALLÓ: la reversión de E2a debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280202000100_erp_e2a_libro.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.tesoreria_operaciones') is null and to_regclass('public.tesoreria_movimientos') is null and not exists (select 1 from pg_policies where schemaname = 'storage' and policyname like 'tesoreria_archivo%') and not exists (select 1 from public.configuracion where clave in ('tesoreria_limites', 'tesoreria_propietarios')) and not exists (select 1 from information_schema.columns where table_name = 'conceptos_financieros' and column_name = 'clave_sistema') and to_regprocedure('public.tesoreria_saldos()') is null" | grep -qx t || { echo "FALLÓ: la reversión de E2a no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280202000100_erp_e2a_libro.sql
# ERP · E2b: Cobranzas, Acopio y Estiba llegan solos al libro.
echo "→ ERP · E2b módulos al libro"
"${PSQL[@]}" -d "$DB" -f migrations/20280203000100_erp_e2b_modulos.sql
"${PSQL[@]}" -d "$DB" -f tests/486_erp_e2b_modulos.sql
echo "→ ida y vuelta de la reversión de E2b (se detiene si un módulo ya llegó al libro)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('pago_modulo', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280203000100_erp_e2b_modulos.sql 2>/dev/null; then echo "FALLÓ: la reversión de E2b debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'pago_modulo'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280203000100_erp_e2b_modulos.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_name in ('pagos_acopio', 'pagos_estiba', 'anticipos_estiba') and column_name = 'cuenta_id') and to_regprocedure('public.tesoreria_pagos_sin_cuenta()') is null and not exists (select 1 from pg_trigger where tgname in ('abono_libro', 'pago_acopio_libro', 'tesoreria_origen_modulo')) and (select count(*) from public.conceptos_financieros where clave_sistema is not null) = 4" | grep -qx t || { echo "FALLÓ: la reversión de E2b no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280203000100_erp_e2b_modulos.sql
# ERP · E3: arqueo de caja, conciliación de banco, partidas y control.
echo "→ ERP · E3 arqueo y conciliación"
"${PSQL[@]}" -d "$DB" -f migrations/20280204000100_erp_e3_arqueo_conciliacion.sql
"${PSQL[@]}" -d "$DB" -f tests/488_erp_e3_arqueo_conciliacion.sql
echo "→ ida y vuelta de la reversión de E3 (se detiene si ya hay arqueos o conciliaciones)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('arqueo', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280204000100_erp_e3_arqueo_conciliacion.sql 2>/dev/null; then echo "FALLÓ: la reversión de E3 debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'arqueo'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280204000100_erp_e3_arqueo_conciliacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.tesoreria_arqueos') is null and to_regclass('public.tesoreria_conciliaciones') is null and not exists (select 1 from information_schema.columns where table_name = 'tesoreria_movimientos' and column_name = 'conciliacion_id') and not exists (select 1 from public.conceptos_financieros where clave_sistema in ('faltante_caja', 'sobrante_caja')) and not exists (select 1 from public.configuracion where clave = 'tesoreria_control') and to_regprocedure('public.tesoreria_control()') is null and not exists (select 1 from pg_trigger where tgname = 'ajuste_arqueo')" | grep -qx t || { echo "FALLÓ: la reversión de E3 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280204000100_erp_e3_arqueo_conciliacion.sql
# ERP · E4a: facturas de venta, notas de crédito y libro de ventas.
echo "→ ERP · E4a facturas, notas de crédito y libro de ventas"
"${PSQL[@]}" -d "$DB" -f migrations/20280205000100_erp_e4a_facturas.sql
"${PSQL[@]}" -d "$DB" -f tests/495_erp_e4a_facturas.sql
echo "→ ida y vuelta de la reversión de E4a (se detiene si ya hay documentos registrados desde el sistema)"
"${PSQL[@]}" -d "$DB" -c "insert into public.cxc_bitacora (entidad, entidad_id, accion) values ('documento', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280205000100_erp_e4a_facturas.sql 2>/dev/null; then echo "FALLÓ: la reversión de E4a debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cxc_bitacora where entidad = 'documento'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280205000100_erp_e4a_facturas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.ventas_documentos') is null and not exists (select 1 from information_schema.columns where (table_name = 'cxc_cuotas' and column_name = 'factura_id') or (table_name = 'cxc_ajustes' and column_name = 'documento_id')) and not exists (select 1 from pg_trigger where tgname in ('cxc_cuota_factura', 'cxc_cuota_factura_monto')) and position('documento_id' in pg_get_functiondef('public.cxc_cuadrar_pedido(uuid)'::regprocedure)) = 0 and position('documento_id' in pg_get_functiondef('public.guardar_cuotas_pedido(uuid,jsonb)'::regprocedure)) = 0 and position('documento_id' in pg_get_functiondef('public.resolver_ajuste_cxc(uuid,boolean,text)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.resolver_ajuste_cxc(uuid,boolean,text)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de E4a no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280205000100_erp_e4a_facturas.sql
# ERP · E4b: límite de crédito, aprobación de gerencia, seguimiento de cobranza y antigüedad.
echo "→ ERP · E4b límite de crédito, gestión de cobranza y antigüedad"
"${PSQL[@]}" -d "$DB" -f migrations/20280206000100_erp_e4b_credito_gestion.sql
"${PSQL[@]}" -d "$DB" -f tests/496_erp_e4b_credito_gestion.sql
echo "→ ida y vuelta de la reversión de E4b (se detiene si ya hay gestiones o límites)"
"${PSQL[@]}" -d "$DB" -c "insert into public.cxc_bitacora (entidad, entidad_id, accion) values ('gestion', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280206000100_erp_e4b_credito_gestion.sql 2>/dev/null; then echo "FALLÓ: la reversión de E4b debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.cxc_bitacora where entidad = 'gestion'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280206000100_erp_e4b_credito_gestion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cxc_limites_credito') is null and to_regclass('public.cxc_gestiones') is null and to_regclass('public.cxc_credito_aprobaciones') is null and not exists (select 1 from pg_trigger where tgname = 'cxc_credito_al_confirmar') and to_regprocedure('public.cxc_antiguedad(date,uuid)') is null" | grep -qx t || { echo "FALLÓ: la reversión de E4b no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280206000100_erp_e4b_credito_gestion.sql
# ERP · E5a: cuentas por pagar generales (documentos, cuotas, aprobaciones, retención, bancarización, antigüedad).
echo "→ ERP · E5a cuentas por pagar"
"${PSQL[@]}" -d "$DB" -f migrations/20280207000100_erp_e5a_cxp.sql
"${PSQL[@]}" -d "$DB" -f tests/498_erp_e5a_cxp.sql
echo "→ ida y vuelta de la reversión de E5a (se detiene si ya hay documentos por pagar)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('cxp', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280207000100_erp_e5a_cxp.sql 2>/dev/null; then echo "FALLÓ: la reversión de E5a debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'cxp'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280207000100_erp_e5a_cxp.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cxp_documentos') is null and to_regclass('public.cxp_cuotas') is null and to_regprocedure('public.cxp_antiguedad(date,uuid)') is null and not exists (select 1 from public.configuracion where clave like 'cxp_%')" | grep -qx t || { echo "FALLÓ: la reversión de E5a no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280207000100_erp_e5a_cxp.sql
# ERP · E5b: propuesta de pagos y pago agrupado (un pago y un hecho del libro por tercero).
echo "→ ERP · E5b pagos de cuentas por pagar"
"${PSQL[@]}" -d "$DB" -f migrations/20280208000100_erp_e5b_pagos_cxp.sql
"${PSQL[@]}" -d "$DB" -f tests/499_erp_e5b_pagos_cxp.sql
"${PSQL[@]}" -d "$DB" -f tests/498_erp_e5a_cxp.sql
echo "→ ida y vuelta de la reversión de E5b (se detiene si ya hay pagos)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('cxp_pago', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280208000100_erp_e5b_pagos_cxp.sql 2>/dev/null; then echo "FALLÓ: la reversión de E5b debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'cxp_pago'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280208000100_erp_e5b_pagos_cxp.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cxp_pagos') is null and to_regprocedure('public.pagar_cuotas_cxp(jsonb)') is null and position('cxp_aplicaciones' in pg_get_functiondef('public.cxp_pagado_cuota(uuid)'::regprocedure)) = 0 and position('cxp' in pg_get_functiondef('public.tesoreria_origenes(uuid[])'::regprocedure)) = 0 and not exists (select 1 from public.conceptos_financieros where clave_sistema = 'retenciones_sin')" | grep -qx t || { echo "FALLÓ: la reversión de E5b no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280208000100_erp_e5b_pagos_cxp.sql
# ERP · E6a: anticipos a proveedores (dos aprobaciones, aplicar sin mover la caja, devolución) y saldo unificado.
echo "→ ERP · E6a anticipos a proveedores"
"${PSQL[@]}" -d "$DB" -f migrations/20280209000100_erp_e6a_anticipos.sql
"${PSQL[@]}" -d "$DB" -f tests/500_erp_e6a_anticipos.sql
"${PSQL[@]}" -d "$DB" -f tests/499_erp_e5b_pagos_cxp.sql
echo "→ ida y vuelta de la reversión de E6a (se detiene si ya hay anticipos)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('cxp_anticipo', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280209000100_erp_e6a_anticipos.sql 2>/dev/null; then echo "FALLÓ: la reversión de E6a debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'cxp_anticipo'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280209000100_erp_e6a_anticipos.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.cxp_anticipos') is null and to_regprocedure('public.registrar_anticipo_cxp(jsonb)') is null and to_regprocedure('public.anticipos_unificados()') is null and position('cxp_anticipo' in pg_get_functiondef('public.cxp_pagado_cuota(uuid)'::regprocedure)) = 0 and position('cxp_aplicaciones' in pg_get_functiondef('public.cxp_pagado_cuota(uuid)'::regprocedure)) > 0 and position('/tesoreria/anticipos#' in pg_get_functiondef('public.tesoreria_origenes(uuid[])'::regprocedure)) = 0 and position('/tesoreria/pagar/pagos#' in pg_get_functiondef('public.tesoreria_origenes(uuid[])'::regprocedure)) > 0 and not exists (select 1 from public.conceptos_financieros where clave_sistema in ('anticipo_proveedor', 'devolucion_anticipo'))" | grep -qx t || { echo "FALLÓ: la reversión de E6a no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280209000100_erp_e6a_anticipos.sql
# ERP · E6b: fondos por rendir (rendición por comprobante, devolución, reintegro, atraso) y caja chica de fondo fijo.
echo "→ ERP · E6b fondos por rendir y caja chica"
"${PSQL[@]}" -d "$DB" -f migrations/20280220000100_erp_e6b_fondos_caja_chica.sql
"${PSQL[@]}" -d "$DB" -f tests/502_erp_e6b_fondos_caja_chica.sql
"${PSQL[@]}" -d "$DB" -f tests/500_erp_e6a_anticipos.sql
echo "→ ida y vuelta de la reversión de E6b (se detiene si ya hay fondos o gastos)"
"${PSQL[@]}" -d "$DB" -c "insert into public.tesoreria_bitacora (entidad, entidad_id, accion) values ('fondo', gen_random_uuid(), 'prueba')" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280220000100_erp_e6b_fondos_caja_chica.sql 2>/dev/null; then echo "FALLÓ: la reversión de E6b debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.tesoreria_bitacora where entidad = 'fondo'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280220000100_erp_e6b_fondos_caja_chica.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.fondos_rendir') is null and to_regclass('public.caja_chica_gastos') is null and to_regprocedure('public.registrar_gasto_caja(jsonb)') is null and to_regprocedure('public.tesoreria_transferencia_modulo(text,text,uuid,uuid,date,numeric,text,text,uuid)') is null and position('/tesoreria/fondos#' in pg_get_functiondef('public.tesoreria_origenes(uuid[])'::regprocedure)) = 0 and position('/tesoreria/anticipos#' in pg_get_functiondef('public.tesoreria_origenes(uuid[])'::regprocedure)) > 0 and position('fondos' in pg_get_functiondef('public.trg_tesoreria_origen_modulo()'::regprocedure)) = 0 and not exists (select 1 from public.conceptos_financieros where clave_sistema in ('fondo_por_rendir', 'devolucion_fondo')) and not exists (select 1 from public.configuracion where clave = 'tesoreria_caja_chica')" | grep -qx t || { echo "FALLÓ: la reversión de E6b no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280220000100_erp_e6b_fondos_caja_chica.sql
# Finanzas · F1: tercero obligatorio y libro único de partidas (lo que nos deben y lo que debemos, por tercero).
echo "→ Finanzas · F1 tercero único y libro de partidas"
"${PSQL[@]}" -d "$DB" -f migrations/20280225000100_fin_f1_partidas.sql >/dev/null
"${PSQL[@]}" -d "$DB" -f tests/508_fin_f1_partidas.sql
echo "→ los módulos siguen funcionando con el libro sincronizándose (sin errores de sincronización)"
for t in 481_cobranzas_k1 495_erp_e4a_facturas 496_erp_e4b_credito_gestion 498_erp_e5a_cxp 499_erp_e5b_pagos_cxp 500_erp_e6a_anticipos 502_erp_e6b_fondos_caja_chica; do
  "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" >/dev/null
done
"${PSQL[@]}" -d "$DB" -tAc "select count(*) = 0 from public.fin_sinc_errores" | grep -qx t || { echo "FALLÓ: hubo errores de sincronización del libro"; "${PSQL[@]}" -d "$DB" -c "select * from public.fin_sinc_errores"; exit 1; }
echo "→ ida y vuelta de la reversión de F1 (se detiene si ya hay partidas)"
"${PSQL[@]}" -d "$DB" -tAc "select public.fin_resincronizar()" >/dev/null
"${PSQL[@]}" -d "$DB" -tAc "select count(*) > 0 from public.partidas" | grep -qx t || { echo "FALLÓ: la base de prueba debía tener partidas"; exit 1; }
if "${PSQL[@]}" -d "$DB" -f revertir/20280225000100_fin_f1_partidas.sql 2>/dev/null; then echo "FALLÓ: la reversión de F1 debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "truncate public.compensacion_lineas, public.compensaciones, public.partidas, public.fin_sinc_errores" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280225000100_fin_f1_partidas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.partidas') is null and to_regprocedure('public.fin_resincronizar()') is null and not exists (select 1 from pg_attribute where attrelid = 'public.clientes'::regclass and attname = 'tercero_id' and attnotnull) and not exists (select 1 from pg_attribute where attrelid = 'public.terceros'::regclass and attname = 'sistema' and not attisdropped) and position('cxp_documentos' in pg_get_functiondef('public.unir_terceros(uuid,uuid,text)'::regprocedure)) = 0 and not exists (select 1 from pg_trigger where tgname = 'fin_sinc')" | grep -qx t || { echo "FALLÓ: la reversión de F1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280225000100_fin_f1_partidas.sql >/dev/null

# Finanzas · F1 (B): consultas de Posición y Terceros (saldos, estado de cuenta, antigüedad).
echo "→ Finanzas · F1 consultas de Posición y Terceros"
"${PSQL[@]}" -d "$DB" -f migrations/20280225000200_fin_f1_consultas.sql >/dev/null
"${PSQL[@]}" -d "$DB" -f tests/509_fin_f1_consultas.sql
echo "→ ida y vuelta de la reversión de las consultas de F1"
"${PSQL[@]}" -d "$DB" -f revertir/20280225000200_fin_f1_consultas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.fin_terceros_saldos(text,text)') is null and to_regprocedure('public.fin_estado_cuenta(uuid,date,date)') is null and to_regprocedure('public.fin_antiguedad(text)') is null and to_regprocedure('public.fin_tercero_roles(uuid)') is null" | grep -qx t || { echo "FALLÓ: la reversión de las consultas de F1 no las quitó"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280225000200_fin_f1_consultas.sql >/dev/null

# Finanzas · F2: orden de compra → recepción → factura con cotejo de tres vías; recibido sin facturar.
echo "→ Finanzas · F2 compras con orden de compra"
"${PSQL[@]}" -d "$DB" -f migrations/20280226000100_fin_f2_compras.sql >/dev/null
"${PSQL[@]}" -d "$DB" -f tests/510_fin_f2_compras.sql
echo "→ ida y vuelta de la reversión de F2 (se detiene si ya hay órdenes de compra)"
"${PSQL[@]}" -d "$DB" -c "insert into public.ordenes_compra (numero, tercero_id, categoria, fecha, moneda, concepto_id, total, equivalente_bs, firmas_requeridas, estado) select 'OC-PRUEBA', (select id from public.terceros where sistema is null limit 1), 'otro', current_date, 'BOB', (select id from public.conceptos_financieros where tipo = 'egreso' limit 1), 1, 1, 0, 'aprobada'" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280226000100_fin_f2_compras.sql 2>/dev/null; then echo "FALLÓ: la reversión de F2 debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.ordenes_compra where numero = 'OC-PRUEBA'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280226000100_fin_f2_compras.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.ordenes_compra') is null and to_regprocedure('public.registrar_factura_oc(uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_name = 'cxp_documentos' and column_name in ('orden_id', 'cotejo'))" | grep -qx t || { echo "FALLÓ: la reversión de F2 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280226000100_fin_f2_compras.sql >/dev/null
echo "→ Finanzas F3: la deuda del cliente nace con la factura; anticipos de clientes en el libro"
"${PSQL[@]}" -d "$DB" -f migrations/20280227000100_fin_f3_ventas.sql >/dev/null
"${PSQL[@]}" -d "$DB" -f tests/511_fin_f3_ventas.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280227000100_fin_f3_ventas.sql >/dev/null
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.fin_partidas_abiertas()') is null and to_regprocedure('public.fin_anticipos()') is null and not exists (select 1 from public.partidas where clase = 'venta_por_facturar') and position('venta_por_facturar' in pg_get_functiondef('public.fin_sinc_cxc_cuota(uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de F3 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280227000100_fin_f3_ventas.sql >/dev/null
echo "→ Finanzas F4: propuesta de pagos semanal con firmas y control de cambio de cuenta"
"${PSQL[@]}" -d "$DB" -f migrations/20280228000100_fin_f4_pagos.sql >/dev/null
"${PSQL[@]}" -d "$DB" -f tests/512_fin_f4_pagos.sql
echo "→ ida y vuelta de la reversión de F4 (se detiene si ya hay cuentas de terceros)"
"${PSQL[@]}" -d "$DB" -c "insert into public.terceros_cuentas (tercero_id, banco, numero, moneda) select id, 'Banco', '1234', 'BOB' from public.terceros where sistema is null limit 1" >/dev/null
if "${PSQL[@]}" -d "$DB" -f revertir/20280228000100_fin_f4_pagos.sql 2>/dev/null; then echo "FALLÓ: la reversión de F4 debía detenerse"; exit 1; fi
"${PSQL[@]}" -d "$DB" -c "delete from public.terceros_cuentas where numero = '1234' and banco = 'Banco'" >/dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280228000100_fin_f4_pagos.sql >/dev/null
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.propuestas_pago') is null and to_regclass('public.terceros_cuentas') is null and to_regprocedure('public.fin_propuesta_pagar(uuid,jsonb)') is null" | grep -qx t || { echo "FALLÓ: la reversión de F4 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280228000100_fin_f4_pagos.sql >/dev/null
# Producción · Fase 1 (revisión crítica): consumo medido en el cierre del día, punto de rechazo, factor fijo por turno,
# kg/t sin aditivos e interruptores de control (nacen apagados).
echo "→ Producción · Fase 1: medir en lugar de deducir"
"${PSQL[@]}" -d "$DB" -f migrations/20280210000100_produccion_f1_medicion.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280210000100_produccion_f1_medicion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.controles_produccion') is null and to_regprocedure('public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid)') is not null and to_regprocedure('public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_name in ('cierres_dia_planta', 'turnos_planta', 'motivos_planta') and column_name in ('consumo_medido_kg', 'factor_capacidad', 'etapa_id') and table_name <> 'eventos_turno') and position('kg_t_con_aditivos' in pg_get_functiondef('public.calcular_balance_planta(uuid,uuid[],text)'::regprocedure)) = 0 and has_function_privilege('authenticated', 'public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid)', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de la fase 1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280210000100_produccion_f1_medicion.sql
"${PSQL[@]}" -d "$DB" -f tests/483_produccion_f1_medicion.sql
echo "→ Producción · Fase 2: controles de turno, parte diario y cierre del día"
"${PSQL[@]}" -d "$DB" -f migrations/20280211000100_produccion_f2_controles.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280211000100_produccion_f2_controles.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.alertas_turno(uuid)') is null and to_regprocedure('public.fin_ultimo_turno(uuid,date)') is null and to_regprocedure('public.control_valor(text,numeric)') is null and not exists (select 1 from information_schema.columns where (table_name = 'eventos_turno' and column_name = 'ocurrido_en') or (table_name = 'controles_produccion' and column_name in ('valor', 'unidad'))) and position('alertas_turno' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0 and position('mp_cuarentena' in pg_get_functiondef('public.registrar_recepcion(jsonb)'::regprocedure)) = 0 and (select count(*) from public.controles_produccion) = 1" | grep -qx t || { echo "FALLÓ: la reversión de la fase 2 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280211000100_produccion_f2_controles.sql
"${PSQL[@]}" -d "$DB" -f tests/484_produccion_f2_controles.sql
echo "→ Producción · Fase 3: trazabilidad, certificado congelado, seguridad y fechas"
"${PSQL[@]}" -d "$DB" -f migrations/20280212000100_produccion_f3_trazabilidad_seguridad.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280212000100_produccion_f3_trazabilidad_seguridad.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.trazabilidad_lote(uuid)') is null and to_regprocedure('public.congelar_coa(uuid,jsonb)') is null and to_regprocedure('public.lotes_entrada_lote(uuid)') is null and to_regprocedure('public.anular_evento_turno(uuid,text)') is not null and to_regprocedure('public.anular_evento_turno(uuid,text,uuid,text)') is null and not exists (select 1 from information_schema.columns where (table_name = 'coa_lotes' and column_name in ('contenido', 'congelado_en', 'congelado_por')) or (table_name = 'jefes_turno' and column_name = 'pin_bloqueos') or (table_name = 'eventos_turno' and column_name = 'anulado_jefe_id')) and not exists (select 1 from pg_trigger where tgname in ('movimientos_lote_turno', 'lotes_producidos_codigo_unico', 'lotes_producidos_vence')) and position('{4,6}' in pg_get_functiondef('public.verificar_pin_jefe(uuid,text)'::regprocedure)) > 0 and position('current_date' in pg_get_functiondef('public.lotes_en_silos(uuid)'::regprocedure)) > 0 and not exists (select 1 from public.controles_produccion where fase = 3)" | grep -qx t || { echo "FALLÓ: la reversión de la fase 3 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280212000100_produccion_f3_trazabilidad_seguridad.sql
"${PSQL[@]}" -d "$DB" -f tests/485_produccion_f3_trazabilidad_seguridad.sql
echo "→ Plan de producción · Fase 1: números confiables"
"${PSQL[@]}" -d "$DB" -f migrations/20280213000100_plan_produccion_f1.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280213000100_plan_produccion_f1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.datos_plan_produccion()') is null and to_regprocedure('public.datos_plan_planta()') is not null" | grep -qx t || { echo "FALLÓ: la reversión de la fase 1 del plan no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280213000100_plan_produccion_f1.sql
"${PSQL[@]}" -d "$DB" -f tests/488_plan_produccion_f1.sql
echo "→ Plan de producción · Fase 2: plan aprobado, días congelados, cumplimiento y paradas por línea"
"${PSQL[@]}" -d "$DB" -f migrations/20280214000100_plan_produccion_f2.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280214000100_plan_produccion_f2.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.planes_produccion') is null and to_regclass('public.productos_plan_historial') is null and to_regprocedure('public.dia_planta(timestamptz)') is null and to_regprocedure('public.datos_plan_produccion()') is not null and exists (select 1 from pg_constraint where conname = 'paradas_planta_fecha_key') and not exists (select 1 from information_schema.columns where table_name = 'paradas_planta' and column_name in ('linea_id', 'horas'))" | grep -qx t || { echo "FALLÓ: la reversión de la fase 2 del plan no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280214000100_plan_produccion_f2.sql
"${PSQL[@]}" -d "$DB" -f tests/489_plan_produccion_f2.sql
echo "→ Plan de producción · Fase 3: materia prima, arribos, rendimientos, rechazo y plan nivelado"
"${PSQL[@]}" -d "$DB" -f migrations/20280215000100_plan_produccion_f3.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280215000100_plan_produccion_f3.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.arribos_mp_programados') is null and to_regprocedure('public.guardar_modo_plan(uuid,boolean,numeric,text)') is null and to_regprocedure('public.guardar_materia_prima_linea(uuid,uuid,numeric,numeric,uuid)') is null and to_regprocedure('public.guardar_parametros_plan(uuid,numeric,integer,numeric,text)') is not null and position('materias' in pg_get_functiondef('public.datos_plan_produccion()'::regprocedure)) = 0 and position('plan_nivelado' in pg_get_functiondef('public.trg_productos_plan_historial()'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where (table_name = 'lineas_planta' and column_name in ('materia_prima_id', 'rendimiento_plan_pct', 'rechazo_pct', 'rechazo_a_linea_id')) or (table_name in ('productos', 'productos_plan_historial') and column_name in ('plan_nivelado', 'lote_minimo_kg')))" | grep -qx t || { echo "FALLÓ: la reversión de la fase 3 del plan no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280215000100_plan_produccion_f3.sql
"${PSQL[@]}" -d "$DB" -f tests/490_plan_produccion_f3.sql
echo "→ Producción · Registro del turno en planta: duración desde la apertura, horómetro, paradas y mermas"
"${PSQL[@]}" -d "$DB" -f migrations/20280216000100_produccion_turno_planta.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280216000100_produccion_turno_planta.sql
"${PSQL[@]}" -d "$DB" -f tests/494_produccion_turno_planta.sql
echo "→ Producción · revisión y aprobación del turno: una sola duración y alertas rojas que bloquean"
"${PSQL[@]}" -d "$DB" -f migrations/20280217000100_produccion_turno_aprobacion.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280217000100_produccion_turno_aprobacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.alertas_rojas_turno_interna(uuid)') is null and to_regprocedure('public.num_es(numeric,text)') is null and not exists (select 1 from pg_trigger where tgname = 'turnos_planta_sin_alertas_rojas') and position('periodo_turno_real' in pg_get_functiondef('public.oee_turnos(uuid[])'::regprocedure)) = 0 and position('horas_horometro' in pg_get_functiondef('public.datos_costo_turnos(uuid[])'::regprocedure)) = 0 and position('alertas_rojas' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0 and not exists (select 1 from public.controles_produccion where clave in ('aprobar_horometro_imposible', 'aprobar_oee_imposible', 'aprobar_balance_fuera', 'aprobacion_propia_sin_rojas'))" | grep -qx t || { echo "FALLÓ: la reversión de la revisión del turno no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280217000100_produccion_turno_aprobacion.sql
"${PSQL[@]}" -d "$DB" -f tests/497_produccion_turno_aprobacion.sql
echo "→ Producción · Envasado desde silo con tope, código PT y origen del lote (obs. 44-60)"
"${PSQL[@]}" -d "$DB" -f migrations/20280218000100_produccion_envasado_lotes.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280218000100_produccion_envasado_lotes.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.tope_envasado_silo(uuid)') is null and to_regprocedure('public.codigo_lote_pt(text)') is null and not exists (select 1 from information_schema.columns where (table_name = 'lotes_producidos' and column_name = 'lote_origen_id') or (table_name = 'envasados_silo' and column_name = 'nave')) and position('envasado_tope_silo' in pg_get_functiondef('public.envasar_desde_silo(jsonb)'::regprocedure)) = 0 and position('envasados_silo' in pg_get_functiondef('public.lotes_entrada_lote(uuid)'::regprocedure)) = 0 and not exists (select 1 from public.controles_produccion where clave like 'envasado_%')" | grep -qx t || { echo "FALLÓ: la reversión del envasado con tope no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280218000100_produccion_envasado_lotes.sql
"${PSQL[@]}" -d "$DB" -f tests/500_produccion_envasado_lotes.sql
# Lotes · análisis: fotos opcionales en rojo fenol y control en planta (certificado del laboratorio sigue obligatorio).
echo "→ Lotes · fotos opcionales en los análisis"
"${PSQL[@]}" -d "$DB" -f migrations/20280221000100_analisis_fotos_opcionales.sql
"${PSQL[@]}" -d "$DB" -f tests/503_analisis_fotos_opcionales.sql
echo "→ ida y vuelta de la reversión (fotos opcionales)"
"${PSQL[@]}" -d "$DB" -f revertir/20280221000100_analisis_fotos_opcionales.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('Saque la foto de la placa' in pg_get_functiondef('public.registrar_rojo_fenol(uuid,text,text[],text)'::regprocedure)) > 0 and position('Saque la foto de la muestra' in pg_get_functiondef('public.registrar_analisis(uuid,text,jsonb)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión de fotos opcionales no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280221000100_analisis_fotos_opcionales.sql
# Lotes · certificado del laboratorio: archivo opcional (sigue haciendo falta el informe para liberar).
echo "→ Lotes · certificado del laboratorio opcional"
"${PSQL[@]}" -d "$DB" -f migrations/20280222000100_certificado_opcional.sql
"${PSQL[@]}" -d "$DB" -f tests/504_certificado_opcional.sql
echo "→ ida y vuelta de la reversión (certificado opcional)"
"${PSQL[@]}" -d "$DB" -f revertir/20280222000100_certificado_opcional.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('Adjunte la foto o el PDF del certificado' in pg_get_functiondef('public.registrar_analisis(uuid,text,jsonb)'::regprocedure)) > 0 and position('Certificado del laboratorio (foto o PDF)' in pg_get_functiondef('public.requisitos_liberar(uuid)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión del certificado opcional no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280222000100_certificado_opcional.sql
# Lotes · los sacos envasados desde silo heredan la liberación y la retención de su lote de silo.
echo "→ Lotes · sacos heredan la liberación del silo"
"${PSQL[@]}" -d "$DB" -f migrations/20280229000100_sacos_heredan_silo.sql
"${PSQL[@]}" -d "$DB" -f tests/513_sacos_heredan_silo.sql
echo "→ ida y vuelta de la reversión (sacos heredan del silo)"
"${PSQL[@]}" -d "$DB" -f revertir/20280229000100_sacos_heredan_silo.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.sincronizar_sacos_silo(uuid)') is null and not exists (select 1 from pg_trigger where tgname in ('envasados_silo_sincroniza_sacos', 'lotes_producidos_sincroniza_sacos')) and position('Lote de silo de origen' in pg_get_functiondef('public.requisitos_liberar(uuid)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de sacos heredan del silo no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280229000100_sacos_heredan_silo.sql
# Producción · ajuste de envasado controlado: toma de los otros silos de la línea y el turno tardío no duplica.
echo "→ Producción · ajuste de envasado controlado"
"${PSQL[@]}" -d "$DB" -f migrations/20280301000100_ajuste_envasado_controlado.sql
"${PSQL[@]}" -d "$DB" -f tests/514_ajuste_envasado_controlado.sql
echo "→ ida y vuelta de la reversión (ajuste de envasado controlado)"
"${PSQL[@]}" -d "$DB" -f revertir/20280301000100_ajuste_envasado_controlado.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.ajustes_envasado') is null and to_regprocedure('public.absorber_ajustes_envasado(uuid,numeric,jsonb)') is null and position('envasado_ajuste_controlado' in pg_get_functiondef('public.envasar_desde_silo(jsonb)'::regprocedure)) = 0 and position('absorber_ajustes_envasado' in pg_get_functiondef('public.asentar_estimado_turno(uuid,boolean)'::regprocedure)) = 0 and not exists (select 1 from public.controles_produccion where clave = 'envasado_ajuste_controlado')" | grep -qx t || { echo "FALLÓ: la reversión del ajuste de envasado controlado no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280301000100_ajuste_envasado_controlado.sql
# ERP · Fase 1 · Compras y deudas (módulo nuevo erp_*: terceros, libro de deudas, soya por lote, compras, fletes, estiba, pagos).
echo "→ ERP · fase 1 · compras y deudas"
"${PSQL[@]}" -d "$DB" -f migrations/20280303000100_erp_fase1_compras_deudas.sql
"${PSQL[@]}" -d "$DB" -f tests/516_erp_fase1.sql
echo "→ ida y vuelta de la reversión (ERP fase 1)"
"${PSQL[@]}" -d "$DB" -f revertir/20280303000100_erp_fase1_compras_deudas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.erp_libro') is null and to_regprocedure('public.erp_saldos()') is null and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'terceros' and column_name = 'telefono')" | grep -qx t || { echo "FALLÓ: la reversión de la fase 1 del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280303000100_erp_fase1_compras_deudas.sql
# ERP · Fase 2 · Ventas y cobros (ventas, facturas por camión, anticipos, cobros, notas de crédito, crédito y control de despacho).
echo "→ ERP · fase 2 · ventas y cobros"
"${PSQL[@]}" -d "$DB" -f migrations/20280304000100_erp_fase2_ventas_cobros.sql
"${PSQL[@]}" -d "$DB" -f tests/517_erp_fase2.sql
echo "→ ida y vuelta de la reversión (ERP fase 2)"
"${PSQL[@]}" -d "$DB" -f revertir/20280304000100_erp_fase2_ventas_cobros.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.erp_facturas') is null and to_regprocedure('public.erp_cartera()') is null and to_regprocedure('public.erp_saldos()') is not null and to_regclass('public.erp_libro') is not null and not exists (select 1 from pg_trigger where tgname = 'asignaciones_erp_control_despacho') and not exists (select 1 from public.configuracion where clave = 'erp_control_despacho')" | grep -qx t || { echo "FALLÓ: la reversión de la fase 2 del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280304000100_erp_fase2_ventas_cobros.sql
# Producción · horas efectivas de cada extrusora anotadas en el turno (sin suponer el horario).
echo "→ Producción · horas efectivas de las extrusoras"
"${PSQL[@]}" -d "$DB" -f migrations/20280305000100_horas_efectivas_extrusora.sql
"${PSQL[@]}" -d "$DB" -f tests/518_horas_efectivas_extrusora.sql
echo "→ ida y vuelta de la reversión (horas efectivas)"
"${PSQL[@]}" -d "$DB" -f revertir/20280305000100_horas_efectivas_extrusora.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.horas_efectivas_turno') is null and to_regprocedure('public.fijar_horas_efectivas_turno(uuid,jsonb)') is null and position('horas_efectivas' in pg_get_functiondef('public.horas_equipos_turno(uuid)'::regprocedure)) = 0 and to_regclass('public.historial_factores') is null and to_regprocedure('public.faltantes_cierre_turno(uuid)') is null and position('faltantes_cierre_turno' in pg_get_functiondef('public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'lineas_planta' and column_name = 'silos_aditivos') and not exists (select 1 from public.controles_produccion where clave = 'cierre_con_datos_reales')" | grep -qx t || { echo "FALLÓ: la reversión de horas efectivas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280305000100_horas_efectivas_extrusora.sql
# ERP · Fase 3 · Pagos, caja y bancos (propuesta del día fijo, urgentes, cuentas, cambio de dólares, caja chica y conciliación).
echo "→ ERP · fase 3 · pagos, caja y bancos"
"${PSQL[@]}" -d "$DB" -f migrations/20280310000100_erp_fase3_pagos_caja_bancos.sql
"${PSQL[@]}" -d "$DB" -f tests/519_erp_fase3.sql
echo "→ ida y vuelta de la reversión (ERP fase 3)"
"${PSQL[@]}" -d "$DB" -f revertir/20280310000100_erp_fase3_pagos_caja_bancos.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.erp_traspasos') is null and to_regprocedure('public.erp_pago_hacer(uuid, uuid, text)') is null and to_regprocedure('public.erp_pago_pagado(uuid, text)') is not null and has_function_privilege('authenticated', 'public.erp_pago_pagado(uuid, text)', 'execute') and not exists (select 1 from information_schema.columns where table_name = 'erp_pagos' and column_name = 'urgente') and not exists (select 1 from public.configuracion where clave = 'erp_dia_pagos')" | grep -qx t || { echo "FALLÓ: la reversión de la fase 3 del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280310000100_erp_fase3_pagos_caja_bancos.sql
# ERP · Fase 4 · Posición diaria y cierre mensual (lista de control, firmas, mes cerrado, ajustes de cierre, duplicados).
echo "→ ERP · fase 4 · posición diaria y cierre mensual"
"${PSQL[@]}" -d "$DB" -f migrations/20280311000100_erp_fase4_posicion_cierre.sql
"${PSQL[@]}" -d "$DB" -f tests/520_erp_fase4.sql
echo "→ ida y vuelta de la reversión (ERP fase 4)"
"${PSQL[@]}" -d "$DB" -f revertir/20280311000100_erp_fase4_posicion_cierre.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.erp_meses') is null and to_regclass('public.erp_ajustes_cierre') is null and to_regprocedure('public.erp_posicion(integer)') is null and position('ajuste_cierre' in pg_get_functiondef('public.erp__movimientos()'::regprocedure)) = 0 and position('ajuste_cierre' in (select pg_get_constraintdef(oid) from pg_constraint where conname = 'erp_libro_origen_tipo_check')) = 0 and not exists (select 1 from pg_trigger where tgname like 'erp_mes_%') and not has_function_privilege('authenticated', 'public.erp__movimientos()', 'execute')" | grep -qx t || { echo "FALLÓ: la reversión de la fase 4 del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280311000100_erp_fase4_posicion_cierre.sql
# INDREY IoT · E1: datos de marcha de las extrusoras (ESP32 → iot-ingesta → Centro de control).
echo "→ INDREY IoT · E1 · telemetría de las extrusoras"
"${PSQL[@]}" -d "$DB" -f migrations/20280312000100_iot_e1_telemetria.sql
"${PSQL[@]}" -d "$DB" -f tests/521_iot_e1_telemetria.sql
echo "→ ida y vuelta de la reversión (IoT E1)"
"${PSQL[@]}" -d "$DB" -f revertir/20280312000100_iot_e1_telemetria.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.iot_devices') is null and to_regclass('public.iot_latest_state') is null and to_regprocedure('public.iot_recibir_lote(text,text,jsonb)') is null and not exists (select 1 from public.equipos_planta where nombre in ('Extrusora - 1', 'Extrusora - 2') and potencia_kw <> 130)" | grep -qx t || { echo "FALLÓ: la reversión de IoT E1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280312000100_iot_e1_telemetria.sql
"${PSQL[@]}" -d "$DB" -tAc "select count(*) filter (where nombre = 'Extrusora - 1' and potencia_kw = 110) > 0 and count(*) filter (where nombre = 'Extrusora - 2' and potencia_kw = 132) > 0 from public.equipos_planta" | grep -qx t || { echo "FALLÓ: las potencias de placa no quedaron en 110 y 132 kW"; exit 1; }
# ERP · Menú v2 · La contadora registra y el «saldo inicial por cobrar» (deudas de clientes de antes del ERP).
echo "→ ERP · menú v2 · contadora y saldo inicial por cobrar"
"${PSQL[@]}" -d "$DB" -f migrations/20280316000100_erp_menu_contadora_cxc_inicial.sql
"${PSQL[@]}" -d "$DB" -f tests/522_erp_menu_cxc_inicial.sql
echo "→ ida y vuelta de la reversión (ERP menú v2)"
"${PSQL[@]}" -d "$DB" -f revertir/20280316000100_erp_menu_contadora_cxc_inicial.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.erp_cxc_iniciales') is null and to_regprocedure('public.erp_cxc_inicial_registrar(jsonb)') is null and position('contadora' in pg_get_functiondef('public.erp_registra()'::regprocedure)) = 0 and position('vence_fijo' in pg_get_functiondef('public.erp__vence(uuid)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'erp_facturas' and column_name in ('inicial', 'vence_fijo')) and (select is_nullable from information_schema.columns where table_name = 'erp_facturas' and column_name = 'venta_id') = 'NO'" | grep -qx t || { echo "FALLÓ: la reversión del menú v2 del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280316000100_erp_menu_contadora_cxc_inicial.sql
# INDREY IoT · paradas del turno: el ESP32 marca la parada, el jefe pone el motivo y pasa al turno.
echo "→ INDREY IoT · paradas del turno"
"${PSQL[@]}" -d "$DB" -f migrations/20280317000100_iot_paradas.sql
"${PSQL[@]}" -d "$DB" -f tests/523_iot_paradas.sql
echo "→ ida y vuelta de la reversión (IoT paradas)"
"${PSQL[@]}" -d "$DB" -f revertir/20280317000100_iot_paradas.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.iot_paradas') is null and to_regprocedure('public.iot_detectar_paradas(uuid,timestamptz)') is null and position('iot_detectar_paradas' in pg_get_functiondef('public.iot_recibir_lote(text,text,jsonb)'::regprocedure)) = 0 and to_regclass('public.iot_telemetry_raw_dispositivo_captura') is null" | grep -qx t || { echo "FALLÓ: la reversión de IoT paradas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280317000100_iot_paradas.sql
# INDREY IoT · datos confiables: horas de marcha por avances del horómetro, rechazos definitivos/pasajeros, E2/E3.
echo "→ INDREY IoT · datos confiables"
"${PSQL[@]}" -d "$DB" -f migrations/20280318000100_iot_datos_confiables.sql
"${PSQL[@]}" -d "$DB" -f tests/524_iot_datos_confiables.sql
echo "→ ida y vuelta de la reversión (IoT datos confiables)"
"${PSQL[@]}" -d "$DB" -f revertir/20280318000100_iot_datos_confiables.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.iot_resumir_minutos_equipo(uuid,timestamptz,timestamptz)') is null and position('iot_resumir_minutos(1)' in pg_get_functiondef('public.iot_recibir_lote(text,text,jsonb)'::regprocedure)) > 0 and position('marcha_hoy_s' in pg_get_functiondef('public.iot_centro_control()'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de IoT datos confiables no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280318000100_iot_datos_confiables.sql
# INDREY IoT · mantenimiento con el horómetro real: datos del motor, tareas de 500 h y 1.000 h, avisos del ERP.
echo "→ INDREY IoT · mantenimiento con el horómetro"
"${PSQL[@]}" -d "$DB" -f migrations/20280319000100_iot_mantenimiento_horometro.sql
"${PSQL[@]}" -d "$DB" -f tests/525_iot_mantenimiento_horometro.sql
echo "→ ida y vuelta de la reversión (IoT mantenimiento)"
"${PSQL[@]}" -d "$DB" -f revertir/20280319000100_iot_mantenimiento_horometro.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.iot_datos_motor(uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name in ('iot_telemetry_minute','iot_devices','tareas_mantenimiento') and column_name in ('marcha_s','horometro_placa_h','horas_iot')) and position('iot_alarmas_fuentes' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) = 0 and not exists (select 1 from public.alarma_tipos where tipo in ('falla_motor','mantenimiento_proximo'))" | grep -qx t || { echo "FALLÓ: la reversión de IoT mantenimiento no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280319000100_iot_mantenimiento_horometro.sql
# ERP · Correcciones de la prueba de punta a punta: logística solo paga fletes y estiba (y ve y liquida la estiba), el cheque en
# cartera cuenta para la deuda vencida, el límite suma el camión que sale, el arqueo del cierre es del mes, el Gerente General
# firma la conciliación, el cheque entra al flujo en su fecha y aviso de rendir la caja chica. Decisiones del dueño: control de
# despacho encendido, producción confirma la recepción de compras y la venta nacional a crédito espera al Gerente General.
echo "→ ERP · correcciones de la prueba de punta a punta"
"${PSQL[@]}" -d "$DB" -f migrations/20280320000100_erp_correcciones_punta_a_punta.sql
"${PSQL[@]}" -d "$DB" -f tests/526_erp_correcciones.sql
echo "→ ida y vuelta de la reversión (ERP correcciones)"
"${PSQL[@]}" -d "$DB" -f revertir/20280320000100_erp_correcciones_punta_a_punta.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.erp_conciliacion_firmar(uuid)') is null
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'erp_conciliaciones' and column_name in ('firmada_por', 'firmada_en'))
  and position('erp_liquida_fletes' in pg_get_functiondef('public.erp_estiba_lista()'::regprocedure)) = 0
  and position('rendir_caja_chica' in pg_get_functiondef('public.erp_pendientes_caja()'::regprocedure)) = 0
  and position('camion_bs' in pg_get_functiondef('public.erp__control(uuid)'::regprocedure)) = 0
  and position('erp_registra' in (select qual from pg_policies where tablename = 'erp_estiba' and policyname = 'erp_estiba_leer')) > 0
  and to_regprocedure('public.erp_aprueba_venta(text, uuid)') is null
  and position('produccion' in pg_get_functiondef('public.erp_compra_recibir(uuid, text)'::regprocedure)) = 0
  and position('''contado'', ''anticipado''' in pg_get_functiondef('public.erp_venta_registrar(jsonb)'::regprocedure)) = 0
  and position('Nacional a crédito' in pg_get_functiondef('public.erp_pendientes_ventas()'::regprocedure)) = 0
  and not public.erp_control_despacho_activo()" | grep -qx t || { echo "FALLÓ: la reversión de las correcciones del ERP no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280320000100_erp_correcciones_punta_a_punta.sql
# INDREY IoT · paradas solo de lectura: el jefe anota las paradas en el módulo Turno; el Centro de control solo compara.
echo "→ INDREY IoT · paradas solo de lectura"
"${PSQL[@]}" -d "$DB" -f migrations/20280321000100_iot_paradas_solo_lectura.sql
"${PSQL[@]}" -d "$DB" -f tests/528_iot_paradas_solo_lectura.sql
echo "→ ida y vuelta de la reversión (IoT paradas solo de lectura)"
"${PSQL[@]}" -d "$DB" -f revertir/20280321000100_iot_paradas_solo_lectura.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.iot_asignar_motivo_parada(uuid,uuid,text)') is not null and to_regprocedure('public.iot_parada_a_turno(uuid)') is not null and position('iot_parada_a_turno' in pg_get_functiondef('public.iot_detectar_paradas(uuid,timestamptz)'::regprocedure)) > 0 and exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'iot_paradas' and column_name = 'motivo_id')" | grep -qx t || { echo "FALLÓ: la reversión de IoT paradas solo de lectura no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280321000100_iot_paradas_solo_lectura.sql
# Camión sin registro en planta · E1: llegada por producción, datos de la barra de etapas y alarmas de camión atascado.
echo "→ Camión sin registro en planta · barra de etapas y alarmas"
"${PSQL[@]}" -d "$DB" -f migrations/20280322000100_etapas_camion.sql
"${PSQL[@]}" -d "$DB" -f tests/529_etapas_camion.sql
echo "→ ida y vuelta de la reversión (barra de etapas)"
"${PSQL[@]}" -d "$DB" -f revertir/20280322000100_etapas_camion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.etapas_camion(uuid[])') is null and to_regprocedure('public.despacho_alarmas_fuentes(boolean)') is null and position('despacho_alarmas' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) = 0 and position('iot_alarmas_fuentes' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) > 0 and position('produccion' in pg_get_functiondef('public.registrar_llegada(uuid,timestamptz)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'asignaciones' and column_name = 'llegada_fabrica_por') and not exists (select 1 from public.alarma_tipos where tipo = 'camion_sin_llegada')" | grep -qx t || { echo "FALLÓ: la reversión de la barra de etapas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280322000100_etapas_camion.sql
# Camión sin registro en planta · E2: Portería (perfil del guardia, semáforo, salida sin autorización con alarma).
echo "→ Camión sin registro en planta · Portería"
"${PSQL[@]}" -d "$DB" -f migrations/20280323000100_porteria.sql
"${PSQL[@]}" -d "$DB" -f tests/530_porteria.sql
"${PSQL[@]}" -d "$DB" -f tests/529_etapas_camion.sql
echo "→ ida y vuelta de la reversión (Portería)"
"${PSQL[@]}" -d "$DB" -f revertir/20280323000100_porteria.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.porteria_camiones(text)') is null and to_regprocedure('public.usa_porteria()') is null and position('porteria' in pg_get_functiondef('public.guardar_personal(uuid,text,text[],boolean)'::regprocedure)) = 0 and position('porteria' in pg_get_functiondef('public.etapas_camion(uuid[])'::regprocedure)) = 0 and position('salida_sin_autorizacion' in pg_get_functiondef('public.despacho_alarmas_fuentes(boolean)'::regprocedure)) = 0 and position('produccion' in pg_get_functiondef('public.registrar_llegada(uuid,timestamptz)'::regprocedure)) > 0 and not exists (select 1 from information_schema.columns where table_name = 'asignaciones' and column_name = 'salida_porteria')" | grep -qx t || { echo "FALLÓ: la reversión de Portería no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280323000100_porteria.sql
# Jefe de turno · J1: personal, equipos de turno y costo por hora por categoría.
echo "→ Jefe de turno J1 · personal, equipos y costo por hora"
"${PSQL[@]}" -d "$DB" -f migrations/20280324000100_personal_equipos_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/531_personal_equipos_turno.sql
echo "→ ida y vuelta de la reversión (personal y equipos de turno)"
"${PSQL[@]}" -d "$DB" -f revertir/20280324000100_personal_equipos_turno.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.trabajadores') is null and to_regclass('public.equipos_turno') is null and to_regclass('public.costos_hora_categoria') is null and to_regprocedure('public.guardar_trabajador(uuid,text,text,text,text,uuid,text,text,text,date,boolean,uuid,uuid,text)') is null" | grep -qx t || { echo "FALLÓ: la reversión de personal y equipos de turno no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280324000100_personal_equipos_turno.sql
# Camión sin registro en planta · E3: salida a mano con motivo, registro tardío e interruptor de la app del chofer.
echo "→ Camión sin registro en planta · registro tardío"
"${PSQL[@]}" -d "$DB" -f migrations/20280325000100_registro_tardio.sql
"${PSQL[@]}" -d "$DB" -f tests/532_registro_tardio.sql
"${PSQL[@]}" -d "$DB" -f tests/530_porteria.sql
"${PSQL[@]}" -d "$DB" -f tests/529_etapas_camion.sql
echo "→ ida y vuelta de la reversión (registro tardío)"
"${PSQL[@]}" -d "$DB" -f revertir/20280325000100_registro_tardio.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.regularizar_camion(uuid,text)') is null and to_regprocedure('public.trg_cierre_requiere_app()') is null and position('Solo logística o el administrador marcan' in pg_get_functiondef('public.cambiar_etapa_manual(uuid,etapa_envio,text)'::regprocedure)) = 0 and position('registro_tardio' in pg_get_functiondef('public.etapas_camion(uuid[])'::regprocedure)) = 0 and position('salida_porteria' in pg_get_functiondef('public.etapas_camion(uuid[])'::regprocedure)) > 0 and not exists (select 1 from information_schema.columns where table_name = 'asignaciones' and column_name = 'registro_tardio_en') and not exists (select 1 from public.configuracion where clave = 'app_chofer_obligatoria')" | grep -qx t || { echo "FALLÓ: la reversión del registro tardío no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280325000100_registro_tardio.sql
# Auditoría de producción · Fase 1: turno tardío con horas y aditivos, aprobación con datos y silo de la línea en el cierre del día.
echo "→ Auditoría de producción · fase 1"
"${PSQL[@]}" -d "$DB" -f migrations/20280326000100_produccion_auditoria_f1.sql
"${PSQL[@]}" -d "$DB" -f tests/533_produccion_auditoria_f1.sql
echo "→ ida y vuelta de la reversión (auditoría de producción fase 1)"
"${PSQL[@]}" -d "$DB" -f revertir/20280326000100_produccion_auditoria_f1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.exigir_datos_reales_turno(uuid,text)') is null and to_regprocedure('public.turnos_planta_aprobar_con_datos()') is null and to_regprocedure('public.cierres_dia_silo_de_linea()') is null and position('exigir_datos_reales_turno' in pg_get_functiondef('public.terminar_correccion(uuid)'::regprocedure)) = 0 and not exists (select 1 from pg_trigger where tgname in ('turnos_planta_aprobar_con_datos', 'cierres_dia_silo_de_linea'))" | grep -qx t || { echo "FALLÓ: la reversión de la auditoría de producción fase 1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280326000100_produccion_auditoria_f1.sql
# Auditoría de producción · Fase 2: «el silo quedó vacío» al envasar cierra el lote con lo contado; rendimiento de la línea.
echo "→ Auditoría de producción · fase 2"
"${PSQL[@]}" -d "$DB" -f migrations/20280330000100_produccion_auditoria_f2.sql
"${PSQL[@]}" -d "$DB" -f tests/536_produccion_auditoria_f2.sql
echo "→ ida y vuelta de la reversión (auditoría de producción fase 2)"
"${PSQL[@]}" -d "$DB" -f revertir/20280330000100_produccion_auditoria_f2.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cerrar_lote_al_envasar(uuid)') is null and to_regprocedure('public.guardar_rendimiento_linea(uuid,numeric)') is null and to_regprocedure('public.cierre_lote_silo_interno(uuid,text)') is null and position('cierre_lote_silo_interno' in pg_get_functiondef('public.registrar_cierre_lote_silo(uuid,text)'::regprocedure)) = 0 and position('resumen_cierre_lote' in pg_get_functiondef('public.registrar_cierre_lote_silo(uuid,text)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión de la auditoría de producción fase 2 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280330000100_produccion_auditoria_f2.sql
# Venta local · VL1: nota de venta con numeración y caja por planta, precio en Bs por saco, descuento hasta el 5 %, crédito con
# límite, cobro de la contadora sin confirmación del Gerente General, carga por lote, portería, anulación, devolución y cierre de caja.
echo "→ Venta local · VL1 · notas de venta"
"${PSQL[@]}" -d "$DB" -f migrations/20280328000100_venta_local_vl1.sql
"${PSQL[@]}" -d "$DB" -f tests/535_venta_local_vl1.sql
"${PSQL[@]}" -d "$DB" -f tests/522_erp_menu_cxc_inicial.sql
"${PSQL[@]}" -d "$DB" -f tests/526_erp_correcciones.sql
"${PSQL[@]}" -d "$DB" -f tests/527_erp_punta_a_punta.sql
echo "→ ida y vuelta de la reversión (venta local VL1)"
"${PSQL[@]}" -d "$DB" -f revertir/20280328000100_venta_local_vl1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.vl_notas') is null and to_regclass('public.vl_plantas') is null and to_regprocedure('public.vl_nota_registrar(jsonb)') is null and to_regprocedure('public.vl_ve()') is null and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name in ('erp_facturas', 'movimientos_lote') and column_name = 'nota_venta_id') and position('venta_local' in pg_get_functiondef('public.erp_facturas_lista(uuid,boolean)'::regprocedure)) = 0 and position('nota_venta_id' in (select pg_get_constraintdef(oid) from pg_constraint where conname = 'erp_facturas_origen')) = 0 and not exists (select 1 from public.configuracion where clave = 'vl_descuento_max')" | grep -qx t || { echo "FALLÓ: la reversión de venta local VL1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280328000100_venta_local_vl1.sql
# Venta local · presentación en texto libre («Sacos de 50 kg») leída con presentacion_codigo(); el expeller no se vende por nota.
echo "→ Venta local · corrección de presentación"
"${PSQL[@]}" -d "$DB" -f migrations/20280401000100_vl_presentacion_codigo_fix.sql
"${PSQL[@]}" -d "$DB" -f tests/535_venta_local_vl1.sql
"${PSQL[@]}" -d "$DB" -f tests/540_vl_presentacion_codigo_fix.sql
echo "→ ida y vuelta de la reversión (corrección de presentación)"
"${PSQL[@]}" -d "$DB" -f revertir/20280401000100_vl_presentacion_codigo_fix.sql
"${PSQL[@]}" -d "$DB" -tAc "select position('presentacion_codigo' in pg_get_functiondef('public.vl_nota_registrar(jsonb)'::regprocedure)) = 0 and position('presentacion_codigo' in pg_get_functiondef('public.vl_precios_lista(uuid,date)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de la corrección de presentación no dejó VL1"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280401000100_vl_presentacion_codigo_fix.sql
# ERP · recepción parcial de compras por producción (deuda solo por lo que llegó, aviso a la contadora y cierre del saldo) y
# firma de conciliaciones por el Gerente General (extracto adjunto, devolución con motivo, firmar todas las que cuadran).
echo "→ ERP · recepción parcial de compras y firma de conciliaciones"
"${PSQL[@]}" -d "$DB" -f migrations/20280329000100_erp_recepcion_parcial_firma_conciliacion.sql
"${PSQL[@]}" -d "$DB" -f tests/534_erp_recepcion_parcial_firma.sql
echo "→ ida y vuelta de la reversión (recepción parcial y firma de conciliaciones)"
"${PSQL[@]}" -d "$DB" -f revertir/20280329000100_erp_recepcion_parcial_firma_conciliacion.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.erp_compra_recibir(uuid,text)') is not null
  and to_regprocedure('public.erp_compra_recibir(uuid,jsonb,text,text,text)') is null
  and to_regprocedure('public.erp_conciliacion_cerrar(uuid,text)') is not null
  and to_regprocedure('public.erp_conciliacion_devolver(uuid,text)') is null
  and to_regclass('public.erp_compra_recepciones') is null and to_regclass('public.erp_conciliacion_devoluciones') is null
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'erp_compras' and column_name in ('tipo', 'saldo_cerrado_por'))
  and not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'erp_conciliaciones' and column_name in ('extracto_ruta', 'devuelta_motivo'))
  and position('parcial' in pg_get_functiondef('public.erp_posicion(integer)'::regprocedure)) = 0
  and position('compra_parcial' in pg_get_functiondef('public.erp_pendientes()'::regprocedure)) = 0
  and position('conciliacion_devuelta' in pg_get_functiondef('public.erp_pendientes_caja()'::regprocedure)) = 0
  and not exists (select 1 from pg_policies where schemaname = 'storage' and policyname in ('erp_archivo_leer', 'erp_archivo_subir'))" | grep -qx t || { echo "FALLÓ: la reversión de la recepción parcial y la firma de conciliaciones no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280329000100_erp_recepcion_parcial_firma_conciliacion.sql
# Proformas · Fase 1: piso habitual de respaldo, sin piso y exportación pasan por gerencia, contrato de exportación sin
# firma automática y captura obligatoria al aprobar por teléfono una exportación.
echo "→ Proformas · fase 1"
"${PSQL[@]}" -d "$DB" -f migrations/20280331000100_proformas_fase1.sql
"${PSQL[@]}" -d "$DB" -f tests/537_proformas_fase1.sql
echo "→ ida y vuelta de la reversión (proformas fase 1)"
"${PSQL[@]}" -d "$DB" -f revertir/20280331000100_proformas_fase1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.cotizacion_es_exportacion(uuid)') is null and position('cotizacion_es_exportacion' in pg_get_functiondef('public.emitir_contrato(uuid,jsonb)'::regprocedure)) = 0 and position('cotizacion_es_exportacion' in pg_get_functiondef('public.aprobar_cotizacion(uuid,text,text,timestamptz)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de proformas fase 1 no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280331000100_proformas_fase1.sql
# Fase 0 · cierre de las pantallas anteriores de dinero (Tesorería, Finanzas y Cobranzas anteriores, pagos de estiba de
# Almacén): se aplica dos veces (debe poder repetirse) y luego su prueba.
echo "→ Fase 0 · cierre de las pantallas anteriores de dinero"
"${PSQL[@]}" -d "$DB" -f migrations/20280402000100_fase0_cierre_pantallas_anteriores.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280402000100_fase0_cierre_pantallas_anteriores.sql
"${PSQL[@]}" -d "$DB" -f tests/538_fase0_cierre_pantallas_anteriores.sql
# Jefe de turno · J2a: equipo, asistencia y horas-hombre de cada turno.
echo "→ Jefe de turno J2a · equipo y horas del turno"
"${PSQL[@]}" -d "$DB" -f migrations/20280403000100_turno_personal_j2a.sql
"${PSQL[@]}" -d "$DB" -f tests/541_turno_personal_j2a.sql
echo "→ ida y vuelta de la reversión (equipo y horas del turno)"
"${PSQL[@]}" -d "$DB" -f revertir/20280403000100_turno_personal_j2a.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.turno_personal') is null and to_regprocedure('public.fijar_personal_turno(uuid,uuid,jsonb)') is null and not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'equipo_id')" | grep -qx t || { echo "FALLÓ: la reversión de equipo y horas del turno no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280403000100_turno_personal_j2a.sql
# Jefe de turno · J2b: controles del cierre, cierre tardío y aviso de 2 h 30 sin registrar envasado.
echo "→ Jefe de turno J2b · controles del cierre"
"${PSQL[@]}" -d "$DB" -f migrations/20280404000100_turno_controles_j2b.sql
"${PSQL[@]}" -d "$DB" -f tests/542_turno_controles_j2b.sql
echo "→ ida y vuelta de la reversión (controles del cierre)"
"${PSQL[@]}" -d "$DB" -f revertir/20280404000100_turno_controles_j2b.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.controles_cierre_turno(uuid)') is null and position('controles_cierre' in pg_get_functiondef('public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)'::regprocedure)) = 0 and position('turnos_alarmas_fuentes' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'cierre_tardio')" | grep -qx t || { echo "FALLÓ: la reversión de los controles del cierre no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280404000100_turno_controles_j2b.sql
# Jefe de turno · J2c: devolver el turno al jefe (12 h) y aprobación de los turnos del supervisor por gerencia.
echo "→ Jefe de turno J2c · aprobar o devolver"
"${PSQL[@]}" -d "$DB" -f migrations/20280405000100_turno_aprobacion_j2c.sql
"${PSQL[@]}" -d "$DB" -f tests/543_turno_aprobacion_j2c.sql
echo "→ ida y vuelta de la reversión (aprobar o devolver)"
"${PSQL[@]}" -d "$DB" -f revertir/20280405000100_turno_aprobacion_j2c.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.devolver_turno(uuid,text)') is null and to_regprocedure('public.turno_por_supervisor(uuid)') is null and position('turno_por_supervisor' in pg_get_functiondef('public.aprobar_turno(uuid,text)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'turnos_planta' and column_name = 'devuelto_en')" | grep -qx t || { echo "FALLÓ: la reversión de aprobar o devolver no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280405000100_turno_aprobacion_j2c.sql
# Jefe de turno · J3: borrador de mermas por turno, quién pesó y reparto del peso del día por el borrador.
echo "→ Jefe de turno J3 · borrador de mermas"
"${PSQL[@]}" -d "$DB" -f migrations/20280406000100_mermas_borrador_j3.sql
"${PSQL[@]}" -d "$DB" -f tests/544_mermas_borrador_j3.sql
echo "→ ida y vuelta de la reversión (borrador de mermas)"
"${PSQL[@]}" -d "$DB" -f revertir/20280406000100_mermas_borrador_j3.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.mermas_borrador_turno') is null and to_regprocedure('public.guardar_borrador_mermas(uuid,jsonb)') is null and to_regprocedure('public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid,jsonb)') is not null and position('borrador_mermas' in pg_get_functiondef('public.controles_cierre_turno(uuid)'::regprocedure)) = 0 and not exists (select 1 from information_schema.columns where table_name = 'cierres_dia_planta' and column_name = 'pesado_por')" | grep -qx t || { echo "FALLÓ: la reversión del borrador de mermas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280406000100_mermas_borrador_j3.sql
# Jefe de turno · J4: mano de obra por turno, acuerdos del lunes y meta de horas-hombre por tonelada.
echo "→ Jefe de turno J4 · mano de obra"
"${PSQL[@]}" -d "$DB" -f migrations/20280407000100_mano_obra_j4.sql
"${PSQL[@]}" -d "$DB" -f tests/545_mano_obra_j4.sql
echo "→ ida y vuelta de la reversión (mano de obra)"
"${PSQL[@]}" -d "$DB" -f revertir/20280407000100_mano_obra_j4.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.acuerdos_semana_planta') is null and to_regprocedure('public.mano_obra_turnos(date,date,uuid)') is null and position('hh_t_meta' in pg_get_functiondef('public.guardar_metas_produccion(uuid,jsonb,numeric,text)'::regprocedure)) = 0 and not exists (select 1 from public.metas_produccion where valores ? 'hh_t_meta')" | grep -qx t || { echo "FALLÓ: la reversión de mano de obra no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280407000100_mano_obra_j4.sql
# Auditoría de turnos · Fase A: sin horas no entra producción, horas y marcha solo en corrección, cierre con horas.
echo "→ Auditoría de turnos · Fase A"
"${PSQL[@]}" -d "$DB" -f migrations/20280410000100_turnos_auditoria_fase_a.sql
"${PSQL[@]}" -d "$DB" -f tests/548_turnos_auditoria_fase_a.sql
echo "→ ida y vuelta de la reversión (auditoría de turnos · Fase A)"
"${PSQL[@]}" -d "$DB" -f revertir/20280410000100_turnos_auditoria_fase_a.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.asentar_estimado_turno_base(uuid,boolean)') is null and to_regprocedure('public.cerrar_turno_con_horas(uuid,uuid,text,text,jsonb,uuid,jsonb,boolean,time,jsonb)') is null and to_regprocedure('public.marcha_sensor_turno(uuid)') is null and position('faltan_horas' in pg_get_functiondef('public.asentar_estimado_turno(uuid,boolean)'::regprocedure)) = 0 and position('turno_editable_datos' in pg_get_functiondef('public.fijar_horas_efectivas_turno(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión de la Fase A de turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280410000100_turnos_auditoria_fase_a.sql
# INDREY IoT · auditoría del 20-dic: muestras de hasta 48 h, 30 lotes por minuto y paradas de turnos cerrados intactas.
echo "→ INDREY IoT · auditoría de la ingesta"
"${PSQL[@]}" -d "$DB" -f migrations/20280411000100_iot_ingesta_auditoria.sql
"${PSQL[@]}" -d "$DB" -f tests/546_iot_ingesta_auditoria.sql
echo "→ ida y vuelta de la reversión (auditoría de la ingesta)"
"${PSQL[@]}" -d "$DB" -f revertir/20280411000100_iot_ingesta_auditoria.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.iot_parada_congelada(uuid,timestamptz)') is null and not exists (select 1 from information_schema.columns where table_name = 'iot_devices' and column_name in ('lotes_desde','lotes_minuto')) and position('7 days' in pg_get_functiondef('public.iot_recibir_lote(text,text,jsonb)'::regprocedure)) > 0" | grep -qx t || { echo "FALLÓ: la reversión de la auditoría de la ingesta no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280411000100_iot_ingesta_auditoria.sql
# IA1 · Revisor del cierre de turno: horas frente al ESP32, paradas cortas, motivo del jefe, nota de la IA y alarma.
echo "→ IA1 · revisor del cierre de turno"
"${PSQL[@]}" -d "$DB" -f migrations/20280420000100_revisor_turno_ia1.sql
"${PSQL[@]}" -d "$DB" -f tests/560_revisor_turno_ia1.sql
echo "→ ida y vuelta de la reversión (revisor del cierre de turno)"
"${PSQL[@]}" -d "$DB" -f revertir/20280420000100_revisor_turno_ia1.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.revision_turno') is null and to_regprocedure('public.revisor_items_turno(uuid)') is null and position('revisor_items_turno' in pg_get_functiondef('public.controles_cierre_turno(uuid)'::regprocedure)) = 0 and position('borrador_mermas' in pg_get_functiondef('public.controles_cierre_turno(uuid)'::regprocedure)) > 0 and position('turno_con_diferencias' in pg_get_functiondef('public.turnos_alarmas_fuentes(boolean)'::regprocedure)) = 0 and not exists (select 1 from public.controles_produccion where clave = 'revisor_turno')" | grep -qx t || { echo "FALLÓ: la reversión del revisor no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280420000100_revisor_turno_ia1.sql
# Fase 0 · seguridad de seis lecturas (revisión del 19-dic) y alarmas con responsable, plazo y cierre solo.
echo "→ Fase 0 · seguridad de seis lecturas y orden de las alarmas"
"${PSQL[@]}" -d "$DB" -f migrations/20280421000100_fase0_seguridad_alarmas.sql
"${PSQL[@]}" -d "$DB" -f tests/561_fase0_seguridad_alarmas.sql
echo "→ ida y vuelta de la reversión (seguridad y alarmas)"
"${PSQL[@]}" -d "$DB" -f revertir/20280421000100_fase0_seguridad_alarmas.sql
"${PSQL[@]}" -d "$DB" -tAc "select not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'alarma_tipos' and column_name = 'cierre_horas') and has_function_privilege('authenticated', 'public.erp_saldo(uuid,text)', 'execute') and position('vl_ve' in pg_get_functiondef('public.vl_plantas_lista()'::regprocedure)) = 0 and (select nivel = 'decidir' and plazo_min is null from public.alarma_tipos where tipo = 'estiba_sin_cuadrilla') and (select activa from public.alarma_tipos where tipo = 'parte_sin_aprobar') and (select plazo_min from public.alarma_tipos where tipo = 'lote_sin_liberar') = 240" | grep -qx t || { echo "FALLÓ: la reversión de seguridad y alarmas no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280421000100_fase0_seguridad_alarmas.sql
# Conteo semanal de los silos de harina: margen de 5 % y aviso «Silo de harina sin contar».
echo "→ Conteo semanal de los silos de harina"
"${PSQL[@]}" -d "$DB" -f migrations/20280422000100_conteo_silos_harina.sql
"${PSQL[@]}" -d "$DB" -f tests/562_conteo_silos_harina.sql
echo "→ ida y vuelta de la reversión (conteo de los silos de harina)"
"${PSQL[@]}" -d "$DB" -f revertir/20280422000100_conteo_silos_harina.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.tolerancia_conteo_silo(uuid)') is null and to_regprocedure('public.silos_alarmas_fuentes(boolean)') is null and not exists (select 1 from public.alarma_tipos where tipo = 'silo_harina_sin_contar') and position('silos_alarmas_fuentes' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) = 0 and position('tolerancia_conteo_silo(s.id)' in pg_get_functiondef('public.registrar_conteo_silo(uuid,jsonb)'::regprocedure)) = 0" | grep -qx t || { echo "FALLÓ: la reversión del conteo de los silos de harina no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280422000100_conteo_silos_harina.sql
# Auditoría de turnos · Fase B: turno atrasado con fecha y sin cruces, controles al terminar la corrección y al
# aprobar, consumo desde los silos de la línea y aditivo con su peso real.
echo "→ Auditoría de turnos · Fase B"
"${PSQL[@]}" -d "$DB" -f migrations/20280423000100_turnos_auditoria_fase_b.sql
"${PSQL[@]}" -d "$DB" -f tests/563_turnos_auditoria_fase_b.sql
echo "→ ida y vuelta de la reversión (auditoría de turnos · Fase B)"
"${PSQL[@]}" -d "$DB" -f revertir/20280423000100_turnos_auditoria_fase_b.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.abrir_turno_base(uuid,uuid,date,uuid,text,jsonb,boolean,text)') is null and to_regprocedure('public.registrar_evento_turno_base(uuid,jsonb)') is null and to_regprocedure('public.controles_pendientes_turno(uuid)') is null and position('exigir_controles_turno' in pg_get_functiondef('public.terminar_correccion(uuid)'::regprocedure)) = 0 and position('exigir_controles_turno' in pg_get_functiondef('public.turnos_planta_aprobar_con_datos()'::regprocedure)) = 0 and not exists (select 1 from public.configuracion where clave = 'turnos_fase_b_desde')" | grep -qx t || { echo "FALLÓ: la reversión de la Fase B de turnos no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280423000100_turnos_auditoria_fase_b.sql
# INDREY IoT · auditoría del 21-dic: parada abierta al cerrar el turno y lecturas del analizador sin tensión.
echo "→ INDREY IoT · paradas abiertas y lecturas sin tensión"
"${PSQL[@]}" -d "$DB" -f migrations/20280424000100_iot_paradas_abiertas_medidor.sql
"${PSQL[@]}" -d "$DB" -f tests/564_iot_paradas_abiertas_medidor.sql
echo "→ ida y vuelta de la reversión (paradas abiertas y lecturas sin tensión)"
"${PSQL[@]}" -d "$DB" -f revertir/20280424000100_iot_paradas_abiertas_medidor.sql
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.iot_marcar_lecturas_sin_tension()') is null and position('Auditoría 21-dic' in pg_get_functiondef('public.iot_detectar_paradas(uuid,timestamptz)'::regprocedure)) = 0 and exists (select 1 from public.iot_telemetry_raw where motor_voltage_v = 2.1 and not quality ? 'medidor')" | grep -qx t || { echo "FALLÓ: la reversión de paradas abiertas y lecturas sin tensión no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280424000100_iot_paradas_abiertas_medidor.sql
# Plan Maestro · F0-B: camiones sin aplicación o sin primera posición, contacto humano, responsable y escalamiento.
echo "→ F0-B · seguimiento de camiones"
"${PSQL[@]}" -d "$DB" -tAc "select md5(string_agg(replace(pg_get_functiondef(o), chr(13), ''), '')) from unnest(array['public.alarmas_fuentes(boolean)', 'public.porteria_camiones(text)', 'public.porteria_marcar_salida(uuid, text)']::regprocedure[]) o" > "/tmp/$DB.alarmas_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280425000100_seguimiento_camiones.sql
"${PSQL[@]}" -d "$DB" -f tests/565_seguimiento_camiones.sql
echo "→ ida y vuelta de la reversión (seguimiento de camiones)"
"${PSQL[@]}" -d "$DB" -f revertir/20280425000100_seguimiento_camiones.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(string_agg(replace(pg_get_functiondef(o), chr(13), ''), '')) from unnest(array['public.alarmas_fuentes(boolean)', 'public.porteria_camiones(text)', 'public.porteria_marcar_salida(uuid, text)']::regprocedure[]) o" | cmp -s - "/tmp/$DB.alarmas_antes" || { echo "FALLÓ: la reversión de F0-B no dejó alarmas_fuentes y portería como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regclass('public.seguimiento_contactos') is null and to_regclass('public.seguimiento_excepciones') is null and to_regprocedure('public.seguimiento_base()') is null and to_regprocedure('public.seguimiento_app_lista(uuid)') is null and not exists (select 1 from public.alarma_tipos where tipo like 'seguimiento%' or tipo in ('camion_sin_app', 'camion_sin_gps', 'camion_por_salir_sin_app', 'excepcion_por_autorizar')) and not exists (select 1 from public.configuracion where clave like 'seguimiento%')" | grep -qx t || { echo "FALLÓ: la reversión de F0-B no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280425000100_seguimiento_camiones.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280425000100_seguimiento_camiones.sql
# Plan Maestro · F0-D: diagnóstico de integridad entre módulos (solo lectura).
echo "→ F0-D · integridad de operaciones"
"${PSQL[@]}" -d "$DB" -tAc "select md5(replace(pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure), chr(13), ''))" > "/tmp/$DB.integridad_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280426000100_integridad_operaciones.sql
"${PSQL[@]}" -d "$DB" -f tests/566_integridad_operaciones.sql
echo "→ ida y vuelta de la reversión (integridad de operaciones)"
"${PSQL[@]}" -d "$DB" -f revertir/20280426000100_integridad_operaciones.sql
"${PSQL[@]}" -d "$DB" -tAc "select md5(replace(pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure), chr(13), ''))" | cmp -s - "/tmp/$DB.integridad_antes" || { echo "FALLÓ: la reversión de F0-D no dejó alarmas_fuentes como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.integridad_base()') is null and not exists (select 1 from public.alarma_tipos where tipo = 'integridad')" | grep -qx t || { echo "FALLÓ: la reversión de F0-D no dejó todo como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280426000100_integridad_operaciones.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280426000100_integridad_operaciones.sql
# Plan Maestro · F2: apertura financiera, consolidado y ficha de terceros. La reversión debe dejar la base como estaba.
echo "→ F2 · apertura financiera y consolidado"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f2-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280430000100_f2_apertura_consolidacion.sql
"${PSQL[@]}" -d "$DB" -f tests/568_f2_apertura_consolidacion.sql
echo "→ ida y vuelta de la reversión (F2)"
"${PSQL[@]}" -d "$DB" -f revertir/20280430000100_f2_apertura_consolidacion.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f2-antes.sql - || { echo "FALLÓ: la reversión de F2 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280430000100_f2_apertura_consolidacion.sql
# Plan Maestro · F3: ciclo comercial (pedido, despacho, factura y cobro). La reversión debe dejar la base como estaba.
echo "→ F3 · ciclo comercial"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f3-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280501000100_f3_ciclo_comercial.sql
"${PSQL[@]}" -d "$DB" -f tests/569_f3_ciclo_comercial.sql
echo "→ ida y vuelta de la reversión (F3)"
"${PSQL[@]}" -d "$DB" -f revertir/20280501000100_f3_ciclo_comercial.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f3-antes.sql - || { echo "FALLÓ: la reversión de F3 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280501000100_f3_ciclo_comercial.sql
# Pedido al aceptar la proforma: contrato y anticipo se exigen antes de cargar. La reversión debe dejar la base como estaba.
echo "→ documentos antes de cargar"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/doc-carga-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280503000100_documentos_antes_de_cargar.sql
"${PSQL[@]}" -d "$DB" -f tests/570_documentos_antes_de_cargar.sql
echo "→ ida y vuelta de la reversión (documentos antes de cargar)"
"${PSQL[@]}" -d "$DB" -f revertir/20280503000100_documentos_antes_de_cargar.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/doc-carga-antes.sql - || { echo "FALLÓ: la reversión de documentos antes de cargar no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280503000100_documentos_antes_de_cargar.sql
# Plan Maestro · F0-E: accesos a facturas, registro de aperturas y funciones auxiliares.
echo "→ F0-E · accesos"
HUELLA_F0E="select md5(string_agg(replace(pg_get_functiondef(p.oid), chr(13), ''), '|' order by p.oid::regprocedure::text)) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind in ('f', 'p') union all select md5(string_agg(polrelid::regclass::text || polname || coalesce(pg_get_expr(polqual, polrelid), ''), '|' order by polrelid::regclass::text, polname)) from pg_policy"
"${PSQL[@]}" -d "$DB" -tAc "$HUELLA_F0E" > "/tmp/$DB.accesos_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280502000100_accesos_f0e.sql
"${PSQL[@]}" -d "$DB" -f tests/567_accesos_f0e.sql
echo "→ ida y vuelta de la reversión (accesos)"
"${PSQL[@]}" -d "$DB" -f revertir/20280502000100_accesos_f0e.sql
"${PSQL[@]}" -d "$DB" -tAc "$HUELLA_F0E" | cmp -s - "/tmp/$DB.accesos_antes" || { echo "FALLÓ: la reversión de F0-E no dejó las reglas y funciones como antes"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280502000100_accesos_f0e.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280502000100_accesos_f0e.sql
# Plan Maestro · F4: compras y acopio hasta el pago. La reversión debe dejar la base como estaba.
echo "→ F4 · compras y acopio"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f4-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280505000100_f4_compras_acopio.sql
"${PSQL[@]}" -d "$DB" -f tests/572_f4_compras_acopio.sql
bash tests/574_pagos_simultaneos.sh "$DB"
echo "→ ida y vuelta de la reversión (F4)"
"${PSQL[@]}" -d "$DB" -f revertir/20280505000100_f4_compras_acopio.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f4-antes.sql - || { echo "FALLÓ: la reversión de F4 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280505000100_f4_compras_acopio.sql
# Control de exportaciones: solo lectura. La reversión debe dejar la base como estaba.
echo "→ control de exportaciones"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/exp-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280506000100_control_exportaciones.sql
"${PSQL[@]}" -d "$DB" -f tests/573_control_exportaciones.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280506000100_control_exportaciones.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/exp-antes.sql - || { echo "FALLÓ: la reversión del control de exportaciones no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280506000100_control_exportaciones.sql
# F0-E, F4 y control de exportaciones juntos: con las tres aplicadas siguen pasando accesos, compras, pagos, ciclo comercial y carga.
echo "→ F0-E + F4 + control de exportaciones"
for t in 567_accesos_f0e 572_f4_compras_acopio 573_control_exportaciones 568_f2_apertura_consolidacion 569_f3_ciclo_comercial 570_documentos_antes_de_cargar; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
bash tests/574_pagos_simultaneos.sh "$DB"
# Control documental de los pagos (extensión de F4): sin vigencia solo advierte. La reversión debe dejar la base como estaba.
echo "→ control documental de pagos"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/cd-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280507000100_control_documental_pagos.sql
"${PSQL[@]}" -d "$DB" -f tests/575_control_documental_pagos.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280507000100_control_documental_pagos.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/cd-antes.sql - || { echo "FALLÓ: la reversión del control documental no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280507000100_control_documental_pagos.sql
for t in 572_f4_compras_acopio 575_control_documental_pagos 568_f2_apertura_consolidacion 569_f3_ciclo_comercial; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
bash tests/574_pagos_simultaneos.sh "$DB"
echo "→ el ERP fecha con el día de La Paz (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/fecha-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280511000100_erp_fecha_la_paz.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280511000100_erp_fecha_la_paz.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/fecha-antes.sql - || { echo "FALLÓ: la reversión de la fecha no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280511000100_erp_fecha_la_paz.sql
bash tests/580_fecha_la_paz.sh "$DB"
echo "→ F5: existencias por estado, reservas y vínculos (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f5-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280508000100_f5_existencias_reservas.sql
"${PSQL[@]}" -d "$DB" -f tests/576_existencias_reservas.sql
bash tests/577_reservas_simultaneas.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280508000100_f5_existencias_reservas.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f5-antes.sql - || { echo "FALLÓ: la reversión de F5 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280508000100_f5_existencias_reservas.sql
echo "→ F6: liquidación única de fletes y estiba (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f6-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280509000100_f6_liquidacion_unica.sql
bash tests/578_liquidacion_simultanea.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/582_fletes_hasta_tesoreria.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280509000100_f6_liquidacion_unica.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f6-antes.sql - || { echo "FALLÓ: la reversión de F6 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280509000100_f6_liquidacion_unica.sql
echo "→ F6: salida por Portería con controles sin resolver (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f6b-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280510000100_f6_salida_con_controles.sql
"${PSQL[@]}" -d "$DB" -f tests/579_salida_con_controles.sql
# Con F5 aplicada, Portería también mira a Calidad.
if "${PSQL[@]}" -d "$DB" -tAc "select to_regprocedure('public.exi__salida_pendientes(uuid)') is not null" | grep -qx t; then "${PSQL[@]}" -d "$DB" -f tests/581_calidad_en_porteria.sql; fi
"${PSQL[@]}" -d "$DB" -f tests/565_seguimiento_camiones.sql
# 530 es anterior a la verificación de la aplicación del chofer (F0-B): se corre con ese aviso apagado, en la misma sesión y sin guardar el cambio.
{ echo "begin; insert into public.configuracion (clave, valor) values ('seguimiento_app_antes', 'false') on conflict (clave) do update set valor = excluded.valor;"; sed '/^begin;$/d' tests/530_porteria.sql; } | "${PSQL[@]}" -d "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280510000100_f6_salida_con_controles.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f6b-antes.sql - || { echo "FALLÓ: la reversión de Portería (F6) no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280510000100_f6_salida_con_controles.sql
echo "→ recepción: seis controles (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/recepcion-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280520000100_recepcion_controles.sql
"${PSQL[@]}" -d "$DB" -f tests/590_recepcion_controles.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280520000100_recepcion_controles.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/recepcion-antes.sql - || { echo "FALLÓ: la reversión de los controles de recepción no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280520000100_recepcion_controles.sql
# Orden de aplicación: 515, 517, 518, 519, 521, 522, 523, 525, 526, 527, 528 y 529 (cada una redefine funciones de la anterior).
for par in "20280515000100_aprobacion_excepcional_turno 588_aprobacion_excepcional_turno" "20280517000100_dispositivos_en_servicio 591_dispositivos_en_servicio" "20280518000100_extrusion_continua 592_extrusion_continua" "20280519000100_soya_leche_balance 593_soya_leche_balance" "20280521000100_his_ext_por_registro 594_his_ext_por_registro" "20280522000100_inventario_al_corte 595_inventario_al_corte" "20280523000100_his_ext_provisional 596_his_ext_provisional" "20280525000100_lote_vuelve_a_analisis 599_lote_vuelve_a_analisis" "20280526000100_origen_horas_produccion 602_origen_horas_produccion" "20280527000100_f01_salidas_reales 603_f01_salidas_reales" "20280528000100_silos_harina_conteo_reparto 604_silos_harina_conteo_reparto" "20280529000100_confiabilidad_planta 605_confiabilidad_planta" "20280529153000_f01b_porteria_logistica 605b_f01b_porteria_logistica" "20280529184500_f03_proforma_venta 605c_f03_proforma_venta" "20280530000100_calidad_rechazo_reproceso 606_calidad_rechazo_reproceso" "20280531000100_conteo_detallado 607_conteo_detallado" "20280531183000_f04_seguimiento_comercial 607b_f04_seguimiento_comercial" "20280601183000_f05_tablero_atencion 608b_f05_tablero_atencion" "20280602183000_f06_recuperacion 609b_f06_recuperacion" "20280604183000_comercial_f05a_demanda 610b_comercial_f05a_demanda" "20280605183000_comercial_f05b_cobertura 611b_comercial_f05b_cobertura" "20280606183000_comercial_f05c_produccion 612b_comercial_f05c_produccion"; do
  read -r mig prueba <<< "$par"
  echo "→ $mig (la reversión deja la estructura igual)"
  pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/extrusion-antes.sql
  "${PSQL[@]}" -d "$DB" -f "migrations/$mig.sql"
  "${PSQL[@]}" -d "$DB" -f "tests/$prueba.sql"
  "${PSQL[@]}" -d "$DB" -f "revertir/$mig.sql"
  pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/extrusion-antes.sql - || { echo "FALLÓ: la reversión de $mig no dejó la base como estaba"; exit 1; }
  "${PSQL[@]}" -d "$DB" -f "migrations/$mig.sql"
done
# Existencias en silos de harina (solo lectura): aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280720000100_existencias_silos_harina (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/existencias-silos-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280720000100_existencias_silos_harina.sql
"${PSQL[@]}" -d "$DB" -f tests/614_existencias_silos_harina.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280720000100_existencias_silos_harina.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/existencias-silos-antes.sql - || { echo "FALLÓ: la reversión de las existencias en silos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280720000100_existencias_silos_harina.sql
# Envasado con horario real: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280722000100_envasado_horarios (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/envasado-horarios-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280722000100_envasado_horarios.sql
"${PSQL[@]}" -d "$DB" -f tests/616_envasado_horarios.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280722000100_envasado_horarios.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/envasado-horarios-antes.sql - || { echo "FALLÓ: la reversión del envasado con horario no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280722000100_envasado_horarios.sql
# Llenado de los silos por rebalse, en simulación (solo lectura): aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280721000100_silos_rebalse_simulacion (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/rebalse-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280721000100_silos_rebalse_simulacion.sql
"${PSQL[@]}" -d "$DB" -f tests/615_silos_rebalse_simulacion.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280721000100_silos_rebalse_simulacion.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/rebalse-antes.sql - || { echo "FALLÓ: la reversión de la simulación del rebalse no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280721000100_silos_rebalse_simulacion.sql
# Capacidad medida de los silos: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280723000100_silos_capacidad_medida (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/capacidad-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280723000100_silos_capacidad_medida.sql
"${PSQL[@]}" -d "$DB" -f tests/617_silos_capacidad_medida.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280723000100_silos_capacidad_medida.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/capacidad-antes.sql - || { echo "FALLÓ: la reversión de la capacidad medida no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280723000100_silos_capacidad_medida.sql
# Calidad al dar salida a una venta local: aplica, prueba, revierte (la función vuelve a ser la misma) y vuelve a aplicar.
echo "→ 20280531230000_salida_local_calidad (con reversión)"
antes=$("${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.exi__trg_salida'::regproc))")
"${PSQL[@]}" -d "$DB" -f migrations/20280531230000_salida_local_calidad.sql
"${PSQL[@]}" -d "$DB" -f tests/609_calidad_salida_venta_local.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280531230000_salida_local_calidad.sql
[[ "$antes" == "$("${PSQL[@]}" -d "$DB" -tAc "select md5(pg_get_functiondef('public.exi__trg_salida'::regproc))")" ]] || { echo "FALLÓ: la reversión de la salida local no dejó la función como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280531230000_salida_local_calidad.sql
# Espacio en silos para la planificación: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280731000100_silos_espacio_planificacion (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/espacio-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280731000100_silos_espacio_planificacion.sql
"${PSQL[@]}" -d "$DB" -f tests/631_silos_espacio_planificacion.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280731000100_silos_espacio_planificacion.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/espacio-antes.sql - || { echo "FALLÓ: la reversión del espacio en silos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280731000100_silos_espacio_planificacion.sql
# Regularización histórica de pedidos: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ regularización histórica de pedidos (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/regularizacion-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280514000100_regularizacion_pedidos.sql
"${PSQL[@]}" -d "$DB" -f tests/587_regularizacion_pedidos.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280514000100_regularizacion_pedidos.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/regularizacion-antes.sql - || { echo "FALLÓ: la reversión de la regularización de pedidos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280514000100_regularizacion_pedidos.sql
# Conteo físico, registros tardíos y responsables: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280730000100_conteo_registros_tardios (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/tardios-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280730000100_conteo_registros_tardios.sql
"${PSQL[@]}" -d "$DB" -f tests/630_conteo_registros_tardios.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280730000100_conteo_registros_tardios.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/tardios-antes.sql - || { echo "FALLÓ: la reversión de los registros tardíos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280730000100_conteo_registros_tardios.sql
# Respaldo de ajustes, vaciado y corte: aplica, prueba, revierte (la base queda igual), vuelve a aplicar y repite la prueba del control.
echo "→ 20280801000100_respaldo_ajustes_vaciado_corte (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/respaldo-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280801000100_respaldo_ajustes_vaciado_corte.sql
"${PSQL[@]}" -d "$DB" -f tests/632_respaldo_ajustes_vaciado_corte.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280801000100_respaldo_ajustes_vaciado_corte.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/respaldo-antes.sql - || { echo "FALLÓ: la reversión del respaldo de ajustes no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280801000100_respaldo_ajustes_vaciado_corte.sql
"${PSQL[@]}" -d "$DB" -f tests/630_conteo_registros_tardios.sql
echo "→ venta local a crédito por aprobar (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/credito-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280524000100_venta_credito_por_aprobar.sql
"${PSQL[@]}" -d "$DB" -f tests/597_venta_credito_por_aprobar.sql
bash tests/598_reintento_simultaneo.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280524000100_venta_credito_por_aprobar.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/credito-antes.sql - || { echo "FALLÓ: la reversión del crédito por aprobar no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280524000100_venta_credito_por_aprobar.sql
echo "→ F7: previsión, préstamos y cuadre (la reversión deja la estructura igual)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/f7-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280512000100_f7_prevision_prestamos.sql
"${PSQL[@]}" -d "$DB" -f tests/583_f7_prevision_prestamos.sql
bash tests/584_cuota_simultanea.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280512000100_f7_prevision_prestamos.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/f7-antes.sql - || { echo "FALLÓ: la reversión de F7 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280512000100_f7_prevision_prestamos.sql
# Carga local con varios lotes: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280531210000_carga_local_disponible (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/carga-local-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280531210000_carga_local_disponible.sql
"${PSQL[@]}" -d "$DB" -f tests/608_carga_local_disponible.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280531210000_carga_local_disponible.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/carga-local-antes.sql - || { echo "FALLÓ: la reversión de la carga local no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280531210000_carga_local_disponible.sql
# Estibaje de ventas locales: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ estibaje de ventas locales (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/estibaje-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280603120000_estibaje_ventas_locales.sql
"${PSQL[@]}" -d "$DB" -f tests/610_estibaje_ventas_locales.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280603120000_estibaje_ventas_locales.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/estibaje-antes.sql - || { echo "FALLÓ: la reversión del estibaje de ventas locales no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280603120000_estibaje_ventas_locales.sql
bash tests/611_estibaje_simultaneo.sh "$DB"
# Cierre del día con cada concepto declarado: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280607000100_cierre_dia_captura (con reversión)"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/cierre-captura-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280607000100_cierre_dia_captura.sql
"${PSQL[@]}" -d "$DB" -f tests/612_cierre_dia_captura.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280607000100_cierre_dia_captura.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/cierre-captura-antes.sql - || { echo "FALLÓ: la reversión del cierre del día no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280607000100_cierre_dia_captura.sql
# Gestión documental · GD-01: base privada y depósito. La reversión debe dejar la base como estaba.
echo "→ GD-01 · gestión documental"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.gd_antes"
"${PSQL[@]}" -d "$DB" -tAc "select md5(string_agg(x::text, '|' order by x::text)) from (select to_jsonb(m) from public.configuracion_modulos m union all select to_jsonb(c) from public.configuracion c) x" > "/tmp/$DB.gd_config"
"${PSQL[@]}" -d "$DB" -f migrations/20280601000100_gd_base.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280602000100_gd_deposito.sql
"${PSQL[@]}" -d "$DB" -f tests/600_gd_base.sql
echo "→ GD-01 · cargas simultáneas"
bash tests/601_gd_concurrencia.sh "$DB"
echo "→ ida y vuelta de la reversión (GD-01)"
# Con datos, la reversión se detiene.
{ echo "begin;"; echo "insert into public.gd_documentos (corporativo, tipo) values (true, 'otro');"; cat revertir/20280602000100_gd_deposito.sql revertir/20280601000100_gd_base.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" >/dev/null 2>&1 && { echo "FALLÓ: la reversión de GD-01 no se detuvo con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280602000100_gd_deposito.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280601000100_gd_base.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.gd_antes" - || { echo "FALLÓ: la reversión de GD-01 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -tAc "select md5(string_agg(x::text, '|' order by x::text)) from (select to_jsonb(m) from public.configuracion_modulos m union all select to_jsonb(c) from public.configuracion c) x" | cmp -s - "/tmp/$DB.gd_config" || { echo "FALLÓ: la reversión de GD-01 no dejó la configuración como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280601000100_gd_base.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280602000100_gd_deposito.sql
# Gestión documental · GD-02: expediente. GD-01 debe seguir pasando igual con GD-02 aplicada.
echo "→ GD-02 · expediente"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.gd2_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280605000100_gd_expediente.sql
"${PSQL[@]}" -d "$DB" -f tests/602_gd_expediente.sql
"${PSQL[@]}" -d "$DB" -f tests/600_gd_base.sql > /dev/null
echo "→ ida y vuelta de la reversión (GD-02)"
{ echo "begin;"; echo "insert into public.gd_expedientes (codigo, titulo, unidad_id, mercado, pais) select 'EXP-X', 'Con datos', id, 'nacional', 'BO' from public.unidades_negocio limit 1;"; cat revertir/20280605000100_gd_expediente.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" >/dev/null 2>&1 && { echo "FALLÓ: la reversión de GD-02 no se detuvo con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280605000100_gd_expediente.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.gd2_antes" - || { echo "FALLÓ: la reversión de GD-02 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280605000100_gd_expediente.sql
# Usuarios · perfil «Comercio Exterior» (PR aparte). GD-01 y GD-02 deben pasar igual con el perfil en lugar de la lista.
echo "→ Usuarios · perfil Comercio Exterior"
pg_dump -s -O -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.cx_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280610000100_perfil_comercio_exterior.sql
for t in 603_perfil_comercio_exterior 602_gd_expediente 600_gd_base; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
{ echo "begin;"; echo "insert into auth.users (email) values ('x603@reynales.test'); update public.usuarios set perfiles = '{comercio_exterior}' where id = (select id from auth.users where email = 'x603@reynales.test');"; cat revertir/20280610000100_perfil_comercio_exterior.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" >/dev/null 2>&1 && { echo "FALLÓ: la reversión del perfil no se detuvo con usuarios"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280610000100_perfil_comercio_exterior.sql
pg_dump -s -O -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.cx_antes" - || { echo "FALLÓ: la reversión del perfil no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280610000100_perfil_comercio_exterior.sql
# Gestión documental · GD-03: lectura de facturas, detalle y ventas facturadas. GD-01 y GD-02 deben seguir pasando igual.
echo "→ GD-03 · facturas del SIN"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.gd3_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280620000100_gd_facturas_lineas.sql
"${PSQL[@]}" -d "$DB" -f tests/604_gd_facturas_lineas.sql
for t in 600_gd_base 602_gd_expediente; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
echo "→ ida y vuelta de la reversión (GD-03)"
SALIDA=$({ echo "begin;"; echo "alter table public.gd_factura_lineas disable trigger all; alter table public.gd_factura_lineas drop constraint if exists gd_factura_lineas_factura_id_fkey; insert into public.gd_factura_lineas (factura_id, juego, renglon, clase, descripcion, cantidad, precio, descuento, importe) values (gen_random_uuid(), 1, 1, 'servicio', 'Con datos', 1, 1, 0, 1);"; cat revertir/20280620000100_gd_facturas_lineas.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" 2>&1 || true)
[[ "$SALIDA" == *"Hay facturas leídas"* ]] || { echo "FALLÓ: la reversión de GD-03 no se detuvo con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280620000100_gd_facturas_lineas.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.gd3_antes" - || { echo "FALLÓ: la reversión de GD-03 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280620000100_gd_facturas_lineas.sql
# Fase 0 · A · Guardia de seguridad (al final, con TODAS las migraciones aplicadas): RLS en toda tabla de public,
# search_path en toda SECURITY DEFINER, nada ejecutable por anon fuera de la lista permitida y comentada.
# Gestión documental · GD-03 Rev. 8: correcciones operativas, unidades, clases y alertas. Lo anterior debe seguir pasando igual.
echo "→ GD-03 Rev. 8 · correcciones operativas y unidades"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.gd8_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280625000100_gd_correcciones.sql
"${PSQL[@]}" -d "$DB" -f tests/606_gd_correcciones.sql
for t in 600_gd_base 602_gd_expediente 604_gd_facturas_lineas; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
echo "→ ida y vuelta de la reversión (GD-03 Rev. 8)"
SALIDA=$({ echo "begin;"; echo "insert into public.gd_parametros (tipo, valor, desde, respaldo) values ('diferencia', 1, current_date, 'Prueba ficticia');"; grep -v '^begin;$\|^commit;$' revertir/20280625000100_gd_correcciones.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" 2>&1 || true)
[[ "$SALIDA" == *"Hay correcciones o parámetros"* ]] || { echo "FALLÓ: la reversión de GD-03 Rev. 8 no se detuvo con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280625000100_gd_correcciones.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.gd8_antes" - || { echo "FALLÓ: la reversión de GD-03 Rev. 8 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280625000100_gd_correcciones.sql
# Gestión documental · CAIPJ-01: catálogo de productos y precios de referencia.
echo "→ CAIPJ-01 · catálogo y precios de referencia"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.caipj1_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280705000100_caipj_catalogo.sql
"${PSQL[@]}" -d "$DB" -f tests/607_caipj_catalogo.sql
for t in 604_gd_facturas_lineas 606_gd_correcciones; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
echo "→ ida y vuelta de la reversión (CAIPJ-01)"
SALIDA=$({ echo "begin;"; echo "insert into public.caipj_precios (codigo, gestion, desde, hasta, moneda, valor, respaldo) values ('CAIPJ-HIS', 2026, '2026-06-01', '2026-06-30', 'USD', 1, 'Prueba ficticia');"; grep -v '^begin;$\|^commit;$' revertir/20280705000100_caipj_catalogo.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" 2>&1 || true)
[[ "$SALIDA" == *"Hay precios de referencia"* ]] || { echo "FALLÓ: la reversión de CAIPJ-01 no se detuvo con datos"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280705000100_caipj_catalogo.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.caipj1_antes" - || { echo "FALLÓ: la reversión de CAIPJ-01 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280705000100_caipj_catalogo.sql
# Gestión documental · CAIPJ-02: clasificación de ventas nacionales y exportaciones. Solo consultas.
echo "→ CAIPJ-02 · clasificación de ventas"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.caipj2_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280710000100_caipj_clasificacion.sql
"${PSQL[@]}" -d "$DB" -f tests/608_caipj_clasificacion.sql
"${PSQL[@]}" -d "$DB" -f tests/607_caipj_catalogo.sql > /dev/null
echo "→ ida y vuelta de la reversión (CAIPJ-02)"
"${PSQL[@]}" -d "$DB" -f revertir/20280710000100_caipj_clasificacion.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.caipj2_antes" - || { echo "FALLÓ: la reversión de CAIPJ-02 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280710000100_caipj_clasificacion.sql
# Gestión documental · CAIPJ-03: estados del precio de referencia, qué precio se declara y existencias. No cambia el kardex ni las facturas.
echo "→ CAIPJ-03 · precio de referencia y existencias"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.caipj3_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280715000100_caipj_formularios.sql
"${PSQL[@]}" -d "$DB" -f tests/609_caipj_formularios.sql
echo "→ la reversión de CAIPJ-03 se detiene si hay existencias cargadas"
SALIDA=$({ echo "begin;"; echo "insert into public.caipj_existencias (codigo, unidad_id, gestion, declarada_tm, declarada_fecha, declarada_respaldo, estado) select 'GRANO', id, 2026, 1, '2025-11-30', 'Prueba ficticia', 'declarada' from public.unidades_negocio limit 1;"; grep -v '^\(begin\|commit\);$' revertir/20280715000100_caipj_formularios.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" 2>&1 || true)
[[ "$SALIDA" == *"la reversión los perdería"* ]] || { echo "FALLÓ: la reversión de CAIPJ-03 no se detuvo con datos: $SALIDA"; exit 1; }
echo "→ ida y vuelta de la reversión (CAIPJ-03)"
"${PSQL[@]}" -d "$DB" -f revertir/20280715000100_caipj_formularios.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.caipj3_antes" - || { echo "FALLÓ: la reversión de CAIPJ-03 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280715000100_caipj_formularios.sql
# Revisión y aprobación de turnos de harina: balance provisional, HIS-EXT con vista previa y método de cada consumo. No cambia existencias.
echo "→ revisión de turnos de harina · los 15 escenarios"
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.hise_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280716000100_revision_turno_hise.sql
"${PSQL[@]}" -d "$DB" -f tests/613_revision_turno_hise.sql
bash tests/613_his_ext_simultaneo.sh "$DB"
for t in 588_aprobacion_excepcional_turno 592_extrusion_continua 594_his_ext_por_registro 596_his_ext_provisional; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
echo "→ ida y vuelta de la reversión (revisión de turnos de harina)"
SALIDA=$({ echo "begin; set local session_replication_role = replica; insert into public.turno_revision_avances (id, turno_id, clave, estado, datos) values (gen_random_uuid(), gen_random_uuid(), 'his_ext', 'borrador', '{}');"; cat revertir/20280716000100_revision_turno_hise.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" 2>&1 || true)
[[ "$SALIDA" == *"la reversión los perdería"* ]] || { echo "FALLÓ: la reversión no se detuvo con avances anotados: $SALIDA"; exit 1; }
"${PSQL[@]}" -d "$DB" -f revertir/20280716000100_revision_turno_hise.sql
pg_dump -s -O -x -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.hise_antes" - || { echo "FALLÓ: la reversión de la revisión de turnos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280716000100_revision_turno_hise.sql
# Corregir la materia prima de un turno no mueve su harina: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280723000200_harina_no_se_mueve_al_corregir (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.harina_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280723000200_harina_no_se_mueve_al_corregir.sql
bash tests/621_harina_no_se_mueve.sh "$DB"
for t in 588_aprobacion_excepcional_turno 592_extrusion_continua 594_his_ext_por_registro 595_inventario_al_corte 596_his_ext_provisional 604_silos_harina_conteo_reparto 613_revision_turno_hise 614_existencias_silos_harina 616_envasado_horarios; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280723000200_harina_no_se_mueve_al_corregir.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.harina_antes" - || { echo "FALLÓ: la reversión no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280723000200_harina_no_se_mueve_al_corregir.sql
# De qué silo sale la soya de un turno de harina: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280724000100_origen_soya_turno (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.soya_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280724000100_origen_soya_turno.sql
bash tests/618_origen_soya_turno.sh "$DB"
python3 tests/622_soya_contraste.py "$DB" 60
for t in 592_extrusion_continua 594_his_ext_por_registro 596_his_ext_provisional 613_revision_turno_hise; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280724000100_origen_soya_turno.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.soya_antes" - || { echo "FALLÓ: la reversión del origen de la soya no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280724000100_origen_soya_turno.sql
# Cotizaciones · cada cerrada cuenta en su propio mes: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280823000100_cotizaciones_vencidas (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.cotizaciones_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280823000100_cotizaciones_vencidas.sql
for t in 672_cotizaciones_mes_de_cierre 673_exportar_pedidos_cotizaciones; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280823000100_cotizaciones_vencidas.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.cotizaciones_antes" - || { echo "FALLÓ: la reversión de Cotizaciones no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280823000100_cotizaciones_vencidas.sql
echo "→ guardia de seguridad (base de prueba)"
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
# Corrección estructural de turnos (etapa 02-B): aplica, prueba también dos declaraciones a la vez, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280812000100_turnos_correccion_estructural (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.turnos_02b_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280812000100_turnos_correccion_estructural.sql
bash tests/640_turnos_correccion_estructural.sh "$DB"
bash tests/641_his_ext_simultaneo.sh "$DB"
for t in 594_his_ext_por_registro 596_his_ext_provisional 613_revision_turno_hise; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280812000100_turnos_correccion_estructural.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.turnos_02b_antes" - || { echo "FALLÓ: la reversión de la corrección estructural no dejó la base como estaba"; exit 1; }
# Segunda aplicación como en producción, donde varias de estas funciones tienen fines de línea de Windows.
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('horas_equipos_turno', 'fijar_horas_efectivas_turno', 'controles_cierre_turno', 'alertas_rojas_turno_interna',
    'his_ext__declarar', 'registrar_his_ext_turno', 'registrar_evento_turno_base', 'cerrar_paradas_abiertas', 'terminar_parada', 'decidir_lote', 'confiabilidad_planta')
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280812000100_turnos_correccion_estructural.sql
bash tests/640_turnos_correccion_estructural.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
# Cancelar un turno abierto por error y quién cargó cada registro: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280813000100_cancelar_turno (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.cancelar_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280813000100_cancelar_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/635_cancelar_turno.sql
bash tests/635_cancelar_simultaneo.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280813000100_cancelar_turno.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.cancelar_antes" - || { echo "FALLÓ: la reversión de cancelar turno no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280813000100_cancelar_turno.sql
# Operación de turno (etapa 02): aplica, prueba las dos líneas y la simultaneidad, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280813000200_operacion_turno (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > /tmp/operacion-turno-antes.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280813000200_operacion_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/633_operacion_turno.sql
bash tests/634_turno_simultaneo.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/636_operacion_turno_revision.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280813000200_operacion_turno.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff /tmp/operacion-turno-antes.sql - || { echo "FALLÓ: la reversión de la operación de turno no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280813000200_operacion_turno.sql
# Cancelar con la operación de turno: lo registrado allí también impide cancelar.
echo "→ 20280813000300_cancelar_con_operacion (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.cancelar_op_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280813000300_cancelar_con_operacion.sql
"${PSQL[@]}" -d "$DB" -f tests/642_cancelar_con_operacion.sql
"${PSQL[@]}" -d "$DB" -f tests/635_cancelar_turno.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280813000300_cancelar_con_operacion.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.cancelar_op_antes" - || { echo "FALLÓ: la reversión de cancelar con operación no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280813000300_cancelar_con_operacion.sql
# La corrección estructural y las dos declaraciones a la vez, con todo puesto; y lo que decide si un lote estaba para el turno.
bash tests/640_turnos_correccion_estructural.sh "$DB"
bash tests/641_his_ext_simultaneo.sh "$DB"
bash tests/643_his_ext_mismo_dia.sh "$DB"
bash tests/644_operacion_horas_origen.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
# Inventario, una sola vez: aplica, prueba también con dos sesiones, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280814000100_inventario_una_sola_vez (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.inventario_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280814000100_inventario_una_sola_vez.sql
bash tests/645_existencias_simultaneas.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/646_inventario_una_sola_vez.sql
bash tests/647_dictamen_his_ext_permisos.sh "$DB"
for t in 604_silos_harina_conteo_reparto 630_conteo_registros_tardios 632_respaldo_ajustes_vaciado_corte; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280814000100_inventario_una_sola_vez.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.inventario_antes" - || { echo "FALLÓ: la reversión de inventario no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280814000100_inventario_una_sola_vez.sql
# Aviso de Calidad en Portería y camiones sin marca de puerta: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280816000100_porteria_aviso_calidad (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.porteria_aviso_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280816000100_porteria_aviso_calidad.sql
for t in 651_porteria_aviso_calidad 652_rastreo_entrega_tras_corte 581_calidad_en_porteria 605b_f01b_porteria_logistica; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
"${PSQL[@]}" -d "$DB" -f revertir/20280816000100_porteria_aviso_calidad.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.porteria_aviso_antes" - || { echo "FALLÓ: la reversión del aviso de Portería no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('porteria_camiones', 'porteria_marcar_salida')
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280816000100_porteria_aviso_calidad.sql
"${PSQL[@]}" -d "$DB" -f tests/651_porteria_aviso_calidad.sql
# Finanzas 07: aplica, prueba (también con dos sesiones a la vez), revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280817000100_finanzas_saldos_al_corte (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.finanzas_07_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280817000100_finanzas_saldos_al_corte.sql
"${PSQL[@]}" -d "$DB" -f tests/654_finanzas_saldos_al_corte.sql
bash tests/655_cobros_simultaneos.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/656_finanzas_perfiles_sin_importes.sql
for t in 568_f2_apertura_consolidacion 583_f7_prevision_prestamos; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280817000100_finanzas_saldos_al_corte.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.finanzas_07_antes" - || { echo "FALLÓ: la reversión de Finanzas 07 no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('erp__movimientos', 'fin__partidas', 'fin__movimientos_tercero', 'erp__cierre_paquete', 'erp_cobro_rechazar',
    'erp__aplicar_cobros', 'erp__aplicar_anticipos', 'erp__liberar_exceso', 'fin__aplicaciones') and prosrc !~ chr(13)
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280817000100_finanzas_saldos_al_corte.sql
"${PSQL[@]}" -d "$DB" -f tests/654_finanzas_saldos_al_corte.sql > /dev/null
# Portería con el viaje iniciado y «Calidad obligatoria»: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar.
echo "→ 20280818000100_porteria_calidad_viaje_iniciado (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.porteria_viaje_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280818000100_porteria_calidad_viaje_iniciado.sql
for t in 651_porteria_aviso_calidad 657_calidad_viaje_iniciado 581_calidad_en_porteria; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
"${PSQL[@]}" -d "$DB" -f revertir/20280818000100_porteria_calidad_viaje_iniciado.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.porteria_viaje_antes" - || { echo "FALLÓ: la reversión de Portería con el viaje iniciado no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280818000100_porteria_calidad_viaje_iniciado.sql
# HIS-EXT con respaldo y turnos firmados: aplica, prueba (también con dos sesiones a la vez), revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280819000100_turnos_respaldo_y_firma (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.turnos_firma_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280819000100_turnos_respaldo_y_firma.sql
bash tests/659_his_ext_respaldo.sh "$DB"
bash tests/660_turnos_firmados.sh "$DB"
bash tests/661_his_ext_respaldo_simultaneo.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280819000100_turnos_respaldo_y_firma.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.turnos_firma_antes" - || { echo "FALLÓ: la reversión de respaldo y firma de turnos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('his_ext__saldo_turno', 'his_ext_disponible_turno', 'his_ext__lote_del_turno', 'registrar_evento_turno_base',
    'registrar_his_ext_turno', 'his_ext__declarar', 'alertas_rojas_turno_interna', 'turno__his_usado', 'turno_his_ext_ver', 'turno_cancelar_impide', 'fijar_personal_turno', 'guardar_en_proceso') and prosrc !~ chr(13)
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280819000100_turnos_respaldo_y_firma.sql
bash tests/659_his_ext_respaldo.sh "$DB"
# Calidad obligatoria y salidas sin autorización: aplica, prueba (también con dos guardias a la vez), revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280820000100_calidad_excepciones_y_salidas (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.calidad_salidas_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280820000100_calidad_excepciones_y_salidas.sql
for t in 662_calidad_titular_y_excepciones 663_salidas_irregulares 665_viajes_sin_marca_y_venta_local 581_calidad_en_porteria 651_porteria_aviso_calidad 657_calidad_viaje_iniciado; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
bash tests/664_salidas_simultaneas.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280820000100_calidad_excepciones_y_salidas.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.calidad_salidas_antes" - || { echo "FALLÓ: la reversión de Calidad y salidas no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('calidad_autorizados_lista', 'exi_politica_guardar', 'exi__trg_antes_carga', 'vl__lotes_nota', 'exi__salida_pendientes', 'exi__trg_salida',
    'porteria__excepciones', 'porteria__pendientes', 'porteria_marcar_salida', 'despacho_alarmas_fuentes') and prosrc !~ chr(13)
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280820000100_calidad_excepciones_y_salidas.sql
for t in 662_calidad_titular_y_excepciones 663_salidas_irregulares 665_viajes_sin_marca_y_venta_local; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
# Reservas una sola vez y pedidos cerrados que no reviven reservas: aplica, prueba, revierte (la base queda igual), vuelve a aplicar y comprueba que también entra con saltos de línea de Windows.
echo "→ 20280821000100_reservas_y_pedidos_cerrados (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.reserva3c_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280821000100_reservas_y_pedidos_cerrados.sql
"${PSQL[@]}" -d "$DB" -f tests/666_reservas_y_pedidos_cerrados.sql
bash tests/667_reservas_simultaneas.sh "$DB"
bash tests/645_existencias_simultaneas.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/646_inventario_una_sola_vez.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280821000100_reservas_y_pedidos_cerrados.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.reserva3c_antes" - || { echo "FALLÓ: la reversión de 20280821000100_reservas_y_pedidos_cerrados no dejó la base como estaba"; exit 1; }
{ echo "begin;"; echo "do \$\$ declare r record; begin for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('exi_reservar', 'cargar_lote_producido', 'guardar_lote', 'quitar_lote', 'exi__trg_despues_mov', 'recalcular_estado_pedido', 'reg_pedido_anular') and prosrc !~ chr(13) loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$;"
  grep -v '^\(begin\|commit\);$' migrations/20280821000100_reservas_y_pedidos_cerrados.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" > /dev/null || { echo "FALLÓ: 20280821000100_reservas_y_pedidos_cerrados no entra sobre funciones con saltos de línea de Windows"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280821000100_reservas_y_pedidos_cerrados.sql
# Peso real del último saco: aplica, prueba, revierte (la base queda igual), vuelve a aplicar y comprueba que también entra con saltos de línea de Windows.
echo "→ 20280821000200_ultimo_saco_peso_real (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.saco3c_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280821000200_ultimo_saco_peso_real.sql
"${PSQL[@]}" -d "$DB" -f tests/668_ultimo_saco_peso_real.sql
bash tests/669_ultimo_saco_simultaneo.sh "$DB"
for t in 646_inventario_una_sola_vez 666_reservas_y_pedidos_cerrados; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280821000200_ultimo_saco_peso_real.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.saco3c_antes" - || { echo "FALLÓ: la reversión de 20280821000200_ultimo_saco_peso_real no dejó la base como estaba"; exit 1; }
{ echo "begin;"; echo "do \$\$ declare r record; begin for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('cargar_lotes_camion', 'cargar_lote_producido', 'vl_cargar', 'vl_carga_lotes', 'vl_devolucion_registrar', 'ajustar_lote', 'envasar_desde_silo', 'envasar_turno', 'erp__carga_camion', 'erp_factura_emitir') and prosrc !~ chr(13) loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$;"
  grep -v '^\(begin\|commit\);$' migrations/20280821000200_ultimo_saco_peso_real.sql; echo "rollback;"; } | "${PSQL[@]}" -d "$DB" > /dev/null || { echo "FALLÓ: 20280821000200_ultimo_saco_peso_real no entra sobre funciones con saltos de línea de Windows"; exit 1; }
"${PSQL[@]}" -d "$DB" -f migrations/20280821000200_ultimo_saco_peso_real.sql
# Decisión 7 · cobro rechazado de un período cerrado: aplica, prueba, revierte (la base queda igual) y vuelve a aplicar con las funciones como en producción (CRLF).
echo "→ 20280822000100_cobro_rechazado_periodo_cerrado (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.cobro_cerrado_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280822000100_cobro_rechazado_periodo_cerrado.sql
for t in 670_cobro_rechazado_periodo_cerrado 654_finanzas_saldos_al_corte 656_finanzas_perfiles_sin_importes; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
bash tests/671_cobro_rechazado_simultaneo.sh "$DB"
bash tests/655_cobros_simultaneos.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280822000100_cobro_rechazado_periodo_cerrado.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.cobro_cerrado_antes" - || { echo "FALLÓ: la reversión de cobros rechazados de períodos cerrados no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('erp__bloqueo_mes', 'erp__aplicar', 'erp_cobro_confirmar', 'erp__cierre_paquete', 'erp__movimientos', 'erp_estado_cuenta',
    'fin_rastro', 'vl__efectivo_dia', 'vl_caja_dia', 'erp_cobro_rechazar', 'erp_dif_cambio', 'fin__aplicaciones', 'erp__cobro_reverso') and prosrc !~ chr(13)
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280822000100_cobro_rechazado_periodo_cerrado.sql
"${PSQL[@]}" -d "$DB" -f tests/670_cobro_rechazado_periodo_cerrado.sql > /dev/null
# Conteo y registros tardíos: aplica, prueba (también con dos sesiones a la vez), revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280824000100_conteo_y_registros_tardios (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.conteo_tardio_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280824000100_conteo_y_registros_tardios.sql
"${PSQL[@]}" -d "$DB" -f tests/674_conteo_y_registros_tardios.sql
bash tests/675_conteo_tardio_simultaneo.sh "$DB"
for t in 604_silos_harina_conteo_reparto 612_cierre_dia_captura 614_existencias_silos_harina 630_conteo_registros_tardios 632_respaldo_ajustes_vaciado_corte 646_inventario_una_sola_vez; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280824000100_conteo_y_registros_tardios.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.conteo_tardio_antes" - || { echo "FALLÓ: la reversión del conteo con registros tardíos no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('aprobar_ajuste_silo', 'aprobar_corte_quincena', 'aprobar_ajuste_lote', 'consumo_por_receta', 'soya_asentar_origen', 'registrar_evento_turno_base', 'registrar_his_ext_turno', 'his_ext__declarar', 'registrar_cierre_dia') and position(chr(13) in prosrc) = 0
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280824000100_conteo_y_registros_tardios.sql
"${PSQL[@]}" -d "$DB" -f tests/674_conteo_y_registros_tardios.sql > /dev/null
# La 689 revierte de la 20280824 a la 20280813: va antes de aplicar las de la cuarta ronda.
echo "→ reversiones con copia previa y con datos (la 691, de archivos, necesita Docker y se corre aparte)"
node tests/690_reversiones_con_copia.mjs
bash tests/689_reversion_conserva_historial.sh "$DB"
# Cuarta ronda · Calidad con una sola regla: aplica, prueba (también con dos sesiones a la vez y con los cuatro estados de los interruptores), revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
# La comparación no mira los fines de línea: los bloques anteriores dejan algunas funciones con los de Windows y la migración las guarda sin ellos.
echo "→ 20280825000100_calidad_regla_unica (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | tr -d '\r' | sed 's/&#13;//g' | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.calidad_regla_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280825000100_calidad_regla_unica.sql
for t in 676_calidad_regla_unica 677_calidad_nadie_libera_lo_propio 662_calidad_titular_y_excepciones 663_salidas_irregulares 665_viajes_sin_marca_y_venta_local 609_calidad_salida_venta_local; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
bash tests/678_calidad_regla_simultanea.sh "$DB"
bash tests/679_calidad_interruptor_migracion.sh "$DB"
bash tests/664_salidas_simultaneas.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280825000100_calidad_regla_unica.sql
pg_dump -s -O -x -N respaldos -d "$DB" | tr -d '\r' | sed 's/&#13;//g' | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.calidad_regla_antes" - || { echo "FALLÓ: la reversión de la regla única de Calidad no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('calidad__causa', 'calidad__excepcion', 'calidad__excepcion_fija', 'calidad__excepcion_json', 'requisitos_liberar', 'requisitos_liberar_base', 'calidad__usar_excepcion', 'calidad_activacion', 'calidad_antes_de_salir', 'calidad_excepcion_decidir', 'calidad_excepcion_pedir', 'calidad_excepciones_lista', 'calidad_lotes_por_cargar', 'cambiar_estado_lote', 'cargar_lote_producido', 'decidir_lote', 'exi__lotes', 'exi__salida_pendientes', 'exi__trg_antes_carga', 'exi__trg_lote_a_mano', 'exi__trg_salida', 'exi_calidad_obligatoria', 'exi_retencion_decidir', 'fijar_lotes_bloquear_no_liberado', 'his_ext_dictaminar', 'lotes_bloquear_no_liberado', 'registrar_lote_producido', 'registrar_rojo_fenol', 'sincronizar_sacos_silo', 'vl__lotes_nota') and position(chr(13) in prosrc) = 0
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280825000100_calidad_regla_unica.sql
"${PSQL[@]}" -d "$DB" -f tests/676_calidad_regla_unica.sql > /dev/null
# Cuarta ronda, ventas: aplica las tres, prueba (también con dos sesiones a la vez), revierte en orden inverso (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
R4B="20280826000100_ultimo_saco_igual_o_superior 20280826000200_contado_rechazado_impago 20280826000300_conciliacion_peso_venta"
echo "→ $R4B (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.r4b_antes"
for m in $R4B; do "${PSQL[@]}" -d "$DB" -f "migrations/$m.sql"; done
for t in 680_ultimo_saco_igual_o_superior 682_contado_rechazado_impago 684_conciliacion_peso_venta; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql"; done
for t in 681_ultimo_saco_superior_simultaneo 683_contado_y_ajustes_simultaneo 669_ultimo_saco_simultaneo 671_cobro_rechazado_simultaneo 655_cobros_simultaneos; do bash "tests/$t.sh" "$DB"; done
for t in 646_inventario_una_sola_vez 666_reservas_y_pedidos_cerrados 670_cobro_rechazado_periodo_cerrado; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
for m in $(printf '%s\n' $R4B | tac); do "${PSQL[@]}" -d "$DB" -f "revertir/$m.sql"; done
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.r4b_antes" - || { echo "FALLÓ: la reversión de último saco, contado y conciliación por peso no dejó la base como estaba"; exit 1; }
for m in $R4B; do sed 's/\r*$/\r/' "migrations/$m.sql" | "${PSQL[@]}" -d "$DB" -f - || { echo "FALLÓ: $m no entra con saltos de línea de Windows"; exit 1; }; done
for t in 680_ultimo_saco_igual_o_superior 682_contado_rechazado_impago 684_conciliacion_peso_venta; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
# Registros tardíos (compensación integral, revisión independiente y alertas) y pedidos nuevos a partir de uno cancelado:
# aplica, prueba, revierte (la base queda igual) y vuelve a aplicar con fines de línea de Windows.
echo "→ 20280827000100_conteo_tardio_revision_integral y 20280827000200_pedido_nuevo_desde_cancelado (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.4c_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280827000100_conteo_tardio_revision_integral.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280827000200_pedido_nuevo_desde_cancelado.sql
bash tests/685_conteo_tardio_integral.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/674_conteo_y_registros_tardios.sql > /dev/null
bash tests/675_conteo_tardio_simultaneo.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/686_pedido_vinculado.sql
bash tests/687_turno_cerrado_con_pin.sh "$DB"
bash tests/688_pedido_vinculado_simultaneo.sh "$DB"
"${PSQL[@]}" -d "$DB" -f revertir/20280827000200_pedido_nuevo_desde_cancelado.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280827000100_conteo_tardio_revision_integral.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.4c_antes" - || { echo "FALLÓ: la reversión de los registros tardíos y los pedidos vinculados no dejó la base como estaba"; exit 1; }
"${PSQL[@]}" -d "$DB" -c "do \$\$ declare r record; begin
  for r in select oid, prosrc from pg_proc where pronamespace = 'public'::regnamespace and proname in ('alarmas_fuentes_base', 'conteo_tardio__reponible', 'conteo_tardio__reponer', 'conteo_tardio__mover', 'conciliacion_conteo_resolver', 'conciliaciones_conteo_lista') and position(chr(13) in prosrc) = 0
  loop execute replace(pg_get_functiondef(r.oid), r.prosrc, replace(r.prosrc, chr(10), chr(13) || chr(10))); end loop; end \$\$"
"${PSQL[@]}" -d "$DB" -f migrations/20280827000100_conteo_tardio_revision_integral.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280827000200_pedido_nuevo_desde_cancelado.sql
bash tests/685_conteo_tardio_integral.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/686_pedido_vinculado.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280828000100_evidencias_fuera_de_finanzas (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.evidencias_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280828000100_evidencias_fuera_de_finanzas.sql
"${PSQL[@]}" -d "$DB" -f tests/692_evidencias_por_perfil.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280828000100_evidencias_fuera_de_finanzas.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.evidencias_antes" - || { echo "FALLÓ: la reversión de las evidencias fuera de Finanzas no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280828000100_evidencias_fuera_de_finanzas.sql | "${PSQL[@]}" -d "$DB"
"${PSQL[@]}" -d "$DB" -f tests/692_evidencias_por_perfil.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280829000100_conteo_sin_diferencia y 20280829000200_produccion_propia_sin_vinculo (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.puntos_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280829000100_conteo_sin_diferencia.sql
"${PSQL[@]}" -d "$DB" -f migrations/20280829000200_produccion_propia_sin_vinculo.sql
bash tests/693_conteo_sin_diferencia.sh "$DB"
"${PSQL[@]}" -d "$DB" -f tests/694_produccion_propia_sin_vinculo.sql
# Las reglas que ya estaban siguen valiendo con las dos migraciones puestas.
for t in 614_existencias_silos_harina 674_conteo_y_registros_tardios 676_calidad_regla_unica 677_calidad_nadie_libera_lo_propio 684_conciliacion_peso_venta; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
bash tests/685_conteo_tardio_integral.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280829000200_produccion_propia_sin_vinculo.sql
"${PSQL[@]}" -d "$DB" -f revertir/20280829000100_conteo_sin_diferencia.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.puntos_antes" - || { echo "FALLÓ: la reversión de los tres puntos no dejó la base como estaba"; exit 1; }
for f in 20280829000100_conteo_sin_diferencia 20280829000200_produccion_propia_sin_vinculo; do sed 's/$/\r/' "migrations/$f.sql" | "${PSQL[@]}" -d "$DB"; done
bash tests/693_conteo_sin_diferencia.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/694_produccion_propia_sin_vinculo.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ INDREY IoT · paso 3: horas y kWh del ESP32 al turno (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.iot_paso3_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280830000100_iot_horas_kwh_turno.sql
"${PSQL[@]}" -d "$DB" -f tests/695_iot_horas_kwh_turno.sql
# Lo que ya regía de dispositivos en pruebas y en servicio sigue igual con la migración puesta.
for t in 591_dispositivos_en_servicio; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280830000100_iot_horas_kwh_turno.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.iot_paso3_antes" - || { echo "FALLÓ: la reversión del paso 3 de INDREY IoT no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280830000100_iot_horas_kwh_turno.sql | "${PSQL[@]}" -d "$DB"
"${PSQL[@]}" -d "$DB" -f tests/695_iot_horas_kwh_turno.sql > /dev/null
echo "→ 20280831000100_calidad_operativa (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.calidad_op_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280831000100_calidad_operativa.sql
"${PSQL[@]}" -d "$DB" -f tests/696_calidad_operativa.sql
bash tests/697_calidad_operativa_simultanea.sh "$DB"
# Con el módulo puesto y su control apagado, lo que ya regía sigue igual si el lote tiene su respaldo.
for t in 662_calidad_titular_y_excepciones 676_calidad_regla_unica 677_calidad_nadie_libera_lo_propio 694_produccion_propia_sin_vinculo; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280831000100_calidad_operativa.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.calidad_op_antes" - || { echo "FALLÓ: la reversión del módulo de Calidad no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280831000100_calidad_operativa.sql | "${PSQL[@]}" -d "$DB"
"${PSQL[@]}" -d "$DB" -f tests/696_calidad_operativa.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280901000100_almacenes_v2 (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.almacenes_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280901000100_almacenes_v2.sql
"${PSQL[@]}" -d "$DB" -f tests/698_almacenes_v2.sql
bash tests/699_almacenes_simultaneos.sh "$DB"
# Con el módulo puesto, cargas, reservas, conteos y salidas siguen igual.
for t in 663_salidas_irregulares 694_produccion_propia_sin_vinculo; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
bash tests/693_conteo_sin_diferencia.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280901000100_almacenes_v2.sql
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.almacenes_antes" - || { echo "FALLÓ: la reversión de Almacenes no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280901000100_almacenes_v2.sql | "${PSQL[@]}" -d "$DB"
"${PSQL[@]}" -d "$DB" -f tests/698_almacenes_v2.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280902000100_almacenes_v22 (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.almacenes22_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280902000100_almacenes_v22.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/700_almacenes_v22.sql
bash tests/701_almacenes_v22_simultaneos.sh "$DB"
# Con V2.2 puesta, cargas, reservas, conteos, traslados simultáneos y salidas siguen igual.
for t in 663_salidas_irregulares 694_produccion_propia_sin_vinculo; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
bash tests/693_conteo_sin_diferencia.sh "$DB" > /dev/null
bash tests/699_almacenes_simultaneos.sh "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f revertir/20280902000100_almacenes_v22.sql > /dev/null
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.almacenes22_antes" - || { echo "FALLÓ: la reversión de Almacenes V2.2 no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280902000100_almacenes_v22.sql | "${PSQL[@]}" -d "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/700_almacenes_v22.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280903000100_analisis_an08 (con reversión)"
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' > "/tmp/$DB.analisis_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280903000100_analisis_an08.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/702_analisis_an08.sql
bash tests/703_analisis_simultaneo.sh "$DB"
# Con Análisis puesto, el dictamen, las excepciones, las cargas y las salidas siguen igual.
for t in 662_calidad_titular_y_excepciones 663_salidas_irregulares 676_calidad_regla_unica 677_calidad_nadie_libera_lo_propio 694_produccion_propia_sin_vinculo 696_calidad_operativa 700_almacenes_v22; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280903000100_analisis_an08.sql > /dev/null
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | diff "/tmp/$DB.analisis_antes" - || { echo "FALLÓ: la reversión de Análisis no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280903000100_analisis_an08.sql | "${PSQL[@]}" -d "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/702_analisis_an08.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
echo "→ 20280904000100_analisis_an081 (con reversión)"
# AN-08 acaba de quedar instalado con saltos CRLF y la reversión repone funciones enteras con LF: se compara el texto, sin el salto.
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | tr -d '\r' > "/tmp/$DB.analisis081_antes"
"${PSQL[@]}" -d "$DB" -f migrations/20280904000100_analisis_an081.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/704_analisis_an081.sql
# Con la revisión puesta y apagada, el dictamen, las cargas, las reservas y las salidas siguen igual.
for t in 662_calidad_titular_y_excepciones 663_salidas_irregulares 676_calidad_regla_unica 677_calidad_nadie_libera_lo_propio 694_produccion_propia_sin_vinculo 696_calidad_operativa 700_almacenes_v22 702_analisis_an08; do "${PSQL[@]}" -d "$DB" -f "tests/$t.sql" > /dev/null; done
"${PSQL[@]}" -d "$DB" -f revertir/20280904000100_analisis_an081.sql > /dev/null
pg_dump -s -O -x -N respaldos -d "$DB" | grep -v '^\\\(un\)\?restrict' | tr -d '\r' | diff "/tmp/$DB.analisis081_antes" - || { echo "FALLÓ: la reversión de AN-08.1 no dejó la base como estaba"; exit 1; }
sed 's/$/\r/' migrations/20280904000100_analisis_an081.sql | "${PSQL[@]}" -d "$DB" > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/704_analisis_an081.sql > /dev/null
"${PSQL[@]}" -d "$DB" -f tests/900_guardia_seguridad.sql
# Segunda pasada en una base armada desde cero, en el orden de los archivos y con los permisos que Supabase da
# por defecto a toda función nueva (EXECUTE explícito para anon y authenticated, como en producción).
DB_SUPABASE="${DB}_como_supabase"
echo "→ guardia de seguridad (base desde cero con los permisos por defecto de Supabase)"
"${PSQL[@]}" -d postgres -c "drop database if exists $DB_SUPABASE" -c "create database $DB_SUPABASE"
"${PSQL[@]}" -d "$DB_SUPABASE" -f tests/00_simular_supabase.sql
"${PSQL[@]}" -d "$DB_SUPABASE" -c "alter default privileges in schema public grant execute on functions to anon, authenticated, service_role"
for f in migrations/*.sql; do
  PGOPTIONS="-c client_min_messages=warning" "${PSQL[@]}" -d "$DB_SUPABASE" -f "$f" > /dev/null \
    || { echo "FALLÓ: $f no se aplica en una base desde cero (orden de archivos)"; exit 1; }
done
"${PSQL[@]}" -d "$DB_SUPABASE" -f tests/900_guardia_seguridad.sql
echo "→ la guardia detecta cada problema (cada caso debe fallar; no queda nada: se deshace)"
for caso in \
  "A|create table public.guardia_sin_rls (id int);" \
  "B|create function public.guardia_sin_ruta() returns int language sql security definer as 'select 1';" \
  "C|create function public.guardia_abierta() returns int language sql security definer set search_path = public as 'select 1'; grant execute on function public.guardia_abierta() to anon;" \
  "D|create function public.guardia_volatil() returns void language sql as 'select'; grant execute on function public.guardia_volatil() to anon;" \
  "E|create policy guardia_todo on public.misiones for select to anon using (true);" \
  "E|create policy guardia_todo_sesion on public.misiones for select to authenticated using (true);" \
  "E|create policy guardia_fotos on storage.objects for insert to authenticated with check (true);" \
  "A|create view public.guardia_vista as select 1 as x;" \
  "A|create materialized view public.guardia_materializada as select 1 as x;" \
  "A|create foreign data wrapper guardia_fdw; create server guardia_srv foreign data wrapper guardia_fdw; create foreign table public.guardia_foranea (x int) server guardia_srv;" \
  "C|revoke execute on function public.enlace_app_chofer() from public, anon;"; do
  regla=${caso%%|*}
  salida=$( { echo "begin;"; echo "${caso#*|}"; echo "\\i tests/900_guardia_seguridad.sql"; echo "rollback;"; } | "${PSQL[@]}" -d "$DB_SUPABASE" 2>&1 ) && { echo "FALLÓ: la guardia no detectó el caso $regla"; exit 1; }
  grep -q -- "- $regla ·" <<< "$salida" || { echo "FALLÓ: el caso $regla no dio el mensaje esperado:"; echo "$salida"; exit 1; }
done
echo "→ la guardia acepta lo que sí es seguro (cada caso debe pasar; se deshace)"
for caso in \
  "create view public.guardia_vista_ok with (security_invoker = true) as select 1 as x;" \
  "create materialized view public.guardia_materializada_ok as select 1 as x; revoke all on public.guardia_materializada_ok from public, anon, authenticated;" \
  "create policy guardia_con_condicion on public.misiones for select to authenticated using (auth.uid() is not null and false);"; do
  { echo "begin;"; echo "$caso"; echo "\\i tests/900_guardia_seguridad.sql"; echo "rollback;"; } | "${PSQL[@]}" -d "$DB_SUPABASE" > /dev/null 2>&1 \
    || { echo "FALLÓ: la guardia marcó un caso seguro: $caso"; exit 1; }
done
"${PSQL[@]}" -d postgres -c "drop database if exists $DB_SUPABASE"
# Listas del ERP en páginas y cobro local con dos sesiones: la segunda confirma filas de ejemplo, por eso va al final.
"${PSQL[@]}" -d "$DB" -f tests/648_listas_por_paginas.sql
"${PSQL[@]}" -d "$DB" -f tests/658_transbordo_dos_tramos.sql
bash tests/649_cobro_local_simultaneo.sh "$DB"
echo "✔ Todas las pruebas pasaron"
