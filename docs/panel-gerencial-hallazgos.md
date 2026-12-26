# Panel gerencial: matriz de la revisión independiente

Una segunda lectura del código, hecha sin conocer las conclusiones de quien lo escribió, dejó 33 hallazgos el 26/12/2026: 6 graves, 16 medios y 11 menores. Aquí están todos, con su estado después de la tercera revisión.

**Estado:** 32 corregidos y 1 corregido en parte por decisión de diseño (m10). M5 y m11 se resolvieron juntos en la lectura del panel; las reglas de F05 no se tocaron.

La prueba es el nombre del caso en `apps/despacho/pruebas/panelGerencial.test.ts`. «Lectura» quiere decir que se comprobó leyendo el código o abriendo la pantalla, sin un caso automático propio.

## Graves

| N.º | Problema | Impacto | Corrección | Prueba de regresión | Estado |
| --- | --- | --- | --- | --- | --- |
| A1 | Con el conteo abierto, Pendientes mostraba el detalle de avisos de silo, que puede traer un saldo | Quien cuenta podía conocer el saldo antes de contar | El panel no dibuja el detalle mientras el conteo esté abierto o no se pueda saber | «conteo a ciegas: la bandeja del panel no dibuja el detalle…» (agregada en la tercera revisión) | Corregido |
| A2 | Producción y Soya comprada dejaban deducir saldos durante el conteo | Restando envasado y consumo se llegaba a la existencia | Se ocultan también envasado desde silo, consumos, balance, respaldo y lo recibido | «conteo a ciegas: con un conteo abierto no aparece ningún saldo…» | Corregido |
| A3 | Un período de más de 93 días dejaba Producción sin datos | «Año» no servía desde abril | Se lee por tramos de 90 días | «períodos largos: los tramos cubren todo el año…» (agregada en la tercera revisión) | Corregido |
| A4 | El balance de harina contaba dos veces lo envasado desde un silo que llenó otro turno | Salidas infladas y diferencias falsas | Solo sale directo lo que no pasó por un silo | «balance: lo que se envasa desde un silo no se cuenta dos veces…» | Corregido |
| A5 | Una reserva sobre un lote que Calidad detuvo figuraba lista en sacos | Un pedido en riesgo se veía cubierto | Pasa a «por liberar», con riesgo alto | «pedidos: una reserva sobre un lote que Calidad detuvo…» | Corregido |
| A6 | Una lectura fallida se mostraba como cero | Una deuda o un aviso podían parecer inexistentes | Dice «No se pudo leer», también en el asistente | «una lectura fallida no se muestra como cero…» | Corregido |

## Medios

| N.º | Problema | Impacto | Corrección | Prueba de regresión | Estado |
| --- | --- | --- | --- | --- | --- |
| M1 | Lo producido hoy de más se restaba del plan de los días siguientes | Pedidos «sin plan» falsos | Se resta solo del día en que se produjo | «pedidos: lo producido hoy de más…» | Corregido |
| M2 | El plan aprobado se contaba entero aunque hubiera una parada | Cobertura optimista | Se cuenta lo posible ese día | Lectura | Corregido |
| M3 | El faltante por fecha omitía productos sin planificar y juntaba lo lejano en un día | Faltantes invisibles o con fecha equivocada | Los lista en la nota y usa la fecha de cada entrega parcial | «faltante por fecha…» y «plazos…» | Corregido |
| M4 | El granel pedido a granel figuraba sin pedido | Se ofrecía producto ya comprometido | Se descuenta | «granel: lo vendido a granel no queda libre…» | Corregido |
| M5 | Un pedido sin presentación se descuenta siempre de los sacos | Lo disponible en sacos puede quedar por debajo de lo real | Lo disponible queda provisional mientras un pedido no tenga presentación; si hay granel sin asignar, esa parte figura «requiere envasado» | «pedidos sin presentación y en big bags: solo es inmediato lo que con seguridad está envasado» | Corregido |
| M6 | «Podría sumarse al liberar» incluía lo rechazado y lo vencido | Expectativa de venta falsa | Solo cuenta lo que Calidad puede liberar | «granel: … lo rechazado no se suma al liberar» | Corregido |
| M7 | «Por liberar» incluía lotes que Calidad ya detuvo, con otro criterio en otra tabla | Dos tablas se contradecían | Un solo criterio, el de F05, y el texto dice «Espera a Calidad»; el lote detenido se ve en el desglose | «inventario: el desglose y los lotes suman la existencia…» | Corregido |
| M8 | El balance dejaba afuera transferencias y producto en proceso | Diferencia inflada | Entran los dos | «balance: el total del período es la suma…» | Corregido |
| M9 | Cero en lugar de dato pendiente con un turno abierto o una factura por regularizar | Se leía como «no hubo» | «Pendiente de registro» o «Pendiente de validación» | «turnos: … ninguna celda inventa un cero» y «ventas netas…» | Corregido |
| M10 | El mensaje para el grupo de planta llevaba el inventario disponible | Llegaba a quienes cuentan | Al grupo nunca van existencias | «WhatsApp: a un grupo no van montos ni nombres…» | Corregido |
| M11 | El PDF perdía el signo menos | Una resta se leía como suma | Se escribe con guion | Lectura del archivo | Corregido |
| M12 | «Comprobada con conteo» no era del período | Una semana mostraba lo comprobado en meses | Solo cortes dentro del período | «respaldo: lo estimado no se muestra como pesado…» | Corregido |
| M13 | «Merma» incluía grano partido y lo que pasa a harina | Pérdida exagerada | Se llama «Merma y otros destinos» y dice qué incluye | «merma: HIS-EXT y descarte no se cuentan otra vez» | Corregido |
| M14 | Lecturas cortadas en mil filas sin avisar | Porcentajes mal calculados | Se leen todas las páginas o se dice que falló | Lectura | Corregido |
| M15 | Errores presentados como falta de registro | Se culpaba al registro por una falla del sistema | Distingue «No se pudo leer» de «Pendiente de registro» | «una lectura fallida no se muestra como cero ni como falta de registro» | Corregido |
| M16 | El filtro de período se enviaba solo al usar el teclado | No se podía recorrer la lista | Botón «Ver»; nada se envía solo | Lectura | Corregido |

## Menores

| N.º | Problema | Impacto | Corrección | Prueba de regresión | Estado |
| --- | --- | --- | --- | --- | --- |
| m1 | A igual fecha no se miraba la prioridad | El pedido urgente quedaba sin plan | Primero el urgente | «pedidos: … a igual fecha va primero el urgente» | Corregido |
| m2 | Los días de liberación salían solo de los productos planificados | Los demás parecían listos el mismo día | Salen del catálogo completo | «plan: de madrugada…» | Corregido en la tercera revisión |
| m3 | Entre las 00:00 y las 03:00, lo producido ayer se restaba del plan de hoy | Cobertura equivocada de madrugada | Se usa el día de planta | «plan: de madrugada…» | Corregido en la tercera revisión |
| m4 | La existencia del producto se repetía en cada lote de compra | Se podía sumar dos veces | Se escribe una sola vez | «soya comprada…» | Corregido |
| m5 | Un HIS-EXT de días anteriores caía en «Sin plazo fijado» | Un atraso no se veía | Está fuera de plazo, en las dos bandejas | «HIS-EXT: el turno de un día anterior…» | Corregido en la tercera revisión |
| m6 | Un día con ventas solo en dólares decía «Pendiente de registro» | Parecía faltar un dato | Muestra cero en bolivianos y lo explica; avisa el corte de 31 días | «avisos: un día con ventas solo en dólares…» | Corregido en la tercera revisión |
| m7 | El PDF omitía los gráficos sin decirlo | Informe incompleto | Salen como tabla | «informe: el Excel lleva las mismas cifras…» | Corregido |
| m8 | La etiqueta de las tarjetas tapaba su contenido al lector de pantalla | No se oía «provisional» | Se quitó | Lectura | Corregido |
| m9 | La raya dorada del plan y el foco tenían poco contraste | Difícil de ver | Raya en color de texto y foco institucional | Lectura | Corregido en la tercera revisión |
| m10 | Título de 24 px, un color suelto y pestañas propias | Diferencias con el estándar visual | Título y color corregidos. Las pestañas quedan: Gerencia aprobó ese diseño y en el celular son un selector | Lectura | Corregido en parte, por decisión de diseño |
| m11 | F05 no asigna granel de silo a pedidos en big bags | Figuran «por producir» aunque haya harina | El panel les asigna el granel que F05 no dio a nadie, una sola vez y por orden de fecha; F05 sigue igual | La misma prueba | Corregido |

## Además, en la tercera revisión

- El PDF de Producción fallaba entero con ciertos largos de página. La causa era el pie anclado abajo con el número de hoja; ahora se mide desde arriba, como en el contrato.
