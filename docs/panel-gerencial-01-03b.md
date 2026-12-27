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
- El extraído y los descartes se generan en planta: nunca se sugiere comprarlos.
- Los supuestos viven en la pantalla. No se guardan ni cambian parámetros.
- Exceso se señala desde 90 días de cobertura (`DIAS_EXCESO`), solo como referencia.

## Lo que el ERP todavía no tiene

Plazo de entrega, confirmación de arribos, capacidad útil comprobada, vínculo entre la orden de compra y el producto del catálogo, criticidad, cantidad que cubre un análisis y saldo de envases vacíos.
