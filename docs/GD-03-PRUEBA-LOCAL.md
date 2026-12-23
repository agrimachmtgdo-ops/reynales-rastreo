# GD-03 · Prueba local con facturas reales

**No iniciar sin autorización específica de Gerencia.** Este documento prepara la prueba; no la autoriza.

## Qué garantiza

- Los originales se leen en un equipo de la empresa, **sin internet**. No pasan por GitHub, Supabase, Netlify, inteligencia artificial ni ningún
  servicio externo.
- El programa solo entrega la página y los motores. No recibe archivos, no escribe en el disco y solo atiende a ese equipo. El navegador tiene
  prohibido conectarse a otro lugar.
- Lo único que puede salir es un resumen que dice qué se leyó bien o mal, sin nombres de archivo, NIT, CUF, clientes, números ni importes.

## Quién y con qué

| | |
|---|---|
| Autoriza | Gerencia, por escrito, indicando cuántas facturas |
| Hace la prueba | Contabilidad, con los originales a la vista |
| Prepara el equipo | Quien administra los sistemas |
| Equipo | Una computadora de la empresa, con Node 22 o posterior y Chrome o Edge |
| Muestra sugerida | 20 facturas: 8 nacionales digitales, 6 de exportación, 4 firmadas y escaneadas, 2 fotos. Que incluya alguna de varias páginas y una anulada. Solo de Yacuiba: Monteagudo sigue en pausa |

## Pasos

1. Preparar, con internet: descargar el código de esta rama, ejecutar `pnpm install` y luego, en `apps/despacho`, `node scripts/prueba-local.mjs`.
2. Copiar la muestra a una carpeta **fuera** del código, por ejemplo `C:\PruebaFacturas`. No usar carpetas que se sincronicen con la nube.
3. **Desconectar internet.** Abrir `http://127.0.0.1:4780` en una ventana privada.
4. Elegir las facturas. Comparar cada dato con el original y marcar «bien», «mal» o «no figura en la factura».
5. Preparar el resumen, leerlo y descargarlo. Comprobar que no lleva ningún dato.
6. Cerrar la ventana, terminar el programa y borrar la carpeta de la muestra. Recién entonces volver a conectar.
7. Entregar a Gerencia solo el resumen.

## Qué se mide

| Pregunta | Meta propuesta |
|---|---|
| ¿El CUF termina siempre en 15 caracteres? | Todas. Si no, se ajusta la regla de integridad antes de seguir |
| ¿El QR y el texto coinciden en las digitales? | Todas |
| ¿Se leen bien NIT, número, fecha, moneda y total? | 95 % en digitales, 80 % en escaneadas |
| ¿Los renglones salen completos y las cuentas cuadran? | 90 % en digitales |
| ¿Alguna lectura mala se presentó como completa? | **Ninguna** |

## Si algo falla

Se describe la disposición con palabras, por ejemplo «el total está en dos columnas», y se reproduce con una factura ficticia. El original
nunca se adjunta.

El programa se probó con facturas ficticias: ninguna conexión hacia afuera y ningún dato en el resumen.
