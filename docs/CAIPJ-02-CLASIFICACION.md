# CAIPJ-02 · Clasificación de ventas nacionales y exportaciones

Solo desarrollo y pruebas, con datos ficticios. Solo lee: no crea tablas, no arma formularios y no cambia facturas, Finanzas ni inventario.

| Lista | Qué lleva |
|---|---|
| Ventas nacionales | Los tres productos, mercado nacional. Todos los datos del punto 11.1, con el precio fiscal y el de referencia en columnas separadas |
| Exportaciones | Los tres productos exportados. Registro auxiliar para uso, balance y existencias. Nunca entra en el formulario nacional |
| Por validar | Nombre dudoso, mercado sin definir o factura sin resolver. Lo decide una persona |
| Fuera del informe | Grano, maní, otros productos, servicios y facturas anuladas, cada uno con su motivo |

- **Cada renglón va a una sola lista** y ninguno desaparece. Una factura vigente sin productos leídos también se muestra.
- **Quincenas** del 1 al 15 y del 16 a fin de mes, por fecha de emisión. Los tres productos salen siempre: en cero, «sin movimiento».
- **Los dos precios conviven.** El de la factura no se toca. El de referencia solo se aplica a ventas nacionales, si hay uno autorizado para ese producto, esa fecha y esa operación. Los totales no se mezclan.
- **Qué falta** se dice por renglón y por quincena. Sin precio autorizado, sin toneladas o sin decidir el producto, la quincena no queda completa. Desde [CAIPJ-03](CAIPJ-03-FORMULARIOS.md), un precio sin aprobar se muestra para comparar y deja la quincena sin completar. «Completa» tampoco es «aprobada»: aprobar corresponde a CAIPJ-06.

En la base: `caipj_clasificacion(gestión, mes, quincena, planta)`, que ven Contabilidad y Gerencia; migración `20280710000100`, prueba `608`, reversión del mismo nombre. En el panel: `/expedientes/caipj`. En la prueba local: sección «Clasificación para el CAIPJ» y cuatro hojas más en el Excel. La regla es la misma en los dos lados y se prueba con los mismos casos.

**Límites.** No dice nada de producción, consumo ni existencias: eso no se deduce de las facturas. El precio comercial del contrato o pedido no se muestra todavía; se puede consultar en el pedido vinculado.
