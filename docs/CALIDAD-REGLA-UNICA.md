# Calidad: una sola regla para cargar y salir

Migración `20280825000100_calidad_regla_unica.sql`. No enciende controles ni cambia datos anteriores.

- **Regla.** `calidad__decide()` responde, para un lote y un viaje o venta local, si se impide y por qué. La usan todos los puntos de la tabla.
- **Control.** Hay uno solo: «Calidad obligatoria», en Existencias. `lotes_bloquear_no_liberado` queda como otro nombre del mismo valor y la pantalla de Lotes solo lo muestra. Si el anterior estuviera encendido al migrar, el control queda encendido y la migración avisa la diferencia: un camión pasa a admitir excepción de Gerencia.
- **Excepción.** Un viaje (o venta local) y un lote, 24 horas como máximo. La decide el Gerente General o quien tiene el perfil de gerencia: ser administrador no alcanza. Solo cubre la falta del dictamen. No la admiten un lote rechazado, vencido, en reproceso o con un requisito sanitario sin cumplir: los mismos que ya exige la liberación (informe del laboratorio, aflatoxinas en tres muestras, valores dentro de límite, rojo fenol, control físico, controles tras producción agregada o reproceso). La composición por tamaño es comercial y no cuenta. La inspección del camión y los documentos siguen con su propio control.

| Punto | Antes | Ahora |
|---|---|---|
| Carga de camión, lote de inventario | Dos controles; con el anterior encendido no valía la excepción | Un control; la excepción vale igual en todos los puntos |
| Lote escrito a mano, o su número corregido | Solo se miraba al escribirlo, no al corregirlo | La misma regla en los dos casos |
| Rechazado o en reproceso, control apagado | Según el punto, se podía cargar o salir con un aviso | Impedido siempre, en camión y en venta local |
| Venta local | Lo no liberado se impedía siempre, pero dejaba pedir una excepción que no servía con el control apagado | Lo no liberado se impide siempre; la excepción se pide y vale solo con el control encendido |
| Reserva | Solo sobre kilos liberados | Igual, con la misma lectura del estado |
| Retenido en parte | La pantalla podía decir «no se puede cargar» y la base aceptar lo liberado | Se carga lo liberado y no lo retenido; la pantalla dice lo mismo |
| Transbordo | La excepción dejaba de verse en el segundo camión | Sigue amparando esa carga mientras el lote no cambie; el conteo del operador sigue el control |
| Almacén, cierre de la carga | Control anterior | La misma regla |
| Portería, y viaje iniciado sin su marca | Otra comprobación, con textos distintos | La misma regla. Una salida que ya ocurrió se registra como irregular |
| Retenido y además vencido | «Retenido» en un punto y «vencido» en otro | Primero lo que no admite excepción: rechazado, en reproceso, vencido |

## Nadie libera su propia producción

Quien fue jefe de apertura o de cierre del turno, firmó o registró la producción o el envasado, o figura en el personal del turno, no libera, no dictamina y no autoriza la excepción de ese lote, tenga el cargo que tenga. Puede retenerlo. Rige para dictámenes nuevos; los anteriores siguen valiendo.

| Camino | Qué pasa |
|---|---|
| Liberar el lote, liberar una parte, reclasificar y liberar, resolver una parte retenida, dictamen de HIS-EXT, excepción de Gerencia | Se impide y se dice quién sí puede |
| Prueba de rojo fenol «Adecuado» de quien produjo | Levanta la retención; el lote vuelve a análisis, no a liberado |
| Sacos que heredan el dictamen de su silo | Lo heredan, salvo que lo haya dado quien los envasó: entonces los libera otra persona |
| Inventario inicial y apertura de materia prima o aditivos | Entran en análisis. Los libera una persona autorizada para Calidad que no sea quien los registró. Lo producido por la misma persona ese día no se registra así |

### Cuando falta vincular a alguien

Migración `20280829000200_produccion_propia_sin_vinculo.sql`. Si el sistema no puede comprobar que una persona es ajena al lote, no la deja liberar, dictaminar ni autorizar la excepción, y le dice por qué y quién sí puede:

| Situación | Quién no puede |
|---|---|
| En el lote trabajó alguien sin usuario vinculado, o el turno no tiene anotado su personal | Quien no tiene ficha de Personal con su usuario, sea cual sea su cargo |
| El turno no tiene anotado su personal | Tampoco quien trabaja en planta, aunque tenga ficha |
| El PIN de un jefe de turno no está en ninguna ficha | Nadie que no tenga su propio PIN vinculado |

- Los operarios no necesitan usuario: basta que figuren en el turno. Quien sí necesita ficha es quien libera o autoriza.
- La ficha, el usuario y el PIN de uno los vincula **otra** persona. Tampoco se retira uno mismo del personal de un turno ya entregado.
- Producción › Controles nombra a los jefes sin ficha o sin usuario, a quienes liberan o autorizan sin ficha y al personal de planta sin usuario.

Límites: vale lo anotado en el turno. Si una persona trabajó y nadie la anotó, pero sí se anotó a otras, el sistema no lo sabe. Los lotes registrados a mano, sin turno, solo reconocen a quien los registró. Los lotes, dictámenes y fichas anteriores no cambian.

## Reversión

`supabase/revertir/20280825000100_calidad_regla_unica.sql` deja las funciones como estaban y conserva excepciones, dictámenes, eventos y movimientos. Los dos nombres del control quedan con el mismo valor: si estaba encendido, para apagarlo hay que apagar los dos.

`supabase/revertir/20280829000200_produccion_propia_sin_vinculo.sql` se corre antes que esa. Un inventario inicial que quedó en análisis sigue en análisis.
