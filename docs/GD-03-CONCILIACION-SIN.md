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

## Conciliación en el equipo

La hace el lector local, sin base de datos y sin conexión (`sin/conciliar.ts`). Sirve antes de que exista nada en producción, y con las mismas reglas de fondo:
**empareja solo por el CUF completo e idéntico**, el número y la fecha apenas sugieren, y nada se corrige solo.

| Dato | Cómo se compara |
|---|---|
| Número y fecha | SIN, PDF y CUF: los tres |
| Identificación | Con su complemento. Si al PDF le falta el complemento, es «Equivalente» |
| Razón social | Sin distinguir mayúsculas, acentos ni puntuación. «S.A.C.» y «Sociedad Anónima Cerrada» son «Equivalente». Un nombre cortado se dice de qué lado |
| Mercado | La columna de exportaciones y operaciones exentas del SIN contra la clase de factura del CUF |
| Importe en Bs | Al centavo. Si la diferencia es igual al descuento que informa el SIN, se dice |
| Estado fiscal | El del SIN contra el respaldo de anulación o el sello del PDF |

| Situación | Cuándo |
|---|---|
| Conciliada | Coinciden los siete datos |
| Conciliada con observación | Lo fiscal coincide, pero no la razón social, faltan páginas por leer o el SIN no trae una columna |
| Con diferencias | No coincide un dato fiscal: cualquiera menos la razón social |
| Falta el PDF / No está en el SIN | Está de un solo lado |
| Duplicada | El mismo CUF dos veces, en el SIN o en los PDF |
| Anulada según el SIN | No suma en las ventas. Dice si su respaldo está comprobado (CUF completo e idéntico), por comprobar o falta |
| Por revisar | Estado C, L, vacío o desconocido; fecha o CUF ilegible; CUF parecido; columnas corridas; un dato fiscal que el PDF no trae |

Cada factura va a su quincena por la fecha del SIN; si no se entiende, a «Sin ubicar». Las filas y los PDF de otro mes se cuentan y no se usan.

**El largo del CUF no es una regla.** Se compara entero, tenga el final 15 caracteres u otro número. Con otro largo se concilia igual si es idéntico en las dos
fuentes, y se dice. Un CUF recortado no es idéntico: queda por revisar.

### Tres controles que no se mezclan

| Control | Quién | Qué mira |
|---|---|---|
| Conciliación automática | El programa | Los siete datos de arriba, contra el archivo del SIN |
| Revisión documental | Una persona, con el original | Lo que el SIN no trae. En toda factura: producto, cantidad, unidad, precio unitario y toneladas. En exportaciones, además: moneda, tipo de cambio, mercadería, fletes, otros gastos, descuento, total en divisa e Incoterm |
| Confirmación fiscal | Contabilidad o Gerencia, fuera del programa | Siempre sale «Pendiente», con lo que informa el archivo del SIN |

Un dato que el SIN ya comprobó no se marca como revisado por una persona. Si no coincide, vuelve a la persona. (`sin/ventas.ts`)

### Anulaciones

Una anulada no entra en ningún total de ventas vigentes, pero no se borra: su hoja conserva la factura, el respaldo, los dos CUF, el motivo y la huella SHA-256 del
archivo. El respaldo se vincula solo con el CUF idéntico. Sin CUF, con un CUF parecido o solo con el número, va a revisión manual. Un respaldo de una factura que el
SIN tiene como válida no la excluye: sale como diferencia.

### El Excel

Ocho hojas (`sin/informe.ts`): Resumen ejecutivo (quincena por mercado), Conciliación, Diferencias, Anulaciones, Productos, Consolidado, **Datos del PDF** y **Datos
del SIN**. Las dos últimas guardan cada fuente como vino, y las diferencias muestran siempre los dos valores.

### Base para el CAIPJ

`consolidado()` agrupa las ventas vigentes por quincena, mercado y producto, en toneladas. **Las exportaciones van siempre aparte**, para el control de uso y balance; las
nacionales son las que se clasificarán para los formularios. No aplica ninguna fórmula ni precio ministerial.

- Convierte solas las unidades kilo, tonelada y quintal. **El quintal es de 46 kg, fijado por Gerencia el 24 de diciembre de 2026** (`KILOS_QUINTAL`), y la hoja Productos
  muestra los kilos usados. Una bolsa, un quintal métrico o uno con otro peso escrito quedan contados como «sin toneladas». El panel no cambió: ahí los kilos del
  quintal todavía los escribe la persona.
- Dos productos se juntan solo si se llaman igual. La equivalencia con los productos del CAIPJ la define la empresa.
- Si el SIN y el CUF no dicen el mismo mercado, la venta queda «Por clasificar». Una venta sin PDF aparece con su importe del SIN y sin producto.

**«Conciliada» no es una validación fiscal** ni confirma la factura en el sistema. Gerencia todavía no decidió si una fila del SIN basta como evidencia.

## Conocer el archivo sin ver sus datos

La prueba local (`GD-03-PRUEBA-LOCAL.md`) trae un analizador. Dice títulos, tipos, formatos y conteos; nunca un NIT, un CUF, un nombre, un número ni un
importe. Sin un renglón de títulos reconocible no copia ninguno, porque podrían ser datos. También mide el largo del final de cada CUF, y si el número y la
fecha coinciden con los del suyo.

## Lo que falta

1. ~~Revisar la estructura de un archivo real.~~ Hecho con noviembre de 2026: se reconocen las cinco columnas. No trae «Especificación» y agrega «Estado
   consolidación», que no se usa. En ese mes solo hubo estados V y A.
2. **Guardar el resultado.** Dos tablas, `gd_sin_reportes` y `gd_sin_filas`. **No están creadas: necesitan aprobación.**
3. **Evidencia.** Decidir si una fila V basta para dar por vigente una factura.
4. **Efecto de C y L** en las ventas confirmadas.

Fuente: [guía del Registro de Compras y Ventas](https://sac.impuestos.gob.bo/formularios/pdf/TEXTO%20RCV%2025.pdf), consultada el 23 de
diciembre de 2026.
