# Almacenes V2.2

Diseño aprobado por Gerencia el 31/12/2026. Reemplaza las pantallas de los cinco submódulos de Almacenes de Yacuiba. El libro sigue siendo `movimientos_lote`; `alm_ubicaciones` solo dice en qué sector está cada movimiento. No hay una segunda fuente de existencias.

| Submódulo | Dirección | Qué usa de la base |
|---|---|---|
| Existencias | `/almacen/existencias` | `alm_panorama` |
| Operaciones internas | `/almacen/movimientos` | `alm_pendientes`, `alm_operaciones_ver`, `alm_transferir`, `alm_recibir`, `alm_revisar_entrega`, `alm_reenvasar`, `alm_salida_*` |
| Preparación y carga | `/almacen` | `alm_carga_lista`, `alm_preparacion_*`, `alm_descargar`, `alm_salida_fisica`, `alm_cargas` |
| Inventario físico | `/almacen/inventario` | `alm_inventario`, `alm_jornada_*`, `alm_lectura`, `alm_ajuste_*`, `alm_traslado_verificado` |
| Kardex | `/lotes/movimientos` | `alm_kardex` |

Migración `20280902000100_almacenes_v22.sql`, con reversión y pruebas 700 (reglas y circuito completo) y 701 (dos personas a la vez).

## Reglas que viven en la base

- Los lotes se apartan al confirmarlos en el paso Lotes. Se liberan con motivo, responsable y retorno.
- El cierre descuenta una vez. Portería registra la salida física y no vuelve a descontar.
- Una excepción de peso no reemplaza identificación, inspección, lotes, estibaje ni ticket.
- Durante un conteo quien cuenta no recibe saldos: ni en pantalla, ni en enlaces, ni en descargas.
- Diferencia es físico menos libros al mismo corte, con los registros tardíos reconocidos. Un movimiento posterior al corte exige otro corte.
- Diferencias opuestas del mismo producto impiden ajustar un solo lado. Un traslado se concilia después del reconteo independiente de ambos lugares. Entre lotes distintos no se compensa.
- En ese traslado mandan los kilos. Los envases pueden no compensarse solo si hay parciales: pasar 5 kg de un saco abierto suma un envase en el destino y no resta ninguno en el origen. Caso de aceptación en la prueba 700: A 920 a 915 kg, B 50 a 55 kg, lote 970 kg.
- Un lote repartido en varios lugares no se regulariza si la jornada dejó alguno sin contar.
- El reconteo se exige al superar el porcentaje o los kilos de `alm_criterios_reconteo`, lo que ocurra primero. Rige el más específico vigente al corte: producto y método, producto (o su base), método, general. Lo autoriza Gerencia o el administrador en `/almacen/sectores`. La tabla empieza vacía: sin criterio, toda diferencia se recuenta. La medición volumétrica se recuenta siempre. El criterio no autoriza mermas.
- El silo con varios lotes muestra «Resolver en Silos» y lleva a su fila en `/produccion/silos?caso=<fila>`. El conteo se vincula de forma expresa: quien cuenta elige la jornada en «Este conteo es para» y `alm_caso_silo_contar` guarda en una sola operación el conteo y su vínculo con la fila y la jornada (`alm_casos_silo`). Sin esa indicación es el conteo semanal y no resuelve nada, aunque sea posterior, del mismo silo y esté aprobado. El vínculo guarda su copia: un conteo posterior no altera lo resuelto, y si reemplaza a uno pendiente el caso sigue abierto. Tampoco resuelve lo que cierra el corte quincenal o el vaciado del silo. Una jornada terminada no admite vínculos nuevos.
- Quien pide un ajuste no lo aprueba. Aprueba Gerencia o el administrador, con referencia.
- Una estimación visual nunca habilita un ajuste.

## Lo que se conserva

- El tablero de camiones anterior pasó a `/almacen/camiones` y la ficha `/almacen/[id]` sigue igual para los camiones ya empezados.
- El conteo de corte pasó a `/almacen/inventario/corte`: otros controles usan ese corte.
- El Kardex de todos los lotes pasó a `/lotes/movimientos/general`, con su Excel y su PDF.
- Recepción y báscula, y las ventas locales de otras plantas, no cambian.

## Límites conocidos

- Sin naves ni sectores registrados, todo sigue a nivel de lote y las operaciones entre sectores no se habilitan. Los registra Gerencia; no se crean de ejemplo.
- Una jornada de V2.2 no alimenta el Panel Gerencial.
- Almacenes no ajusta un silo con varios lotes ni reparte kilos entre ellos: eso queda en Producción › Silos.
- El margen de peso es el vigente de báscula más el peso de los sacos vacíos. La «tolerancia de prueba» del prototipo no existe en el ERP.
- El ERP no lleva existencias de empaque ni de insumos auxiliares: esas categorías aparecen vacías. Es una ampliación aparte: el libro trabaja en kilos y por lote, y los insumos en unidades.
- `v22.css` es una hoja propia porque el prototipo aprobado es vinculante. Sus colores usan `var(--v22-…, respaldo)`.
