# Inventario de pantallas del panel (F0-C)

Leen el código del panel, sin conectarse a ninguna base, y entregan un JSON:

- `pantallas.mjs`: cada pantalla y descarga con su ruta, las tablas que lee, las funciones de la base que llama y sus depósitos de archivos.
- `roles.mjs`: los perfiles que ven cada pantalla en el menú y el control que hace la pantalla al abrirse.
- `pantallas.tsv`: nombre, función y módulo propuesto en el Plan Maestro 1.0 para cada ruta. Es una propuesta: no cambia la navegación.

```
node scripts/inventario/pantallas.mjs pantallas.json
node scripts/inventario/roles.mjs roles.json
```

Al agregar o retirar una pantalla, actualice su línea en `pantallas.tsv`. Este repositorio es público: no guarde aquí saldos, nombres de clientes ni resultados leídos de producción.
