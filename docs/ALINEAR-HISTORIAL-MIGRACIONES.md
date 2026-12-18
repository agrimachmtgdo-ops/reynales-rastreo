# Alinear el historial de migraciones de Yacuiba

Fase 0, punto 17 (aprobada por el Gerente General el 18-12-2026).

## El problema

La base de Yacuiba tiene las migraciones aplicadas, pero su historial (`supabase_migrations.schema_migrations`) no
coincide con la carpeta `supabase/migrations`:

| Revisión del 18-12-2026 | Cantidad |
|---|---|
| Filas en el historial de Yacuiba | 142 |
| Archivos en el repositorio (sin la Fase 0) | 322 |
| Filas con otra versión o nombre (se aplicaron con la fecha del día) | 60 |
| Archivos sin fila (aplicados por el editor SQL u otro camino) | 184 |
| Filas vacías duplicadas | 4 |

Con el historial así, nadie puede saber a simple vista qué falta aplicar. Así pasó con la venta local (VL1): se creyó
que faltaba y estaba aplicada con otro nombre.

## Comprobación hecha antes de proponer el arreglo

Para las 184 migraciones sin fila se comprobó en la base que su efecto existe:

- Se extrajeron las 874 funciones y 138 tablas que crean esos archivos y se buscaron en Yacuiba.
- Las 138 tablas existen.
- Faltan 6 funciones, y las 6 las borra a propósito una migración posterior:
  - `pagar_estiba`: la borra `20270208000100_estiba_pago`.
  - `alergeno_pendiente_linea`, `guardar_paso_limpieza`, `registrar_limpieza_alergeno`, `guardar_sacos_retenidos` y
    `limpieza_alergeno_turno`: las borra `20270506000100_sin_alergenos`.

Conclusión: las 184 están aplicadas; solo falta anotarlas.

## El arreglo

`supabase/manual/alinear_historial_yacuiba.sql` solo toca la tabla del historial (no toca tablas, funciones ni datos
de la aplicación). Primero copia el historial a `schema_migrations_respaldo_20261218`, se detiene si el historial no
está exactamente como se revisó, y al final verifica que quedó igual a los 322 archivos; si no, se deshace. El mismo
archivo explica cómo volver atrás.

Se corre una sola vez, en el SQL Editor de Yacuiba, con la autorización del Gerente General. La migración
`20280401000100_fase0_cierre_pantallas_anteriores` se aplica aparte y queda registrada normalmente.

## Para que no vuelva a pasar

- Toda migración se aplica con su archivo y su número (regla de trabajo 2 del informe de revisión).
- El CI corre `scripts/controles/control-migraciones.mjs`: no deja cambiar una migración ya publicada ni repetir números.
