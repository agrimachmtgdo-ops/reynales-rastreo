# Gestión documental comercial · GD-01

Base privada del módulo: tablas, permisos, depósito, versiones, duplicados y bitácora. **Nace apagado y no tiene pantallas**
(llegan en GD-02). Este repositorio es público: aquí no van documentos reales, nombres de clientes, importes ni credenciales.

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
| `gd_facturas` | Única por **emisor + CUF**. El número repetido solo avisa. Sin CUF queda provisional |
| `gd_vinculos` | Una factura del SIN ↔ una factura financiera. Quitar un vínculo lo deja en el historial |
| `gd_observaciones` | Lo que falta o no cuadra, con responsable |
| `gd_eventos` | Bitácora que solo admite agregar |

## Dónde queda la trazabilidad

| Se pidió conservar | Dónde queda | Desde |
|---|---|---|
| Historial de versiones | `gd_versiones`, inmutable | GD-01 |
| Rectificaciones | Evento `rectificacion`: antes, después, motivo y persona | GD-01 |
| Extracciones | Evento `extraccion` por cada lectura: versión del archivo, motor, campo, valor, página | Lugar listo en GD-01; se llena en GD-03 |
| Ejecuciones del agente | Evento `ejecucion` por cada corrida, con su clave y resultado | Lugar listo en GD-01; se llena en CA-01 |
| Remisiones | Evento `remision` por cada envío, con canal, paquete y acuse; el corte muestra la última | Lugar listo en GD-01; se llena en CA-03 |
| Aperturas y accesos denegados | Eventos `apertura` y `acceso_denegado` | GD-01 |

## Permisos

| Función | Ve | Puede |
|---|---|---|
| Gerente General | Todo | Validar, enlazar Finanzas, asignar Comercio Exterior, registrar el ensayo de respaldo |
| Contabilidad y Jefatura financiera | Todo, o solo sus plantas si tienen plantas asignadas | Validar, rectificar lo validado, enlazar Finanzas |
| Comercial | Sus clientes, lo que abrió y lo que se le asignó | Abrir expedientes, cargar, registrar y validar facturas |
| Comercio Exterior | Solo exportaciones que abrió o se le asignaron, sin documentos reservados | Cargar documentos y registrar facturas de esas exportaciones |
| Logística, Almacén, Producción, Planta, Portería, chofer y visitante | Nada | Nada |
| Administrador del sistema | Todo | No valida facturas ni registra el ensayo de respaldo |

**Comercio Exterior** es una función propia del módulo (`gd_comercio_exterior_asignar`). No es un cargo del ERP, porque un cargo
abre Finanzas, ni un perfil general, porque un perfil de personal abre misiones y documentos de Logística. Antes de crear el
usuario, GD-02 debe agregar el perfil al panel y excluirlo de `es_personal()`; hasta entonces no conviene darlo de alta.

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

`supabase/tests/600_gd_base.sql` (T01, T02, T13 y ausencia de efectos), `601_gd_concurrencia.sh` (cargas simultáneas) y
`apps/despacho/pruebas/gdArchivo.test.ts`. Todas con datos ficticios.
