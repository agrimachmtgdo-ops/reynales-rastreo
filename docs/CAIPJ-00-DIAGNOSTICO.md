# CAIPJ-00 · Diagnóstico técnico y de integración

Alcance: qué hace falta para preparar los informes quincenales del CAIPJ desde el ERP, qué existe ya, qué no, y en qué orden conviene seguir. Nada de esto se aplicó en producción. Sin cifras, nombres ni documentos reales.

## 1. Conclusión

- **Los formularios de ventas (CAIPJ-03) se pueden hacer primero.** Sus datos ya salen de las facturas conciliadas con el SIN. Faltan la confirmación de los campos de precio y las plantillas oficiales en su formato original.
- **Producción y existencias (CAIPJ-04 y 05) dependen de registros que hay que completar antes en el ERP:** turnos aprobados, quincenas de producción cerradas y precios de compra. Sin eso, el balance no cuadraría.
- **Aceite y expeller de soya no existen en el ERP** como productos, ni tienen línea de producción. Mientras no haya movimiento, sus formularios salen «sin movimiento».

## 2. Decisión principal: los campos de precio

El sistema guarda y muestra por separado el precio de la factura y el de referencia, sin elegir. Qué va en cada campo del formulario lo confirma Gerencia con el respaldo del Ministerio antes de CAIPJ-03.

## 3. Formularios y de dónde sale cada uno

| Formulario | Anexo | Fuente en el ERP | Situación |
|---|---|---|---|
| 1. Grano acopiado | 2 | `recepciones_planta`: proveedor, fecha, bruto, neto, descuentos | Disponible |
| 2. Grano con precio cerrado | 3 | `erp_lotes_soya` y `erp_compras`: precio, monto, fecha | La estructura existe. No hay un campo para el régimen del proveedor |
| 3. Ventas de harina integral | 4.5 | Facturas conciliadas (GD-03) y clasificación (CAIPJ-02) | Disponible en pruebas |
| 4. Ventas de aceite de soya | 4.3 | Lo mismo | En cero: no hay producto ni ventas |
| 5. Ventas de expeller de soya | 4.6 | Lo mismo | En cero: no hay producto ni ventas |
| 6. Producción y existencias | 5 | `turnos_planta`, `cortes_quincena`, `conteos_silo`, `movimientos_lote` | Parcial: ver la sección 4 |
| Declaración jurada y carta | 6 | Plantilla y firma de Gerencia | La firma y la presentación son siempre de Gerencia |

El plazo de la norma es de siete días calendario desde el cierre de cada quincena, y las facturas se registran dentro de los siete días. Los formularios históricos se recibieron como texto, sin fórmulas ni formato: para generar un Excel igual al oficial hacen falta los archivos originales, vacíos.

## 4. Integración con los módulos

| Módulo | Qué se reutiliza | Qué falta |
|---|---|---|
| Gestión Documental | Facturas, CUF, conciliación, correcciones operativas | Aplicarlo en producción, con autorización |
| Comercialización | Clientes, pedidos, destino | Nada para CAIPJ-03 |
| Producción | Turnos aprobados, consumo, cierre quincenal por línea | Aprobar los turnos pendientes y cerrar la quincena en el módulo |
| Almacenes | `movimientos_lote` como único kardex | Un saldo inicial contado. El inventario se descuenta al cargar el camión, no al salir |
| Logística y Portería | Peso de carga, salida física | Salidas sin registro de portería: se avisan, no se suponen |
| Calidad | Estado del lote | Nada nuevo |
| Finanzas y Contabilidad | Precio de compra, validación fiscal | Registrar el precio de los lotes de soya |

**Sin doble registro.** La factura informa la venta y nunca mueve inventario. La salida física es la carga del camión en el kardex. Una factura anticipada queda como diferencia de fechas hasta que exista su despacho, y las dos se enlazan por el expediente. No se crean tablas de clientes, productos, facturas ni existencias.

Ningún módulo ajeno se modificó. Si CAIPJ-04 necesitara un cambio en Producción o Almacenes, por ejemplo un campo para el régimen del proveedor, se presenta antes a Gerencia.

## 5. Fases siguientes: alcance, dependencias y riesgos

| Fase | Qué se haría | Depende de | Riesgo principal |
|---|---|---|---|
| CAIPJ-03 Formularios de ventas | Excel oficial de los anexos 4.3, 4.5 y 4.6, con «sin movimiento»; bloqueo si falta un precio autorizado | Decisión de la sección 2; plantillas originales; aprobación de GD-03, CAIPJ-01 y CAIPJ-02 | Un campo de precio sin confirmar |
| CAIPJ-04 Acopio, producción y almacenes | Lectura de recepciones, compras, turnos y kardex. Formularios 1 y 2 | GD-04; turnos aprobados; precios de compra registrados; régimen de cada proveedor | Informar una quincena con registros incompletos |
| CAIPJ-05 Balance físico | Un balance por producto, con cada diferencia explicada. Formulario 6 | CAIPJ-04; saldo inicial contado por una persona | Que un saldo inicial equivocado arrastre todas las quincenas |
| CAIPJ-06 Panel, aprobaciones y cierre | Diez estados, versión congelada al aprobar, propuesta de rectificación, panel con indicadores | CAIPJ-03 y 05 | Cambios posteriores al cierre sin avisar |
| CAIPJ-07 Prueba integral | Noviembre y dos quincenas en paralelo con el procedimiento actual | Todas | Diferencias históricas sin respaldo |

Orden sugerido: CAIPJ-03 apenas se resuelva el precio. En paralelo, sin programar nada, que Producción apruebe turnos y cierre la quincena en el ERP. CAIPJ-04 y 05 después.

## 6. Equivalencia con la numeración del Plan Maestro

La numeración anterior se conserva como referencia. Las entregas nuevas usan CAIPJ-00 a CAIPJ-07.

| Plan Maestro 1.1 | Instrucción del 24 de diciembre | Nota |
|---|---|---|
| GD-00 a GD-03 | Sin cambio | GD-03 termina en la Rev. 8.1 |
| GD-04 Finanzas y almacén | Sin cambio | Sus vínculos con despacho son requisito de CAIPJ-04 |
| CA-01 Motor | CAIPJ-01, CAIPJ-02, CAIPJ-04 y CAIPJ-05 | Se divide en catálogo, clasificación, integración y balance |
| CA-02 Documentos | CAIPJ-03, y los formularios 1, 2 y 6 en CAIPJ-04 y 05 | |
| CA-03 Aprobación | CAIPJ-06 | |
| CA-04 Operación | CAIPJ-07 | |
| No existía | CAIPJ-00 | Este diagnóstico |

## 7. Vigencia y norma

- La Resolución Ministerial 296.2026 exige convenio y un CAIPJ por empresa para los subproductos, con validez máxima hasta el 31 de diciembre. **Para 2027 hacen falta el convenio y el CAIPJ nuevos.**
- No se encontró una norma que cambie los formularios en 2027. Hay que confirmarlo con el Ministerio antes de cerrar CAIPJ-03.
- La resolución del aceite refinado no se revisó: no corresponde a los tres productos.

## 8. Costos

Ninguno nuevo. Todo son reglas fijas, consultas a la base existente y Excel generado en el propio equipo. No se usa inteligencia artificial externa.
