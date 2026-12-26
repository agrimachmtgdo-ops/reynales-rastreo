# Operación de turno (etapa 02)

Formulario del jefe de turno de Yacuiba para las dos líneas: harina integral de soya extrusada y soya para leche. Todo nace **apagado**. Con los controles apagados, la tableta y las aprobaciones funcionan como antes.

## 1. Qué se reutiliza, qué se añade y qué falta

| Bloque | Reutilizado | Añadido | Pendiente |
| --- | --- | --- | --- |
| Turno | Apertura, equipo y horas, bitácora, cierre, aprobación | Cabecera con hora real, señal y registros sin confirmar; tres partes: Operación, Bitácora, Verificar y entregar | |
| Máquinas | Catálogo de equipos y causas; parada de la línea | Marcha de cada máquina: inicio, continúa, parada, reanudación, fin y entrega en marcha, con corrección y anulación con motivo | Las paradas por máquina no alimentan el OEE. Horómetros en pruebas, sin instalar |
| Mezcla | `registrar_evento_turno`, silos, lotes, método de consumo, fórmula aprobada | Incorporación con cantidad y método en una sola operación; proporciones y desviación | Las proporciones se muestran solo con horas y fórmula suficientes |
| Soya | Silo de alimentación confirmado y su cálculo | Nada: se muestra lo que ya existe | |
| HIS-EXT | Declaración con su registro | Aviso y control de aprobación | |
| Producto en proceso | `en_proceso_turno` y el balance | Al recibir y al entregar, por etapa, con método y procedencia | |
| Controles técnicos | | Catálogo con versiones, lecturas y rango de cada momento | Límites, frecuencias e instrumentos: los aprueban Producción y Calidad |
| Entrega y recepción | PIN del jefe | Entrega documentada, recepción por otra persona, continuidad del mismo responsable y ratificación | |
| Fotografías | Almacén de archivos | Reserva, subida y confirmación; esperan señal en el equipo | |
| Sin conexión | Cola de registros con identificador único | Cuenta que anotó, conflicto, aviso a la base de lo que falta enviar | Ver límites |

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

«Consumos y movimientos», en Verificar y entregar, compara cada registro con lo que movió en los libros. Los registros anteriores a un corte de inventario que llegan después no se duplican y figuran una vez entre los posteriores del conteo.

## 6. Sin conexión

| Situación | Comportamiento |
| --- | --- |
| Se pierde la señal | Queda «Guardado en este equipo» y sale solo al volver |
| Se reinicia el equipo | La cola y las fotografías siguen. El PIN nunca se guarda: se pide otra vez |
| La base guardó y la respuesta se perdió | El reenvío lleva el mismo identificador: no se repite |
| Dos pantallas envían lo mismo | Se guarda una vez |
| Entra otra cuenta | Lo ajeno espera a la cuenta que lo anotó; no se envía a nombre de otra |
| Quedan registros por enviar | La base lo sabe por tableta y lo muestra antes de cerrar |

**Límites.** Una tableta que nunca volvió a tener señal no puede avisar que tiene pendientes. Después de reiniciar sin señal, la pantalla del turno no abre hasta recuperarla, aunque lo guardado se conserva. Las firmas de entrega y recepción necesitan conexión porque el PIN se comprueba en la base.

## 7. Pruebas

- `supabase/tests/633_operacion_turno.sql`: permisos, ambas líneas, duplicados, relevo, continuidad, niveles A, B y C, corte de inventario.
- `supabase/tests/634_turno_simultaneo.sh`: dos conexiones a la vez.
- `apps/despacho/pruebas/operacionTurno.test.ts` y `colaPlanta.test.ts`.
- Recorrido en navegador con base ficticia. Las evidencias se entregan fuera del repositorio. Comprende recepción, marcha, mezcla, pérdida de señal, reinicio, respuesta perdida, dos pantallas a la vez, cambio de cuenta, fotografía, entrega, cierre, continuidad, ratificación y permisos por perfil, en las dos líneas.

## 8. Puesta en marcha (requiere autorización de Gerencia)

1. Copia previa y migración `20280810000100_operacion_turno.sql`. No cambia registros ni existencias.
2. Publicar el panel. Con todo apagado no hay cambios a la vista, salvo cuatro ajustes que rigen siempre: un silo de descartes ya no se ofrece como origen de consumo; lo que anotó una cuenta en la tableta no lo envía otra; la muestra de sacos informa su dispersión; y la sección de subproductos de leche cambia de título.
3. Encender `operacion_turno_v2` al comenzar un turno. Los niveles B y C solo avisan.
4. Después de unos días de observación, decidir `op_impide_cierre` y luego `op_impide_aprobacion`.
5. Producción y Calidad cargan los controles técnicos con su documento.

## 9. Reversión

1. Apagar `op_impide_aprobacion`, `op_impide_cierre` y `operacion_turno_v2`, en ese orden y con motivo. La pantalla vuelve a la anterior de inmediato. Suele bastar.
2. Volver a la publicación anterior del panel, si hace falta.
3. Solo si se decide retirar la estructura: `supabase/revertir/20280810000100_operacion_turno.sql`. Se niega a correr con algún control encendido y copia lo registrado al esquema `respaldos`. Los consumos hechos desde la mezcla son registros normales del turno: no se borran ni se devuelven.

Ensayo hecho en una copia: aplicar, probar, revertir, comparar la estructura y volver a aplicar.
