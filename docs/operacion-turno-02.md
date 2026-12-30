# Operación de turno (etapa 02)

Formulario del jefe de turno de Yacuiba para las dos líneas: harina integral de soya extrusada y soya para leche. Todo nace **apagado**. Con los controles apagados, la tableta y las aprobaciones funcionan como antes.

## 1. Qué se reutiliza, qué se añade y qué falta

| Bloque | Reutilizado | Añadido | Pendiente |
| --- | --- | --- | --- |
| Turno | Apertura, equipo y horas, bitácora, cierre, aprobación | Franja fija con hora, máquinas, sincronización y lo crítico; cinco accesos: Operación, Registros, Control, Bitácora y Entrega; acciones frecuentes siempre a la vista | |
| Máquinas | Catálogo de equipos y causas; parada de la línea | Marcha de cada máquina: inicio, continúa, parada, reanudación, fin y entrega en marcha, con corrección y anulación con motivo | El Panel todavía no lee las paradas por máquina (ver 8). Horómetros en pruebas, sin instalar |
| Mezcla | `registrar_evento_turno`, silos, lotes, método de consumo, fórmula aprobada | Incorporación con cantidad y método en una sola operación; proporciones y desviación | Las proporciones se muestran solo con horas y fórmula suficientes |
| Soya | Silo de alimentación confirmado y su cálculo | Nada: se muestra lo que ya existe | |
| HIS-EXT | Declaración con su registro y protección de aprobación | Cuatro estados y saldo del silo aparte del consumo | |
| Producto en proceso | `en_proceso_turno` y el balance | Al recibir y al entregar, por etapa, con método y procedencia | |
| Controles técnicos | | Catálogo con versiones, lecturas y rango de cada momento | Límites, frecuencias e instrumentos: ver la [propuesta](operacion-turno-controles-propuesta.md) |
| Entrega y recepción | PIN del jefe | Entrega documentada, recepción por otra persona, continuidad del mismo responsable y ratificación | |
| Fotografías | Almacén de archivos | Reserva, subida y confirmación; esperan señal en el equipo | |
| Sin conexión | Cola de registros con identificador único | Cuenta, equipo, conflicto, aviso de lo que falta enviar y recuperación del turno tras reiniciar | Ver límites |

## 2. Matriz de controles

«Se justifica» quiere decir que una explicación escrita, con autor y hora, permite seguir. Si después cambia el dato, la justificación deja de valer.

| Nivel | Control | Cuándo falta | Harina | Leche | Se justifica |
| --- | --- | --- | --- | --- | --- |
| **B. Impide el cierre definitivo** | Horas posibles | Horas que no caben en el turno | Sí | Sí | No |
| | Firmas | Una firma registrada no es válida | Sí | Sí | No |
| | Registros enviados | Una tableta informó registros sin enviar | Sí | Sí | No. Un supervisor puede dejar de esperar un equipo perdido, con motivo |
| **C. Impide la aprobación** | HIS-EXT | Hay HIS-EXT por declarar | Sí | | No |
| | Silo de alimentación | Hay más de un silo posible y ninguno confirmado | Sí | | No |
| | Existencia del silo | El silo confirmado no alcanza | Sí | | No |
| | Registros anteriores al corte | Un consumo o merma de antes del corte del inventario espera regularización | Sí | Sí | No: se regulariza |
| | Consumos obligatorios | Un consumo sin método ni respaldo | Sí | Sí | No |
| | Cierre del día | Falta el cierre diario | | Sí | No |
| | Consumo del día | No fue medido | | Sí | Sí |
| | Diferencia de balance | Fuera de la tolerancia ya configurada | Sí | Sí | Sí |
| | Producto en proceso | Una etapa sin declarar o sin medir | Sí | Sí | Sí |
| **A. Advertencia** | Revisión de apertura, marcha sin anotar, fin de la marcha, horas distintas de la marcha, lectura fuera de rango, fotografía pendiente, entrega y recepción | Queda a la vista | Sí | Sí | No hace falta |

El borrador, la bitácora y la entrega documentada se conservan aunque un control impida cerrar.

Interruptores, todos apagados. Los enciende solo el administrador con `fijar_control_produccion(clave, activo, motivo)`:

| Clave | Efecto |
| --- | --- |
| `operacion_turno_v2` | Muestra las pantallas y permite registrar. Los niveles B y C solo avisan |
| `op_impide_cierre` | El nivel B impide cerrar los turnos abiertos **después** de encenderlo |
| `op_impide_aprobacion` | El nivel C impide aprobar los turnos abiertos **después** de encenderlo |

## 3. Matriz de permisos

No se cambian perfiles ni permisos existentes. La base decide; ocultar un botón no es el permiso.

| Acción | Planta | Producción | Gerencia | Administrador | Otros perfiles |
| --- | --- | --- | --- | --- | --- |
| Ver la operación del turno | Sí | Sí | Sí | Sí | No |
| Registrar marcha, ingrediente, en proceso, lecturas, revisión y fotografías | Sí | Sí | No | Sí | No |
| Corregir o anular con motivo | Sí | Sí | No | Sí | No |
| Entregar, recibir o declarar continuidad (con PIN del jefe) | Sí | Sí | No | Sí | No |
| Ratificar una continuidad que registró otra persona | No | Sí | Sí | Sí | No |
| Justificar un control | Sí | Sí | Sí | Sí | No |
| Dejar de esperar una tableta perdida | No | Sí | Sí | Sí | No |
| Continuar sin señal un turno abierto antes, en el mismo equipo y cuenta | Sí | Sí | No | Sí | No |
| Regularizar lo que llegó después de un corte, si lo envió otra persona | No | Sí | Sí | Sí | No |
| Configurar controles técnicos | No | Sí | Sí | Sí | No |
| Pantallas de supervisión | No | Sí | Sí | Sí | No |
| Encender o apagar los controles | No | No | No | Sí | No |

La cuenta de planta no recibe saldos de los silos en la mezcla. Con un conteo físico abierto nadie los recibe por aquí.

## 4. Matriz de campos

| Registro | Obligatorio | Opcional |
| --- | --- | --- |
| Marcha | Máquina, acción, hora real (o «ahora»); en la parada, causa y tipo | Nota |
| Corrección o anulación | Motivo. Se conserva el valor anterior | |
| Ingrediente | Ubicación, cantidad, método; sacos y big bags, unidades y peso; estimado o sin respaldo, fundamento | Lote (si no, el más antiguo), hora, quién lo incorporó |
| Producto en proceso | Etapa, momento y método: sin medir, medido, estimado con fundamento o vacío confirmado | Hora |
| Lectura técnica | Valor; fuera de rango, la acción tomada | Hora, nota |
| Entrega | Seis puntos del estado de la línea, máquinas que siguen en marcha, jefe y PIN | Hora, tareas pendientes con responsable |
| Recepción | Conforme o con observaciones, jefe distinto y PIN | |
| Continuidad | Motivo, hora real y PIN del mismo jefe; después, revisión del supervisor | |
| Fotografía | Asunto e imagen | Qué muestra |

## 5. Un kilo se registra una sola vez

| Hecho | Dónde se registra | Qué mueve existencias |
| --- | --- | --- |
| Ingrediente incorporado | Mezcla | Un consumo por identificador, del lote y ubicación indicados |
| Soya de alimentación | Nada que escribir: se calcula al cerrar | El asiento que ya existía, del silo confirmado |
| HIS-EXT | Su declaración de siempre | Esa declaración |
| Fórmula | Es una referencia | Nada |
| Marcha, producto en proceso, lecturas, revisión, relevo y fotografías | Sus secciones | Nada |
| Producción de harina | Cierre, con horas efectivas | El ingreso a silo que ya existía |
| Leche | Envasado del turno y cierre del día | Lo que ya existía |

«Consumos y movimientos», en Control, compara cada registro con lo que movió en los libros. Los registros anteriores a un corte de inventario que llegan después no se duplican y figuran una vez entre los posteriores del conteo.

## 6. Producción estimada por extrusora

Horas de marcha × capacidad nominal × factor operativo, máquina por máquina. La pantalla muestra también la capacidad efectiva, la hora real de inicio, las paradas y de dónde sale el factor: la configuración de la línea, un corte quincenal aprobado o un cierre de lote aprobado. La producción comprobada se conoce al envasar o al cerrar el lote del silo; no hay medición por extrusora.

**Los 10.228 kg de la simulación.** Dos extrusoras de 1.000 kg/h, factor 0,85 y 6 h 1 min de marcha cada una: 6,0167 h × 1.000 × 0,85 = 5.114 kg por extrusora, 10.228 kg en la línea. El turno se había abierto a las 11:02 y las máquinas venían en marcha desde las 11:00, hora en que las entregó el turno anterior. Por eso la marcha supera en 2 minutos al tiempo desde la apertura. La pantalla explica esa diferencia en cada máquina.

**Entre turnos.** El minuto de la entrega cierra la marcha de un turno y abre la del siguiente. La base rechaza que una máquina marche en dos turnos a la vez. En el ensayo, 11,5 h de una extrusora repartidas en dos turnos suman 11,5 h y 9.775 kg.

Al cerrar mandan las horas firmadas, con dos decimales. Por ese redondeo el asiento puede diferir en pocos kilos de la proyección.

## 7. HIS-EXT

| Estado | Cuándo | ¿Se puede aprobar? |
| --- | --- | --- |
| Pendiente de declaración | Nadie dijo si se usó, o falta decir si lo declarado es todo | No |
| Consumo confirmado | La cantidad declarada es todo lo usado | Sí |
| No se utilizó, confirmado | Una persona lo confirmó, con su nota | Sí |
| Consumo sin respaldo | Hay kilos sin método de medición | No |

Lo pendiente dice «Sin declarar», nunca 0 kg. El consumo del turno y el saldo del silo van en datos separados.

## 8. Paradas y desempeño

`op_turno_desempeno(turno)` reparte el tiempo observado en intervalos sin superposición. Cada minuto pertenece a una sola clase:

| Clase | Qué es |
| --- | --- |
| `marcha_completa_min` | Todas las máquinas en marcha |
| `parada_individual_min` | Una parada y otra en marcha |
| `parada_simultanea_min` | Dos o más paradas a la vez, cada una por su causa |
| `parada_total_min` | Parada registrada para toda la línea. Manda sobre las individuales |
| `sin_registro_min` | Falta la marcha de alguna máquina. No se cuenta como parada ni como marcha |

La suma es `observado_min`. Aparte informa `linea_detenida_min`, `capacidad_reducida_min` y su equivalente en minutos de línea completa. `oee.definitivo` es siempre falso y `oee.faltan` dice qué bases faltan.

**Contrato para el Panel Gerencial 01.02.** Versión 1, solo lectura. Este cambio no toca archivos del Panel. Mientras `operacion_turno_v2` esté apagado responde `{"activo": false}` y el Panel sigue con sus paradas actuales. El Panel no debe sumar `parada_total_min` a las paradas de línea que ya lee: son las mismas.

## 9. Sin conexión

| Situación | Comportamiento |
| --- | --- |
| Se pierde la señal | «Guardado en este dispositivo». Sale solo al volver |
| Hay señal y aún no salió | «Pendiente de sincronización» |
| La base lo recibió | «Confirmado por el servidor», con la hora de llegada |
| La base lo rechazó o hay otro registro | «Conflicto que requiere revisión», con el motivo |
| La base guardó y la respuesta se perdió | El reenvío lleva el mismo identificador: no se repite |
| Dos pantallas envían lo mismo | Se guarda una vez |
| Entra otra cuenta | Lo ajeno espera a la cuenta que lo anotó y la copia del turno se borra |
| Quedan registros por enviar | La base lo sabe por tableta y lo muestra antes de cerrar |

### Reinicio sin señal

Con señal y el turno abierto, la base da a esa cuenta, en ese equipo y para ese turno, un permiso con vencimiento: dos horas después del fin del turno, nunca más de 14 horas. El equipo guarda una copia mínima: línea, turno, máquinas, última marcha, causas de parada, ubicaciones y lotes de ingredientes. No guarda PIN, saldos, kilos ni nombres de personas.

Tras reiniciar sin señal, el turno se recupera si la sesión del equipo es de la misma cuenta y el permiso no venció. Se pueden anotar marcha y paradas, ingredientes y novedades. Las firmas, la entrega, la recepción, el cierre, el envasado y las aprobaciones siguen solo en línea. Al volver la señal, la base comprueba otra vez la cuenta, el equipo y el vencimiento de los registros de marcha e ingredientes.

| Alternativa | Qué comprueba | Riesgo o costo |
| --- | --- | --- |
| **A. Sesión del equipo y permiso con vencimiento** (hecha) | Que el equipo sigue con la sesión de esa cuenta | No comprueba quién sostiene la tableta. Se mitiga con bloqueo de pantalla y «No soy yo» |
| B. Huella, rostro o llave del equipo | Que está presente alguien registrado en ese equipo | Exige registrar a cada jefe en cada tableta y definir qué hacer si falla. Cambio de arquitectura |
| C. Aplicación propia o equipos administrados | Equipo cifrado y bloqueo a distancia | Mantenimiento de otra aplicación o contrato de administración |

B y C no se empezaron: amplían el alcance y necesitan decisión de Gerencia.

## 10. Corte del inventario

Un consumo o una merma anterior al corte que llega después, con la operación de turno encendida:

1. Se recibe y se guarda con su hora real, la hora en que se anotó, la de llegada, la cuenta y el equipo. No mueve existencias.
2. Mientras el conteo está abierto, supervisión ve que existe, sin cantidad, y nadie puede decidirlo. La pantalla del turno no muestra saldos.
3. Con el conteo cerrado, otra persona autorizada elige y explica: aplicarlo, porque no estaba en lo contado; dejarlo, porque ya estaba en lo contado; o descartarlo.
4. El conteo conciliado no cambia. La decisión queda con su autor, hora y motivo.

Ensayado con el reloj de la base puesto en el lunes 28/12/2026 a las 16:40 y a las 21:30, y corte a las 15:00 (`supabase/tests/636_corte_simulado.sh`).

**Si el lunes todo sigue apagado**, rige lo ya publicado: el registro tardío entra a libros con su hora real y el conteo lo lista entre los posteriores. La retención también depende de que el conteo esté abierto en el ERP. Envasado, transferencias y cierre siguen siempre ese camino.

## 11. Observaciones de la segunda revisión

| N.º | Pedido | Resultado |
| --- | --- | --- |
| 1 | Producción y horas por extrusora | Resuelto. Falta una medición por extrusora para comprobar cada una |
| 2 | HIS-EXT sin ambigüedad | Resuelto |
| 3 | Menos desplazamiento y accesos directos | Resuelto en 1366, 1024, 768 y 390 px |
| 4 | Recuperación sin conexión | Resuelto con la alternativa A. B y C esperan decisión |
| 5 | Alimentación de soya | Comprobado en solo lectura; detalle fuera del repositorio. Sin cambios en la lógica aprobada |
| 6 | Paradas y desempeño | Función y pantalla listas. La lectura desde el Panel es de la etapa 01.02 |
| 7 | Controles técnicos | [Propuesta](operacion-turno-controles-propuesta.md) sin límites. Espera a Producción y Calidad |
| 8 | Corte del inventario | Resuelto para consumos y mermas |

## 12. Integración con los demás cambios abiertos

| Cambio | Coincidencia | Qué hacer |
| --- | --- | --- |
| PR 585, cancelar un turno abierto por error | Cinco archivos compartidos: `planta/MarcoTurno.tsx`, `planta/[id]/page.tsx`, `produccion/turnos/[id]/page.tsx`, `run-local.sh` y `415_base_nueva.sh` | Unidos en una sola rama. Orden de migraciones, después de la corrección estructural ya aplicada (20280812000100): 20280813000100, 20280813000200 y 20280813000300. Se conservan «Cancelar turno» y «Registró» en la bitácora |
| | Un turno con marcha, relevo o ingredientes retenidos, pero sin eventos, se podría cancelar | Resuelto en 20280813000300: marcha y controles cuentan como registros; una entrega o continuidad firmada, un consumo retenido sin decidir o ya incluido en el conteo, y una tableta con registros sin enviar también lo impiden. El producto en proceso y la revisión de apertura quedan anulados con el motivo «Turno cancelado» |
| Corrección estructural (20280812000100) | Una hora parada anotada en la marcha figuraba como «sin marcha ni parada anotada», y un turno cancelado seguía pidiendo su excepción de HIS-EXT | Resuelto en 20280813000300: la parada declarada cuenta como tiempo parado, una sola vez aunque también esté en la bitácora, y los turnos cancelados salen de esas consultas |
| Panel Gerencial 01.02 y 01.03 (ya en main) | Ninguna | Esta rama ya los incluye |
| Panel 01.02-B | Lee `op_turno_desempeno`, sección 8 | Después de esta etapa, o con su lectura actual mientras siga apagada |

## 13. Límites que permanecen

- Una tableta que nunca volvió a tener señal no puede avisar que tiene pendientes.
- La recuperación comprueba la sesión del equipo, no a la persona.
- Las novedades recuperadas entran por el camino de siempre y no quedan marcadas como recuperadas.
- «Registrar», la pantalla publicada antes, aún muestra saldos a la planta durante un conteo. Cambiar ese permiso requiere autorización.
- El OEE sigue sin presentarse.
- Las firmas necesitan conexión porque el PIN se comprueba en la base.

## 14. Pruebas

- `supabase/tests/633_operacion_turno.sql`: permisos, ambas líneas, duplicados, relevo, continuidad, niveles A, B y C.
- `supabase/tests/634_turno_simultaneo.sh`: dos conexiones a la vez.
- `supabase/tests/636_operacion_turno_revision.sql`: factor, HIS-EXT, desempeño, silos, continuidad, recuperación, corte y permisos.
- `supabase/tests/636_corte_simulado.sh`: la misma prueba con el reloj del 28/12/2026.
- `apps/despacho/pruebas/operacionTurno.test.ts`, `copiaTurno.test.ts` y `colaPlanta.test.ts`.
- Recorrido en navegador con base ficticia, en las dos líneas. Las evidencias se entregan fuera del repositorio.

## 15. Puesta en marcha (requiere autorización de Gerencia)

1. Copia previa y migraciones `20280813000100_cancelar_turno.sql`, `20280813000200_operacion_turno.sql` y `20280813000300_cancelar_con_operacion.sql`, en ese orden y juntas. No cambian registros ni existencias.
2. Publicar el panel. Con todo apagado no hay cambios a la vista, salvo cinco ajustes que rigen siempre: la pantalla sin conexión habla de producción; un silo de descartes ya no se ofrece como origen de consumo; lo que anotó una cuenta en la tableta no lo envía otra; la muestra de sacos informa su dispersión; y la sección de subproductos de leche cambia de título.
3. Encender `operacion_turno_v2` al comenzar un turno, con el inventario físico terminado y ninguna tableta con registros pendientes. Los niveles B y C solo avisan. El interruptor vale para las dos líneas.
4. Después de unos días de observación, decidir `op_impide_cierre` y luego `op_impide_aprobacion`.
5. Producción y Calidad cargan los controles técnicos con su documento.

## 16. Reversión

1. Apagar `op_impide_aprobacion`, `op_impide_cierre` y `operacion_turno_v2`, en ese orden y con motivo. La pantalla vuelve a la anterior de inmediato. Suele bastar.
2. Volver a la publicación anterior del panel, si hace falta.
3. Solo si se decide retirar la estructura: primero `supabase/revertir/20280813000300_cancelar_con_operacion.sql` y después `supabase/revertir/20280813000200_operacion_turno.sql`. Se niega a correr con algún control encendido y copia lo registrado al esquema `respaldos`. Los consumos hechos desde la mezcla son registros normales del turno: no se borran ni se devuelven.

Ensayo hecho en una copia: aplicar, probar, revertir, comparar la estructura y volver a aplicar.
