# Respaldo externo de los documentos y su restauración

**Estado: diseño.** No hay copia automática funcionando. Mientras no exista un ensayo de restauración registrado, la base no deja
guardar archivos en el depósito `gd`.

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
| Quién ejecuta | Una tarea fuera del panel, con una credencial de solo lectura guardada como secreto. Nunca en el repositorio |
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

El registro vence a los 180 días: si no se repite el ensayo, el depósito deja de recibir archivos. La lectura no se interrumpe.

## Decisiones pendientes

Proveedor y cuenta, presupuesto, segunda persona en custodia y plazo de conservación.
