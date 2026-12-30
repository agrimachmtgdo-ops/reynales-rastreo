# Módulo operativo de Calidad · Yacuiba

Cuatro vistas en el módulo **Calidad**, separado de Almacenes en el menú. Trabajan sobre los mismos registros de Báscula, turno y lote: no hay capturas duplicadas.

| Vista | Ruta | Sobre qué registro | Se llega desde |
|---|---|---|---|
| Recepción | `/calidad/recepcion` | la entrada que abrió Báscula | Recepción y báscula, ficha de la recepción |
| Control en proceso | `/calidad/proceso` | el turno y cada extrusora | revisión del turno, pantalla de Planta |
| Producto terminado | `/calidad/terminado` | el lote | ficha del lote |
| Historial y certificados | `/calidad/historial` | todos los anteriores | ficha del lote, certificado |

## Base de datos

Migración `20280831000100_calidad_operativa.sql`, con reversión en `supabase/revertir` y pruebas `696` (reglas) y `697` (simultaneidad). **No está aplicada en producción.** Mientras no se aplique, el panel sigue como hoy: las vistas lo dicen y llevan a la pantalla de siempre, y la ficha del lote conserva sus formularios.

La reversión quita las columnas y tablas del módulo. Lo que se haya registrado en ellas queda en el esquema `respaldos`; las muestras que nunca se vincularon a un lote solo quedan allí.

## Qué rige siempre y qué espera a Gerencia

La integridad del dictamen no depende del control: rige desde que se aplica la migración y por cualquier vía (Calidad, ficha del lote, Existencias o una llamada directa a la base).

| Rige desde que se aplica, con el control apagado o encendido | Se suma al encender «Calidad operativa» |
|---|---|
| Sin respaldo suficiente no hay conformidad: el informe externo exigido necesita resultados, número, laboratorio y archivo; el control de planta, sus obligatorios | Cada extrusora activa necesita su prueba en cada turno, o un motivo |
| Un avance parcial, un resultado vigente en rechazo o una muestra que no cubre la producción vigente impiden liberar | Las muestras de sus turnos deben estar vinculadas a un lote |
| Un obligatorio sin límite aprobado o fuera de límite pide fundamento escrito | Los controles omitidos los revisa Calidad antes de dictaminar |
| «Crudo» o una selección fuera de límite abre una desviación. Una prueba adecuada posterior **no** levanta la retención: la cierra Calidad | |
| La soya cuya plantilla no exige informe externo se libera sin él; no se pide un certificado vacío | |
| Los controles de rojo fenol omitidos quedan anotados; liberar con ellos pide motivo | |
| Corregir crea otra versión con motivo; cada liberación guarda una versión del certificado | |

Los lotes ya liberados no se vuelven a evaluar ni cambian de estado.

### Contramuestras

La base toma de la desviación original el lote, el turno, la extrusora o el punto, y el tipo de control: quien registra la contramuestra no los elige y la pantalla los muestra fijos. Si la prueba observada no tenía lote, la contramuestra tampoco lo tiene; la desviación no se cierra hasta vincularlas, y se vinculan juntas al mismo lote.

### Controles omitidos

Se cuenta la marcha declarada de cada extrusora (arranque, reanudación y fin), menos sus paradas y las de toda la línea. Un tramo mayor que el intervalo del producto sin prueba de **esa** extrusora queda anotado como faltante. Si después se registra una muestra, se dice cuándo; el faltante no se borra. Sin arranque declarado se informa «sin marcha declarada», y las paradas sin hora se informan aparte: no se supone nada. No se usan horómetros.

### Recepción y nave

- Un camión tiene una sola evaluación. Al registrar la entrada, Báscula la toma o la deja para Calidad; en ese caso el camión no descarga ni pesa la salida hasta que Calidad decide, y Báscula no vuelve a decidir.
- Calidad ya no asigna la nave, tampoco en la ficha del lote ni al liberar una parte en Existencias. La nave es dato del lote y se corrige allí; el dictamen no la escribe.

### Humedad de la harina

La humedad de los productos con rojo fenol pasa a medirse en planta y conserva su identificador. En un lote anterior cuya humedad solo consta en el informe del laboratorio, el certificado la sigue mostrando bajo ese informe.

El control nace apagado, con 30 minutos como tolerancia propuesta para considerar tardío un registro. Encenderlo pide antes nombrar titular y suplente de Calidad.

## Certificado

«Lote conforme» exige al menos un resultado conforme, ninguno fuera de límite y ningún obligatorio sin resultado o sin límite aprobado. Si falta algo, dice «Lote liberado · revisión pendiente» y nombra qué falta. Un informe sin valores ya no se muestra como tabla de laboratorio: si la plantilla no lo exige, el certificado lo dice.

Esto cambia el texto de certificados de lotes ya liberados cuando se vuelven a abrir; no cambia ningún registro. Un certificado congelado conserva el texto con que se guardó.

## Permisos

Son los que ya existían (`registraLotes`, `registraRecepciones`, `autoriza_calidad`) y se comprueban en la base. Las cuentas que solo tienen el perfil «planta» siguen sin registrar rojo fenol, aunque lleven el turno: lo impiden la función, la pantalla y la política de la tabla. Habilitarlas es una decisión de Gerencia y esta migración no la toma. La única lectura nueva es `calidad_responsables()`: el nombre de quienes figuran en registros de Calidad, sin otro dato y sin abrir la lista de usuarios.
