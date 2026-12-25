# CAIPJ-03 · Precio de referencia, existencias y formularios de ventas

Solo desarrollo y pruebas, con datos y plantillas ficticios. No aprueba, no presenta y no cambia facturas, Finanzas ni inventario.

## Estados del precio de referencia

| Estado | Qué hace falta | Para qué sirve |
|---|---|---|
| Referencia histórica | De qué informe sale | Comparar en un borrador |
| Instrucción verbal pendiente de respaldo | Quién la comunicó y cuándo | Comparar en un borrador |
| Respaldo documental recibido | El documento | Comparar en un borrador |
| Validado por Contabilidad | Una persona de Contabilidad | Comparar en un borrador |
| Aprobado por Gerencia | Gerencia, otra persona que la que validó | Aprobar, si no hay discrepancia |
| Vencido o sustituido | Motivo, y último día en que rigió | Explicar sus fechas |

- Un paso por vez. No se reescriben el valor, el origen ni el documento, y no se borra nada.
- **Qué precio se declara.** Si el precio de la factura y el de referencia no coinciden, la aprobación queda bloqueada aunque el de referencia esté aprobado, hasta que Gerencia apruebe con un documento cuál lleva el formulario (`caipj_criterios`). El precio de la factura se conserva siempre.
- La clasificación devuelve `estado_referencia`, `precio_que_va` y `bloqueos`.

## Existencias

`caipj_existencias` lleva una fila por producto, planta y gestión que se abre: declarada, física verificada, diferencia pendiente y saldo conciliado.

- Un saldo declarado es un antecedente. **No abre ninguna gestión**: `caipj__inicial` devuelve vacío, ni cero ni el declarado, mientras no esté conciliado.
- El conteo dice quién contó, cuándo y con qué planilla. Se puede repetir hasta conciliar; el anterior queda en el historial.
- Concilia Gerencia, desde el 31 de diciembre: lo contado más los movimientos hasta esa fecha, cada uno con su respaldo, o la confirmación de que no hubo. Una diferencia contra lo declarado se explica.
- Incluye la soya en grano, que no va en el informe de ventas pero sí en el balance de CAIPJ-05. No es el kardex y no lo mueve.

## Generador

`plantilla.ts` abre el `.xlsx` y escribe solo en las celdas pedidas. `formulario.ts` encuentra las tablas por sus títulos y las llena. Todo ocurre en el navegador: la plantilla no se sube.

- **Lo que no cambia:** hojas, nombres, formato, celdas combinadas, filas ocultas, imágenes, validaciones, impresión, encabezados y fórmulas. Las partes del archivo que no se tocan se copian byte por byte. Una celda con fórmula no se escribe nunca.
- **Lo que cambia:** las celdas de ingreso, el valor que muestran las fórmulas de esa hoja, y una marca para que Excel recalcule al abrir.
- **Sin ventas:** «SIN MOVIMIENTO» en la hoja plana, y la tabla en blanco en el formulario impreso.
- **Dos borradores para comparar:** con el precio de referencia o con el de la factura. El segundo, si está en bolivianos, pide el tipo de cambio y de dónde sale. El programa no trae ninguno.
- **Se detiene y dice por qué** si la plantilla ya trae datos, si faltan filas, si falta la cantidad o el precio, o si no encuentra la tabla. No agrega filas ni completa datos.
- **Avisa** si el precio no está aprobado, si la tabla está en filas ocultas, si el TOTAL no trae fórmula o no suma todas las filas, y si la plantilla no tiene tabla para un producto con ventas.

## Dónde está

Panel: `/expedientes/caipj`, `/expedientes/caipj/catalogo` y `/expedientes/caipj/existencias`. Prueba local: sección «Clasificación para el CAIPJ». Base: `20280715000100_caipj_formularios.sql`, prueba `609`. La reversión se detiene si hay precios, decisiones o existencias cargadas, y deja CAIPJ-01 y CAIPJ-02 como estaban.

**Impacto en otros módulos:** ninguno. Lee facturas y plantas; escribe solo en tablas `caipj_*`.

**Límites.** Falta probarlo con las plantillas oficiales vacías. Las hojas de acopio, precio cerrado y reporte general se dejan como vienen: corresponden a CAIPJ-04 y CAIPJ-05. La versión definitiva, su aprobación y su historial son de CAIPJ-06.
