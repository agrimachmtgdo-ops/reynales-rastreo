# GD-03 · Lectura de facturas del SIN y ventas facturadas

Programado en rama, sin publicar ni aplicar en producción. La lectura no usa inteligencia artificial ni servicios externos y no tiene costo.

## Cómo se lee una factura

```
PDF o foto ──► equipo de la persona ─┬─ código QR       (jsQR)
                                     ├─ texto del PDF   (pdf.js)
                                     └─ OCR, solo si no hay texto (Tesseract, español)
                                              │ lo leído, sin el archivo
                                              ▼
                       base: compara los CUF, busca duplicados, repite las cuentas
                                              ▼
                       la persona revisa, corrige y registra
```

1. La lectura ocurre en el navegador. El archivo no sale del equipo para leerse; se guarda solo si el depósito ya recibe originales.
2. Los motores se sirven desde el propio panel (`public/lectura`, se copian al compilar). Se descargan solo al leer una factura; el OCR,
   solo si hace falta.
3. Lo que muestra la pantalla es una propuesta. La base (`gd_factura_registrar_leida`) vuelve a comparar y decide.
4. Cada lectura queda en la bitácora: método, motor, página, lo leído y la huella del archivo.

La dirección del QR nunca se abre. Solo se aceptan direcciones de `impuestos.gob.bo` y se leen sus parámetros.

## El CUF decide

| QR | Texto u OCR | Resultado |
|---|---|---|
| Se descifra | Igual | Registrada |
| Se descifra | No se lee | Registrada, con aviso: falta la segunda lectura |
| No se lee | Se descifra | Registrada, con aviso |
| Se lee | Texto distinto | Provisional, con los dos valores a la vista. Bloquea |
| Se descifra | OCR que no se descifra | Vale el QR: el OCR confunde letras |
| No se lee | No se lee | Provisional: el CUF se escribe y se comprueba a mano |
| QR de varias facturas | | La pantalla no la registra: una factura por archivo |

**Duplicados.** Se busca por NIT del emisor y CUF antes de mostrar el formulario y otra vez al registrar. Si está en un expediente que la
persona no puede ver, se le dice que existe, sin decir cuál.

## Qué se valida

| Dato | Regla | Si falla |
|---|---|---|
| Mercado | El CUF dice la clase de factura: sector 1, compra y venta; sector 3, comercial de exportación. Debe coincidir con el expediente | Bloquea |
| Renglón | cantidad × precio − descuento = importe | Bloquea; si cabe en el redondeo del precio impreso, avisa |
| Total | suma de renglones + gastos − descuento = total | Bloquea |
| Moneda | total en dólares × tipo de cambio = total en bolivianos | Bloquea; si falta un dato, avisa |
| Producto | Cada renglón se relaciona con un producto del ERP. Se sugiere el último usado para el mismo código y descripción | Avisa y no se cuenta en ventas |
| Unidad | Kilogramo y tonelada se convierten. Quintal, bolsa y otras: la persona dice cuántos kilos tienen | Avisa y no se cuenta en ventas |

Bloquear significa que no se puede validar la factura. Las cuentas se repiten si cambia la factura, su detalle o el mercado del expediente.

## Ventas nacionales y exportaciones

`/expedientes/ventas`, para Gerencia y Contabilidad. Son dos bloques que nunca se suman como venta. Los **kilos para la utilización**
muestran, por producto, el mercado nacional, la exportación y el total: las exportaciones entran ahí y solo ahí.

Una factura se cuenta si está validada, no está anulada, tiene fecha, y sus renglones tienen producto y kilos. Las demás aparecen aparte,
con el motivo. Los fletes no suman kilos ni se mezclan con la mercadería. Los importes son los fiscales, en su moneda; el precio
ministerial del CAIPJ no se guarda aquí. Las que faltan comprobar ante el SIN se cuentan y se avisa cuántas son.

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

**Propuesta: no contratar nada ahora.** Medir primero con facturas reales cuántas quedan sin leer. Si son pocas, se completan a mano. Si se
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
- El reporte de ventas del SIN no se carga todavía: falta una muestra.
- La fórmula de utilización no está calculada: falta confirmarla.

## Pruebas

`supabase/tests/604_gd_facturas_lineas.sql` y `apps/despacho/pruebas/gdLectura.test.ts`, con las facturas ficticias de
`facturasFicticias.ts`.
