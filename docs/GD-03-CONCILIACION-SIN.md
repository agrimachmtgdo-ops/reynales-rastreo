# GD-03 · Conciliación con el reporte de ventas del SIN

Arquitectura preparada. La comparación está programada y probada con filas ficticias; la carga del archivo espera una muestra real.

## Qué trae el reporte

Según la guía del Registro de Compras y Ventas del SIN, el Registro de Ventas Estándar tiene 24 columnas. Las que sirven aquí:

| Columna del SIN | Uso |
|---|---|
| Fecha de la factura | Período |
| N° de la factura | Búsqueda; no identifica |
| Código de autorización | CUF |
| Importe total de la venta | Se compara en bolivianos |
| Exportaciones y operaciones exentas | Se muestra; ayuda a separar mercados |
| Estado | V válida, A anulada, C contingencia, L libre consignación |

**No trae cantidades, unidades ni moneda.** Con ese reporte se concilian importes y estados, pero no kilos. Para comparar cantidades hace falta
otra fuente: el XML de cada factura, que entrega el sistema de facturación, o el detalle de productos que el SIN ofrezca al contribuyente. Hay
que confirmarlo con una muestra.

Tampoco trae el NIT del emisor, porque es el del contribuyente que lo descarga: se indica al cargarlo y se comprueba contra cada CUF.

## Cómo se empareja

Por NIT del emisor y CUF. Si el CUF del reporte difiere solo en el final, se encuentra la factura y se señala la diferencia. El número nunca
concilia: solo sugiere cuál puede ser una que aquí no tiene CUF.

| Hallazgo | Significa | Quién lo resuelve |
|---|---|---|
| `coincide` | Igual CUF, importe y estado | Nadie |
| `falta_en_sistema` | Está en el SIN y no aquí | Comercial la carga |
| `falta_en_sin` | Está aquí, en el período, y no en el reporte | Contabilidad |
| `duplicada_en_reporte` / `duplicada_en_sistema` | El mismo CUF más de una vez | Contabilidad |
| `anulada_en_sin` / `anulada_solo_en_sistema` | Un lado la tiene anulada y el otro no | Contabilidad, con evidencia |
| `importe_distinto` / `importe_sin_comparar` | Difieren en más de Bs 0,01, o falta el total en bolivianos | Contabilidad |
| `cantidad_distinta` / `cantidad_sin_comparar` | Solo si la fuente trae kilos | Contabilidad |
| `cuf_final_distinto` / `cuf_ilegible` / `otro_emisor` | El CUF del reporte está alterado, no se descifra o es de otro | Contabilidad |
| `provisional_en_sistema` / `sin_cuf_en_sistema` | La de aquí no tiene su CUF comprobado | Comercial |

`gd_sin_comparar(nit, desde, hasta, filas)` hace esta comparación. **No guarda nada:** no da por vigente, no anula y no crea facturas. Solo la
usan Gerencia y Contabilidad.

## Lo que falta, cuando haya una muestra

1. **Cargar.** El archivo se guarda como documento reservado `reporte_sin`, que ya existe. Se lee en el navegador; las columnas se reconocen por
   su título y, si falta una, no se carga. No se suponen posiciones.
2. **Guardar el resultado.** Dos tablas: `gd_sin_reportes` (período, NIT, archivo, huella, quién) y `gd_sin_filas` (lo que dice el SIN, sin
   modificar). Un reporte nuevo del mismo período no borra el anterior. **No están creadas: necesitan su aprobación.**
3. **Resolver.** Una pantalla con los hallazgos y, por cada uno, la acción que ya existe: cargar, rectificar, marcar anulada con evidencia.
4. **Confirmar.** Decisión pendiente: si una fila V del reporte oficial basta como evidencia de vigencia de esa factura o si se exige la
   consulta individual. Hasta que Gerencia decida, el reporte no confirma ninguna.

Fuente: [guía del Registro de Compras y Ventas](https://sac.impuestos.gob.bo/formularios/pdf/TEXTO%20RCV%2025.pdf), consultada el 23 de
diciembre de 2026.
