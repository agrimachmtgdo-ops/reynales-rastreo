# GD-03 · Prueba local con facturas reales

**Autorizada por Gerencia el 23 de diciembre de 2026:** 20 facturas, en una computadora de la empresa, aislada y sin conexión durante el proceso. Los
originales, los datos fiscales y los resultados de cada factura no salen del equipo. Se entregan solo estadísticas del conjunto.

**Primera prueba (10 facturas):** el QR se leyó en todas y el CUF impreso coincidió en 4. Nadie comparó los datos con los originales, así que no midió
la exactitud.

**Segunda prueba (20 documentos):** 7 facturas nacionales, 11 exportaciones y 2 respaldos de anulación. Una auditoría independiente encontró los errores que
corrige la revisión 5 (`GD-03-LECTURA.md`, «Productos, gastos, moneda y tipo de cambio»). Se repite con los mismos documentos, en la modalidad de
regresión, desde la revisión 6.

## Un solo archivo

`node scripts/prueba-local.mjs` (en `apps/despacho`) arma **un archivo HTML** con el lector del panel y sus motores dentro. En Windows se abre con doble
clic en Edge o Chrome: sin instalar nada, sin Node y sin permisos de administrador. No se versiona: se genera de este código.

| Protección | Cómo |
|---|---|
| No se conecta | La política de contenido del archivo solo permite lo que lleva dentro. Se probó forzando una conexión |
| Exige estar sin red | No deja elegir archivos con conexión. Si vuelve, se detiene. Si Windows insiste en que hay red, la persona confirma que la quitó y el resumen lo dice |
| No guarda por su cuenta | Las facturas quedan en memoria y se olvidan al cerrar. La persona puede bajar el resumen y el Excel |
| No pasa de lo autorizado | Lee hasta 20 documentos (regresión) o 20 facturas distintas (integral) y, del SIN, solo noviembre de 2026 |
| No describe a una sola | Con menos de 5 facturas no hay resumen; un grupo de una o dos se junta con otro |
| Se comprueba antes | Lee una factura ficticia, como PDF y como foto, antes de aceptar una real |

## Dos modalidades

| | Regresión | Integral |
|---|---|---|
| Para qué | Repetir los mismos 20 documentos y comparar una revisión del lector con la anterior | Medir el lector con una muestra completa |
| Qué lleva | 20 documentos, contando los respaldos de anulación | 20 facturas distintas; los respaldos van aparte |
| Composición | No se exige | Al menos 3 digitales, 3 escaneadas, 3 fotografías, 3 nacionales y 3 de exportación |

Se elige en el paso 3 y queda dicho en el resumen. El programa no puede saber si son los mismos documentos de antes: no guarda nada de una prueba a otra.

## Tres estados

El resumen se recalcula con cada marca.

| Estado | Cuándo |
|---|---|
| **Parcial** | Falta trabajo: documentos, composición (solo en la integral), datos sin comparar o una discrepancia del CUF sin resolver |
| **Definitivo con observaciones** | No falta trabajo, pero hay facturas ilegibles, lecturas parciales, errores críticos, facturas sin CUF, archivos con más de una factura, posibles repetidas o respaldos de anulación por revisar |
| **Definitivo satisfactorio** | Ninguna de las dos cosas |

Es crítico todo dato mal leído, salvo el nombre del comprador. Ilegibles, parciales, errores críticos y discrepancias pendientes se cuentan siempre, aunque
sean cero. La pantalla dice además cuál es cada caso; el resumen que se entrega, no. Una discrepancia resuelta a favor del QR no deja observación.

Lo que nadie comparó dice «Sin evaluar», nunca cero ni cien. Los porcentajes se cortan, no se redondean. Si se cambia algo después de guardar, el
programa avisa que el archivo guardado ya no vale.

## Excel de verificación

`Verificacion_facturas_PRIVADO.xlsx`, armado en el navegador (`libro.ts`, sin librerías). **Lleva datos fiscales: queda en el equipo y no se comparte sin
autorización de Gerencia.** Cada hoja lo dice en su segundo renglón.

| Hoja | Qué trae |
|---|---|
| Facturas | Los datos de cada una, si cuenta como venta, el tipo de cambio impreso y el implícito, y lo que marcó la persona |
| Productos | Un renglón por producto, con el importe calculado y la diferencia |
| Controles | Cada cuenta: esperado, leído, diferencia y resultado |
| Diferencias | Solo lo que no concuerda, lo que no se pudo comprobar y lo que la persona marcó mal |
| Observaciones | Avisos, páginas leídas y de qué rótulo salió cada gasto |
| Anulaciones | Cada respaldo, su vinculación documental, las posibles facturas y, aparte, que falta confirmarla ante el SIN |

## Qué se mide

| Pregunta | Meta propuesta |
|---|---|
| ¿El CUF termina siempre en 15 caracteres? | Se confirma con 10 o más facturas distintas cuyo QR completo una persona halló idéntico al CUF impreso. **Una sola en contra la niega** |
| ¿Se leen bien NIT, número, fecha, moneda y total? | 95 % en digitales, 80 % en escaneadas |
| ¿Los renglones salen completos y las cuentas cuadran? | 90 % en digitales |
| ¿Hubo datos mal leídos sin aviso? | **Ninguno** |

Confirmar el largo es una estadística: no valida ninguna factura ni cambia la validación fiscal, que está en la base.

## Archivo de ventas del SIN

Autorizado solo noviembre de 2026 y solo su estructura. Las filas de otro mes se cuentan y no se analizan; un archivo sin filas de ese mes se rechaza. Se
entrega `Estructura_ventas_SIN.txt`: títulos, tipos, formatos y conteos.

## Si algo falla

Se describe la disposición con palabras, por ejemplo «el total está en dos columnas», y se reproduce con una factura ficticia. El original nunca se
adjunta.
