# Centro de control de Inventarios y Calidad 01.03 (Panel gerencial, Yacuiba)

Autorizado por Gerencia el 26/12/2026 para desarrollo, vista previa con datos ficticios y PR en borrador. Ocupa `/inicio?vista=inventario`. Las otras siete vistas, el menú, los formularios de lotes, silos, Calidad y conteo no cambian. **Sin migraciones, sin escrituras y sin permisos nuevos.** Usa las piezas de las etapas 01.01 y 01.02.

## Qué hay

| Acceso | Qué responde | Pantallas existentes que abre |
| --- | --- | --- |
| Resumen | Cuatro cifras, qué resolver primero, capacidad de harina, preparación del conteo, respaldo y los seis saldos separados | Todas |
| Materiales | Autonomía con lo liberado, consumo de 7, 15 y 30 días, dónde está cada uno y qué no se registra todavía | Materia prima |
| Terminados | Lote por lote, con edad, vencimiento y filtros | Lotes |
| Silos | Capacidad, espacio en libros y proyectado, mapa por sectores | Silos |
| Calidad | Estados, cola de revisión, qué bloquea el ERP y qué solo avisa, tiempo de respuesta, entradas después de liberar | Lotes |
| Compromisos | Libre para ventas nuevas y demanda a 7, 15 y 30 días | Compromisos |
| Conteo | Qué dejar listo antes del corte, reglas de cada conteo, historial y una práctica que no guarda | Conteo oficial |
| Trazabilidad | Cadena de un lote en los dos sentidos, por código, proveedor o cliente, y cómo se sabe cada vínculo | Lotes |
| Valoración | Solo costos aprobados; antigüedad; lo demás «Sin base» | Costos por mes |
| Confianza | Controles que bloquean y casos conformes sobre exigibles, sin nota general | Lotes, Silos |

## Matriz de indicadores

Kg salvo que se diga. Hora de Bolivia. La autorización es la del panel (piloto en el servidor) más la que se indica. Todo se oculta con un conteo a ciegas.

| Indicador | Origen | Alcance y cálculo | Vigencia | Autorización extra |
| --- | --- | --- | --- | --- |
| Existencia en planta | `lotes_producidos` | Σ saldo de todos los lotes. Sin envases, repuestos ni lo que ya va en camiones | Al leer | — |
| Producto terminado | `exi_existencias` | Σ físico en libros, granel y sacos | Al leer | — |
| Libre para ventas nuevas | `exi_existencias`, `exi_compromisos` | En sacos, liberado y sin reserva − asignado a pedidos, por producto, nunca menos de cero | Al leer | — |
| Terminado sin liberar | `lotes_producidos` | En análisis, en producción, retenido, rechazado y en reproceso | Al leer | — |
| Contable | `lotes_producidos` | Σ saldo | Al leer | — |
| Físico contado | `confiabilidad_planta` | Σ del último control de cada ubicación, con su fecha; dice cuántas faltan | La de cada control | — |
| Estimado | Contable y turno abierto | Contable + máx(0, horas efectivas × ritmo − llenado ya anotado) | Al leer | — |
| Reservado, pendiente de Calidad, detenido, disponible | `exi_existencias`, lotes | Cada uno es otra pregunta: no se suman entre sí | Al leer | — |
| Espacio en libros y exceso | `silos`, lotes | Por silo: máx(0, capacidad − saldo) y máx(0, saldo − capacidad). Un exceso no se compensa con otro silo | Al leer | — |
| Tiempo hasta llenar | Espacio proyectado | Espacio ÷ (producción − envasado). Si sale tanto como entra: «Sin llenado neto» | Supuesto en pantalla | — |
| Autonomía | `movimientos_lote`, lotes | Liberado ÷ consumo diario de 7 días. Divide por los días que tienen registro | Al leer | — |
| Demanda a 7, 15 y 30 días | `exi_compromisos` | Acumulada; lo vencido entra en todas; una clase no cubre a otra | Al leer | — |
| Tiempo hasta liberar | `cambios_estado_lote` | Mediana de horas entre análisis y liberación | 30 días | — |
| Existencia con costo aprobado, % | `erp_lotes_soya`, `costos_cierre` | Kilos con costo ÷ kilos totales. Bolivianos y dólares, aparte | Al leer | Finanzas y `veCostoPlanta` |
| Dimensiones de confianza | Las anteriores y `cierres_dia_planta`, `conteos_silo` | Conformes sobre exigibles. Sin denominador: «Sin base» | 7 a 30 días | — |

## Reglas que no cambian

- Contable, físico, estimado, reservado, pendiente de Calidad y disponible son saldos distintos.
- Una lectura que falta no es cero. Cero contado con libros en cero es una coincidencia.
- La diferencia es físico menos libros, a la misma hora de corte. Sobrantes y faltantes se muestran por separado.
- Un material no reemplaza a otro, y una clase de grano tampoco.
- Un lote no se libera porque pase el tiempo. Lo que entra a un lote ya liberado se señala.
- «Bloqueado» solo se dice si el ERP lo impide de verdad; si no, «Solo avisa».
- No se inventan coordenadas, alias, tolerancias, plazos de compra ni costos.

## Qué es real, qué es una demostración y qué está pendiente

| Función | Estado |
| --- | --- |
| Saldos, ubicaciones, Calidad, compromisos, cadena de lotes, controles | Lee los registros del ERP |
| Producción del turno abierto | **Estimación** con el ritmo configurado; no es un saldo |
| Práctica del conteo | **Demostración** con un lote inventado; se borra al recargar |
| Índice de confiabilidad y su escala | **Propuesta**: se ven los casos, no una nota |
| Envases, repuestos, producto en proceso, punto de pedido | **Pendiente**: el ERP no los registra |
| Rotación, capital inmovilizado, costo de almacenar, margen | **Pendiente**: faltan costos aprobados y F8 |
| Conteo cíclico y extraordinario, aprobación final del conteo general | **Pendiente**: ver la propuesta |
| Liberación condicionada y versiones del certificado | **Pendiente**: hoy no existen |

## Conteo a ciegas

El servidor comprueba primero si hay un conteo abierto. Si lo hay, o si no se puede saber, no consulta lotes, movimientos, cadenas ni conteos anteriores, y ningún acceso, Excel o PDF lleva kilos. Vale para quien opera planta y para quien registra lotes. Este panel no abre, anota, termina ni corrige un conteo.

## Propuesta para después del primer inventario (sin instalar)

Una tabla de expedientes de conteo que solo agrega filas, con estos pasos: preparado, contado, conciliado, aprobado, terminado.

| Campo | Regla |
| --- | --- |
| `tipo`, `corte`, `alcance` | General, semanal, cíclico o extraordinario. El corte no se cambia después de abrir |
| `tolerancia` | La versión vigente al abrir, por tipo y producto. Sin versión: revisión manual |
| `lecturas` | Dos equipos distintos. La segunda no ve la primera. Si no coinciden, se conservan las dos |
| `movimientos_al_corte` | Los documentos que llevan la medición a la hora de corte |
| `causa`, `evidencia` | Obligatorias fuera de tolerancia |
| `preparo`, `aprobo` | Los pone el servidor. Quien contó o preparó no aprueba, y no se aprueba dos veces |

Un ajuste sería otro documento, con su respaldo y otra persona. Un conteo nunca cambia un saldo.

## Pruebas

`pruebas/inventariosPanel.test.ts`, 21 casos con datos inventados (`pruebas/apoyo/almacenFicticio.ts`): los 5.000 kg libres del diseño, carga ya descontada, reserva anulada, pedidos sin producto, exceso por silo, sin llenado neto, turno abierto sin doble cuenta, seis saldos, corte en los dos sentidos, movimientos repetidos y tardíos, tara, lectura faltante, libros en cero, dos equipos, revisor independiente, doble aprobación, vencimientos, estados de Calidad, monedas, permisos de costo, conteo a ciegas y solo lectura.

## Revertir

No hay datos ni estructura que deshacer: alcanza con reponer la publicación anterior, o quitar `NEXT_PUBLIC_PANEL_GERENCIAL` para volver al Inicio de siempre.
