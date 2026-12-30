# Turnos · Etapa 02-B: corrección estructural

Migración `20280812000100_turnos_correccion_estructural.sql`. Cubre los puntos 1, 3, 4, 5, 8, 9, 13 y 18 de la matriz de mejoras de turnos HISE. **No mueve existencias, no recalcula turnos y no regulariza nada.** Todos los ejemplos son inventados.

## Qué cambia

| Punto | Antes | Después |
|---|---|---|
| 1 · Conciliación | Usaba el silo de soya fijo de la línea | Usa los silos que confirmó cada turno, cada uno con su propio saldo mínimo y máximo. Un rato sin silo confirmado va aparte y no se carga a ninguno |
| 3 · HIS-EXT al entregar | El turno se entregaba sin declararlo | El cierre pide la cantidad, «no se usó», una incidencia o una excepción autorizada (control `his_ext_al_entregar`). También con saldo cero en libros |
| 4 · Excepción | No existía | La pide quien entrega, con responsable, causa y plazo. La autoriza **otra persona** de Producción, Gerencia o administración con su propia cuenta. 12 h como máximo. Permite entregar; la aprobación sigue bloqueada |
| 5 · Saldo compartido | Dos turnos podían ver y pedir los mismos kilos | Se declara de a uno, con espera, y nadie declara más de lo que queda |
| 8 · Correcciones | Se corregía sin ver el efecto | Vista previa de materia prima, harina, lotes, envasado y despachos. Solo se registra lo mismo que se vio |
| 9 · Horas | Dos paradas que se cruzaban se restaban dos veces y nadie avisaba el exceso | Tiempo posible de cada extrusora = su tramo menos la unión de sus paradas y las de la línea. Si a una parada le falta su inicio o su fin, el resultado es provisional |
| 13 · Calidad | «Liberado» no decía quién | Distingue liberado por el sistema, liberado por alguien sin autorización de Calidad, dictamen de Calidad, dictamen posterior al uso y sin liberar. Producción anota incidencias, también en turnos aprobados; el dictamen de HIS-EXT es de las personas autorizadas |
| 18 · Trazabilidad | La constancia guardaba el silo fijo | Guarda silo, lote, kilos y dictamen de cada movimiento. Las constancias anteriores no se tocan: se señala cuando el silo no coincide |
| Indicadores | «Por aprobar» sumaba todo | Abiertos, por declarar y por aprobar van siempre separados: turnos, bandeja de aprobación, Inicio, Centro de Control y Confiabilidad |

## Ajustes de la auditoría

**1. Excepción con autorización autenticada.** Son dos constancias: la solicitud y la respuesta. No se escribe quién autoriza: es la cuenta de la sesión. No puede autorizar quien la pidió ni quien registró el turno. Las 12 horas son por turno y corren desde la primera autorización: pedir otra no las alarga. Una solicitud vencida no se autoriza y una excepción vencida deja de permitir la entrega. Se responde en «Bandeja de aprobación» o en la revisión del turno.

**2. Un solo criterio de fecha.** Un lote de HIS-EXT cuenta para un turno si ya figuraba al cerrarlo, o si se produjo ese día o antes y se cargó después. Lo disponible, lo que queda y el descuento miran los mismos lotes. Rige para los turnos abiertos desde que se aplica la migración (`configuracion.turnos_02b_desde`); los anteriores conservan su cuenta.

**3. Declarar con saldo cero.** Que en libros no haya HIS-EXT no dice si se usó. El turno responde «no se usó» o anota una incidencia; ninguna de las dos crea un consumo ni toca un lote. Un turno entregado con incidencia se aprueba con el motivo escrito de quien aprueba. Con el control encendido, sin respuesta no se entrega ni se aprueba.

**4. Paradas con inicio y fin.** En los turnos nuevos no se aceptan minutos sin horas. La parada que seguía abierta al cerrar recibe la hora del cierre y queda marcada, porque nadie la confirmó. Mientras falte una hora se dice cuál es, el tiempo posible figura como provisional, no se afirma un exceso y el sistema no calcula las horas de esa extrusora. La tolerancia sigue en 5 minutos.

**5. Incidencia y dictamen.** Producción anota la incidencia y puede retener un lote por precaución. «Apto», «no apto» y la liberación expresa de un lote de HIS-EXT son de las personas de `calidad_autorizados`, que designa el administrador. Nadie está autorizado al aplicar la migración, tampoco el administrador. El dictamen no mueve kilos. Alcanza **solo a HIS-EXT**: la liberación de harina, soya y demás lotes no cambia.

**6. Activación preparada.** Ver la guía de abajo. Los controles siguen apagados.

## Controles, los dos apagados

| Control | Efecto al encenderlo |
|---|---|
| `his_ext_al_entregar` | El turno no se entrega sin declarar HIS-EXT, anotar la incidencia o tener la excepción autorizada. Tampoco se aprueba sin esa respuesta |
| `horas_sobre_maximo` | No se aprueba un turno con más horas que las posibles (tolerancia: 5 min) o con paradas sin su inicio o su fin |

Rigen solo para los turnos que se abren después de encenderlos. Apagados, el sistema informa y no bloquea. Cambiar la tolerancia después no deja fuera a los turnos que ya estaban alcanzados.

## Guía para encenderlos

1. Aplicar la migración y publicar, con la autorización de Gerencia.
2. En «Controles de producción», autorizar a quien dictamina HIS-EXT.
3. Mirar «Antes de encender» bajo cada control: turnos en curso, cuentas que pueden autorizar (hacen falta dos), personas de Calidad, y cuántos turnos de los últimos 30 días habría detenido. Esa revisión solo lee.
4. Avisar a los jefes de turno y encender un control a la vez, con su motivo y entre dos turnos.
5. El primer turno alcanzado es el que se abra después. El que está en curso termina con las reglas anteriores.
6. Para volver atrás, apagar el control con su motivo: el efecto es inmediato y lo escrito se conserva.

## Lo que se reutiliza

`turno_silos_soya`, `his_ext__declarar`, `turno_revision_avances` (excepciones, incidencias y constancias), `alertas_rojas_turno_interna`, `controles_cierre_turno` y la vista previa que se deshace sola. Hay dos tablas nuevas, `calidad_autorizados` y `his_ext_dictamenes`, sin acceso directo.

La vista previa ejecuta la corrección real dentro de una subtransacción y la deshace siempre. Aplicar exige que el turno esté en corrección y que nada haya cambiado desde que se calculó.

Con un conteo físico abierto, quien opera la planta no ve los saldos por estas pantallas: el conteo sigue siendo a ciegas.

## Compatibilidad

Funciona con y sin la operación de turno (PR 583) y la cancelación de turnos (PR 585): las pruebas se corrieron sobre `main` y sobre `main` con el 583. Esta migración se aplicó primero: las otras dos van después, renumeradas como 20280813000100 (cancelar), 20280813000200 (operación) y 20280813000300 (lo que las une). Sin la migración, las pantallas siguen como estaban.

## Prueba y reversión

- `supabase/tests/640_turnos_correccion_estructural.sh BASE`: los ocho puntos, los seis ajustes y los permisos.
- `supabase/tests/641_his_ext_simultaneo.sh BASE`: dos turnos que declaran a la vez.
- `apps/despacho/pruebas/turnosCorreccion.test.ts`: textos y cuentas de las pantallas.
- `supabase/revertir/20280812000100_turnos_correccion_estructural.sql`: deja el esquema igual que antes. Pide apagar los controles primero y conserva las excepciones e incidencias ya escritas. Los dictámenes y las autorizaciones de Calidad pasan al esquema `respaldos`.

## Pendiente de decisión de Gerencia

1. Cuándo encender cada control.
2. Quiénes dictaminan el HIS-EXT. Hasta designarlos, ningún lote retenido de HIS-EXT se puede liberar.
3. Si la misma reserva se extiende después a la harina y a la soya.
