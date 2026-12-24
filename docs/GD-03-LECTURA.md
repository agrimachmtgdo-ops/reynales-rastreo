# GD-03 · Lectura de facturas del SIN y ventas facturadas

Programado en rama, sin publicar ni aplicar en producción. La lectura no usa inteligencia artificial ni servicios externos y no tiene costo.

Decisiones de Gerencia del 23 de diciembre de 2026: se conserva la tabla número 17, la lectura es local con PDF.js, jsQR y Tesseract, y no se
contrata inteligencia artificial.

## Cómo se lee una factura

```
PDF o foto ──► equipo de la persona, página por página
                 ├─ código QR                         (jsQR)
                 ├─ texto del PDF, si la página lo trae (pdf.js)
                 └─ OCR, si la página es una imagen     (Tesseract, español)
                                              │ lo leído y qué páginas se leyeron, sin el archivo
                                              ▼
                       base: compara los CUF, busca duplicados, repite las cuentas
                                              ▼
                       la persona revisa, corrige y registra
```

1. La lectura ocurre en el navegador. El archivo no sale del equipo para leerse; se guarda solo si el depósito ya recibe originales.
2. Los motores se sirven desde el propio panel (`public/lectura`, se copian al compilar). El OCR se descarga solo si alguna página lo necesita.
3. Lo que muestra la pantalla es una propuesta. La base (`gd_factura_registrar_leida`) vuelve a comparar y decide.
4. Cada lectura queda en la bitácora: método, motor, página, lo leído, la huella del archivo y qué páginas no se leyeron.

La dirección del QR nunca se abre. Solo se aceptan direcciones de `impuestos.gob.bo` y se leen sus parámetros.

## Archivos de varias páginas

Cada página se decide por separado, porque un archivo puede mezclar hojas digitales y escaneadas:

| La página | Qué se hace |
|---|---|
| Trae su texto | Se usa ese texto |
| Es una imagen, o texto convertido en dibujo | OCR |
| Es una hoja escaneada con un sello o encabezado digital encima | OCR: el sello no es el texto de la hoja |
| Trae el texto que ya reconoció el escáner | Se usa, pero vale como OCR |
| Está en blanco | Se anota; no cuenta como omitida |
| No se pudo abrir o no se reconoció texto | **Omitida** |
| Pasa de la número 10 | **Omitida** |

Con una sola página omitida la lectura es **parcial**: la pantalla dice cuáles faltan, queda una observación que bloquea la validación y la
factura no se cuenta en ventas hasta que Contabilidad compare lo que falta. La base también da por omitida la página que la pantalla no
mencione.

## Productos, gastos, moneda y tipo de cambio

La auditoría independiente de la prueba local del 23 de diciembre de 2026 encontró errores que las facturas ficticias anteriores no mostraban: tenían los
rótulos en un solo renglón. `modeloPdf` reproduce ahora los modelos que publica el SIN (`formatoGrafico.pdf` y `FacturaComercialExportacionHidro.pdf`, en
siatinfo), con rótulos en dos idiomas y partidos, y con ellos cada error apareció igual.

| Error | Causa | Ahora |
|---|---|---|
| Nacionales sin productos | La cantidad y su unidad van pegadas y se leían como un solo texto; los títulos ocupan hasta tres renglones | `detalle.ts` trabaja palabra por palabra y arma los títulos por columna. Si no hay títulos legibles, acepta solo los números que cumplen cantidad × precio − descuento = importe, y lo avisa |
| Otros gastos = mercadería + fletes | «TOTAL GENERAL (DÓLAR / ESTADOUNIDENSE)» ocupa dos renglones: el segundo, con el importe, parecía un gasto | Los rótulos partidos se vuelven a unir. Un acumulado no es un gasto aunque su rótulo no diga «total». `gastos` guarda de qué rótulo salió cada importe |
| Total en divisa = total en bolivianos | El mismo corte dejaba el total en dólares sin leer, y se usaba el otro | En una exportación, el total en bolivianos nunca ocupa el lugar del total en divisa |
| Moneda vacía | El mismo corte, y «Moneda de la Transacción Comercial» tiene su valor en otro renglón | Se lee de su campo, del total y del detalle. Si se contradicen, queda vacía y se avisa |
| Tipo de cambio ajeno | Se tomaba el último número del renglón: en el modelo, a la derecha está el código de cliente | Se toma solo lo que sigue a su rótulo |

**Tipo de cambio.** Se guarda lo impreso y se compara con el implícito (total en bolivianos ÷ total en divisa). No hay valores fijos. Si no concuerdan, se
avisa y no se cambia. Solo cuando el impreso se puede leer de dos maneras («11.674» es 11,674 u 11674) deciden los dos totales.

**Hojas escaneadas.** Primero se endereza la hoja (hasta 2,5 grados). Si algún renglón de productos no sale entero, se lee otra vez solo la tabla, ampliada,
y se conserva la lectura más completa, sin mezclar números de dos lecturas. Lo que falta queda vacío y se avisa.

## Razón social en varios renglones

Una razón social larga se parte en varios renglones, sobre todo en las exportaciones. El lector tomaba solo el primero. Ahora junta lo que sigue en la misma
columna hasta el próximo rótulo, con el rótulo arriba o al medio y con su traducción debajo. No arrastra la dirección ni lo que está a la derecha, y no completa
nada que no esté impreso: tampoco con el nombre del SIN.

Límite: si un renglón de otro dato queda debajo del nombre, sin rótulo, a la misma distancia y sin parecer una dirección, se juntaría. La conciliación con el SIN lo
muestra como diferencia.

## Respaldos de anulación

Una hoja que habla de una anulación y no es una factura es un respaldo (`documento: 'anulacion'`). No se registra como factura ni cuenta como venta. Una
factura con el sello «ANULADA» sigue siendo la factura, marcada.

La vinculación entre documentos y la confirmación ante el SIN son dos cosas y se muestran por separado. La segunda nunca sale de aquí: se anota con el
procedimiento de siempre (`gd_factura_estado_sin`).

| Lo que dicen los dos CUF (`enlaceCuf`) | Vinculación | ¿La factura cuenta como venta? |
|---|---|---|
| Completos e idénticos, sin discrepancia abierta | Documental | Se aparta hasta confirmar la anulación ante el SIN |
| Mismo comienzo y distinto final | Posible, pendiente de revisión | Sí, con el aviso |
| Alguno incompleto, o su QR contradice lo impreso | Posible, pendiente de revisión | Sí, con el aviso |
| No se leyó el CUF y coincide el número | Posible, pendiente de revisión | Sí, con el aviso |
| Mismo número y otro CUF | Ninguna: son documentos independientes | Sí |

La misma regla decide si una factura está repetida: solo el mismo archivo o el mismo CUF completo la quitan de la cuenta. En el panel, `gd_factura_comprobar`
dice además si el CUF es idéntico al registrado (`identica`); sin eso, el respaldo se muestra como posible coincidencia. El comienzo del CUF sigue impidiendo
registrar dos veces la misma factura, con su observación. El SIN no publica un modelo de este respaldo: falta comprobarlo con los reales.

## Segunda lectura del CUF impreso

En una hoja escaneada o fotografiada, el OCR de la página entera confunde letras del CUF (S por 5, B por 8) y casi nunca lo daba completo. Ahora se
mira otra vez **solo el lugar donde está impreso**, ampliado y admitiendo únicamente sus 16 caracteres posibles (`ampliada.ts`).

- **Es independiente del QR.** No lo recibe ni lo consulta: una prueba automática lo comprueba. El lugar se encuentra por el rótulo o por la forma.
- Se lee en tres tamaños, tal cual y apenas suavizado. Vale solo un CUF completo que se descifra.
- Si dos lecturas completas se contradicen, no se elige ninguna: se avisa y lo compara una persona.
- En un PDF digital no hace falta: su texto no confunde letras.

En 36 escaneos ficticios (150, 200 y 300 puntos, torcidos, con ruido y fotocopiados) el QR y lo impreso coincidieron en 28; antes, en 9. Ninguna falsa
discrepancia. **La validación fiscal no cambió**: sin dos lecturas completas e iguales, bloquea.

## Integridad del CUF

El CUF tiene dos partes. La primera (41 caracteres en el ejemplo del SIN) lleva NIT, fecha, sucursal, número y un dígito verificador. La
segunda es el código de control que entrega el SIN, y **ninguna cuenta la comprueba**: si se pierde o se cambia un carácter ahí, el CUF se
descifra igual. Por eso un CUF sin su último carácter todavía se interpretaba.

Ahora se distingue descifrar de comprobar. Un CUF queda contrastado solo si tiene los 15 caracteres finales y **dos lecturas independientes
dan exactamente lo mismo**. Si no, bloquea la validación hasta que Contabilidad o Gerencia lo compare con el original.

| Qué se leyó | Resultado |
|---|---|
| QR y texto (u OCR) idénticos y completos | Contrastado |
| El final no tiene 15 caracteres, aunque ambas lecturas coincidan | Incompleto. Bloquea |
| Solo el QR, solo el texto, solo el OCR, o escrito a mano | Sin contrastar. Bloquea |
| QR y texto distintos, aunque sea en un carácter | Provisional, con los valores a la vista |
| El NIT o el número del QR no son los de su propio CUF | Provisional |
| El OCR difiere en una letra de un QR completo | Vale el QR, sin contrastar: el OCR confunde letras |
| Más de una factura en el archivo | No se registra: una factura por archivo |
| No se descifra | Provisional |

**Duplicados.** El mismo emisor, sucursal, número, fecha y hora es la misma factura aunque el CUF termine distinto. Si ya está registrada no se
crea otra: se avisa en la que está. Vale también para una provisional y para el mismo archivo cargado dos veces, aunque su CUF no se lea. Si
está en un expediente que la persona no puede ver, se le dice que existe, sin decir cuál.

**El largo no es una regla.** El SIN no publica el largo del código de control; su ejemplo tiene 15, y también las muestras vistas hasta ahora. Eso no alcanza
para fijarlo. Desde la revisión 7, el lector local no descarta un CUF por su largo: vale si el QR y lo impreso son idénticos, o si es idéntico en el archivo del
SIN, y uno más largo se lee entero. Leído de un solo lado no se sabe si está recortado, y lo mira una persona. En el panel, un final de otro largo tampoco se
descarta: queda retenido hasta que Contabilidad o Gerencia lo compare. Esa retención está en un solo lugar, `gd__cuf_integro`, y no se cambió en esta revisión.

## Qué se valida

| Dato | Regla | Si falla |
|---|---|---|
| Mercado | El CUF dice la clase de factura: sector 1, compra y venta; sector 3, comercial de exportación. Debe coincidir con el expediente | Bloquea |
| Renglón | cantidad × precio − descuento = importe | Bloquea; si cabe en el redondeo del precio impreso, avisa |
| Total | suma de renglones + gastos − descuento = total | Bloquea desde Bs 0,01; si lo explica el redondeo, avisa |
| Moneda | total en dólares × tipo de cambio = total en bolivianos | Igual que el total; si falta un dato, avisa |
| Producto | Cada renglón se relaciona con un producto del ERP. Se sugiere el último usado para el mismo código y descripción | Avisa y no se cuenta en ventas |
| Unidad | Kilogramo, tonelada y gramo se convierten. Quintal, bolsa y otras: con el peso escrito o con una equivalencia autorizada (`GD-03-REV8.md`) | Avisa y no se cuenta en ventas |

**Redondeo.** Una diferencia se justifica solo si la misma cuenta de la factura, redondeada de otra manera (renglón por renglón, al final, cortando
decimales o al convertir), da exactamente el otro importe, y no pasa de un centavo por renglón. Queda como `diferencia_redondeo`, a la vista y sin
bloquear. No es una tolerancia: un centavo que ninguna cuenta explica bloquea.

Bloquear significa que no se puede validar la factura. Las cuentas se repiten si cambia la factura, su detalle o el mercado del expediente.

## Ventas facturadas

`/expedientes/ventas`, para Gerencia y Contabilidad. Lo nacional y lo exportado nunca se suman como venta. Dentro de cada uno, los kilos y los
importes van en dos grupos:

- **Confirmadas ante el SIN:** validadas, vigentes y con su evidencia.
- **Pendientes de comprobar ante el SIN:** validadas, sin esa evidencia. Se rotulan como cifras provisionales.

Una factura se cuenta si está validada, no está anulada, tiene fecha, no tiene observaciones que bloqueen, y sus renglones tienen producto y
kilos. Las demás aparecen aparte, con el motivo. Los fletes no suman kilos ni se mezclan con la mercadería. Los importes son los fiscales, en
su moneda.

## Lo que leerá el agente CAIPJ

`gd_ventas_confirmadas(desde, hasta, planta)` entrega solo facturas confirmadas, en cinco partes separadas:

| Parte | Contenido |
|---|---|
| `mercado_nacional` | Kilos e importe fiscal por producto y moneda |
| `exportaciones` | Lo mismo, por país |
| `utilizacion` | Kilos nacionales y exportados por producto, sin sumarlos. Estado: `formula_por_definir` |
| `precio_fiscal` | Importe entre kilos, por mercado, producto y moneda |
| `precio_ministerial` | Vacío. Estado: `por_definir` |

`completo` es falso mientras quede una factura del período sin confirmar o sin contar, y `no_incluidas` dice cuántas. No hay ningún porcentaje de
utilización: la fórmula saldrá de los formularios oficiales y los informes históricos.

La conciliación con el reporte del SIN está en `GD-03-CONCILIACION-SIN.md`.

## Lo que agrega a la base

Migración `20280620000100_gd_facturas_lineas.sql`: una tabla, `gd_factura_lineas` (la número 17), cuatro columnas en `gd_facturas` y
funciones. La tabla es necesaria: sin renglones no hay kilos por producto. Un detalle guardado no se modifica: se guarda otro y el
anterior queda. No tiene claves hacia otros módulos ni escribe en ellos. La reversión se detiene si hay facturas leídas o con detalle.

## Costos previstos (USD, consultados el 22 y 23 de diciembre de 2026)

| Opción | Costo por factura | 100 facturas al mes | Qué aporta |
|---|---|---|---|
| **Programada: PDF, QR y OCR en el equipo** | 0 | 0 | CUF, datos, renglones y cuentas |
| Google Document AI, facturas | 0,10 (hasta 10 páginas) | 10,00 | Campos de facturas generales; no conoce el CUF |
| Amazon Textract, facturas | 0,01 por página | 1,00 | Igual que la anterior |
| Anthropic, modelo económico | 0,0015 | 0,15 | Fotos difíciles y formatos raros |
| Anthropic, modelo intermedio | 0,03 | 2,90 | Igual, con más precisión |
| Anthropic, modelo avanzado | 0,06 | 5,80 | Igual, con más precisión |

Los tres últimos son una estimación con 7.000 unidades de texto de entrada y 1.500 de salida por factura; no se midieron. Fuentes:
[Google](https://cloud.google.com/document-ai/pricing), [Amazon](https://aws.amazon.com/textract/pricing/),
[Anthropic](https://platform.claude.com/docs/en/about-claude/pricing).

**Decidido: no se contrata nada.** La tabla queda como referencia. Medir primero con facturas reales cuántas quedan sin leer. Si son pocas, se completan a mano. Si se
contratara, la inteligencia artificial solo propondría campos difíciles; nunca decidiría el CUF, la factura saldría hacia un tercero y
Gerencia tendría que autorizarlo.

## Límites conocidos

- **Mientras el depósito no reciba originales, ninguna factura se puede validar** (regla de GD-01: se valida con el original a la vista) y,
  por eso, ninguna se cuenta en ventas facturadas. Se leen, se registran y aparecen como pendientes, con su motivo.
- Las disposiciones se ajustaron con facturas **ficticias** que imitan la representación gráfica del SIN. Faltan facturas reales, nacionales
  y de exportación, para calibrar. No van a este repositorio.
- La documentación técnica del SIN muestra la dirección del QR del ambiente de prueba. Hay que confirmar la de producción; se acepta
  cualquiera bajo `impuestos.gob.bo`.
- Una foto torcida, oscura o borrosa puede no leerse. El formulario a mano sigue disponible.
- Leer no confirma la vigencia ante el SIN: eso sigue exigiendo su evidencia.
- Dos lecturas iguales no prueban que el SIN haya emitido ese código: solo que el archivo dice lo mismo en dos lugares.
- Los escaneos en fax (CCITT), JBIG2 y JPEG 2000 necesitan los decodificadores de pdf.js, que van en `public/lectura`. Sin ellos la hoja salía blanca
  y podía pasar por vacía. Ahora una imagen que no se pudo abrir cuenta como página sin leer.
- Se leen hasta 10 páginas por archivo. Una hoja girada se informa como omitida o sin CUF; no se endereza.
- El reporte de ventas del SIN se lee y se compara, pero no se guarda ni sirve de evidencia: falta revisar una muestra.

## Pruebas

`supabase/tests/604_gd_facturas_lineas.sql`, `apps/despacho/pruebas/gdLectura.test.ts`, `gdAuditoria.test.ts` (un caso por cada punto de la auditoría) y `gdSin.test.ts`, con las facturas ficticias de
`facturasFicticias.ts`. Las pruebas 600 y 602 parten de un CUF ya contrastado; sin contrastar se prueba en 604.
