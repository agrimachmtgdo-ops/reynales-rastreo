# Centro de control de producción 01.02 (Panel gerencial, Yacuiba)

Autorizado por Gerencia el 26/12/2026 para desarrollo, vista previa con datos ficticios y PR en borrador. Reemplaza el contenido de `/inicio?vista=produccion`; las otras siete vistas, el menú, los formularios operativos y F8 no cambian. **Sin migraciones, sin escrituras y sin permisos nuevos.** Se apoya en la etapa 01.01 (PR 579) y reutiliza sus piezas.

## Qué hay

| Acceso | Qué responde | Pantallas existentes que abre |
| --- | --- | --- |
| Resumen | Hasta tres alertas, las dos líneas, decisiones y qué respalda las cifras | Todas |
| Plan | Meta, avance, faltante y ritmo de hoy; días cerrados; próximas entregas; proyección del cierre | Metas, Cumplimiento |
| Harina | Tres cifras del balance, composición, por día, por turno y por lote | Balance, Lotes |
| Leche | «Balance incompleto» si falta una entrada; seis clases; subproductos por concepto | Balance, Lotes |
| Materiales | Mezcla común, HIS-EXT y espacio de silos | Mezcla, Balance, Silos |
| Eficiencia | Extrusoras, paradas y qué falta para medir | Reportes, Centro de control |
| Personal | Hechos por línea, jefe y grupo con su total; pesos propuestos | Turnos |
| Costos | Solo cierres aprobados; lo demás, pendiente | Costos por mes |
| Confiabilidad | Conciliación, lotes sin turno, antigüedad de cada fuente y registros que faltan | Cumplimiento, Lotes |

Período: turno, día de planta (03:00 a 03:00, hora de Bolivia), semana, quincena, mes, año o rango. La línea y el período pasan de un acceso a otro. Elegir una línea quita filas enteras: no vuelve a calcular con otro universo.

## Matriz de indicadores

Unidad kg salvo que se diga. La autorización es la del panel (piloto en el servidor) más la que se indica.

| Indicador | Origen | Método y estado | Fórmula | Exclusiones | Redondeo | Autorización extra |
| --- | --- | --- | --- | --- | --- | --- |
| Producción de harina | `resumen_produccion` | Estimado; provisional hasta aprobar | Horas de marcha × capacidad × factor | Envasado desde silo: es un traslado | Entero | — |
| Producción de leche | `resumen_produccion` | Declarado, peso nominal | Sacos × peso nominal | HIS-EXT, descarte | Entero | — |
| Meta y avance de hoy | `cumplimiento_plan`, turnos | Parcial | Registrado ÷ meta; faltante = máx(0, meta − registrado) | Meta nula o cero: no se divide | 0,1 % | — |
| Cumplimiento del período | `cumplimiento_plan` | Días cerrados con meta | Σ producido ÷ Σ metas | Hoy y días sin meta, que se muestran aparte | 0,1 % | — |
| Ritmo necesario | Lo anterior | Cálculo | Faltante ÷ horas que quedan | Sin horas: «Sin tiempo» | Entero por hora | — |
| Proyección de harina | Turno, equipos, silos | Escenario en pantalla | Hecho + ritmo × mín(horas, espacio ÷ entrada neta, insumos ÷ ritmo). El ritmo empieza en capacidad × factor de ajuste, el mismo con que el ERP estima cada turno; la capacidad nominal es el tope | Entrada neta ≤ 0: el espacio no limita | Entero | — |
| Diferencia total | `eventos_turno` | Calculado | Entradas − salidas ± producto en proceso | Ninguna | 0,1 kg | Oculto con conteo abierto |
| Producido sin entradas | `eventos_turno` | Declarado | Σ producido en días sin consumo | — | 0,1 kg | Oculto con conteo abierto |
| Diferencia de días completos | `eventos_turno` | Calculado | Diferencia total + producido sin entradas | Días sin consumo. No reemplaza al total | 0,1 kg | Oculto con conteo abierto |
| Tablero y Cumplimiento | Turnos, lotes, movimientos | Conciliación | Tablero + lotes sin turno + envasado directo + turnos con otra cantidad + sin explicar = Cumplimiento | Nada se ajusta | 0,1 kg | Oculto con conteo abierto |
| Mezcla | `eventos_turno`, silos | Mixto | Kilos ÷ total de la mezcla | Silo sin producto: «Sin identificar» | 0,1 % | Oculto con conteo abierto |
| Desviación de fórmula | `formulacion_versiones` | Solo fórmula aprobada y vigente | Parte real − parte de la fórmula, en puntos | Sin fórmula: «Sin base» | 0,1 punto | — |
| HIS-EXT | `eventos_turno` | Declarado / estimado | Generado − reincorporado en el período | Saldo inicial: no es el depósito | 0,1 kg | Oculto con conteo abierto |
| Paradas | `paradas_produccion` | Declarado | Unión de intervalos; Pareto por causa | Programadas, fuera de la pérdida | 0,1 h | — |
| Capacidad en paradas | Paradas y equipos | Teórico | Horas × capacidad; rango si no se anotó la máquina | No es pérdida comprobada | Entero | — |
| Disponibilidad, desempeño, OEE, energía, fallas | — | «Sin base suficiente» | No se calculan | — | — | — |
| Personal | Turnos y su motivo escrito | Hechos | Casos ÷ turnos cerrados | Sin motivo escrito no se atribuye | 0,1 % | Dentro del piloto |
| Costo industrial | `costos_cierre` aprobado | Aprobado | El del cierre | Sin cierre: «Pendiente», nunca cero | 2 decimales | `veCostoPlanta` |
| Próximas entregas | `exi_compromisos`, plan | Situación de ahora | Cada kilo cubre un solo pedido; una clase no cubre a otra | — | Entero | Existencias ocultas con conteo |
| Antigüedad de fuentes | Último registro de cada una | Reglas en `VIGENCIA_H` | Ahora − último dato | Un dato vencido conserva su fecha | Entero | — |

## Qué es real, qué es una demostración y qué está pendiente

| Función | Estado |
| --- | --- |
| Tablas, balances, conciliación, paradas, mezcla, próximas entregas | Lee los registros del ERP |
| Proyección del cierre y tiempo hasta llenar | Cuenta en la pantalla; no guarda ni ordena nada |
| Asignar, pedir corrección, escalar, verificar y reabrir | **Demostración**: queda en la memoria de la pestaña y se borra al recargar |
| Pesos de desempeño | **Propuesta**: no se calcula ninguna nota |
| Marcha física, OEE, disponibilidad, energía | **Pendiente**: los horómetros están en prueba y no están instalados |
| Desviación de fórmula, costo de la mezcla y su análisis | **Pendiente**: falta una fórmula aprobada, precios y análisis por ingrediente |
| Costo y margen por línea, lote, turno y tonelada | **Pendiente**: depende de cierres aprobados y del módulo F8 |
| Causa raíz, recuperación y responsable de una parada | **Pendiente**: hoy no hay dónde anotarlos |

## Ajustes después de la revisión de Gerencia (26/12/2026)

| Observación | Qué cambia |
| --- | --- |
| Lotes sin turno | Van aparte, como «Producción histórica sin respaldo de turno». Existencias iniciales, producción con turno, envasado directo y traslados de silo a sacos son cinco orígenes distintos y no se suman como producción comprobada |
| Envasado directo | Cuenta como producción solo si el turno está aprobado, tiene entradas suficientes y registradas, y no llenó un silo. Si falta algo, dice qué falta |
| Adiciones sin nombre | El nombre sale del lote que descontó cada movimiento, no del producto que el silo tiene hoy. No se reclasifica nada |
| Cierres | Vencido, dentro del plazo y hecho por aprobar son tres situaciones, con tres responsables |
| Paradas | Las del turno activo y las del día se muestran por separado |
| Turno abierto | Lo que el turno ya hizo y nadie anotó se estima, se descuenta del espacio y nunca se suma a los libros ni a lo ya anotado |
| Ritmo | Nominal, estimado y medido son tres cifras. El factor de ajuste es configurable: no es un rendimiento demostrado |

## Contrato de datos para el seguimiento (propuesta, sin instalar)

Un aviso ya tiene dueño, plazo e historial en la bandeja. Solo faltaría esto, en una tabla de eventos que nunca se edita ni se borra:

| Campo | Tipo | Regla |
| --- | --- | --- |
| `caso` | texto | Clave estable: regla, línea y fecha o lote. Un caso abierto por clave |
| `paso` | lista | asignar, pedir corrección, escalar, verificar, reabrir |
| `area`, `responsable` | área, usuario | El usuario puede faltar; el área no |
| `vence` | fecha y hora | Opcional: sin ella se muestra «Sin plazo fijado» |
| `nota` | texto | Obligatoria para corregir, escalar y reabrir |
| `evidencia` | enlace interno | Obligatoria para verificar |
| `hecho_por`, `hecho_en` | servidor | No los manda la pantalla |

Quien verifica no puede ser quien corrigió. Ningún paso firma, avisa fuera del ERP ni mueve existencias. Una parada necesitaría además `alcance` (una máquina o todas), `causa_raiz`, `responsable` y `kg_recuperados`.

## Vista de planta y privacidad

`/inicio?vista=produccion&monitor=1` pide al servidor solo el estado de las líneas y los pendientes. No lee saldos, costos, personal, conciliaciones ni pedidos, así que no llegan al navegador. La sesión sigue siendo la de quien la abrió: un monitor permanente necesita un usuario propio que Gerencia tendría que autorizar.

Con un conteo físico abierto se ocultan saldos, espacio, consumos, balances, mezcla, HIS-EXT, conciliaciones y lotes sin turno, también en el Excel y el PDF. Si no se puede saber si hay un conteo, se ocultan igual.

## Pruebas

`pruebas/centroProduccion.test.ts`, 35 casos con datos inventados (`pruebas/apoyo/centroFicticio.ts`): identidad de ambos balances y de la conciliación, residual, proyección (flujo neto cero, sin espacio, sin horas, sin meta, sobre la capacidad), jornada nocturna, paradas que coinciden, filtros, redondeos, equipo sin señal, costos ausentes, lectura caída, conteo a ciegas, vista de planta y solo lectura.

Falta la prueba de un minuto: que una persona de Gerencia diga en ese tiempo qué línea necesita atención, cuánto falta y qué debe decidir. No la reemplaza ninguna prueba técnica.

## Riesgos y dependencias

- La harina se estima con horas y la receta reparte el consumo desde lo producido. Un balance que cuadra no comprueba nada.
- Un lote sin turno se atribuye a la única línea que hace su producto. Si hubiera dos, queda sin línea.
- Los períodos de un año leen muchas filas: se piden por tramos. Falta medir el tiempo con datos reales.

## Revertir

No hay datos ni estructura que deshacer: alcanza con reponer la publicación anterior, o quitar `NEXT_PUBLIC_PANEL_GERENCIAL` para volver al Inicio de siempre.
