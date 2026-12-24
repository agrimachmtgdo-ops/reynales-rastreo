# Estándar visual del panel (Yacuiba)

Aprobado por Gerencia el 23/12/2026: la identidad verde y dorada del menú lateral y de Ventas locales es la norma de **todo** el ERP de Yacuiba. Las pantallas nuevas la heredan sin hacer nada; este documento dice qué usar y qué no.

## Dónde vive

| Qué | Archivo (`apps/despacho/src`) |
| --- | --- |
| Colores, radios, tamaño de título y piezas comunes | `componentes/temaYacuiba.css` |
| Menú lateral | `componentes/lateralYacuiba.css` |
| Listas (indicadores, filtros, tabla, etiquetas) | `componentes/listado/` |
| Formularios y tablas financieras | `app/(panel)/erp/erp.css` |
| Tamaños por densidad (`--t14`, `--e16`, `--a44`) | `componentes/compacto.css` |

`MarcoPanel` pone la clase `ry-tema` cuando la ciudad de *Datos de la empresa* es Yacuiba (`lib/menuLateral.ts`). Otra planta conserva su aspecto. Monteagudo sigue en pausa.

## Cómo se escribe un color

Nunca un `#rrggbb` suelto. Siempre un rol, con el color general de respaldo:

```css
.mi-pieza { color: var(--c-texto, #2b1d10); border: 1px solid var(--c-linea, #e6dccb); }
```

En la pantalla de Yacuiba vale el rol. Fuera de Yacuiba y **en papel** vale el respaldo: por eso la impresión no cambia.

| Rol | Uso |
| --- | --- |
| `--c-texto`, `--c-titulo` | Texto normal; títulos y cifras destacadas |
| `--c-suave`, `--c-apagado` | Texto secundario; dato vacío o de menor peso |
| `--c-marca`, `--c-oscuro` | Verde de acción; verde de botones y bloques |
| `--c-palido`, `--c-relleno`, `--c-cabecera` | Fondos: selección o correcto, neutro, encabezado de tabla |
| `--c-linea`, `--c-linea-fuerte`, `--c-linea-marca` | Bordes |
| `--c-dato`, `--c-dato-2`, `--c-pista`, `--c-eje` | Gráficos |

En un SVG el color va en `style={{ fill: 'var(--c-dato, #00963F)' }}`, no en el atributo `fill`.

**Colores de seguridad, no se tocan:** rojo (`--rojo`) = error, bloqueo, vencido; ámbar (`--ambar`, `--aviso-texto`) = advertencia; verde = correcto; azul = informativo. Siempre acompañados de texto o ícono.

## Piezas

- **Título:** un solo `h1` por pantalla, 22 px. No fijar tamaño ni color en la pantalla.
- **Botones:** `boton` (uno principal por zona), `boton secundario`, `boton peligro`; `boton-chico` dentro de tablas. Radio de 8 px.
- **Campos:** `label` con el texto y el control. Obligatorio con asterisco y `required`; el error, junto al campo.
- **Tarjetas:** `tarjeta` o, en finanzas, `erp-seccion`. Radio de 10 px.
- **Tablas:** `thead` y `tbody` reales, dentro de `tabla-desplazable`. Encabezado sin mayúsculas forzadas; cifras a la derecha.
- **Confirmar:** `componentes/Confirmar.tsx` o `erp/Confirmar.tsx`. No usar `window.confirm`.
- **Vacío, carga, error:** frase breve de qué falta y qué hacer; `loading.tsx`, `error.tsx` y `not-found.tsx` del panel ya cubren el caso general.
- **Pestañas:** `pestanas-pedidos` o `erp-segmentado`; en el celular se deslizan.

## Tamaño y pantallas

- Planta (`/planta`) y Portería usan `tactil`: los controles conservan 44 px o más. No reducirlos.
- Revisar en 1366, 1024, 768 y 390 px. Nada se corta ni obliga a deslizar la página hacia el lado.
- Contraste mínimo 4,5 a 1 en texto y 3 a 1 en bordes de campos y foco.

## Excepciones

- **Documentos que se imprimen o entregan** (proforma, contrato, nota de venta, lista de empaque, certificado, recibos, parte): en pantalla y en papel conservan los colores del documento. Cambiarlos pide revisión de Gerencia. Una hoja nueva se agrega a la lista del final de `temaYacuiba.css`.
- **PDF, mapas y colores de flota:** tienen su propia paleta.
- **Páginas que ve gente de afuera** (`/seguimiento`, `/f`, `/v`, `/transbordo`, `/instalar`) y las que se muestran sin sesión (`/login`, `/sin-conexion`): conservan la marca general.
- **Centro de Monitoreo:** conserva su marca y su letra, con los colores del tema.

## Control automático

`pruebas/estandarVisual.test.ts` cuenta los colores escritos a mano por archivo. Los que ya existían están en `estandarVisual.base.json` y solo pueden bajar; un archivo nuevo empieza en cero. `pruebas/temaYacuiba.test.ts` y `pruebas/contraste.test.ts` cuidan el contraste, que el tema no llegue al papel y que no cambie los colores de alerta.

## Matriz de pantallas

`docs/matriz-visual.csv` nombra cada pantalla, si lleva la identidad, los anchos en que se revisó, la excepción y lo pendiente. Una prueba falla si se agrega una pantalla sin anotarla.
