# Resumen de Inventarios y Calidad 01.03-A (Panel gerencial, Yacuiba)

Autorizado por Gerencia el 26/12/2026 para diagnóstico, desarrollo en rama aislada, vista previa con datos ficticios y PR en borrador. Corrige el acceso **Resumen** de `/inicio?vista=inventario`. Los otros nueve accesos, el menú y las pantallas operativas siguen igual. No lleva migraciones, no escribe en la base y no agrega dependencias. Nada de esto autoriza a publicar.

Las cifras reales del diagnóstico no están aquí: el repositorio es público.

## Qué cambia

| Antes | Ahora |
| --- | --- |
| Un control contaba como vigente aunque fuera un vacío declarado o hubiera movimientos después | Vale un conteo de hasta 7 días y sin movimientos después (R03) |
| Tres universos distintos para «ubicaciones contadas» | Tarjeta, alerta, composición y mapa parten de las ubicaciones con saldo (R04) |
| El turno abierto se estimaba desde su hora programada | Solo con marcha declarada, por máquina y con sus paradas. Sin eso: «Sin base» (R12, R13) |
| Un turno y su cierre del día sumaban dos aprobaciones | Se cuenta el documento que se aprueba (R19) |
| Si no se leían los cierres, decía «Ninguno vencido» | «Sin dato», y el asunto queda abierto |
| «Sin liberar» miraba solo el terminado | Suma todas las categorías y las desglosa (R16) |
| Una entrada anulada seguía como producto agregado | Se ve con su anulación y vigente cero (R17) |
| Libre para vender, un solo número | Rango «Por validar» si un pedido no dice clase o presentación (R08) |
| Lo cargado en un camión seguía en el saldo por producto | Se muestra aparte: ya se descontó del lote (R01) |

## La pantalla

Cuatro tarjetas (inventario contable, cobertura física, terminado, pendiente de Calidad), una franja de riesgo inmediato y seis detalles dentro del Resumen: Resumen, Composición, Silos, Disponibilidad, Calidad, Corte y confianza. `?detalle=silos` abre uno directamente. Cada tarjeta abre su cálculo, fuente, hora, método, confianza y excepciones.

- **kg o t:** cambia toda la pantalla. Kilos con un decimal, toneladas con tres.
- **Congelar esta consulta:** conserva en la pantalla lo que se leyó. No es el corte oficial ni abre un conteo. Sigue preguntando al servidor cada 5 minutos: si se abre un conteo a ciegas, la pantalla se retira con lo que tenía.
- **Simulador de silos:** horas por máquina, factor y envasado. Vive en la pestaña; «Restablecer» vuelve al inicio.
- **Compatibilidad:** «Sin confirmar», «Les sirve», «No les sirve». No cambia pedidos ni reservas.
- **Imprimir:** solo el detalle abierto, con planta, corte y alcance.
- **Fechas pasadas:** no se ofrecen. El ERP no guarda en qué ubicación ni en qué estado de Calidad estaba cada lote ese día.

## Matriz de reglas

Código en `src/lib/panel/reglasInv.ts` (fórmulas), `resumenInv.ts` (instantánea) e `inventarios.ts` (asuntos, tarjetas, tablas del Excel y el PDF). Pruebas en `pruebas/inventarios0103a.test.ts`.

| Regla | Cómo se cumple | Prueba | Límite |
| --- | --- | --- | --- |
| R01 Contable | Suma de saldos de lotes; el control de saldos negativos se informa | A1, A13 | — |
| R02 Alcance | Lo que no entra se lista aparte, con «Sin registro de saldo» | A1 | Envases, repuestos y producto en proceso no tienen saldo en el ERP |
| R03 Evidencia | `evidencia()` con 9 estados | A2 | Responsable y método solo si el conteo los guardó |
| R04 Cobertura | `cobertura()`, por kilos y por ubicación | A2 | Una nave vale cuando se contó cada uno de sus lotes |
| R05 Diferencia | `diferenciaDe()`, solo sobre lo contado | A3 | — |
| R06 Terminado | Granel, envasado y unidades por presentación | A1 | Peso de saco según el lote |
| R07 Elegibilidad | Por porción de lote; granel aparte; reserva en riesgo | A9 | — |
| R08 Libre | `rangoLibre()` | A6 | El reparto es el de `exi_compromisos` |
| R09 Demanda | `brechas()` con lo liberado y condicionado | A7 | No comprueba si el granel se envasa a tiempo |
| R10 Horizontes | 7, 15 y 30 días acumulados | A7 | — |
| R11 Capacidad | Por silo, sin compensar; «provisional» sin medir | A4 | La capacidad útil nadie la comprobó |
| R12 Marcha | `minutosMarcha()` | A11 | Depende de que el turno anote el arranque |
| R13 Pendiente | `pendienteDe()`, resta lo ya anotado y avisa si sobra | A4, A5 | El factor es el configurado |
| R14 Proyección | `proyectado()`, de todos los silos juntos | A4, A5 | Sin ruta acreditada no se reparte por silo |
| R15 Autonomía | `autonomia()` | A4 | Teórica: no autoriza a descargar |
| R16 Calidad | `porciones()`, un estado por kilo | A9 | La precedencia es una propuesta para Calidad |
| R17 Vigencia | Tres preguntas separadas: algún análisis, posterior a la última entrada, dictamen aplicable | A10 | El ERP no guarda el alcance del dictamen: «Sin base» |
| R18 Trazabilidad | El vínculo a un turno acredita solo ese vínculo | A10 | La cadena completa se revisa lote por lote |
| R19 Pendientes | `pendientesDe()` | A8 | Sin plazo de aprobación autorizado |
| R20 Conteo ciego | El servidor no arma la instantánea; `enCorte()` separa lo tardío | A12 y prueba a ciegas | Cubre este panel. El resto se trata aparte |
| R21 Preparación | Quince comprobaciones con cuatro estados | Ensayo | Lo que el ERP no ve queda «Pendiente de confirmar» |

A13 comprueba además duplicados y fuentes que fallan, y A14 la precisión antes de redondear.

## Fuentes

`lotes_producidos`, `silos`, `movimientos_lote` (8 días), `confiabilidad_planta`, `conteo_corte_ver`, `existencias_silos_harina`, `exi_existencias`, `exi_compromisos`, `exi_retenciones_lista`, `exi_politica_ver`, `analisis_lote`, `cambios_estado_lote`, `turnos_planta`, `horas_efectivas_turno`, `cierres_dia_planta`. Todas en lectura. Las lecturas no son una sola transacción: si entre la primera y la última pasa más de un minuto, la pantalla lo avisa.

## Riesgos

- Si el turno no anota el arranque, no hay estimación de silos: es lo correcto, pero la pantalla ayuda menos hasta que se anote.
- La cobertura física baja mucho frente a la versión anterior. No es un cambio en planta: antes se contaban controles que ya no valían.
- El Resumen ejecutivo y Producción siguen estimando el turno abierto desde la hora programada. Se dejaron como están por estar fuera de este encargo.
- La fecha prevista del corte está en el código (`CORTE_PREVISTO`) y deja de mostrarse un día después.

## Cómo volver atrás

Revertir el PR. No hay datos, migraciones ni permisos que deshacer.
