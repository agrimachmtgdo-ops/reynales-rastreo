# Acopio de maní · guía de uso (Planta Monteagudo)

Guía corta del acopio de maní en el panel (**Planta → Acopio de maní**). El acopio es un módulo: en Yacuiba está
apagado y no aparece; en una planta que acopia se prende y se configura como dice
[NUEVA-BASE.md](NUEVA-BASE.md#paso-10-revisar-los-módulos) («Lista para prender el acopio en una planta»).

El recorrido de un saco de maní es: **recepción → calidad → microlotes → aflatoxina → liquidación → pagos →
reportes**. Cada paso queda con quién y cuándo; nada se borra: lo que se corrige se anula con motivo.

## 1. Recepción (boleta)

**Quién:** almacén, producción o el administrador.

1. **Acopio de maní → Boletas → + Nueva boleta.** Elija el productor (o cárguelo antes en **Productores**, con la
   planilla CSV).
2. Pese los sacos en la báscula de plataforma: una o varias pesadas (bruto y sacos de cada una).
3. La tara es sacos × peso de un saco vacío de la configuración. Solo gerencia o el administrador escriben otro peso, y
   la boleta queda marcada «distinto de la configuración».
4. Guarde: la boleta sale con su número de talonario y se imprime en PDF.

Una boleta equivocada la anula gerencia o el administrador, con motivo (no se borra).

## 2. Calidad (muestra)

**Quién:** almacén, producción o el administrador.

Desde la boleta, **Registrar la calidad**: los rubros de la muestra (humedad, daño, impurezas…) y la distribución por
calibre (debe sumar 100 %, con la tolerancia de la configuración). Si un rubro pasa su **máximo para aceptar**, los
microlotes de esa boleta esperan laboratorio aunque la aflatoxina no sea obligatoria. Un análisis nuevo reemplaza al
anterior, que se conserva.

## 3. Microlotes

**Quién:** almacén, producción o el administrador.

La boleta se divide en microlotes (`ML-<boleta>-<n>`) con kg, calibre, destino y ubicación. Con aflatoxina obligatoria,
cada microlote nace **pendiente de laboratorio**; si no, nace **liberado** («Sin análisis de aflatoxina»).

## 4. Aflatoxina

**Quién registra el resultado:** almacén, producción o el administrador. **Quién decide un retenido:** gerencia o el
administrador.

- El resultado se compara con el **límite del destino** del microlote (total y, si el destino lo pide, B1). Manda el
  peor resultado de la muestra.
- Dentro del límite: el microlote queda **liberado**. Fuera: queda **retenido**, con su ubicación.
- Un retenido se **libera** (con «retener» u «otro precio», solo el administrador), **cambia de destino**, se
  **remuestrea** o se **rechaza**, siempre con motivo.

## 5. Liquidación

**Quién prepara:** producción, gerencia o el administrador. **Quién aprueba:** gerencia o el administrador.

1. **Liquidaciones → Nueva**: el productor y sus boletas. Se calcula cada microlote liberado con el **precio vigente de
   su calibre**, la reclasificación por calibre y los **descuentos por calidad** (Precios y reglas).
2. Revise los avisos (tipo de cambio viejo, microlote que cambió después de calcular…) y envíe a revisión.
3. Gerencia **aprueba**: nace la cuenta por pagar al productor (con vencimiento si hay plazo de pago).

## 6. Pagos a productores

**Quién registra:** tesorería o el administrador. **Quién anula:** gerencia o el administrador.

En **Pagos a productores**, el saldo de cada productor por moneda. Un **pago** se aplica al registrarlo a una o varias
liquidaciones; un **anticipo** queda a favor de la empresa hasta aplicarlo. La app registra los pagos: **no mueve
dinero**.

## 7. Reportes y tablero

**Acopio de maní → Reportes** (solo lectura). Filtros: período (hoy, 7 días, 30 días, este año o fechas a mano, hasta
800 días), productor, comunidad o zona y calibre. La pantalla muestra los resúmenes (calculados en la base sobre todas
las filas) y las primeras 300 filas del detalle; cada reporte baja en **Excel** (todas sus hojas, con todo el detalle) y en
**CSV** (el detalle, con «;» y decimales con coma). Un reporte de más de 100.000 filas no se baja: acote el período o
los filtros.

Con un **calibre** elegido, el acopio por período suma los **kg de los microlotes de ese calibre** (no el neto de la
boleta, que mezcla calibres) y lo dice en la cifra y en la columna. En las liquidaciones, cada descuento lleva su moneda
en el encabezado y el total de descuentos por kg va por moneda (no se suman Bs con USD).

| Reporte | Qué muestra | Lo ven |
|---|---|---|
| Acopio por período | Kg netos por día, semana, zona, municipio o productor; kg por calibre; detalle por boleta (las anuladas no suman). | Administrador, gerencia, almacén, producción |
| Calidad promedio | Cada rubro **ponderado por kg**, por productor y por zona, con cuántos **análisis** distintos valen. Cada microlote vale con su análisis o, si no tiene, con el de su boleta. | Administrador, gerencia, almacén, producción |
| Microlotes y aflatoxina | Microlotes por estado, resultado que manda, límite, dictamen, destino, ubicación; hoja de retenidos. | Administrador, gerencia, almacén, producción |
| Liquidaciones | Una fila por microlote con las columnas del libro de liquidaciones (peso líquido, % de cada rubro, P/U, descuentos, importe, T.C., estado) y totales por estado y moneda. | Administrador, gerencia, producción |
| Saldos a pagar | Saldo por productor y moneda, **antigüedad** (0–15, 16–30, 31–60, 61–90 y más de 90 días desde la aprobación), vencido y **vence esta semana**; anticipos a favor de la empresa. | Administrador, gerencia, producción, tesorería |
| Pagos a productores | Pagos y anticipos por período y medio, con lo aplicado a cada liquidación (los anulados no suman). | Administrador, gerencia, producción, tesorería |

La página **Boletas** muestra arriba el **tablero**: kg de hoy y de los últimos 7 días, microlotes que esperan
laboratorio, retenidos, liquidaciones en revisión y saldo a pagar por moneda (con vencidas). Cada cifra sale solo para
quien la puede ver. La parte del saldo a pagar sale también arriba de **Pagos a productores**, donde la ve tesorería
(que no entra a Boletas).

## Quién ve y hace qué

No hay un perfil «acopio»: los roles del acopio se cubren con los perfiles de siempre. La base manda (cada función se
niega a quien no corresponde); la tabla sale de `acopio_permisos()` en la base y de `permisosAcopio()` en el panel
(`apps/despacho/src/lib/acopioPermisos.ts`), y las pruebas comparan las dos con esta misma tabla.

| Rol del acopio | Perfil |
|---|---|
| Recepción (boletas, microlotes) | Almacén (o producción) |
| Calidad (muestra y aflatoxina) | Almacén (o producción) |
| Liquidación (prepara) | Producción |
| Aprobación, retenidos, precios, anulaciones | Gerencia |
| Pagos a productores | Tesorería |
| Configuración | Administrador |

| Acción | Admin. | Gerencia | Producción | Almacén | Tesorería |
|---|:-:|:-:|:-:|:-:|:-:|
| Ver boletas, calidad y microlotes | ✓ | ✓ | ✓ | ✓ | |
| Registrar boletas, calidad y aflatoxina | ✓ | | ✓ | ✓ | |
| Anular boletas | ✓ | ✓ | | | |
| Cargar productores | ✓ | ✓ | ✓ | | |
| Retener un microlote | ✓ | ✓ | ✓ | ✓ | |
| Decidir un retenido | ✓ | ✓ | | | |
| Corregir la calidad de un microlote ya liberado | ✓ | ✓ | | | |
| Liberar fuera de límite (retener u otro precio) | ✓ | | | | |
| Ver y preparar liquidaciones | ✓ | ✓ | ✓ | | |
| Aprobar liquidaciones y cambiar precios | ✓ | ✓ | | | |
| Ver saldos y pagos a productores | ✓ | ✓ | ✓ | | ✓ |
| Registrar pagos y anticipos | ✓ | | | | ✓ |
| Anular pagos | ✓ | ✓ | | | |
| Configurar el acopio | ✓ | | | | |
| Reportes de recepción, calidad y microlotes | ✓ | ✓ | ✓ | ✓ | |
| Reporte de liquidaciones | ✓ | ✓ | ✓ | | |
| Reportes de saldos y pagos | ✓ | ✓ | ✓ | | ✓ |

Logística, comercial y planta (turnos) no ven el acopio. Con varios perfiles, los permisos se suman. Con el módulo
apagado, nadie ve ni hace nada (tampoco el administrador).
