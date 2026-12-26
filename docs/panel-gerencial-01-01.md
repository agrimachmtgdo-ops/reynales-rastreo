# Resumen ejecutivo 01.01 (Panel gerencial, Yacuiba)

Diseño aprobado por Gerencia el 26/12/2026. Cambia solo el Resumen de `/inicio`. Las otras siete vistas, Informes, el Asistente, la bandeja, el piloto y las descargas siguen igual. **Sin migraciones, sin escrituras y sin permisos nuevos.**

## Qué cambia

| Zona | Antes | Ahora |
| --- | --- | --- |
| Encabezado | Título y período | Planta, corte en hora de Bolivia, último dato de cada fuente y aviso si la lectura pasa de 15 minutos |
| Líneas | Un solo total | Harina integral y soya para leche por separado: estado físico, turno, jefe, inicio, último registro, producción de hoy, plan, ritmo y paradas |
| Decisiones | Cinco, por prioridad | Cinco, por lo que se arriesga: seguridad, Calidad, parada, entrega, dinero con respaldo y seguimiento. Los avisos de una misma causa van juntos y el enlace abre todos |
| Silos | Dentro de Inventario | Espacio teórico, ocupación de cada silo y simulador de tiempo, que solo calcula en la pantalla |
| Indicadores | Ocho | Ocho nuevos: harina, leche, ventas locales, despachos, producto terminado, libre para ventas nuevas, caja y cartera. Cada uno dice si es del período o de ahora, y cómo se obtuvo |
| Lo demás | A la vista | Plegado en «Más detalle del período» y «Estado de la información». No se quitó ningún indicador |
| Pantallas de planta | No había | Pantalla completa y «Vista para monitor», sin montos, saldos ni nombres |

## Diagnóstico de cada indicador

| Indicador | Fuente | Unidad | Corte | Regla | Exclusión | Abre | Limitación |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Estado físico | `iot_centro_control` | Estado | Última señal | Solo un equipo en servicio (`operativo_validado`) | Equipos en prueba y señales vencidas | Turnos | Hoy ninguna línea tiene horómetro en servicio: dice «Marcha sin confirmar» |
| Producción de hoy, harina | `resumen_produccion` | kg | Día de planta, 03:00 a 03:00 | Horas de marcha × capacidad × factor | Envasado: no suma | Producción | Estimado, no pesado |
| Producción de hoy, leche | `resumen_produccion` | kg | Día de planta | Sacos × peso nominal | HIS-EXT y descarte | Producción | Declarado. Un turno sin envasar no es cero |
| Plan y avance | `cumplimiento_plan` | kg y % | Día de planta | Producido ÷ plan | Sin plan aprobado no hay avance | Producción | El plan es por día, no por hora |
| Capacidad de harina | `existencias_silos_harina` | kg | Lectura | Σ (capacidad − saldo) de silos compatibles | Silo con otro producto, retenido por Calidad, sin saldo o sin capacidad. El exceso va aparte | Silos | Es de libros. Si nadie midió, lo dice |
| Tiempo hasta llenar | Cuenta en pantalla | h y min | Supuesto | Espacio ÷ (producción − envasado) | Sin llenado neto no hay tiempo | Simulador | Hipótesis: no autoriza a llenar. Parte de capacidad cargada × factor de ajuste, el ritmo con que el ERP estima cada turno. No es una medición |
| Ventas locales | `erp_facturacion` | Bs y USD | Período | Notas de venta vigentes, con y sin factura − notas de crédito | Anuladas, facturas sin nota y exportaciones | Comercial | Provisional si quedan salidas sin documento |
| Despachos | Despachos de planta | kg | Período | Peso de balanza; sin ticket, lo declarado | Cargas que no salieron | Reporte de despachos | Salir no es entregar ni cobrar |
| Producto terminado | `exi_existencias` | kg | Lectura | Sacos + granel | Materia prima y HIS-EXT | Inventario | En libros hasta el conteo |
| Libre para ventas nuevas | `exi_existencias`, `exi_compromisos` | kg | Lectura | Liberado en sacos − reservado − asignado, por producto | Granel, retenido y sin liberar | Inventario | Provisional con pedidos sin presentación |
| Caja y bancos | `erp_posicion` | Bs y USD | Lectura | Saldo de cuentas activas | Cobros por confirmar | Finanzas | Sin saldo inicial aprobado no es el dinero que hay |
| Cartera del ERP | Carteras del ERP | Bs y USD | Lectura | Saldo de documentos abiertos | Cartera histórica y lo no facturado, que van aparte | Finanzas | Con camiones sin factura no es definitiva |
| Decisiones de hoy | Pendientes vivos y silos | Casos | Lectura | Orden de Gerencia | Nada: las demás están en Pendientes | El caso | Sin plazo registrado dice «Sin plazo fijado» |
| Confianza por área | Cada módulo | % | Período | Cumplen ÷ total, con lo que falta | Personas | Cada control | Índice por área y general: sin calcular, son una propuesta |

Diferencias que el Resumen no mezcla: **aviso urgente** (lo abre el sistema), **tarea de usted** (la tomó quien mira), **dirigido a Gerencia** (lo decide el cargo) y **tarea del área**. En los turnos: abierto, cerrado por aprobar, devuelto, aprobado y día sin cierre.

## Vista para monitor

`/inicio?monitor=1` pide al servidor solo producción, turnos y pendientes. Ventas, inventarios y finanzas no se leen, así que no llegan al navegador. De cada pendiente se envía la clase, el área y cuántos son. La sesión sigue siendo la de quien la abrió: un monitor permanente necesita un usuario propio con permisos mínimos, que Gerencia tendría que autorizar.

## Lo que falta y el cambio mínimo

| Falta | Cambio mínimo propuesto |
| --- | --- |
| Marcha comprobada | Poner en servicio un horómetro por línea |
| Hora de entrega en 72 horas | Una hora opcional en cada entrega programada: hoy solo hay fecha |
| Autonomía de todos los ingredientes | Cargar el consumo por tonelada de los que dicen «Sin base» |
| Rentabilidad | Aprobar costos en `costos_cierre`. Sin ellos no se calcula |
| Índice de confianza | Que Gerencia apruebe reglas y pesos |
| Monteagudo y consolidado | Autorizar la lectura de esa planta. Hoy se ven desactivados y no consultan nada |

## Qué es real, qué es una demostración y qué está pendiente

| Función | Estado |
| --- | --- |
| Líneas, decisiones, silos, ocho indicadores, próximas entregas | Lee los registros del ERP |
| Simulador de tiempo hasta llenar | Cuenta en la pantalla; no guarda ni ordena nada |
| Casos con seguimiento, WhatsApp e inteligencia artificial | **Demostración aparte**, en `panel-gerencial-propuesta-casos.md`: nada está activo |
| Índice de confianza por área y general | **Pendiente**: faltan reglas y pesos aprobados |
| Marcha comprobada, hora de entrega, rentabilidad, Monteagudo | **Pendiente**: ver la tabla anterior |

## Ventas, caja y cartera

Las tres miran cosas distintas y se comprueban con una sola cuenta: notas de venta vigentes menos notas de crédito = cobros registrados de esas ventas + saldo de cartera. Los cobros pueden estar por confirmar y la caja puede tener movimientos ajenos a las ventas: por eso «Caja y bancos» no se compara directo con «Ventas». La cartera del módulo histórico de cobranzas va aparte y no entra en la cuenta.

## Activar y revertir

Usa las mismas tres llaves del panel. Al publicarse, lo vería solo quien está en el piloto. Para volver atrás alcanza con reponer la publicación anterior: no hay datos ni estructura que deshacer.
