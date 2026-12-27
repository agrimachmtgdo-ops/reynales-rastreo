# Resumen de Inventarios y Calidad 01.03-A, revisión 2 (Panel gerencial, Yacuiba)

Gerencia aprobó el 26/12/2026 las diez decisiones D de esta etapa y pidió implementarlas en este mismo borrador. Cambia solo el acceso **Resumen** de `/inicio?vista=inventario`. Los otros nueve accesos, el menú y las pantallas operativas siguen igual. No lleva migraciones, no escribe en la base y no agrega dependencias. Nada de esto autoriza a fusionar ni a publicar.

Las cifras reales y la comparación con la versión publicada no están aquí: el repositorio es público. Todo dato de las pruebas y de las capturas es inventado.

## Qué ve Gerencia

La primera pantalla responde a la vez qué hay por categoría y cuánto hay de harina integral de soya extrusada y de soya en grano para leche. Los sacos no juntan esos dos productos: lo envasado se lee aparte, como dato transversal.

Orden: cuatro tarjetas, composición y terminados, riesgo inmediato, qué resolver primero junto a insumos y valor, qué se puede ofrecer y el corte. Las seis vistas siguen: Resumen, Composición, Silos, Disponibilidad, Calidad, Corte y confianza (`?detalle=` abre una directamente). Cada cifra abre su cálculo, fuente, hora y excepciones.

## Diez decisiones

| Decisión | Dónde está | Prueba |
| --- | --- | --- |
| D1 Composición | Categoría, producto, clase, presentación, ubicación, lote y movimientos. Un filtro rotula el subtotal y deja a la vista el total | R22, cierre del universo, caso de 990.000 kg |
| D2 Terminados | Harina y soya para leche con cifra propia, granel, sacos por peso y las clases registradas | B01, B02, B03 |
| D3 Entradas | Uso autorizado por línea, proveedor, recepción, lotes y consumo. Los componentes de una mezcla son procedencia | B04, B07, R23 |
| D4 Unidades | kg o t en toda la pantalla; bultos con su peso nominal o neto. Kilos con tres decimales, toneladas con seis | B02, B12 |
| D5 Disponibilidad | Por producto y por clase: liberado, reservado, asignado, por validar, faltante | A6, A7, B09 |
| D6 Calidad | Producto por estado, causas, última decisión y lo liberado sin ningún análisis | A9, B11, R23 |
| D7 Físico | Libros, físico, diferencia, responsable, método, movimientos posteriores y confianza | A2, A3, B05 |
| D8 Valor | Importe por moneda, kilos valorados y pendientes | B08 |
| D9 Autonomía | Historia y plan por separado, agotamiento y simulador de reposición | B07 |
| D10 Interfaz | Paleta del ERP, textos junto al color, 44 px, foco, pantalla completa e impresión | B10 y revisión en navegador |

## Cuatro ajustes de Gerencia sobre la revisión 2

1. **Comprometido.** Utilizable = libros − restringido − comprometido. Comprometido es la reserva activa de cada lote, solo hasta lo que ese lote tiene libre, más lo vendido sin reservar, solo hasta lo que queda (`comprometidoPara()`). Una reserva sobre producto restringido se avisa y no se resta otra vez. Consumirlo en su línea no es otro uso. Si no se leen las reservas o los pedidos, no se descuenta a medias y la pantalla lo dice.
2. **Fechas y compra.** `proyectarInsumo()` recorre día por día y separa cuándo se llega al stock de seguridad, cuándo se agota y el primer día con faltante. La cantidad a comprar evita que cualquier día, también los intermedios, baje del stock de seguridad. `compraDe()` toma lo primero que se incumple y le resta la entrega y el control al recibir.
3. **Medición parcial.** Un solo criterio, `medidoDe()`, para Resumen, Composición y Abastecimiento: respalda sus propios kilos y ninguno más. El peso de un silo con dos productos no se reparte; esos kilos cuentan en la cobertura de la planta y se rotulan aparte.
4. **Costo.** Tres grupos que no se suman: costo de la compra del propio lote, último cierre aprobado del producto como referencia, con su mes, y pendiente de valorar.

## Veintiséis reglas

Fórmulas en `src/lib/panel/reglasInv.ts`; instantánea en `resumenInv.ts`; lecturas en `inventariosServidor.ts` y `almacen.ts`; asuntos, tarjetas y tablas en `inventarios.ts`. Pruebas en `pruebas/inventarios0103a.test.ts` (A), `inventarios0103aV2.test.ts` (B) e `inventariosServidor.test.ts` (servidor).

| Regla | Fuente y campo | Filtro | Fórmula | Prueba |
| --- | --- | --- | --- | --- |
| R01 Contable | `lotes_producidos.saldo_kg`; `movimientos_lote.kg` | planta, saldo distinto de 0 | suma de saldos; `cuadre()` compara cada saldo con sus movimientos | A1, A13, B12 |
| R02 Alcance | mismo universo | una fila por lote y ubicación | lo que no entra se lista aparte | A1, B03 |
| R03 Evidencia | `confiabilidad_planta`, `conteos_silo`, `conteo_corte_ver` | hasta 7 días, sin movimientos después | `evidencia()`, `medidoDe()` | A2, B05, ajuste 3 |
| R04 Cobertura | R03 sobre ubicaciones con saldo | saldo positivo | kilos en libros respaldados ÷ kilos en libros | A2, B05, ajuste 3 |
| R05 Diferencia | control y libros de ese momento | solo lo contado | físico − libros; % sobre el valor absoluto | A3 |
| R06 Terminado | `lotes_producidos.presentacion`, `unidades` | tipo de material terminado | granel + envasado | A1, B01, B02 |
| R07 Elegibilidad | estado, `exi_retenciones_lista` | en sacos y liberado | por porción de lote | A9 |
| R08 Libre | `exi_compromisos`, `exi_existencias` | compatible por clase y presentación | `rangoLibre()` | A6, B09 |
| R09 Demanda | `exi_compromisos` | pedidos vigentes | `brechas()` | A7 |
| R10 Horizontes | fecha de entrega | 7, 15 y 30 días acumulados | nunca se suman entre sí | A7 |
| R11 Capacidad | `silos.capacidad_kg` | por silo | `espacio()` | A4, B06 |
| R12 Marcha | eventos y paradas del turno | por equipo, sin solapar | `minutosMarcha()` | A11 |
| R13 Pendiente | R12, capacidad nominal, factor de la línea | descuenta lo anotado | `pendienteDe()` | A4, A5 |
| R14 Proyección | R11 y R13 | todos los silos juntos | `proyectado()` | A4, A5 |
| R15 Autonomía | R14 | ritmo neto positivo | `autonomia()` | A4 |
| R16 Calidad | estado, vencimiento, retenciones | una vez por kilo | `porciones()` | A9, B11 |
| R17 Vigencia | `analisis_lote`, `movimientos_lote`, `coa_lotes` | tres preguntas separadas | algún análisis, posterior a la última entrada, dictamen aplicable | A10 |
| R18 Trazabilidad | `turno_id`, `recepciones_planta` | ese vínculo y nada más | — | A10 |
| R19 Pendientes | `turnos_planta`, `cierres_dia_planta` | por documento que se aprueba | `pendientesDe()` | A8 |
| R20 Conteo ciego | `conteo_corte_ver` y permisos | lo decide el servidor | no se arma la instantánea; `enCorte()` separa lo tardío | A12, B10, servidor |
| R21 Preparación | quince comprobaciones | cuatro estados | sin promediar | ensayo |
| R22 Identidad | `productos.tipo_material`, clase del lote | una categoría por posición | las partes suman el total; lo contradictorio queda «Por clasificar» | R22, B01 a B04 |
| R23 Estados | R03 y R16 | fecha, responsable y método válidos | varias causas: «Múltiples restricciones» | B05, B11, R23 |
| R24 Consumo | `movimientos_lote` (consumo y su anulación), `formulacion_versiones`, `plan_produccion_dias`, `exi_reservas_lista`, `exi_compromisos` | 30 días completos, neto de anulaciones y de lo comprometido | `ritmoInsumo()`, `comprometidoPara()`, `proyectarInsumo()`, `compraDe()` | B07, ajustes 1 y 2 |
| R25 Valor | `costos_cierre` y `erp_lotes_soya`, solo aprobados | costo vigente y con moneda | `valuar()`, un importe por moneda y por tipo de costo | B08, ajuste 4 |
| R26 Capacidad y corte | R11 | silos comparables | margen neto = espacio − exceso; el físico exige nivel y capacidad comprobados | B06, B10 |

## Estados de lo que falta

| Falta | Qué dice la pantalla |
| --- | --- |
| Costo aprobado | «Pendiente de valorar». El precio de venta no se usa |
| Fórmula aprobada | «Sin plan: no hay fórmula aprobada para su línea». Se ve la cobertura por historia |
| Stock de seguridad | «Sin fijar». La compra se guía por el primer faltante |
| Plazo de entrega y confirmación de arribos | El ERP no los guarda. La fecha para pedir solo sale en la simulación, con el plazo escrito por Gerencia; los arribos programados se muestran y no se cuentan solos |
| Arranque declarado del turno | «Sin base». Ni la hora programada ni la apertura cuentan como marcha. Los horómetros en prueba no se leen |
| Capacidad útil comprobada | Espacio «provisional» y espacio físico «Sin base» |
| Alcance del dictamen y cantidad que cubre | «Sin dato»: el ERP no los guarda |
| Prioridad de estados de Calidad | «Múltiples restricciones», con todas las causas |
| Destino de subproductos | Se muestra la identidad registrada, sin suponer un destino |

## Acceso

La página comprueba el permiso y el conteo a ciegas antes de leer saldos. Con un conteo a ciegas abierto, o si no se sabe si lo hay, no arma la instantánea. `GET /inicio/vigente` responde 204, 403 o 503, sin cuerpo y sin caché. La pantalla abierta pregunta cada minuto, al volver a la pestaña y antes de imprimir. Con 403 borra lo que tenía, incluida la consulta congelada; a los 5 minutos sin respuesta también lo retira. Sin confirmación no imprime.

Congelar conserva lo leído en esa pestaña del navegador. No es el corte oficial, no abre un conteo y no cierra el inventario.

Límite: esto protege este Resumen. No declara protegida toda la planta. Un papel ya impreso o una foto no se pueden retirar.

## Revisión en navegador

Con datos inventados, a 1366, 1024, 768 y 390 px: sin desplazamiento horizontal, sin controles menores de 44 × 44, diálogo con teclado, Escape y retorno de foco, kg y t, filtros con subtotal, consulta congelada, fuentes que fallan, permiso retirado, impresión y vista ampliada. El navegador automatizado no concedió la pantalla completa del sistema: se comprobó el modo ampliado que la reemplaza.

## Riesgos y límites

- La cobertura física baja frente a la versión publicada. No es un cambio en planta: antes contaban vacíos declarados y controles con movimientos posteriores.
- Las lecturas no son una sola transacción. Si entre la primera y la última pasa más de un minuto, la pantalla lo avisa.
- El consumo de materia prima de una línea puede salir de su receta y no de un pesaje. La pantalla dice qué parte es cada cosa.
- El acceso Materiales promedia los últimos 7 días con hoy incluido; el Resumen usa 30 días completos. Son dos preguntas y no tienen que coincidir.
- El Resumen ejecutivo y Producción siguen estimando el turno abierto desde la hora programada. Quedan fuera de este encargo.
- El corte usa la hora de registro del ERP. Separar la hora física requiere una migración que no está autorizada; lo tardío se señala como excepción.
- La fecha prevista del corte está en el código (`CORTE_PREVISTO`) y deja de mostrarse un día después.

## Cómo volver atrás

Revertir el PR. No hay datos, migraciones ni permisos que deshacer.

## Terminados, producto por producto

La pestaña Terminados usa la misma instantánea del Resumen (`resumenInv`) y no vuelve a sumar lotes ni a repartir pedidos. `lib/panel/terminadosInv.ts` solo ordena lo ya calculado.

- **Filas:** una por producto base. Harina integral y soya en grano para leche van siempre separadas. Los demás terminados activos entran solos desde el catálogo, tengan o no saldo. Un pedido que no dice su producto queda en su propia fila.
- **Libre para ventas nuevas:** lo envasado y liberado que ninguna reserva ni pedido tiene apartado. «Por validar» muestra el rango y su causa cuando un pedido no dice clase, presentación o producto, cuando falta leer existencias o pedidos, y cuando los lotes y las existencias comerciales no coinciden.
- **Falta contra pedidos:** lo que espera dictamen, lo que espera que Comercial defina el pedido y lo que hay que producir. Las tres partes suman el faltante. Lo que falta envasar va aparte, porque ese producto ya existe.
- **Detalle:** harina abre sus presentaciones; soya, sus clases y dentro de cada una sus presentaciones. C-1:C-2 y C-2:C-1 son clases distintas. Pedidos, lotes, ubicación, Calidad, reservas y movimientos se ven al elegir el producto, donde quedan los filtros de estado.
- **Protección:** mismos permisos y mismo conteo a ciegas que el Resumen, con la misma comprobación periódica de acceso. No se leen costos.

Límites: cada clase muestra su propio mínimo, pero un pedido sin especificar puede tomar de cualquiera, así que esos mínimos no se suman. El libre sale de los libros: no reemplaza una medición física.
