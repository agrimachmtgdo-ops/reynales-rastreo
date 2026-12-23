# Gestión documental comercial · GD-01 y GD-02

GD-01: base privada (tablas, permisos, depósito, versiones, duplicados y bitácora). GD-02: expedientes y pantallas, al final de este
documento. **El módulo nace apagado.** Este repositorio es público: aquí no van documentos reales, nombres de clientes, importes ni credenciales.

## Quién es dueño de cada dato

| Dato | Dueño | Qué hace este módulo |
|---|---|---|
| Factura del SIN: CUF, fecha, importe fiscal | **Gestión documental** | La guarda con su archivo |
| Deuda, cobros y saldos | **Finanzas** | Solo la señala con un vínculo único |
| Carga, existencias y salida física | **Almacén y Despacho** | Solo la lee |
| Precio de referencia ministerial (CAIPJ) | Tabla propia en CA-01, con vigencia y respaldo | No lo guarda ni lo mezcla con el fiscal |

El módulo no escribe en tablas ajenas, no les agrega claves foráneas ni disparadores y no llama a sus funciones de emisión,
cobro, pago o carga. Los enlaces se guardan como tipo + id, igual que `fin_ambitos` (F2), y se comprueban al enlazar.

## Tablas

| Tabla | Regla principal |
|---|---|
| `gd_expedientes` | Puede existir sin cliente, pedido, misión ni registro financiero |
| `gd_documentos` | De un expediente o corporativo. Lo que junta datos de toda la empresa es siempre reservado |
| `gd_versiones` | No se cambia ni se borra. Huella SHA-256 y motivo desde la segunda versión |
| `gd_facturas` | Única por **NIT del emisor + CUF comprobado**. El número repetido solo avisa. Sin CUF comprobado queda provisional |
| `gd_vinculos` | Una factura del SIN ↔ una factura financiera, con su estado. Quitar un vínculo lo deja en el historial |
| `gd_observaciones` | Lo que falta o no cuadra, con responsable. El contenido no se reescribe ni se borra: solo se cierra, una vez |
| `gd_eventos` | Bitácora que solo admite agregar |

## Identidad fiscal: NIT del emisor + CUF

El CUF es el campo «CÓD. AUTORIZACIÓN» de la factura. No es un texto cualquiera: lleva dentro el NIT del emisor, la fecha y hora, la
sucursal, el número y el punto de venta, con un dígito verificador, y al final el código de control del CUFD. `gd__cuf_leer` lo
descifra con el algoritmo que publica el SIN y el sistema compara cada dato con lo leído o escrito. Solo si todo coincide la
factura queda **registrada**; si algo falla queda **provisional**, sin CUF, y nadie la valida ni la enlaza.

| Inconsistencia | Regla | Efecto |
|---|---|---|
| No hay CUF | `factura_sin_cuf` | Crítica |
| El CUF no se descifra (incompleto, mal leído, de otra modalidad) | `cuf_no_comprobado` | Crítica |
| Falta el NIT del emisor o el número | `identidad_incompleta` | Crítica |
| El NIT, el número, la fecha, la sucursal o el punto de venta no son los del CUF | `nit_`, `numero_`, `fecha_`, `sucursal_distinta_cuf` | Crítica |
| Otra factura tiene los mismos datos y solo cambia el final del CUF | `posible_misma_factura` | Crítica |
| Finanzas tiene otro CUF; o no lo tiene y su número es otro | `identidad_distinta_finanzas` | Crítica: el vínculo queda rechazado |
| El final del CUF no tiene 15 caracteres | `cuf_largo_inusual` | Bloquea la validación hasta que Contabilidad lo compruebe con el original |
| Mismo CUF y otro número anotado en Finanzas | `numero_distinto_finanzas` | Solo se observa |
| Moneda o importe distinto en Finanzas | `importe_distinto_finanzas` | Bloquea la conciliación hasta que Contabilidad la resuelva por escrito |
| Número repetido con otro CUF | `numero_repetido` | Solo se observa |
| Anulada sin reporte del SIN, o anulada que sigue enlazada con Finanzas | `anulacion_sin_respaldo`, `anulada_con_vinculo` | Solo se observa: la deuda no cambia |

**Una crítica no se cierra a mano**, tampoco Gerencia: se corrige el dato con el original a la vista (`gd_factura_rectificar`), se
vuelve a comparar y se cierra sola. Queda en el historial con su texto original. Una corrección que contradiga un CUF ya
comprobado se rechaza.

- **Original y firmada, en cualquier orden.** Las dos son versiones del documento de la misma factura. Si la firmada llegó primero e
  ilegible, se descarta su registro señalando la factura correcta y `gd_factura_archivos` muestra los archivos de ambas.
- **Anulación y sustitución** (`gd_factura_estado_sin`). La anulada conserva CUF, archivos y vínculo, y señala a la que la reemplaza,
  del mismo emisor. Solo vuelve a estar vigente con un reporte o consulta del SIN cargado, que no se haya usado antes en esa
  factura, y si la que la reemplaza también está anulada. Después hay que validarla de nuevo.
- **Cargada por error.** Contabilidad la descarta señalando la correcta. Una anulada, o una que reemplaza a otra, no se descarta.
- **Sin CUF.** Quedan provisionales hasta que Gerencia defina el tratamiento de otras modalidades.
- **Descifrar no es vigencia.** El CUF comprobado prueba que los datos son coherentes, no que la factura esté vigente en el SIN. Un
  error en los 15 caracteres del final no se detecta sin consultarlo; por eso existe `posible_misma_factura`.

## Vínculo con Finanzas: seis estados

| Estado | Qué significa | Cómo se llega |
|---|---|---|
| **Pendiente** | La factura no tiene vínculo. No se guarda: es la ausencia de vínculo | Al registrar la factura |
| **Provisional** | Nada la contradice, pero falta confirmarla | Al enlazar. También si Finanzas no tiene CUF |
| **Observada** | Moneda o importe distintos, factura anulada, o Finanzas cambió después | Sola, al comparar |
| **Confirmada** | Conciliación fiscal definitiva | **Solo a mano**, por Contabilidad o Gerencia |
| **Rechazada** | No era esa factura. El intento queda guardado | Sola si el CUF o el número contradicen; o por Contabilidad |
| **Anulada** | Se deshizo un vínculo, también uno confirmado | Por Contabilidad, con motivo |

**Para confirmar** hace falta todo esto; si algo falta, `gd_vinculo_confirmar` no confirma y dice qué:

1. La factura está validada y sin inconsistencias críticas.
2. Está vigente ante el SIN, con su respaldo cargado.
3. La moneda y el importe coinciden, o Contabilidad resolvió la diferencia por escrito.
4. Si Finanzas no tiene CUF, se escribe con qué documento se comprobó. **El número por sí solo no confirma.**

**La confirmación no se congela.** Si después cambia la factura, su estado ante el SIN o el registro de Finanzas, `gd_vinculacion` deja
de mostrarla como confirmada, aunque nadie haya vuelto a comparar. Una diferencia resuelta vale solo para esos datos.

**El precio ministerial del CAIPJ no participa.** Solo se comparan importes fiscales.

### Condición fiscal de la factura

Es independiente del vínculo: `sin_cuf_comprobado`, `pendiente_de_comprobacion`, `por_validar`, `confirmada` o `anulada`. Con una factura
pendiente de comprobación se trabaja con normalidad (expediente, archivos, observaciones, vínculo provisional).
`fiscalmente_confirmada` es verdadero solo con factura validada, vigente y con su respaldo del SIN.

## Dónde queda la trazabilidad

| Se pidió conservar | Dónde queda | Desde |
|---|---|---|
| Historial de versiones | `gd_versiones`, inmutable | GD-01 |
| Rectificaciones | Evento `rectificacion`: antes, después, motivo y persona | GD-01 |
| Extracciones | Evento `extraccion` por cada lectura: versión del archivo, motor, campo, valor, página | Lugar listo en GD-01; se llena en GD-03 |
| Ejecuciones del agente | Evento `ejecucion` por cada corrida, con su clave y resultado | Lugar listo en GD-01; se llena en CA-01 |
| Remisiones | Evento `remision` por cada envío, con canal, paquete y acuse; el corte muestra la última | Lugar listo en GD-01; se llena en CA-03 |
| Inconsistencias de identidad | Observación con su texto original, abierta o cerrada; y evento `inconsistencia` cuando se rechaza un enlace con Finanzas | GD-01 |
| Aperturas y accesos denegados | Eventos `apertura` y `acceso_denegado` | GD-01 |

## Permisos

| Función | Ve | Puede |
|---|---|---|
| Gerente General | Todo | Validar, enlazar y confirmar con Finanzas, asignar Comercio Exterior, registrar el ensayo de respaldo |
| Contabilidad y Jefatura financiera | Todo, o solo sus plantas si tienen plantas asignadas | Validar, rectificar lo validado, enlazar, confirmar o rechazar vínculos con Finanzas, registrar vigencia, descartar lo cargado por error |
| Comercial | Sus clientes, lo que abrió y lo que se le asignó | Abrir expedientes, cargar, registrar y validar facturas, anotar una anulación |
| Comercio Exterior | Solo exportaciones que abrió o se le asignaron, sin documentos reservados | Cargar documentos y registrar facturas de esas exportaciones |
| Logística, Almacén, Producción, Planta, Portería, chofer y visitante | Nada | Nada |
| Administrador del sistema | Todo | No valida facturas ni registra el ensayo de respaldo |

**Comercio Exterior** es una función propia del módulo (`gd_comercio_exterior_asignar`). No es un cargo del ERP, porque un cargo
abre Finanzas, ni un perfil general, porque un perfil de personal abre misiones y documentos de Logística. Antes de crear el
usuario, GD-02 debe agregar el perfil al panel y excluirlo de `es_personal()`; hasta entonces no conviene darlo de alta.

## Especificación para GD-03: leer el CUF de la factura

Nada de esto está programado: es el encargo aprobado por Gerencia para GD-03.

1. **Código QR.** Leerlo de forma automática de cada página, con una biblioteca local. Se espera la dirección de consulta del SIN con
   el NIT del emisor, el CUF y el número. No se abre esa dirección: solo se leen sus parámetros.
2. **Texto del PDF.** Extraer el CUF del texto: el bloque «CÓD. AUTORIZACIÓN», que suele venir partido en varias líneas, debajo del
   número de factura.
3. **Comparar** ambos resultados, carácter por carácter.
4. **Validar la consistencia** de lo leído con `gd__cuf_leer`: NIT, número, fecha, sucursal y punto de venta.
5. **Revisión manual** si difieren, si falta uno o si no se descifra. La persona ve los dos resultados junto al original.
6. **Trazabilidad.** Conservar los dos resultados en eventos `extraccion`, uno por método, con la versión del archivo, el motor, el
   valor y la página, también cuando coinciden y también después de la revisión manual.
7. **Sin depender de IA.** QR y texto se leen sin servicios externos. La IA puede ayudar con otros campos; nunca decide el CUF.
8. **El QR no es vigencia.** Que coincida no confirma que la factura esté vigente ante el SIN: ese estado exige su evidencia.

| QR | Texto | Resultado |
|---|---|---|
| Se lee y se descifra | Igual | Se registra; quedan las dos lecturas |
| Se lee y se descifra | No se lee (foto o firmada escaneada) | Se registra con el QR y se observa que falta la segunda lectura |
| Se lee | Distinto | Provisional, revisión manual con los dos valores |
| No se lee | Se lee y se descifra | Se registra con el texto y se observa que falta la segunda lectura |
| No se lee | No se lee | Provisional: validación manual |

La estructura del QR viene de una prueba de la revisión externa con una sola factura nacional. Antes de programar hay que
repetirla con una muestra de facturas nacionales y de exportación, originales y firmadas, fuera de este repositorio.

## Fechas físicas

`gd_hechos(expediente)` devuelve carga, portería, GPS «en ruta», salida local y facturación, cada una con su fecha y su fuente. El
sistema **no elige** cuál es la salida: la confirmará Almacén en GD-04. Allí la suma asignada a facturas no podrá superar los kg
de cada movimiento del kardex, y asignar no generará otro movimiento: el inventario se descuenta una sola vez, donde hoy.

## Archivos

1. El panel pide una ruta opaca (`lib/gd/archivo.ts`) y sube el archivo al depósito privado `gd`.
2. El servidor lo relee, comprueba el tipo real por su contenido y calcula la huella.
3. `gd_version_registrar` comprueba existencia, dueño, ruta, tamaño y tipo, y lo numera.
4. Para leerlo, `gd_version_abrir` comprueba el permiso y deja constancia; el permiso de lectura dura 2 minutos.

La base no puede leer el contenido, así que confía en la huella que recibe. El respaldo externo la recalcula y detecta una que
no corresponda (docs/GD-RESPALDO.md).

## Encender y revertir

- Encender: `cambiar_modulo('gestion_documental', true)`. Aun encendido, **el depósito no recibe archivos** hasta que el Gerente
  General registre un ensayo de restauración de los últimos 180 días.
- Apagar: `cambiar_modulo('gestion_documental', false)`. Nada se borra y nadie lee.
- Revertir: `revertir/20280602000100…` y después `revertir/20280601000100…`. Se detienen si ya hay datos.

## Pruebas

`supabase/tests/600_gd_base.sql` (T01, T02, T13, identidad fiscal, anulación y ausencia de efectos), `601_gd_concurrencia.sh` (cargas simultáneas) y
`apps/despacho/pruebas/gdArchivo.test.ts`. Todas con emisores y CUF ficticios, armados con el algoritmo público; el único
CUF real es el de ejemplo que publica el SIN.

## GD-02 · Expedientes y pantallas

Migración `20280605000100_gd_expediente.sql` (agrega a GD-01, no la edita) y pantallas en `apps/despacho/src/app/expedientes/`.

| Pantalla | Quién la ve | Para qué |
|---|---|---|
| `/expedientes` | Comercial (sus clientes), Comercio Exterior (sus exportaciones), Contabilidad y Gerencia | Bandeja, «Mis pendientes», avisos, buscador y filtros |
| `/expedientes/nuevo` | Los mismos | Abrir una venta nacional o una exportación, sin pedido, misión ni factura |
| `/expedientes/[id]` | Quien ve el expediente | Documentos, facturas, operación, observaciones e historial |
| `/expedientes/corporativos` | Los mismos | Certificados de la empresa, con vigencia, para varios expedientes |
| `/expedientes/movimientos` | Almacén, Contabilidad y Gerencia | Carga y salida, sin facturas, clientes ni importes |
| `/expedientes/panel` | Contabilidad y Gerencia | Qué falta, qué bloquea y a cargo de quién; reglas y asignación, solo Gerencia |

### Documentos que pide cada operación

| Operación | Obligatorios | Si corresponde |
|---|---|---|
| Venta nacional | Factura del SIN, comprobación ante el SIN | Orden de compra, guía |
| Exportación | Factura del SIN, lista de empaque, certificado de origen, DEX, comprobación ante el SIN | Contrato, certificado de análisis, informe técnico de inspección |
| Exportación a Perú | Lo anterior, certificado fitosanitario e informe técnico de inspección | Lo anterior |
| Con misión enlazada (regla del ERP) | Guía firmada en la entrega | |
| Con transbordo (regla del ERP) | CRT y MIC/DTA | |

**Condiciones de una regla.** Mercado, país, cliente, producto y modalidad (nacional: retiro, entrega, muestra; exportación: terrestre, marítima, aérea,
muestra). Lo vacío vale para todos.

- **Las reglas se suman.** Un documento es obligatorio si lo pide **cualquiera** de las que le tocan. Una más específica y más floja no quita una general.
- **Quitar es un acto aparte.** «Eximir» exige motivo y solo la Gerencia lo hace. Levanta únicamente reglas que no nombren nada que la exención no nombre: una
  exención para un cliente no levanta lo que exige Perú, salvo que también nombre a Perú. La factura y su comprobación ante el SIN no se eximen por regla.
- **Reglas del ERP.** `requisitos_documentos` se lee y no se copia ni se modifica. Lo que exige se suma; un «no lo requiere» del cliente se muestra y no quita
  nada. Lo que el ERP pide al embarcar, transbordar o entregar se vuelve obligatorio cuando la misión llega a ese momento.
- **La pantalla dice por qué se pide** cada documento, y «Revisar una operación» muestra el resultado sin crear nada.
- Un documento extra para un solo expediente se pide desde el expediente, con motivo.
- Las reglas propias se copian al abrir el expediente: cambiarlas no altera los abiertos. Si cambia el país, el cliente, el producto o la modalidad de un
  expediente, se vuelven a calcular y se conserva lo ya asignado.
- No se da por completo ni se cierra con un obligatorio sin cubrir o una observación que bloquea. Un obligatorio lo exceptúa Contabilidad o Gerencia, con
  motivo; la factura y su comprobación, solo Gerencia. Si la excepción se dio cuando era opcional y después pasa a obligatorio, deja de valer.
- Las reglas las leen Gerencia y Contabilidad. Todo cambio queda en la bitácora.

### Vigencia: tres casos, y a la fecha de cada salida

`gd_documentos.vigencia` se dice, no se supone. Llevan vigencia los certificados de origen, fitosanitario y de análisis, el informe de inspección y todo
certificado de la empresa.

| `vigencia` | Cuándo | ¿Cubre? |
|---|---|---|
| `con_vencimiento` | Tiene las **dos** fechas | Si regía en cada salida |
| `sin_vencimiento` | Contabilidad o Gerencia lo confirmó y escribió en qué se basa | Desde su fecha de inicio |
| `desconocida` | Falta cualquiera de las dos fechas | **No.** Estado `sin_vigencia` hasta completarla, una sola vez |

La fecha que cuenta es la **salida física** (portería o salida de almacén; nunca el GPS). Si no hay salida: fecha de la DEX, luego emisión de la factura. Sin
ninguna se usa la de hoy; si el expediente se cerró sin ninguna, la del día en que se dio por completo. Los días son de Bolivia y ambos extremos cuentan.

**Varios camiones.** Cada día de salida exige un certificado que rija ese día; pueden ser distintos. Si se renovó entre dos salidas, el anterior cubre la
primera y el nuevo la segunda. Los camiones que siguen en planta se juzgan con hoy mientras el expediente esté abierto. Un camión cancelado no cuenta. Uno que
avanzó sin registro de portería se avisa.

| Lo que ocurre | `estado` | Lo que se lee |
|---|---|---|
| Rigió en todas las salidas y venció después | `cubierto` | «Venció el … Era válido en la fecha de la operación.» |
| Venció antes de alguna salida | `vencido` | «Cubre 1 de 2 fechas. Venció el …, antes de la salida del …» |
| Empezó a regir después | `futuro`, aunque hoy esté vigente | |
| Sin operación todavía y vence en 30 días o menos | `cubierto` | «Vence el … Si la salida es posterior, no cubrirá.» |
| Certificado de la empresa anulado después del cierre | `cubierto` | «El certificado se anuló después de cerrar este expediente.» |

`estado` no cambia porque pase el tiempo; `alerta` dice lo que ocurre hoy. Las fechas ya puestas no se editan: una vigencia nueva es un certificado nuevo.

### Las 16 tablas

La Gerencia confirmó el 22/12/2026 conservar ambas.

| Tabla | Qué guarda que no está en otra | Alternativas revisadas |
|---|---|---|
| `gd_requisitos` | Lo pedido a **cada** expediente: a cargo de quién, para cuándo, y la excepción con su motivo y autor. También las reglas iniciales | `requisitos_documentos` exige una misión, no guarda responsable, plazo ni excepción, y sus archivos los ve el cliente con su PIN. Una lista dentro del expediente perdería la relación con la persona, el historial por documento y los cambios simultáneos. `gd_observaciones` se cierra a mano; un requisito se calcula |
| `gd_avisos` | Qué aviso vio cada persona | El centro de alarmas avisa por perfil, no por persona, y no lo ve quien solo entra a este módulo. La bitácora no admite marcar «visto» porque solo permite agregar |

- **Puede volver a 15:** la tabla 14 (`caipj_archivos`) quizá no haga falta, porque `gd_documentos` ya admite el tipo «Informe CAIPJ» con versiones. Se
  decide en CA-01.

### Relación con «Control de exportaciones»

Aquella pantalla controla contrato y anticipo **antes de cargar** un camión. Los expedientes reúnen los documentos de la venta y su respaldo fiscal. No
comparten reglas ni se escriben entre sí; el contrato aparece aquí solo como documento, si corresponde.

### Archivos

El navegador sube a una ruta opaca; el servidor vuelve a leer lo guardado, comprueba el tipo por su contenido, calcula la huella y registra la versión. Al abrir,
la base comprueba el permiso, anota quién abrió y entrega un enlace de 60 segundos. Sin ensayo de restauración registrado, el depósito rechaza todo original.

### Lo compartido que toca

`lib/perfiles.ts` (registra el módulo `gestion_documental`, que cuenta como apagado si su fila no dice lo contrario), `lib/menu.ts` (dos entradas) y la prueba que
enumera los módulos apagados. Nada más fuera de `gd`.

### Propuesta: perfil de Comercio Exterior (sin programar, toca Usuarios)

Un usuario necesita al menos un perfil y casi todos leen el resto del ERP. Hoy la Gerencia asigna la función en una lista y las pruebas usan el perfil de
Portería, que está aislado pero deja a la persona en la pantalla del guardia. Hasta decidirlo, **no dar de alta** a esa persona en producción.

| Puede | No puede |
|---|---|
| Ver y abrir las exportaciones que crea o se le asignan | Ver ventas nacionales ni exportaciones de otros |
| Cargar DEX, certificados, CRT, MIC/DTA, BL y sus versiones | Cambiar o borrar un archivo guardado |
| Registrar y usar certificados de la empresa | Anular los que cargó otra persona |
| Anotar, asignar y responder observaciones | Cerrar las que bloquean |
| Ver la factura de su exportación, con sus importes | Confirmar vínculos, abrir la comprobación del SIN o exceptuar un obligatorio |
| Dar por completo si no falta nada | Cerrar o anular el expediente |
| | Entrar a pedidos, precios, clientes, misiones, Finanzas, inventario o usuarios |

Medido en el Supabase aislado con el perfil de prueba: de todas las tablas y vistas del ERP lee solo las de este módulo, su propio usuario, los datos de la
empresa y los nombres de las plantas.

**Cambios necesarios.** Perfil nuevo `comercio_exterior`, que va solo, igual que Portería:

| Dónde | Qué |
|---|---|
| Migración de Usuarios | Aceptarlo en `usuarios_perfiles_validos`, `normalizar_perfiles` y `guardar_personal`; excluirlo de `es_personal()`, para que no lea el resto |
| Migración de este módulo | `gd__es_comex()` pasa a mirar el perfil y se retira la lista aparte: una sola forma de darlo |
| Panel | `lib/perfiles.ts`, `lib/menu.ts`, `lib/menuAnterior.ts`, `lib/accesoPantallas.ts`, `(panel)/layout.tsx` y `(panel)/pendientes`: entra directo a Expedientes |
| Pruebas | Qué lee tabla por tabla, menú, accesos directos y que los demás perfiles no cambien |

Por confirmar: si ve solo las exportaciones asignadas (hoy) o todas, y si le sirve consultar el programa de exportaciones.

### Pruebas

`supabase/tests/602_gd_expediente.sql` recorre ambas operaciones con cada persona, las reglas y su suma con las del ERP, los tres casos de vigencia y varios camiones con renovación; `run-local.sh` la ejecuta, repite la de GD-01 con GD-02 aplicada y comprueba que la
reversión deje la base igual. `pruebas/gdTextos.test.ts` cubre textos, importes, menú e historial.

**Sobre Supabase real, aislado.** `supabase/integracion/gd/` levanta en contenedores los servicios oficiales (Postgres 17, Auth, PostgREST y Storage), aplica
todas las migraciones y trabaja con cuentas, archivos y datos ficticios. No usa la nube ni conoce ninguna base de la empresa. No corre en GitHub Actions.

```bash
bash supabase/integracion/gd/levantar.sh          # unos 25 s
bash supabase/integracion/gd/pruebas-sql.sh       # 600 y 602 en Postgres 17
. /tmp/gd-integracion/entorno && node supabase/integracion/gd/probar.mjs
```

`probar.mjs` entra con usuario y contraseña y comprueba depósito privado, permisos, versiones, descargas, aislamiento entre personas, CUF, requisitos y vigencia por la API,
copia externa y restauración.
