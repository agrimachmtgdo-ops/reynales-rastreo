# GD-03 · Conciliación con el reporte de ventas del SIN

Programada y probada con filas ficticias. **El reporte todavía no es evidencia fiscal:** compara, no guarda y no confirma ninguna factura. Gerencia lo
decidirá al revisar el contenido de una muestra.

## Qué trae el reporte

Según la guía del Registro de Compras y Ventas del SIN, el Registro de Ventas Estándar tiene 24 columnas. Se usan cinco, reconocidas por su título:
fecha, número, código de autorización (CUF), importe total de la venta y estado. Si falta una o está repetida, no se compara.

**No trae cantidades, unidades ni moneda.** Se concilian importes y estados, no kilos. Tampoco trae el NIT del emisor: se indica al compararlo y se
comprueba contra cada CUF.

## Período y quincenas

Se elige un mes completo o una de sus quincenas (1 al 15, 16 a fin de mes). El mes se separa solo en dos hojas, cada una con sus cuentas. Una fila va a
una tercera hoja, «Fuera de las quincenas», y no entra en ninguna cuenta, si:

- su fecha es de otro período (`fuera_de_periodo`) o no se entiende (`fecha_ilegible`);
- el reporte y su CUF la ponen en quincenas distintas (`quincena_dudosa`).

Ninguna fila se descarta en silencio y ninguna se cuenta dos veces.

## Estados fiscales reconocidos

| Código | Estado | Qué hace |
|---|---|---|
| V | Válida | Se concilia |
| A | Anulada | Se concilia si aquí también está anulada |
| C | Emitida en contingencia | Se reconoce; Contabilidad decide (`estado_por_decidir`) |
| L | Libre consignación | Se reconoce; Contabilidad decide |
| Vacío o cualquier otro | | Queda por revisar (`estado_por_revisar`). Nunca se supone válida |

El catálogo está en un solo lugar: `gd_estados_fiscales()`.

## Cómo se empareja y qué se observa

Por NIT del emisor y CUF. Si el CUF del reporte difiere solo en el final, se encuentra la factura y se señala. El número nunca concilia: solo sugiere.

| Hallazgo | Significa |
|---|---|
| `falta_en_sistema` / `falta_en_sin` | Está de un solo lado |
| `duplicada_en_reporte` / `duplicada_en_sistema` | El mismo CUF más de una vez |
| `fecha_distinta` / `fecha_sin_comparar` | La fecha del SIN, la del CUF y la de aquí no son la misma, o falta aquí |
| `numero_distinto` / `numero_sin_comparar` | Igual, con el número. Los ceros a la izquierda no cuentan |
| `anulada_en_sin` / `anulada_solo_en_sistema` | Un lado la tiene anulada y el otro no |
| `importe_distinto` | Difieren desde Bs 0,01 y ninguna cuenta lo explica |
| `importe_redondeo` | La diferencia sale de redondear de otra manera la misma factura. Va en un grupo aparte: ni conciliada ni por revisar |
| `importe_sin_comparar` | Falta el importe en bolivianos o no se entiende |
| `cuf_final_distinto` / `cuf_incompleto` / `cuf_ilegible` / `otro_emisor` | Problemas del CUF en el reporte |
| `provisional_en_sistema` / `sin_cuf_en_sistema` | La de aquí no tiene su CUF comprobado |
| `cantidad_distinta` / `cantidad_sin_comparar` | Solo si la fuente trae kilos |

Las observaciones salen en el resultado, con los tres valores a la vista. No se escriben en la factura: un reporte que no es evidencia no debe
bloquearla.

`gd_sin_comparar(nit, desde, hasta, filas)` hace la comparación y `/expedientes/ventas/sin` la muestra. Solo Gerencia y Contabilidad. El archivo se lee en
el navegador: `.xlsx`, `.csv` o `.txt`.

## Conocer el archivo sin ver sus datos

La prueba local (`GD-03-PRUEBA-LOCAL.md`) trae un analizador. Dice títulos, tipos, formatos y conteos; nunca un NIT, un CUF, un nombre, un número ni un
importe. Sin un renglón de títulos reconocible no copia ninguno, porque podrían ser datos. También mide el largo del final de cada CUF, y si el número y la
fecha coinciden con los del suyo.

## Lo que falta

1. **Revisar la estructura de un archivo real**, obtenida con el analizador. Necesita autorización de Gerencia.
2. **Guardar el resultado.** Dos tablas, `gd_sin_reportes` y `gd_sin_filas`. **No están creadas: necesitan aprobación.**
3. **Evidencia.** Decidir si una fila V basta para dar por vigente una factura.
4. **Efecto de C y L** en las ventas confirmadas.

Fuente: [guía del Registro de Compras y Ventas](https://sac.impuestos.gob.bo/formularios/pdf/TEXTO%20RCV%2025.pdf), consultada el 23 de
diciembre de 2026.
