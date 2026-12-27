# Materiales y abastecimiento (01.03-B)

Panel gerencial → Inventarios y Calidad → Materiales. Solo consulta: no compra, libera, declara, cuenta ni ajusta. Sin migraciones.

## De dónde sale cada cifra

- Saldos, restringido, comprometido, utilizable, consumo de 30 días y fechas: la instantánea del Resumen (`resumenInv.ts`). No se recalculan.
- `abastoServidor.ts` lee lo propio de esta pestaña dentro de `leerAlmacen`: no se consulta nada con un conteo a ciegas ni cuando no se sabe si hay uno.
- `materialesInv.ts` arma una fila por producto; `escenariosInv.ts` proyecta; `tablasMat.ts` define cada tabla una sola vez para la pantalla, el CSV, el Excel y el PDF.

## Reglas que conviene recordar

- Las ventanas de 7, 15, 30, 60 y 90 días terminan ayer. Dividen por los días que el registro cubre y dicen cuántos no tienen registro.
- Los kilos por tonelada usan la producción de los mismos turnos o días con consumo. Una línea que anota por día no se reparte entre turnos.
- La proyección empieza mañana. Con y sin ingresos usan los mismos días. Un arribo programado no se cuenta solo.
- Sin stock de seguridad se muestra el mínimo para no quedar en falta, dicho así. Sin plazo de entrega no hay fecha límite. Una propuesta de stock de seguridad pide 30 días de registro o tres plazos completos.
- Lo que falta declarar entre la soya y el extraído es una sola cantidad: `repartir` da el rango de cada uno.
- El extraído y los descartes se generan en planta: no llevan precio, capital, fecha de pedido ni acceso a Compras. Su tabla (`internos`) muestra generado, consumido, déficit y sustitución autorizada.
- Los supuestos viven en la pantalla. No se guardan ni cambian parámetros.
- Exceso se señala desde 90 días de cobertura (`DIAS_EXCESO`), solo como referencia.

## Corrección 01.03-B.1

- **Aptitud.** Libros, restringido por Calidad y utilizable no cambian. Lo utilizable se reparte en confirmado para producir y por validar. Confirmado pide las dos cosas: uso autorizado en una línea y un dictamen (el lote liberado por una persona de Calidad, o todas sus recepciones aceptadas). Un estado puesto por el sistema o una aceptación con condición no confirman. Lo comprometido se descuenta de lo confirmado.
- **Días.** Calendario es la ventana. Válido es un día en que el material se usó, su línea registró consumo de algo, o hubo una parada declarada de día completo. El resto queda sin registro y no vale cero. La cobertura es un rango: consumo entre días calendario y consumo entre días válidos. Las alertas usan el extremo más corto. El Resumen muestra el mismo rango, porque sale de `ritmoInsumo`.
- **Proveedores.** Participación: sobre lo recibido. Aceptación: sobre lo dictaminado al recibir. Dependencia: sobre lo aceptado.
- **Órdenes.** Una línea pertenece a un producto solo si la recepción de planta que la cumplió es de ese único producto (`oc_recepciones` → `recepciones_planta`). El proveedor o el texto no alcanzan. Lo demás va a la tabla `sin-clasificar`.
- **Consumo por tonelada.** Un consumo en un turno o día sin producción queda fuera de kg/t, mezcla y desvío, y se lista en `excepciones` con su impacto. Sigue contando en el consumo total y en la cobertura.
- **Tabla principal.** Una fila por producto con los once datos que pidió Gerencia. Sin plazo de entrega, precio o consumo, la celda dice qué falta.
- **Valor por antigüedad.** Solo con costo respaldado. La masa sin costo se muestra aparte, como pendiente de valorar.

### Observaciones de la auditoría sobre el PR 594

- **Dos escenarios.** `dosEscenarios` (`escenariosInv.ts`) hace la misma cuenta con dos saldos iniciales: lo confirmado para producir (necesidad de contingencia) y todo lo utilizable (necesidad mínima condicionada, si Calidad libera lo pendiente). Lo retenido no entra en ninguno. Los supuestos de la pantalla parten de lo confirmado. La diferencia no se recomienda como compra: antes va la decisión de Calidad. `Insumo.firme` lleva las mismas fechas al Resumen.
- **Prioridad.** Con consumo registrado y menos de un día confirmado (`sinConfirmar`), el asunto «Riesgo inmediato» va primero. Si no se pudo leer Calidad, las líneas o lo comprometido (`Aptitud.comprobado` en falso), se dice que no se pudo comprobar: no es un cero.
- **Proveedores.** Cada línea de orden se cumple con sus propias entregas (`completaEl`). El plazo hasta la recepción termina cuando la línea llegó completa; el plazo hasta poder usarlo, cuando Calidad la dejó disponible completa: manda la última decisión de una persona sobre el lote y, si no hay, la aceptación al recibir. La fecha acordada es una por orden. El precio propio sale de la compra aprobada de ese proveedor o, si no hay, de su orden firmada; el precio de otro se muestra como referencia general.
- **Consumo desconocido.** Con días sin registro se dice «Sin consumo registrado» y cuántos días están pendientes de comprobación. Cero solo se muestra cuando todos los días están comprobados.

- **Liberación mínima.** `liberacionDe` (`escenariosInv.ts`) dice cuánto de lo pendiente tiene que liberar Calidad para no comprar: lo que a lo confirmado le falta para cubrir cada día y mantener el stock de seguridad, con los arribos que se hayan elegido. No es todo lo pendiente. La fecha límite es la de una compra: el primer día que se incumple. `pasos` lleva los kilos acumulados por fecha. Si lo pendiente no alcanza, el mínimo es todo lo pendiente y se dice cuánto faltaría comprar. La compra con una liberación parcial vuelve a proyectar los días con esos kilos; sin un dato escrito, usa la mitad del mínimo. Con días sin registro, cada cifra va en rango.

### Dependencias de la base de datos (no incluidas: requieren migración y autorización)

- `oc_lineas` no guarda el producto del catálogo. Hasta tenerlo, una orden sin recepción de planta queda sin clasificar.
- No hay dónde registrar: confirmación de un arribo, plazo de entrega por material, sustitución o equivalencia aprobada fuera de una fórmula, y destino y cantidad que cubre un dictamen.

## Lo que el ERP todavía no tiene

Plazo de entrega, confirmación de arribos, capacidad útil comprobada, vínculo entre la orden de compra y el producto del catálogo, criticidad, cantidad que cubre un análisis y saldo de envases vacíos.
