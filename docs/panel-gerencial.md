# Panel gerencial (Centro de control del Inicio, Yacuiba)

Pedido por Gerencia el 26/12/2026. Reúne en `/inicio` lo que ya calculan los módulos. **No tiene migraciones, no escribe en la base y viene apagado.**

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
- `produccion.ts`, `inventario.ts`, `comercial.ts`, `finanzas.ts`, `decisiones.ts`, `riesgos.ts`, `desempeno.ts`, `asistente.ts`: un archivo por área, sin base de datos.
- `panelServidor.ts`: lee solo las partes que la vista necesita. No refresca alarmas ni guarda nada.
- La bandeja es la misma de `/pendientes` (`Trabajo.tsx`), con filtros por responsable, prioridad, módulo y asignación. `/pendientes` no cambia.

## Permisos

Entra quien ya veía el centro de alarmas (administrador o gerencia: `vePendientes`). Los montos exigen además `veFinanzasErp`, y cada función de la base mantiene su propio control. Sin permiso, `/inicio` lleva a la pantalla de siempre y las descargas responden 403.

**Conteo físico.** Con un conteo abierto, quien puede contar (incluido el administrador) no ve saldos en ninguna vista, tabla, informe ni respuesta. Si no se puede saber si hay un conteo abierto, tampoco.

## Diccionario de indicadores

| Indicador | Fórmula | Fuente | Tipo de dato | Responsable del dato |
| --- | --- | --- | --- | --- |
| Ventas netas | Documentos vigentes − notas de crédito, por moneda. No suman las anuladas ni las facturas sin fecha comprobada | `erp_facturacion` | Según documentos | Administración financiera |
| Producción de harina | Horas de marcha × kg por hora | `resumen_produccion` | Estimado | Producción |
| Producción de soya para leche | Sacos declarados × peso nominal | `resumen_produccion` | Declarado | Producción |
| Harina envasada | Kilos pasados de silo a saco. **No suma** a la producción | `resumen_produccion` | Declarado | Producción |
| Rendimiento | Terminado ÷ soya consumida. Oculto si la línea es estimada, falta un cierre o hay turnos sin aprobar | `resumen_produccion` | Calculado | Producción |
| Soya consumida | Suma de consumos. Si se produjo más de lo que entró, se avisa que falta anotar | `resumen_produccion` | Declarado | Producción |
| Merma | Lo declarado como pérdida, sin HIS-EXT ni descarte | `resumen_produccion` | Declarado | Producción |
| Cumplimiento del plan | Producido ÷ plan, solo días cerrados con plan aprobado | `cumplimiento_plan` | Calculado | Producción |
| Disponible para la venta | Liberado en sacos sin reserva − lo asignado a compromisos, por producto base. El granel va aparte | `exi_existencias`, `exi_compromisos` | En libros | Almacén y Calidad |
| Ventas con producto asignado | (Reservado + asignado) ÷ lo que falta cargar | `exi_compromisos` (F05) | En libros | Comercial |
| Harina con ubicación incierta | Σ de lo que pasa la capacidad de cada silo, sin compensar con otro | `existencias_silos_harina` | En libros | Producción |
| Espacio libre neto, teórico | Capacidad − saldo en libros | `existencias_silos_harina` | Calculado | Producción |
| Espacio verificado | Solo silos con control físico vigente | `existencias_silos_harina` | Medido | Producción |
| Existencias comprobadas | Contado en 7 días ÷ libros | `confiabilidad_planta` | Medido | Producción y Almacén |
| Despachos | Peso de balanza; sin ticket, lo declarado | Despachos de planta | Medido o declarado | Despacho |
| Caja y bancos | Saldo de cuentas y cajas, por moneda | `erp_posicion` | En libros | Administración financiera |
| Cuentas por cobrar y por pagar | Saldo de documentos abiertos. Un cero con facturas o precios pendientes se muestra «Pendiente de registro» | Carteras de `carterasServidor` | Según documentos | Administración financiera |
| Liquidez proyectada | Saldo de hoy + cobros con fecha − egresos con fecha, a hoy, 7 y 30 días. Cada horizonte parte de hoy | `tes_prevision` | Calculado | Administración financiera |
| Margen bruto | Venta neta − costo. Una sola venta sin costo impide mostrarlo | Falta la fuente | — | Administración financiera |
| Avisos a tiempo | A tiempo ÷ exigibles | `alarmas_tiempos_detalle` | Calculado | Cada área |

Textos fijos cuando falta el dato: Pendiente de registro, Pendiente de validación, Información insuficiente, Sin respaldo. Nunca cero.

## Indicadores que piden una fuente nueva

1. **Margen por producto, cliente, pedido y mercado:** costos por mes aprobados y el producto de cada documento de venta en `erp_facturacion`.
2. **Costo por tonelada:** los mismos costos aprobados.
3. **Causa de los atrasos:** hoy sale del motivo escrito; conviene una lista (operador, sistema, sin turno, otra área).
4. **Plazo de los avisos:** la mayoría de los tipos de alarma no tiene plazo; por eso caen en «Sin plazo fijado».
5. **Peso real de la harina:** balanza o llenado medido, y horómetros puestos en servicio.

## Activar y revertir

1. Fusionar no cambia nada: el panel queda apagado.
2. Activar: en Netlify, solo en el sitio de Yacuiba, `NEXT_PUBLIC_PANEL_GERENCIAL=1` y volver a publicar.
3. Revertir: quitar la variable y volver a publicar. No hay datos ni migraciones que deshacer.
