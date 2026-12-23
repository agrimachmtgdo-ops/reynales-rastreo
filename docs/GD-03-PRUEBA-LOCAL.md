# GD-03 · Prueba local con facturas reales

**Autorizada por Gerencia el 23 de diciembre de 2026:** 20 facturas, en una computadora de la empresa, aislada y sin conexión durante el proceso. Los
originales, los datos fiscales y los resultados de cada factura no salen del equipo. Se entregan solo estadísticas del conjunto.

## Un solo archivo

`node scripts/prueba-local.mjs` (en `apps/despacho`) arma **un archivo HTML** con el lector del panel y sus motores dentro. En Windows se abre con doble
clic en Edge o Chrome: sin instalar nada, sin Node y sin permisos de administrador. No se versiona: se genera de este código.

| Protección | Cómo |
|---|---|
| No se conecta | La política de contenido del archivo solo permite lo que lleva dentro. Se probó forzando una conexión |
| Exige estar sin red | No deja elegir archivos con conexión. Si vuelve, se detiene. Si Windows insiste en que hay red, la persona confirma que la quitó y el resumen lo dice |
| No guarda | Las facturas quedan en memoria y se olvidan al cerrar |
| No inventa un resumen de pocas | Con menos de 5 facturas no hay resumen; un grupo de una o dos se junta con otro |
| Se comprueba antes | Lee una factura ficticia, como PDF y como foto, antes de aceptar una real |

## Pasos

1. Con internet: crear una carpeta fuera de la nube, copiar el programa y **copias** de las facturas, abrirlo y pulsar «Comprobar este equipo».
2. Apagar el wifi y quitar el cable. La franja debe decir «Sin conexión».
3. Elegir las 20 facturas y esperar.
4. Abrir cada una. El original aparece al lado de los datos. Marcar bien o mal; el CUF y lo que no se leyó se marcan uno por uno.
5. Preparar el resumen, leerlo y guardarlo. Cerrar, borrar la carpeta y vaciar la papelera. Volver a conectar.
6. Entregar solo el resumen. Las instrucciones ilustradas para las personas que la hacen se entregan aparte.

**Muestra sugerida:** 8 nacionales digitales, 6 de exportación, 4 firmadas y escaneadas, 2 fotos, con alguna de varias páginas y una anulada. Solo de Yacuiba.

## Qué se mide

| Pregunta | Meta propuesta |
|---|---|
| ¿El CUF termina siempre en 15 caracteres? | Se confirma con 10 o más facturas cuyo QR y texto sean iguales y una persona los haya comparado. **Una sola en contra la niega** |
| ¿El QR y el texto coinciden en las digitales? | Todas |
| ¿Se leen bien NIT, número, fecha, moneda y total? | 95 % en digitales, 80 % en escaneadas |
| ¿Los renglones salen completos y las cuentas cuadran? | 90 % en digitales |
| ¿Hubo datos mal leídos sin aviso? | **Ninguno** |

Confirmar el largo no relaja nada: un CUF sin dos lecturas completas e iguales sigue en revisión manual.

## Si algo falla

Se describe la disposición con palabras, por ejemplo «el total está en dos columnas», y se reproduce con una factura ficticia. El original nunca se
adjunta.
