# Respaldo externo de los documentos y su restauración

**Estado: diseño, con el procedimiento probado en un Supabase aislado.** No hay copia automática funcionando en la empresa. Mientras no exista un
ensayo de restauración registrado, la base no deja guardar archivos en el depósito `gd`.

## Por qué hace falta

El respaldo diario de Supabase cubre la base y dura 7 días, pero **no incluye los archivos**: solo sus fichas. Un PDF borrado no se
recupera de ahí.

## Diseño

| Punto | Propuesta |
|---|---|
| Qué se copia | Los archivos del depósito `gd`, el manifiesto (`gd_manifiesto()`) y una exportación de las tablas `gd_*` |
| Dónde | Almacenamiento fuera de Supabase, en una cuenta de la empresa, privado, cifrado y con versiones retenidas |
| Cuándo | Diario lo nuevo; semanal la comprobación completa |
| Cómo se copia | Solo se agrega: un archivo ya copiado no se sobrescribe ni se borra, aunque desaparezca del origen |
| Quién ejecuta | Una tarea fuera del panel, con una cuenta de solo lectura guardada como secreto. Nunca en el repositorio |
| Custodia | Dos personas con acceso a la copia y a la clave de cifrado; una de ellas, Gerencia |
| Conservación | La que fije Gerencia con Contabilidad según la obligación tributaria. Hasta entonces, no se borra nada |

### Comprobación de cada copia

1. Pedir el manifiesto: ruta, tamaño y huella SHA-256 de cada versión.
2. Copiar lo que falte.
3. **Recalcular la huella de cada archivo copiado** y compararla con el manifiesto.
4. Informar cantidad, bytes, faltantes, sobrantes y huellas distintas. Un faltante o una huella distinta es una alarma.

## Restauración

1. Apagar el módulo: `cambiar_modulo('gestion_documental', false)`.
2. Si también se perdió la base, restaurarla primero desde Supabase. El manifiesto dice qué archivos deben existir en esa fecha.
3. Comparar el manifiesto con el depósito y listar los faltantes.
4. Subir cada faltante **a su misma ruta** con la credencial de servicio.
5. Recalcular las huellas de lo restaurado contra el manifiesto. Lo que no coincida no se da por restaurado.
6. Abrir como prueba un expediente completo, con todas sus versiones, y comprobar los permisos con un usuario comercial.
7. Encender el módulo y registrar lo ocurrido.

## Ensayo obligatorio

En un proyecto aislado, nunca sobre producción:

1. Cargar un expediente ficticio con tres archivos y dos versiones.
2. Ejecutar la copia y su comprobación.
3. Vaciar el depósito del proyecto de ensayo y restaurar con los pasos anteriores.
4. Comprobar huellas, versiones y permisos.
5. El Gerente General registra el resultado con `gd_respaldo_registrar(fecha, archivos, responsable, evidencia)`.

**Ya probado con archivos ficticios** (`supabase/integracion/gd/probar.mjs`): se copiaron los originales a una carpeta externa comparando cada huella, se vació
el depósito, se restauraron en su misma ruta y todas las huellas y los permisos coincidieron. Una copia alterada se detectó. Demuestra que los
pasos funcionan; **no reemplaza el ensayo obligatorio** con el proveedor que se elija, y no se registró como tal.

El registro vence a los 180 días: si no se repite el ensayo, el depósito deja de recibir archivos. La lectura no se interrumpe.

## Alternativas de respaldo externo

Precios publicados, consultados el 22 de diciembre de 2026, en dólares y sin impuestos. Volumen supuesto: 100 expedientes al mes, con
original y firmada, unos 0,8 GB al mes. Son unos 10 GB al terminar el primer año y 48 GB al quinto.

| | Backblaze B2 | Cloudflare R2 | Amazon S3, clase IA | Disco propio |
|---|---|---|---|---|
| Precio por GB al mes | 0,00695 | 0,0185 (0,015 hasta marzo de 2027 si se contrata antes de enero) | 0,0125 | Compra del disco |
| Sin costo | 10 GB | 10 GB | No | |
| **Año 1, al mes** | **0** | **0** | **0,12** | 0 |
| **Año 5, al mes** | **0,27** | **0,71** | **0,60** | 0 |
| Descarga para restaurar | Gratis hasta 3 veces lo guardado | Gratis | Gratis hasta 100 GB al mes | |
| Impide borrar copias | Sí. En modo *compliance* ningún usuario puede, ni el dueño; sin costo adicional | Sí, pero quien administra la cuenta puede quitar la regla | Existe la función; no se comprobó su costo | No |
| Fuera de la oficina | Sí | Sí | Sí | No: se pierde con un robo o un incendio |
| Se hace sin que nadie se acuerde | Sí | Sí | Sí | No |

**Recomendación: Backblaze B2 con retención en modo *compliance*.** Es la más económica, la restauración no se cobra y ni siquiera una
cuenta robada puede borrar las copias. Un disco propio sirve como segunda copia, no como única.

El límite no es el costo sino la custodia: la cuenta debe ser de la empresa, con dos personas y verificación en dos pasos.

### Custodia

| Qué | Quién | Regla |
|---|---|---|
| Cuenta del proveedor | A nombre de la empresa, con un correo que no sea personal | Verificación en dos pasos y factura a la empresa |
| Titular | Gerencia | Único que cambia la retención o cierra la cuenta |
| Suplente | Una segunda persona que designe Gerencia; se propone Contabilidad | Puede restaurar, no borrar |
| Clave de cifrado | Las mismas dos personas | Una copia impresa en sobre cerrado, fuera de la oficina. **Sin esa clave la copia no sirve** |
| Credencial de la tarea | Solo la tarea | Escribe copias nuevas; no borra ni modifica. Se renueva cada año |
| Control | Contabilidad | Revisa el aviso mensual: archivos en origen, en la copia y diferencias |

### Automatización

| Opción | A favor | En contra |
|---|---|---|
| **Tarea diaria en un repositorio privado aparte** (recomendada) | Sin servidor propio; avisa si falla | Hay que crear ese repositorio. No debe usarse el del ERP, que es público |
| Función programada en Supabase | Todo en un lugar | Si se pierde el proyecto, se pierde también la tarea |
| Computadora de la oficina | Sin cuentas nuevas | Depende de que esté encendida |

**Permiso de lectura.** Las claves S3 de Supabase abren todos los depósitos y saltan los permisos, así que no conviene entregarlas a la
tarea. La copia debe usar una cuenta propia, con un permiso que solo lea el depósito `gd`. Ese permiso no existe todavía: se
agrega cuando Gerencia elija proveedor.

### Recuperación

| Caso | Se pierde | Se recupera |
|---|---|---|
| Un archivo borrado o dañado | Nada, si ya se había copiado | Desde la copia, a su misma ruta |
| El depósito completo | Como máximo lo cargado desde la última copia diaria | Pasos 3 a 7 de la restauración |
| El proyecto de Supabase | Lo del último día | Primero la base y después los archivos |

Para reducir esa ventana, la tarea puede correr cada hora sin que cambie el precio.

### Plazo de conservación

El Código Tributario pide conservar los respaldos mientras no prescriba el tributo. El plazo general es hoy de **4 años**, por la Ley 1733
del 27 de mayo de 2026; antes era de 8. Se cuenta desde el 1 de enero siguiente al vencimiento del pago. **Contabilidad debe
confirmar si las gestiones anteriores conservan el plazo antiguo.** Mientras tanto, propongo una retención de 8 años.

### Fuentes

- Backblaze: https://www.backblaze.com/pricing.md y https://www.backblaze.com/docs/cloud-storage-object-lock
- Cloudflare: https://developers.cloudflare.com/r2/pricing/ y https://developers.cloudflare.com/r2/buckets/bucket-locks/
- Amazon: tarifas de Virginia según https://www.cloudzero.com/blog/s3-pricing (la página oficial no mostró la tabla)
- Supabase: https://supabase.com/docs/guides/storage/s3/authentication
- Código Tributario actualizado: https://www.impuestos.gob.bo/wp-content/uploads/2026/07/2.-LEY-N%C2%B0-2492-06-26-3.pdf (artículo 59) y
  https://boliviaimpuestos.com/normativa/art-70-ley-2492/ (artículo 70)

## Decisiones pendientes

Proveedor y cuenta, segunda persona en custodia, repositorio privado para la tarea y plazo de conservación.
