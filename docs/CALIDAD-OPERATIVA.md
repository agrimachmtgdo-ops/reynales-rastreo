# Módulo operativo de Calidad · Yacuiba

Cuatro vistas en **Calidad y Almacenes → Calidad**. Trabajan sobre los mismos registros de Báscula, turno y lote: no hay capturas duplicadas.

| Vista | Ruta | Sobre qué registro | Se llega desde |
|---|---|---|---|
| Recepción | `/calidad/recepcion` | la entrada que abrió Báscula | Recepción y báscula, ficha de la recepción |
| Control en proceso | `/calidad/proceso` | el turno y cada extrusora | revisión del turno, pantalla de Planta |
| Producto terminado | `/calidad/terminado` | el lote | ficha del lote |
| Historial y certificados | `/calidad/historial` | todos los anteriores | ficha del lote, certificado |

## Base de datos

Migración `20280830000100_calidad_operativa.sql`, con reversión en `supabase/revertir` y pruebas `695` (reglas) y `696` (simultaneidad). **No está aplicada en producción.** Mientras no se aplique, el panel sigue como hoy: las vistas lo dicen y llevan a la pantalla de siempre, y la ficha del lote conserva sus formularios.

La reversión quita las columnas y tablas del módulo. Lo que se haya registrado en ellas queda en el esquema `respaldos`; las muestras que nunca se vincularon a un lote solo quedan allí.

## Qué cambia al aplicar y qué espera a Gerencia

| Rige desde que se aplica | Rige al encender «Calidad operativa» |
|---|---|
| «Crudo» o una selección fuera de límite abre una desviación, que solo Calidad cierra | No se libera con desviaciones abiertas |
| Una prueba conforme de otra extrusora no resuelve un «Crudo» | Cada extrusora activa necesita su prueba en cada turno |
| Un avance parcial impide liberar | El informe externo exigido necesita resultados, número, laboratorio y archivo |
| Corregir crea otra versión con motivo; la anterior se conserva | La muestra debe cubrir la producción vigente del lote |
| Cada liberación guarda una versión del certificado con sus resultados | Un obligatorio sin límite aprobado pide fundamento escrito de Calidad |
| | La soya cuya plantilla no exige informe externo se libera sin él |

El control nace apagado, con 30 minutos como tolerancia propuesta para considerar tardío un registro. Encenderlo pide antes nombrar titular y suplente de Calidad.

## Certificado

«Lote conforme» exige al menos un resultado conforme, ninguno fuera de límite y ningún obligatorio sin resultado o sin límite aprobado. Si falta algo, dice «Lote liberado · revisión pendiente» y nombra qué falta. Un informe sin valores ya no se muestra como tabla de laboratorio: si la plantilla no lo exige, el certificado lo dice.

Esto cambia el texto de certificados de lotes ya liberados cuando se vuelven a abrir; no cambia ningún registro. Un certificado congelado conserva el texto con que se guardó.

## Permisos

Son los que ya existían (`registraLotes`, `registraRecepciones`, `autoriza_calidad`) y se comprueban en la base. Las cuentas que solo tienen el perfil «planta» siguen sin registrar rojo fenol. La única lectura nueva es `calidad_responsables()`: el nombre de quienes figuran en registros de Calidad, sin otro dato y sin abrir la lista de usuarios.
