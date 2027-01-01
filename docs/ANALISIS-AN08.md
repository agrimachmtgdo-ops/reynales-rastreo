# Análisis · Planta Yacuiba (AN-08)

Seis vistas nativas según el prototipo aprobado AN-07. Se suman a lo ya publicado en `CALIDAD-OPERATIVA.md`: no sustituyen sus reglas.

| Vista | Ruta | Qué se hace |
|---|---|---|
| AN-01 Recepción | `/calidad/recepcion` | Evaluar una entrada que abrió Báscula. Una sola evaluación por origen |
| AN-02 Proceso | `/calidad/proceso` | Rojo fenol por extrusora según marcha declarada, selección de soya y desviaciones |
| AN-03 Producto terminado | `/calidad/terminado` | Humedad de planta, clasificación por pesos, cobertura, fracciones y dictamen |
| AN-04 Laboratorio y certificados | `/calidad/laboratorio` | Muestra, envío, informe con versiones, certificado |
| AN-05 Historial y trazabilidad | `/calidad/historial` | Expediente desde la recepción hasta el destino. Solo agrega notas |
| AN-06 Fichas técnicas | `/calidad/fichas` | Borrador, simulación, validación de Calidad y aprobación de Gerencia |

## Base de datos

Migración `20280903000100_analisis_an08.sql`, con reversión en `supabase/revertir` y pruebas `702` (reglas) y `703` (sesiones simultáneas y reversión con datos). **No está aplicada en producción.** Mientras no se aplique, las rutas anteriores siguen mostrando la pantalla de hoy y las dos nuevas lo avisan.

- No crea movimientos ni cambia saldos, lotes, dictámenes o archivos existentes. Al aplicarse solo escribe la versión 1 de cada ficha a partir de la plantilla vigente.
- Las tablas `ana_*` se leen con permiso y se escriben únicamente por función. La reversión deja en `respaldos` lo que se haya registrado.
- Lo liberado o entregado antes de la migración conserva su certificado.

## Reglas que aplica el servidor

- **Versión y evidencia.** Cada dictamen, fracción y emisión envía la versión del lote, su estado y la huella de la evidencia que se vio. Si algo cambió, se rechaza y se vuelve a revisar. Cada formulario lleva un `uid`: repetir el envío no duplica.
- **Cobertura.** Una muestra vale para la versión de lote con la que se tomó. Si entra producción, el dictamen y el certificado pierden vigencia y el lote vuelve a análisis.
- **Fracciones.** Solo físicamente separadas y documentadas. El dictamen parcial no libera el lote ni autoriza su carga completa.
- **Informe.** Es único por laboratorio y número, sin distinguir mayúsculas, espacios ni separadores. Puede respaldar varias muestras. Corregir crea otra versión y reevalúa solo las muestras de ese documento.
- **Retención.** Un resultado favorable no la levanta. La resuelve una persona autorizada, con motivo.
- **Certificado.** Se emite expresamente, con dictamen vigente y sin límites obligatorios pendientes. Sustituir o anular conserva el original.
- **Aptitud para un pedido.** La liberación general y el requisito de un cliente, contrato o destino son cosas distintas. La condición se escribe en la ficha y el servidor la vincula al registro real por identificador: cliente, destino, pedido o cotización. Solo rige con la ficha vigente. Un lote que la incumple, o que no tiene el informe, el respaldo o la cobertura vigente, no se reserva, aparta, carga, cierra ni sale para ese pedido, y el mensaje dice qué falta. El dictamen, el certificado y el saldo no cambian, y el lote sigue disponible para los demás pedidos. La reserva automática busca un lote apto. Preparación y carga muestra el lote con su motivo y sin sacos para tomar, así que «Distribuir sacos» tampoco lo propone. Los sacos embolsados desde silo responden por sus lotes de origen.
- **Alcance de la aptitud.** Comprueba reservas, preparación, carga, cierre, salida de Portería y notas de venta local, sin depender de ningún interruptor. En venta local rige por cliente: el destino de una nota es texto libre, así que una condición por destino no le aplica. El segundo tramo de un transbordo no se vuelve a evaluar.
- **Fichas.** Quien valida no aprueba. La versión nueva rige para registros nuevos; cada resultado guarda la suya.

## AN-08.1: consistencia y trazabilidad

Migración `20280904000100_analisis_an081.sql`, con reversión y prueba `704`. **No está aplicada en producción.** No crea tablas de negocio ni escribe en registros existentes: agrega consultas derivadas, sustituye textos de funciones y suma un control, `revision_despacho`, **apagado**.

- **Un solo expediente.** AN-01, AN-03, AN-04 y AN-05 leen la misma decisión de ingreso, la misma liberación y las mismas incidencias. Si dos fuentes se contradicen se muestra «Revisar origen» con ambas.
- **Estado y situación.** El estado registrado no cambia. Aparte se muestra la situación: liberado vigente, liberación histórica, revisión requerida, retenido o documental histórico, con su motivo.
- **Revisión antes del despacho.** Una liberación sin cobertura o evidencia suficiente pide revisión de Calidad. `ana_revisar_liberacion` la registra con motivo, para esa versión y esa evidencia. Lo que exige un análisis no se resuelve con una confirmación, y una retención no se levanta por esta vía. Con el control apagado avisa; encendido, se comprueba en reserva, carga, cierre, Portería y venta local.
- **Rojo fenol.** Un registro nuevo de un turno con extrusoras exige turno y extrusora en marcha declarada. La hora de toma la anota la persona; la del registro la pone el servidor. Lo histórico sin esos datos se muestra como faltante. Un registro tardío exige motivo según el plazo configurado. Una muestra sin marcha declarada se conserva, pero no cumple por sí sola el requisito: el lote queda «Por revisar», no se libera sin fundamento escrito y sus sacos no se liberan solos. Cuenta cuando Producción declara la marcha o Calidad revisa esa falta.
- **Consumos y balance.** Se separan pesado, declarado y estimado. El consumo de una jornada de soya se muestra una vez. Lo que no cuadra es «Diferencia pendiente de explicar», nunca merma.
- **Despachos.** Carga, cierre, viaje iniciado, salida de Portería y entrega son hechos distintos, cada uno con su hora. Una salida anterior al dictamen queda como incidencia aunque después haya certificado.
- **Envasado.** Un cruce de horario en el mismo silo se avisa como coincidencia. Si además coinciden los datos, pide comprobar si es el mismo registro repetido. Nada se anula desde Calidad.
- **Portería.** La búsqueda por placa agrega los pendientes de regularizar sin límite de fecha. Con el viaje iniciado solo se ofrece registrar la salida con su hora. AN-05, Portería y ventas locales leen la misma marca (`ana__evidencia_salida`): al confirmarse, la salida deja de estar pendiente y queda como antecedente con su hora y su registro. Lo entregado antes de que Portería marcara salidas es antecedente documental, no un pendiente.
- **Lotes agotados.** «Pendientes documentales históricos» los saca de la cola de existencias y los conserva en el historial. Si vuelve el saldo, vuelven a la cola.

Antes de encender `revision_despacho` conviene revisar las existencias que quedarían detenidas: la lista está en AN-05, «Más filtros», «Revisión requerida».

## Qué espera a Gerencia

- Límites de humedad y proteína de harina, y si la ficha lleva grasa. Sin ellos una ficha nueva no puede validarse.
- Personas autorizadas para rojo fenol, exigencia de arranque y parada, y control «Calidad operativa»: siguen apagados.
- Frecuencia de la selección de soya para leche. Mientras no exista, la vista dice «Sin plazo».
- Certificado del proveedor en ingredientes: el prototipo lo exige para aceptar en AN-01. La liberación de aditivos conserva la regla anterior.

## Estilo

`src/app/(panel)/calidad/an/analisis.css` reproduce las medidas de AN-07 y todo cuelga de `.an`: no alcanza a otras pantallas. Los anchos responden al contenedor, no a la ventana, porque el menú del ERP ocupa parte del ancho.
