# Productos terminados (01.03-C)

Panel gerencial → Inventarios y Calidad → Terminados. Solo consulta: no libera, reserva, envasa, cuenta ni ajusta. Sin migraciones ni permisos nuevos.

## Dónde está cada cosa

- `repartoPT.ts`: el único reparto. Resumen, Terminados y Compromisos toman de `repartir` lo reservado, lo asignado, lo que falta envasar, lo que espera a Calidad y lo que falta producir.
- `terminadosInv.ts`: una fila por producto base, sus entregas, sitios, lotes, asuntos y `proyectar`.
- `rotacionPT.ts`: salidas netas, inventario medio y cobertura histórica.
- `tablasPT.ts`: cada tabla una sola vez, para la pantalla, la impresión y el Excel (`/inicio/excel/terminados`).
- `almacen.ts` e `inventariosServidor.ts`: la lectura. Con un conteo a ciegas, o sin saber si hay uno, no se consulta nada.

## Orden de la pantalla

Producto base del catálogo → clase exacta, si tiene → presentación → ubicación → lote. Todos los productos por defecto. Sacos y granel no son productos. Un producto sin saldo ni pedidos se busca en el catálogo.

## Reglas

- **Reparto.** Primero las reservas formales, con su lote. Después los pedidos definidos, por fecha, prioridad y número. Los pedidos sin clase o presentación van al final y solo como escenario. Un kilo está en un solo lugar.
- **Clases.** Solo sirve la clase pedida. C-1:C-2 y C-2:C-1 son distintas.
- **Libre.** Confirmado es lo que nadie puede reclamar. Lo que podría tomar un pedido sin especificar deja el libre en un rango, con su causa. No se suma el máximo de dos clases.
- **Despacho.** Asignado en libros no es despachable: pide análisis registrado, certificado emitido y conteo físico vigente. Lo que falta se nombra.
- **Fechas.** Si la fecha del pedido en el módulo de Existencias es la primera carga, el pedido se reparte por su cronograma. Si es el fin del plazo, se respeta esa fecha y se avisa lo que el cronograma pide antes. Lo ya cargado cubre las primeras entregas.
- **Plazos.** N días es hoy y los N−1 siguientes. Lo vencido va aparte y también se debe.
- **Producir.** Lo que falta después de envasar y de lo que libere Calidad. El plan no se resta de esa cifra: solo de lo que falta programar. Un pedido sin especificar no entra, porque no se sabe qué producir.
- **Envasar.** Solo lo liberado a granel. Bultos completos; el remanente queda a granel. El ERP no tiene capacidad de envasado: no se muestran horas ni brecha.
- **Calidad.** Pendiente de dictamen y liberado sin análisis visible son dos cifras. Dictamen, análisis, certificado, restricciones y vigencia van por separado.
- **Silos.** Uno por uno. El exceso de uno no se compensa con el espacio de otro. Una capacidad del catálogo se rotula de referencia.
- **Rotación.** Desde el día siguiente al inventario inicial, sin envasados ni traslados. Con menos de siete días no se calcula.
- **Supuestos.** Plazo, liberación parcial y aceptación viven en la dirección de la página. No se guardan ni cambian un pedido.

## Lo que el ERP todavía no tiene

- Capacidad de envasado y sus turnos.
- Cantidad que cubre un análisis.
- Hora de llegada de la producción planificada.
- Constancia de que un día sin salidas fue comprobado.
- Un umbral aprobado para llamar inmovilizado a un lote: se ordenan por días y no se clasifican.
- Capacidad de silos comprobada en planta.

El módulo de Existencias también le asigna producto a los pedidos sin especificar. Por eso allí el reparto puede diferir; la pantalla lo avisa.
