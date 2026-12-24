# Instrucciones de desarrollo

Panel de operación (Next.js, `apps/despacho`), app de choferes (`apps/`) y base de datos (`supabase/`). Todo en español de Bolivia, fechas DD/MM/AAAA, pesos en kg o t.

## Antes de tocar una pantalla

`docs/ESTANDAR-VISUAL.md` es una norma permanente aprobada por Gerencia: todo módulo, submódulo, formulario, listado o pantalla nueva la cumple. Léala antes de empezar. En resumen:

- La identidad verde y dorada es la norma de todo el ERP de Yacuiba y se hereda sola. No cree una hoja de estilos propia para una pantalla si ya existe la pieza.
- No escriba colores a mano: use `var(--c-rol, #respaldo)`. Hay una prueba que lo impide.
- No cambie los colores de seguridad (rojo, ámbar), los controles táctiles de Planta y Portería, ni los documentos que se imprimen.
- Revise la pantalla en 1366, 1024, 768 y 390 px con datos representativos. Heredar el estilo no es haberla verificado.
- Si agrega una pantalla, inclúyala en `docs/matriz-visual.csv`.

## Antes de tocar la base

- Una migración nueva lleva número único, reversión y prueba SQL en `supabase/tests`. Vea `supabase/tests/run-local.sh`.
- No publique, no migre producción y no fusione sin autorización de Gerencia.

## Comprobaciones

Desde `apps/despacho`: `npm test`, `npx tsc --noEmit` y `npx next build --webpack`.

El repositorio es público: ni datos reales, ni nombres de clientes o personas, ni placas, ni claves, tampoco en pruebas o descripciones.
