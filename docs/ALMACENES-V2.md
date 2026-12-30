# Almacenes v2.0 (Yacuiba)

Cinco accesos de Almacenes: Existencias, Movimientos, Preparación y carga, Inventario físico y Kardex. Las rutas anteriores siguen abiertas. El menú los muestra en «Calidad y Almacenes» y, al unirse con el PR 607, en «Almacenes», separado de Calidad.

## Reglas

- **Un solo libro.** `movimientos_lote` es el único que cambia saldos. `alm_ubicaciones` dice en qué nave y sector está cada fila del libro. Ubicar, trasladar o recibir un envasado no cambia el saldo de ningún lote.
- **El módulo empieza con el primer sector.** Mientras nadie registre un sector, nada queda pendiente y los circuitos trabajan como antes. Lo anterior a ese momento aparece como «Ubicación por confirmar»; el sector no se supone.
- **Envasado.** Entra al libro al envasar, como hoy. Luego queda «En entrega» hasta que se recibe. Con entrega entre áreas confirma una persona distinta de quien entregó; el responsable único solo puede ser quien registró el envasado o quien tiene acceso al balance.
- **Diferencias.** Se ubica lo recibido y el resto sigue en entrega, con explicación obligatoria. No se genera ajuste.
- **Traslado.** Dos movimientos vinculados que suman cero. Se anula con contramovimientos; el original se conserva.
- **Carga.** La salida se descuenta una sola vez, en el circuito existente. Si el lote estaba en varios lugares, se pide el sector de origen después, sin detener la carga.
- **Método nominal.** Cuenta envases; no mide kilos, y así se muestra.
- **Conteo ciego.** Con un conteo abierto, Almacén y Logística no ven saldos en las pantallas ni en las descargas de lotes y existencias, y no registran operaciones de Almacenes. Vacío y sin contar son respuestas distintas. El cierre no se modifica.
- **Kardex.** Saldo inicial + entradas − salidas ± ajustes = saldo final. Si hay filtros parciales, su subtotal va aparte. Pantalla, Excel, PDF e impresión usan el mismo cálculo. El período se mide por la hora de registro en el libro; la hora real va al lado.

## Permisos

No se amplía ninguno. Consultan y registran quienes ya podían registrar lotes; consulta también quien ve el balance. Los sectores los registran quienes ven el balance.

| Perfil | Antes | Ahora | Pantallas del menú que pierde |
| --- | --- | --- | --- |
| Administrador, Gerencia, Producción, Almacén | Lotes, existencias, movimientos, carga | Lo mismo, agrupado en cinco accesos | Ninguna |
| Logística | Sin acceso en el menú; entra por dirección o enlace | Igual | Ninguna |
| Comercial, Tesorería, Portería, Planta | Sin acceso en el menú | Igual | Ninguna |

Se comparó cada perfil contra el menú de la rama principal: ninguno pierde enlaces.

| Función anterior | Dónde está |
| --- | --- |
| Lotes y existencias, nuevo lote, ficha, plantillas | Existencias › Lista de lotes |
| Existencias y reservas, por regularizar, vínculos, excepciones, trazabilidad | Existencias (secciones) |
| Movimientos de lotes, resumen, ajustes por aprobar | Kardex |
| Carga de exportación y carga local | Preparación y carga (dos pestañas, mismas pantallas) |
| Movimientos de expedientes (Almacén) | Preparación y carga |
| Conteo físico, reconteo, registros tardíos | Inventario físico, con enlace al detalle completo |

## Base de datos

Migración `20280901000100_almacenes_v2.sql`, con reversión exacta y pruebas 698 y 699. Agrega `alm_sectores`, `alm_operaciones`, `alm_ubicaciones`, `alm_parciales` y `alm_conteo_detalle`. No actualiza filas históricas. Sin la migración, las pantallas nuevas dicen «Esta función todavía no está habilitada» y el Kardex y la carga siguen como antes.

## Convivencia con el PR 607 (Calidad)

Archivos en común: `menu.ts`, `accesoPantallas.ts`, `lotes/[id]/page.tsx`, `matriz-visual.csv`, `run-local.sh` y `415_base_nueva.sh`. Se tocan zonas distintas. Se probó la unión en ambos órdenes: sin conflictos de texto, con las dos migraciones aplicadas en los dos órdenes y las pruebas 696 y 698 completas.

`componentes/CampoHora.tsx`, `campoHora.css`, `lib/hora24.ts` y su prueba son idénticos en los dos PR: las horas se escriben en 24 horas en cualquier equipo.

## Límites

- El traslado de granel entre silos queda fuera; sigue en sus pantallas.
- Con un conteo abierto, la carga aún muestra el saldo del lote que se elige, y `/lotes/ficha`, `/existencias/excepciones` y trazabilidad no se ocultan. La lectura directa de las tablas de lotes tampoco se restringe.
- Materiales de empaque e insumos auxiliares no tienen existencias en el ERP: se dice, no se muestra cero.
- No hay regla de compatibilidad de productos por sector.
- En el Kardex, quien no administra usuarios ve «Sin nombre» en registros ajenos anteriores: la tabla de usuarios ya lo limitaba así. Las operaciones de Almacenes sí muestran quién entregó y quién confirmó.

## Decisiones pendientes de Gerencia

1. Lista de naves y sectores.
2. Si Almacén debe seguir registrando ubicaciones durante un conteo.
3. Si la carga debe ocultar saldos durante un conteo.
4. Regla de productos por sector, si corresponde.
