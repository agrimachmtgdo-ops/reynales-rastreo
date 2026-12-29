# Turnos · Etapa 02-B: corrección estructural

Migración `20280812000100_turnos_correccion_estructural.sql`. Cubre los puntos 1, 3, 4, 5, 8, 9, 13 y 18 de la matriz de mejoras de turnos HISE. **No mueve existencias, no recalcula turnos y no regulariza nada.** Todos los ejemplos son inventados.

## Qué cambia

| Punto | Antes | Después |
|---|---|---|
| 1 · Conciliación | Usaba el silo de soya fijo de la línea | Usa los silos que confirmó cada turno, cada uno con su propio saldo mínimo y máximo. Un rato sin silo confirmado va aparte y no se carga a ninguno |
| 3 · HIS-EXT al entregar | El turno se entregaba sin declararlo | El cierre pide la cantidad, «no se usó» o una excepción (control `his_ext_al_entregar`) |
| 4 · Excepción | No existía | Responsable, causa, plazo de hasta 72 h y quién la autoriza. Permite entregar; la aprobación sigue bloqueada |
| 5 · Saldo compartido | Dos turnos podían ver y pedir los mismos kilos | Se declara de a uno, con espera, y nadie declara más de lo que queda |
| 8 · Correcciones | Se corregía sin ver el efecto | Vista previa de materia prima, harina, lotes, envasado y despachos. Solo se registra lo mismo que se vio |
| 9 · Horas | Dos paradas que se cruzaban se restaban dos veces y nadie avisaba el exceso | Tiempo posible de cada extrusora = su tramo menos la unión de sus paradas y las de la línea |
| 13 · Calidad | «Liberado» no decía quién | Distingue liberado por el sistema, dictamen de Calidad, dictamen posterior al uso y sin liberar. Las incidencias se anotan también en turnos aprobados y no se borran |
| 18 · Trazabilidad | La constancia guardaba el silo fijo | Guarda silo, lote, kilos y dictamen de cada movimiento. Las constancias anteriores no se tocan: se señala cuando el silo no coincide |
| Indicadores | «Por aprobar» sumaba todo | Abiertos, por declarar y por aprobar van siempre separados: turnos, bandeja de aprobación, Inicio, Centro de Control y Confiabilidad |

## Controles, los dos apagados

| Control | Efecto al encenderlo |
|---|---|
| `his_ext_al_entregar` | El turno no se entrega sin declarar HIS-EXT o dejar la excepción |
| `horas_sobre_maximo` | No se aprueba un turno con más horas que las posibles (tolerancia: 5 min) |

Rigen solo para los turnos que se abren después de encenderlos. Apagados, el sistema informa y no bloquea.

## Lo que se reutiliza

`turno_silos_soya`, `his_ext__declarar`, `turno_revision_avances` (excepciones, incidencias y constancias), `alertas_rojas_turno_interna`, `controles_cierre_turno` y la vista previa que se deshace sola. No hay tablas nuevas.

La vista previa ejecuta la corrección real dentro de una subtransacción y la deshace siempre. Aplicar exige que el turno esté en corrección y que nada haya cambiado desde que se calculó.

Con un conteo físico abierto, quien opera la planta no ve los saldos por estas pantallas: el conteo sigue siendo a ciegas.

## Compatibilidad

Funciona con y sin la operación de turno (PR 583) y la cancelación de turnos (PR 585): las pruebas se corrieron sobre `main` y sobre `main` con el 583. Si se fusionan, el orden sugerido es 585, 583 y después este. Sin la migración, las pantallas siguen como estaban.

## Prueba y reversión

- `supabase/tests/640_turnos_correccion_estructural.sh BASE`: los ocho puntos y los permisos.
- `supabase/tests/641_his_ext_simultaneo.sh BASE`: dos turnos que declaran a la vez.
- `apps/despacho/pruebas/turnosCorreccion.test.ts`: textos y cuentas de las pantallas.
- `supabase/revertir/20280812000100_turnos_correccion_estructural.sql`: deja el esquema igual que antes. Pide apagar los controles primero y conserva las excepciones e incidencias ya escritas.

## Pendiente de decisión de Gerencia

1. Cuándo encender cada control.
2. Si la excepción necesita la aprobación previa de Producción o basta con anotar quién la autorizó.
3. El plazo máximo de 72 horas y la tolerancia de 5 minutos.
4. Quién anota las incidencias de Calidad: hoy lo hace quien opera la planta, porque Calidad no tiene un perfil propio.
5. El tope de HIS-EXT de un turno usa la fecha de producción del lote al calcular el saldo y la de creación al declarar. Se dejó así para no mover turnos anteriores.
