# GD-03 Rev. 8 · Unidades, clases, correcciones operativas, fletes y anulaciones

Solo desarrollo y pruebas, con datos ficticios. No se aplicó nada en producción. El lector local de esta entrega es la **Rev. 8.1**.

## Qué resuelve

| Pedido | Cómo quedó |
|---|---|
| Una factura emitida con otra unidad | Una corrección para uso operativo, con siete estados. La factura no cambia y no se da por regularizada ante el SIN |
| Producto, materia prima, subproducto o servicio | La clase sale de `productos.tipo_material` del ERP. Lo que no está en el catálogo necesita una clase autorizada; un servicio se sugiere y se confirma |
| Servicios | Suman ingreso, no volumen vendido. Las toneladas procesadas van en un indicador aparte |
| Unidades | Tabla de equivalencias por producto y vigencia. Ninguna se supone |
| Fletes, seguros y gastos | Se cuentan una vez por factura, tenga los productos que tenga. Tipo de cambio impreso y calculado, por separado |
| Anulación sin CUF en el respaldo | Criterios auxiliares, solo si señalan una única factura que el SIN ya tiene anulada. Si no, la vincula una persona |
| Razones sociales | Se comparan sin acentos, puntuación ni espacios, y con la sigla de la sociedad. Cada nombre se conserva como vino |
| Alertas | Unidad, precio, cantidad, conversión sin respaldo, y factura contra pedido, lista de empaque, despacho y pesaje. Con límites que aprueba Gerencia. Avisan, no corrigen |

## De dónde salen los kilos

En este orden. El primero que existe gana, y siempre se guarda cuál fue, su factor y su respaldo.

1. Una corrección operativa autorizada.
2. Una unidad de peso: tonelada, kilo o gramo.
3. El peso que escribe la propia factura: «Quintal de 46 kg», o «240 bolsas de 50 kg» si 240 es la cantidad facturada.
4. Una equivalencia aprobada para ese producto y esa fecha, y después la general.
5. En el panel, los kilos que escribió una persona al registrar la factura: se usan y se avisa que no tienen respaldo.

Sin nada de eso, el renglón queda pendiente y no entra en ningún total de toneladas. La densidad de un litro es siempre de un producto.

## Correcciones operativas

`gd_correcciones` guarda por separado lo que dice la factura (`fiscal`), lo que leyó el programa (`leido`) y los kilos corregidos (`kg`), con motivo, respaldo,
quién la pidió, quién la revisó, quién la autorizó y cuándo.

| Estado | Pasa a | Quién |
|---|---|---|
| Detectada | Pendiente de revisión | Quien ve el expediente |
| Pendiente de revisión | Pendiente de autorización, o rechazada | Contabilidad o Gerencia |
| Pendiente de autorización | Aprobada, o rechazada | Gerencia |
| Corrección operativa aprobada | Regularización pendiente, o completada | Contabilidad o Gerencia |
| Regularización fiscal pendiente | Completada, con el documento que lo prueba | Contabilidad o Gerencia |

Una corrección no se reescribe ni se borra: se rechaza y se pide otra. El historial queda en `gd_eventos`. Si el detalle de la factura cambia después de pedirla, no se
puede aprobar sobre el renglón viejo.

## Anulaciones

El CUF completo e idéntico sigue siendo el criterio principal. Sin él hacen falta el número y otros dos datos iguales (fecha de emisión, sucursal con punto de venta,
comprador, razón social, importe), ninguno en contra, una sola factura posible y un solo respaldo posible. Vincular un respaldo no saca ninguna venta: eso depende del
estado de la factura en el SIN.

## Base de datos

`20280625000100_gd_correcciones.sql`, sobre GD-01 a GD-03.

- Tablas nuevas: `gd_parametros` y `gd_correcciones`, con seguridad por fila, sin borrado y con historial.
- Columna nueva: `gd_documentos.kg_neto`, el peso neto de una lista de empaque.
- Reemplaza `gd__kg_unidad`, `gd__ventas_juicio` y `gd__ventas_sumas`, que ahora usan los kilos operativos.
- No toca tablas de otros módulos. Lee `productos`, `pedidos`, `asignaciones` y `movimientos_lote`.

**Reversión:** `supabase/revertir/20280625000100_gd_correcciones.sql`. Se detiene si hay correcciones, parámetros o pesos guardados. La prueba comprueba que la estructura
queda idéntica a la anterior.

## Pruebas

- `supabase/tests/606_gd_correcciones.sql`: unidades, vigencias, clases, los siete estados, permisos, ventas por clase, fletes, alertas, fuentes, y que nada cambie en
  otros módulos.
- `apps/despacho/pruebas/gdCatalogo.test.ts`: lo mismo en el lector local, más anulaciones, nombres y el catálogo guardado.

## Límites

- En el equipo local no hay usuarios: los nombres de quien pide, revisa y autoriza son declarados. La autorización que vale es la del ERP.
- El catálogo del ERP todavía no distingue si un producto terminado es de soya o de maní: eso lo resuelve el catálogo del CAIPJ.
- Los rangos de precio y cantidad empiezan vacíos. Sin ellos no hay alertas de precio.
- Los rótulos de un respaldo de anulación real todavía no se conocen: `Rotulos_respaldos_anulacion.txt` los muestra sin sus datos.
