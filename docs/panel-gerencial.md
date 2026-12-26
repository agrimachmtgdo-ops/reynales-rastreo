# Panel gerencial (Centro de control del Inicio, Yacuiba)

Pedido por Gerencia el 26/12/2026. Reúne en `/inicio` lo que ya calculan los módulos. **No tiene migraciones, no escribe en la base y viene apagado.**

El Resumen rediseñado (01.01) y el diagnóstico de cada indicador están en `docs/panel-gerencial-01-01.md`. La propuesta de casos, WhatsApp y asistente, en `docs/panel-gerencial-propuesta-casos.md`.

## Qué está hecho y qué no

| Estado | Qué |
| --- | --- |
| Implementado y probado con datos ficticios | Ocho vistas, filtros de período y comparación, decisiones, bandeja con más filtros, Excel, PDF, riesgos por reglas, desempeño, asistente por reglas, vista previa de WhatsApp |
| Simulado | Asistente (reglas fijas dentro del ERP, sin inteligencia artificial) y mensaje de WhatsApp (solo vista previa: no envía ni guarda) |
| Sin fuente todavía | Margen por producto, cliente, pedido y mercado; costo por tonelada; causa clasificada de los atrasos |
| No hecho | Fusión, publicación y activación |

## Arquitectura

```
/inicio (page.tsx) ─┐
/inicio/excel ──────┼─ leerPanel()  → lecturas que ya existen (RPC «stable»)
/inicio/pdf ────────┘       │
                            └─ lib/panel/*.ts  cuentas puras → secciones → pantalla, Excel, PDF y asistente
```

- `lib/panel/modelo.ts`: la forma común de un indicador (valor o motivo de la falta, tipo de dato, fuente, fecha del dato, enlace). La pantalla, el Excel, el PDF y el asistente reciben las **mismas** secciones: sus totales no pueden ser distintos.
- `lib/panel/periodo.ts`: día, semana desde el lunes, quincena calendario, mes, año y rango; tramo anterior de los mismos días.
- `produccion.ts`, `balance.ts`, `inventario.ts`, `cobertura.ts`, `comercial.ts`, `finanzas.ts`, `decisiones.ts`, `riesgos.ts`, `desempeno.ts`, `asistente.ts`: un archivo por área, sin base de datos.
- `panelServidor.ts`: lee solo las partes que la vista necesita. No refresca alarmas ni guarda nada.
- La bandeja es la misma de `/pendientes` (`Trabajo.tsx`), con filtros por responsable, prioridad, módulo y asignación. `/pendientes` queda exactamente como estaba: lo que el panel lee distinto (HIS-EXT de días anteriores fuera de plazo, «sin factura registrada», lista sin tope) solo ocurre con `panel: true`.

## Permisos

Entra quien ya veía el centro de alarmas (administrador o gerencia: `vePendientes`) y además está en la lista del piloto. Los montos exigen además `veFinanzasErp`, y cada función de la base mantiene su propio control. Sin permiso, `/inicio` lleva a la pantalla de siempre y las descargas responden 403.

**Conteo físico.** Con un conteo abierto, quien puede contar (incluido el administrador) no ve saldos en ninguna vista, tabla, informe ni respuesta. Tampoco ve lo que permite deducirlos: consumos, entradas, envasado, HIS-EXT, balance, soya recibida ni el detalle de los avisos. Si no se puede saber si hay un conteo abierto, tampoco. El mensaje para un grupo nunca lleva existencias. **Fuera del panel**, el Tablero, `/existencias` y `/pendientes` siguen como hoy.

## Diccionario de indicadores

| Indicador | Fórmula | Fuente | Tipo de dato | Responsable del dato |
| --- | --- | --- | --- | --- |
| Ventas netas | Documentos vigentes − notas de crédito, por moneda. No suman las anuladas ni las facturas sin fecha comprobada | `erp_facturacion` | Según documentos | Administración financiera |
| Producción de harina | Horas de marcha × kg por hora | `resumen_produccion` | Estimado | Producción |
| Producción de soya para leche | Sacos declarados × peso nominal | `resumen_produccion` | Declarado | Producción |
| Harina envasada | Kilos pasados de silo a saco. **No suma** a la producción | `resumen_produccion` | Declarado | Producción |
| Rendimiento aparente | Todo lo que salió ÷ todo lo que entró, cuando el consumo se estimó a partir de lo producido (receta o cierre igualado). Repite ese supuesto: no es un rendimiento industrial comprobado ni evalúa al personal | `eventos_turno` | Estimado, por validar | Producción |
| Rendimiento | Terminado ÷ soya consumida, solo con consumo anotado aparte. Oculto si la línea es estimada, falta un cierre o hay turnos sin aprobar | `resumen_produccion` | Calculado | Producción |
| Todo lo que entró | Soya + aditivos + HIS-EXT que vuelve. Si el total falta, no se lo reemplaza por la soya sola | `resumen_produccion`, `eventos_turno` | Declarado, estimado o mixto | Producción |
| Soya consumida | Solo la soya: es una parte de lo que entra y no se compara con la producción | `resumen_produccion`, `eventos_turno` | Declarado, estimado o mixto | Producción |
| Diferencia del balance | Entra − sale, con el producto que quedó en la línea donde se anotó, y solo días con entradas. Provisional mientras falte algo; nunca se llama consumo faltante | `eventos_turno`, `en_proceso_turno` | Calculado | Producción |
| Merma y otros destinos | Pérdidas, grano partido y lo que pasa a harina, sin HIS-EXT ni descarte | `resumen_produccion` | Declarado | Producción |
| Cumplimiento del plan | Producido ÷ plan, solo días cerrados con plan aprobado | `cumplimiento_plan` | Calculado | Producción |
| Inventario disponible | Liberado en sacos sin reserva − lo asignado a compromisos, por producto base. El granel va aparte | `exi_existencias`, `exi_compromisos` | En libros | Almacén y Calidad |
| Pedidos con producto en sacos | (Reservado + asignado en sacos) ÷ lo que falta cargar. El resto se reparte en requiere envasado, pendiente de Calidad y producción futura con y sin plan. Provisional si un pedido no tiene presentación | `exi_compromisos` (F05) | En libros | Comercial |
| Harina con ubicación incierta | Σ de lo que pasa la capacidad de cada silo, sin compensar con otro | `existencias_silos_harina` | En libros | Producción |
| Espacio libre neto, teórico | Capacidad − saldo en libros | `existencias_silos_harina` | Calculado | Producción |
| Espacio verificado | Solo silos con control físico vigente | `existencias_silos_harina` | Medido | Producción |
| Existencias comprobadas | Contado en 7 días ÷ libros | `confiabilidad_planta` | Medido | Producción y Almacén |
| Despachos | Peso de balanza; sin ticket, lo declarado | Despachos de planta | Medido o declarado | Despacho |
| Caja y bancos | Saldo de cuentas y cajas, por moneda | `erp_posicion` | En libros | Administración financiera |
| Cuentas por cobrar y por pagar | Saldo de documentos abiertos. Un cero con facturas o precios pendientes se muestra «Pendiente de registro» | Carteras de `carterasServidor` | Según documentos | Administración financiera |
| Por cobrar en Cobranzas, módulo histórico | Saldo exigible de ese módulo, sin sumarlo a Cuentas por cobrar | `cuotas_cxc` | Según documentos, por conciliar | Administración financiera |
| Obligaciones pendientes de valorización | Kilos de soya recibidos sin precio. No es costo cero ni deuda inexistente | `erp_posicion` | Según documentos | Compras y Administración financiera |
| Liquidez proyectada | Saldo de hoy + cobros con fecha − egresos con fecha, a hoy, 7 y 30 días. Cada horizonte parte de hoy | `tes_prevision` | Calculado | Administración financiera |
| Margen bruto | Venta neta − costo. Una sola venta sin costo impide mostrarlo | Falta la fuente | — | Administración financiera |
| Avisos a tiempo | A tiempo ÷ exigibles | `alarmas_tiempos_detalle` | Calculado | Cada área |

## Segunda revisión (26/12/2026)

**Orden del resumen:** encabezado, ocho indicadores, cinco decisiones, ventas y producción, inventarios y autonomía, liquidez y obligaciones, confiabilidad, desempeño. Las explicaciones, fuentes y fechas van en «Estado de la información», cerrado; lo que no se pudo leer y el conteo abierto quedan a la vista.

**Corrección de la primera entrega.** El panel comparaba la producción de harina solo con la soya y decía que faltaba anotar consumo. Era un error: a la harina también entran aditivos y HIS-EXT. `balance.ts` cuenta todos los insumos por línea, día y turno, y lista lo que falta para dejar de ser provisional.

**Producto en sacos no es lo mismo que por producir.** `cobertura.ts` separa, para cada pedido: en sacos, por envasar, por liberar, en el plan aprobado y sin plan. El plan es una proyección. Reglas de riesgo alto: vencido, algo fuera del plan, plan que libera el mismo día de la entrega o después, o entrega en dos días con producto por liberar o envasar.

**La cuenta de lo disponible** está completa en pantalla: total − sin liberar − en carga − reservado − granel por envasar − asignado. Los estados de cada lote son excluyentes (`exi__lotes`) y F05 reparte cada lote una vez.

**Dos cifras de producción.** El Tablero suma turnos; Cumplimiento del plan suma lotes. Si no coinciden, Producción muestra las dos.

**A quién le toca.** Cada pendiente dice «Asignado a usted», «Dirigido a Gerencia» o «Tarea del área».

**Revisión independiente (26/12/2026).** Se corrigieron: envasado desde silo contado dos veces si lo llenó otro turno; reservas sobre lotes detenidos que figuraban listas; fugas indirectas durante el conteo; períodos de más de 93 días sin datos; lecturas fallidas mostradas como cero; producción de hoy descontada del plan de mañana; granel vendido a granel que figuraba libre; signo menos perdido en el PDF.

Textos fijos cuando falta el dato: Pendiente de registro, Pendiente de validación, Información insuficiente, Sin respaldo. Nunca cero.

### Revisión en navegador

Las ocho vistas se abrieron en Chrome a 1366, 1024, 768 y 390 px con datos inventados. Ninguna se desborda. En el celular solo se desplaza la barra de vistas, y deja a la vista la elegida. Se corrigió:

- Las tablas de ocho o más columnas cortaban palabras y fechas. Desde 1100 px hacia abajo se leen como fichas.
- Las columnas de las decisiones no coincidían de un renglón a otro.
- Si fallaba la lectura de la soya sin precio, Cuentas por pagar mostraba cero. Ahora dice «No se pudo leer». Lo mismo con Cuentas por cobrar y los camiones sin factura.
- Si no se podía leer el plan, los kilos por producir figuraban como «fuera del plan». Ahora se avisa que no se pudo comprobar.

Para esto último se hizo fallar cada lectura, una por una, y se buscaron ceros nuevos en las vistas que la usan.

## Tercera revisión (26/12/2026)

**Cómo se obtuvo cada cantidad.** `formaConsumo` clasifica cada consumo: pesado, anotado por el turno, calculado con la receta, aproximado, o igualado a la salida en el cierre del día. Si una cifra junta varias formas dice «Mixto» y cuánto hay de cada una, igual en pantalla, Excel, PDF y asistente. Un insumo que nadie anotó dice «Nada anotado», no cero.

| Etiqueta | Quiere decir |
| --- | --- |
| Comprobado | Pesado o contado |
| Declarado | Lo anotó una persona |
| Estimado | Lo calculó el sistema con una receta, horas o una resta |
| Mixto | Tiene partes de distinto origen, que se detallan |
| … · pendiente de validación | Falta aprobar, cerrar o registrar algo |

**Un balance que cuadra exacto no comprueba nada** si el consumo salió de la receta o se igualó a la salida. El panel lo dice y no llama merma a la diferencia.

**Plazos de los pedidos.** Se separan el plazo final del pedido, la próxima entrega parcial y lo atrasado, que es solo lo que ya debía estar cargado. «Faltante por fecha» tiene cuatro columnas: con los sacos liberados, si además se envasa el granel, si además libera Calidad y si además se cumple el plan.

**Facturas.** Que falte el registro no prueba que no se emitió. Los estados se precisaron en la verificación final.

**Piloto por persona.** Hacen falta tres llaves: el panel prendido, el permiso que ya existía y estar en `PANEL_GERENCIAL_PILOTO`. La lista la lee solo el servidor, con la identidad que confirma el servidor de sesiones. Vacía o mal escrita, no entra nadie. `leerPanel` exige el resultado de esa comprobación, así que pantalla, Excel, PDF, informes, asistente y enlaces directos pasan por la misma puerta. No cambia ningún permiso.

**Pendientes.** El panel y la bandeja miran los mismos 7 días. En el panel se puede ampliar a 30, 90 o todos, y queda rotulado. Los asuntos de producto llevan aparte qué contener ahora y el plazo para resolver.

**Lecturas.** Cada vista pide solo lo que muestra y una misma consulta se hace una vez por página (`lecturaUnica`, por persona y por página: nada se guarda ni se comparte). El resumen bajó de 73 a 56 consultas. La cabecera sale enseguida y las cifras llegan cuando responde la base; la más lenta es `confiabilidad_planta`.

**Hallazgos de la revisión independiente:** [matriz completa](panel-gerencial-hallazgos.md).

## Verificación final (26/12/2026)

**Rendimiento aparente.** Si el consumo salió de lo producido (receta o cierre igualado a la salida), dividir una cosa por la otra devuelve el mismo supuesto. Esa cifra se llama «Rendimiento aparente», queda por validar y no entra en Desempeño. Vale también para la soya para leche. Con el conteo abierto se oculta: junto a la producción revela el consumo.

**Cobertura, junto con Planificación (F05).** Cuatro situaciones: disponible inmediatamente, requiere envasado, pendiente de Calidad y producción futura (en el plan o sin plan). F05 no cambia: ni pedidos ni reservas. El panel lee con prudencia los dos casos que F05 deja abiertos:

| Caso | Qué hace F05 | Qué muestra el panel |
| --- | --- | --- |
| Pedido sin presentación | Le asigna lo que haya, sacos o granel | Si hay granel sin asignar, esa parte «requiere envasado». Lo disponible queda provisional hasta definir la presentación |
| Pedido en big bags | No mira la harina de los silos: figura por producir | El granel que nadie tiene asignado figura «requiere envasado», y el que espera a Calidad, «pendiente de Calidad» |

Ningún kilo se asigna dos veces: el granel que F05 ya dio a las ventas en sacos o a granel se resta antes.

**Facturas.** Cinco estados: documento tributario registrado; archivo adjunto, sin verificar; solo número anotado; por verificar; pendiente de emisión. El listado camión por camión señala un número usado con dos clientes y un archivo que dice ser de otra factura. Solo señala.

**Por cobrar en dos registros.** Cobranzas (histórico) guarda facturas que Cuentas por cobrar no tiene. El panel las muestra aparte, sin sumarlas, hasta que Finanzas las concilie.

**Pendientes históricos.** Lo vencido entra siempre, sea del día que sea. «Todos, sin límite» quita el tope hacia adelante. La pestaña «Historial» muestra los avisos resueltos y pospuestos desde el primero, de a cien.

**Panel apagado: sin cambios en lo demás.** Se comparó la versión publicada con esta rama, con la misma base ficticia: `/`, `/pendientes`, el centro de alarmas y el ingreso con cinco perfiles, y otras nueve pantallas con administrador. El contenido y las lecturas a la base son iguales. `/inicio` lleva a la pantalla de siempre y sus descargas responden 403.

## Indicadores que piden una fuente nueva

1. **Margen por producto, cliente, pedido y mercado:** costos por mes aprobados y el producto de cada documento de venta en `erp_facturacion`.
2. **Costo por tonelada:** los mismos costos aprobados.
3. **Causa de los atrasos:** hoy sale del motivo escrito; conviene una lista (operador, sistema, sin turno, otra área).
4. **Plazo de los avisos:** la mayoría de los tipos de alarma no tiene plazo; por eso caen en «Sin plazo fijado».
5. **Peso real de la harina:** balanza o llenado medido, y horómetros puestos en servicio.

## Activar y revertir

Cada paso necesita la autorización expresa de Gerencia. Una no incluye la siguiente.

**Antes de activar**

- [ ] Conteo físico cerrado, con sus diferencias aprobadas o explicadas y sin otro conteo abierto.
- [ ] Copia de la versión publicada identificada (para volver a ella).
- [ ] Pruebas y revisión automática aprobadas en la última versión de la rama.

**Activar**

1. Fusionar deja el panel apagado: ninguna pantalla cambia. Netlify compila la rama principal con cada fusión. La publicación de Yacuiba figura bloqueada en la versión actual (26/12/2026): mientras siga así, fusionar no publica. Comprobarlo antes de fusionar, porque sin ese bloqueo la fusión publica sola. Monteagudo usa otra rama y no cambia.
2. Activar: en Netlify, solo en el sitio de Yacuiba, `NEXT_PUBLIC_PANEL_GERENCIAL=1` y `PANEL_GERENCIAL_PILOTO` con el identificador de cada persona del piloto, separados por comas. Las dos van en la configuración del sitio, no en `netlify.toml`: lo que está en ese archivo no llega al servidor que atiende las páginas. Después, volver a publicar: el interruptor se lee al compilar.
3. Comprobar con la persona del piloto que entra, y con otra cuenta de Gerencia y una de planta que no.

**Revertir**

1. Rápido, a una persona: borrar su identificador de `PANEL_GERENCIAL_PILOTO` y volver a publicar.
2. Completo: quitar `NEXT_PUBLIC_PANEL_GERENCIAL` y volver a publicar, o restaurar en Netlify la publicación anterior.
3. Definitivo: revertir la fusión. No hay datos ni migraciones que deshacer.

Se revierte sin consultar si aparece un saldo con un conteo abierto, si entra alguien fuera de la lista o si una cifra no coincide con su pantalla de origen.
