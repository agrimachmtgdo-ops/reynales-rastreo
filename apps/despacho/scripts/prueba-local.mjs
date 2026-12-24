/**
 * Arma la prueba con facturas reales: UN archivo HTML que se abre con doble clic en Windows, sin instalar nada y sin internet. Ver docs/GD-03-PRUEBA-LOCAL.md.
 *   node scripts/prueba-local.mjs [salida.html]
 * Lleva dentro el mismo lector del panel y sus motores. El navegador le prohíbe conectarse (política de contenido: solo lo que el propio archivo
 * contiene), no guarda nada por su cuenta. La persona puede bajar las estadísticas del conjunto y, para su equipo, el Excel de verificación, que sí lleva datos fiscales. Los originales nunca entran al repositorio.
 */
import { createHash } from 'node:crypto'; import fs from 'node:fs'; import { createRequire } from 'node:module'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
import { facturaPdf } from '../pruebas/facturasFicticias.ts';
const r = createRequire(import.meta.url); const ts = r('typescript'); const aqui = path.dirname(fileURLToPath(import.meta.url)); const gd = path.join(aqui, '..', 'src', 'lib', 'gd');
const carpeta = (p) => path.dirname(r.resolve(`${p}/package.json`)); const nucleo = path.dirname(createRequire(r.resolve('tesseract.js/package.json')).resolve('tesseract.js-core/package.json')); const lee = (...p) => fs.readFileSync(path.join(...p));
const PAQUETES = { jsqr: 'jsqr', 'pdfjs-dist': 'pdfjs', 'tesseract.js': 'tesseract' };
// Los módulos se buscan entre sí por un nombre que la página cambia por la dirección que tienen en memoria.
const modulo = (f) => ts.transpileModule(lee(gd, `${f}.ts`).toString(), { compilerOptions: { target: 'ES2022', module: 'ESNext' } }).outputText.replace(/(from\s*|import\()'([^']+)'/g, (_, a, d) => `${a}'@@${PAQUETES[d] ?? path.basename(d, '.ts')}@@'`);
const pdf = carpeta('pdfjs-dist'); const tes = carpeta('tesseract.js'); const HARINA = { codigo: 'PT-011', cantidad: 40, unidad: 'TONELADA', descripcion: 'HARINA INTEGRAL DE SOYA', precio: 300 };
// En un archivo suelto los hilos no pueden ser módulos: el de pdf.js se deja como programa común. Si una versión nueva cambia de forma, se nota aquí.
const comun = (t) => { const x = t.replaceAll('import.meta.url', 'self.location.href').replace(/;?export\s*\{\s*WorkerMessageHandler\s*\};?\s*$/, ';'); if (/import\.meta|\bexport\s*\{|\bimport\s*\{/.test(x)) throw new Error('Cambió la forma del lector de PDF: revise esta conversión.'); return `(()=>{"use strict";${x}})();`; };
const datos = {
  'm-jsqr': `const module={exports:{}},exports=module.exports;${lee(carpeta('jsqr'), 'dist/jsQR.js')};export default module.exports.default??module.exports;`, 'm-pdfjs': lee(pdf, 'build/pdf.min.mjs'), 'm-tesseractmotor': lee(tes, 'dist/tesseract.esm.min.js'), 'm-tesseract': "import T from '@@tesseractmotor@@';export const {createWorker,OEM}=T;",
  ...Object.fromEntries(['lectura/cuf', 'lectura/ampliada', 'lectura/paginas', 'lectura/texto', 'lectura/detalle', 'lectura/interpretar', 'lectura/resumen', 'lectura/libro', 'lectura/verificacion', 'lectura/leer', 'catalogo/unidades', 'catalogo/productos', 'catalogo/correcciones', 'catalogo/catalogo', 'sin/reporte', 'sin/archivo', 'sin/conciliar', 'sin/ventas', 'sin/informe', 'caipj/referencias', 'caipj/plantilla', 'caipj/formulario', 'caipj/clasificar', 'caipj/hojas'].map((f) => [`m-${path.basename(f)}`, modulo(f)])),
  'b-pdftrabajador': comun(lee(pdf, 'build/pdf.worker.min.mjs').toString()), 'b-jbig2': lee(pdf, 'wasm/jbig2.wasm'), 'b-openjpeg': lee(pdf, 'wasm/openjpeg.wasm'), 'b-nucleo': lee(nucleo, 'tesseract-core-simd-lstm.wasm.js'), 'b-lector': lee(tes, 'dist/worker.min.js'), 'b-spa': lee(carpeta('@tesseract.js-data/spa'), '4.0.0_best_int/spa.traineddata.gz'),
  'b-ejemplo': await facturaPdf({ numero: 45, lineas: [HARINA] }),
};
const excel = lee(path.dirname(r.resolve('read-excel-file/package.json')), 'bundle/read-excel-file.min.js').toString().replace(/\/\/# sourceMappingURL.*/, '');
const pagina = `${excel};\n${lee(aqui, 'prueba-local/pagina.js')}\n`.replace('/*CATALOGO*/', () => `${lee(aqui, 'prueba-local/catalogo.js')}\n${lee(aqui, 'prueba-local/caipj.js')}`); if (/<\/script/i.test(pagina)) throw new Error('El programa no puede cerrar su propia etiqueta.');
const csp = `default-src 'none'; script-src 'sha256-${createHash('sha256').update(pagina).digest('base64')}' blob: 'wasm-unsafe-eval'; worker-src blob:; connect-src blob: data:; style-src 'unsafe-inline'; img-src blob: data:; font-src blob: data:; form-action 'none'; base-uri 'none'`;
const bloques = Object.entries(datos).map(([k, v]) => `<script type="text/plain" id="${k}">${Buffer.from(v).toString('base64')}</script>`).join('\n'); const partes = { __CSP__: csp, __DATOS__: bloques, __PAGINA__: pagina };
const html = lee(aqui, 'prueba-local/pagina.html').toString().replace(/__(CSP|DATOS|PAGINA)__/g, (x) => partes[x]); const salida = path.resolve(process.argv[2] ?? 'Prueba_local_facturas.html');
fs.writeFileSync(salida, html); console.log(`${salida} · ${(html.length / 1048576).toFixed(1)} MB · sha256 ${createHash('sha256').update(html).digest('hex')}`);
