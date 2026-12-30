# Productos terminados (01.03-C)

Panel gerencial → Inventarios y Calidad → Terminados. Solo consulta: no libera, reserva, envasa, cuenta ni ajusta. Sin migraciones ni permisos nuevos.

## Dónde está cada cosa

- `repartoPT.ts`: el único reparto. Resumen, Terminados y Compromisos toman de `repartir` lo reservado, lo asignado, lo que falta envasar, lo que espera a Calidad y lo que falta producir.
- `terminadosInv.ts`: una fila por producto base, sus entregas, sitios, lotes, asuntos y `proyectar`.
- `respaldoPT.ts`: qué respalda a un lote y qué documentos pide su salida.
- `cargasPT.ts`: qué camión cargado todavía no salió, qué salió con un lote sin liberar y qué no coincide entre las áreas.
- `planPT.ts`: el plan vigente contra cada entrega.
- `rotacionPT.ts`: salidas netas, inventario medio y cobertura histórica.
- `tablasPT.ts`: cada tabla una sola vez, para la pantalla, la impresión y el Excel (`/inicio/excel/terminados`).
- `almacen.ts` e `inventariosServidor.ts`: la lectura. Con un conteo a ciegas, o sin saber si hay uno, no se consulta nada.

## Orden de la pantalla

Producto base del catálogo → clase exacta, si tiene → presentación → ubicación → lote. Todos los productos por defecto. Sacos y granel no son productos. Un producto sin saldo ni pedidos se busca en el catálogo.

## Reglas

- **Reparto.** Primero las reservas formales, con su lote. Después los pedidos definidos, por fecha, prioridad y número. Los pedidos sin clase o presentación van al final y solo como escenario. Un kilo está en un solo lugar.
- **Clases.** Solo sirve la clase pedida. C-1:C-2 y C-2:C-1 son distintas.
- **Libre.** Confirmado es lo que nadie puede reclamar. Lo que podría tomar un pedido sin especificar deja el libre en un rango, con su causa. No se suma el máximo de dos clases.
- **Fechas.** Manda el cronograma vigente del pedido, entrega por entrega. El vencimiento contractual va en su propia columna y vale como fecha solo si el pedido no tiene cronograma. Cada camión descuenta la entrega a la que pertenece, una sola vez: una entrega cargada antes que otra no tapa a la que sigue pendiente. Lo que el pedido debe por encima de su cronograma queda «Sin fecha» y no entra en ningún plazo.
- **Alertas.** Una por pedido, fecha de entrega y área, con los kilos de esa entrega. La siguiente acción dice los kilos de su fecha y aparte los de las otras. Definir un pedido se hace una vez: van sus entregas que ya se deben y la próxima; las demás se nombran, sin sumarlas.
- **Despacho.** Dice «Por comprobar» mientras falte algo. Pide: conteo físico vigente, solo hasta lo contado, y el mismo saco no respalda a dos entregas; un análisis que cubra el último ingreso; el certificado, si el pedido lo exige; y los documentos de salida que pide su expediente. Es una lectura: no bloquea ni libera.
- **Cargado no es despachado.** Despachado es lo que tiene salida efectiva: la marca de Portería o, si falta, la hora en que el viaje figura en ruta; la pantalla separa lo marcado de lo que solo dice el viaje. Un viaje en ruta o entregado sin hora ni marca no prueba una salida física: va como «Salida sin comprobar», fuera de lo despachado, y siempre entre las inconsistencias. Un camión cargado sin salida sigue sujeto a Calidad y a los documentos de su expediente.
- **Sin duplicar.** Al cargar, el kilo ya se descontó del lote y del pedido. Lo cargado sin salida se nombra aparte: no se suma a los libros ni a la reserva, y no se resta otra vez de la demanda.
- **Despachado sin liberación.** Compara la hora de la salida con el estado que el lote tenía a esa hora, y dice si después se liberó. Si no hay hora ni marca, usa el estado de hoy y lo rotula así.
- **Inconsistencias.** Lo que Portería, Almacén y Calidad anotaron distinto va en su propio cuadro, con el área que lo aclara. No se corrige aquí. A lo que salió antes de la primera marca de Portería no se le reclama esa marca.
- **Respaldo de Calidad.** Análisis propio posterior al último ingreso; análisis propio que puede no cubrirlo; análisis de origen aceptado; análisis de origen por aceptar; y sin respaldo. El de origen vale solo con la cadena completa, vigente, y la aceptación expresa de Calidad.
- **Plazos.** N días es hoy y los N−1 siguientes. Lo vencido va aparte y también se debe.
- **Producir.** Lo que falta después de envasar y de lo que libere Calidad. Un pedido sin especificar no entra, porque no se sabe qué producir.
- **Plan.** Cubre una entrega solo si es del mismo producto, de la misma clase y de un día anterior. Lo del mismo día queda por confirmar, porque el plan no guarda la hora; lo posterior llega tarde; y lo que no dice la clase se nombra sin contarlo. Cada kilo del plan se usa una vez. La producción de hoy no se cuenta: una parte ya puede estar en el saldo.
- **Filtros.** Producto, clase, presentación, ubicación, Calidad, unidad y período viven en la dirección y viajan al Excel. Un cuadro que no cambia con un filtro lo dice en su nota. Un pedido que no dice su clase se queda en la lista, marcado.
- **Envasar.** Solo lo liberado a granel. Bultos completos; el remanente queda a granel. El ERP no tiene capacidad de envasado: no se muestran horas ni brecha.
- **Calidad.** Pendiente de dictamen y liberado sin análisis visible son dos cifras. Dictamen, análisis, certificado, restricciones y vigencia van por separado.
- **Silos.** Uno por uno. El exceso de uno no se compensa con el espacio de otro. Una capacidad del catálogo se rotula de referencia.
- **Rotación.** Desde el día siguiente al inventario inicial, sin envasados ni traslados. Con menos de siete días no se calcula.
- **Supuestos.** Plazo, liberación parcial y aceptación viven en la dirección de la página. No se guardan ni cambian un pedido.

## Lo que el ERP todavía no tiene

- Capacidad de envasado y sus turnos.
- Cantidad que cubre un análisis.
- La aceptación expresa de Calidad del análisis de un lote de origen: por eso esos lotes quedan «Por comprobar».
- La hora y la presentación de la producción planificada, y el tiempo de dictamen y de envasado.
- Constancia de que un día sin salidas fue comprobado.
- Un umbral aprobado para llamar inmovilizado a un lote: se ordenan por días y no se clasifican.
- Capacidad de silos comprobada en planta.

El módulo de Existencias también le asigna producto a los pedidos sin especificar. Por eso allí el reparto puede diferir; la pantalla lo avisa.
