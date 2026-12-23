/**
 * Prueba de lectura con facturas reales, en un equipo de la empresa y sin internet. Ver docs/GD-03-PRUEBA-LOCAL.md.
 *   node scripts/prueba-local.mjs   →   http://127.0.0.1:4780
 * Usa el mismo lector del panel. Este programa solo entrega la página y los motores: no recibe archivos, no escribe en el disco, no se conecta a
 * ninguna parte y solo atiende a este equipo. El navegador tiene prohibido conectarse a otro lugar. Lo único que sale es un resumen sin datos, si la
 * persona lo descarga. No usar con originales sin autorización específica de Gerencia.
 */
import { createRequire } from 'node:module'; import fs from 'node:fs'; import http from 'node:http'; import path from 'node:path'; import { fileURLToPath } from 'node:url';
const r = createRequire(import.meta.url); const ts = r('typescript'); const aqui = path.dirname(fileURLToPath(import.meta.url)); const lector = path.join(aqui, '..', 'src', 'lib', 'gd', 'lectura');
const carpeta = (p) => path.dirname(r.resolve(`${p}/package.json`)); const nucleo = path.dirname(createRequire(r.resolve('tesseract.js/package.json')).resolve('tesseract.js-core/package.json'));
const JS = 'text/javascript; charset=utf-8'; const lee = (f) => fs.readFileSync(f);
const modulo = (n) => ts.transpileModule(fs.readFileSync(path.join(lector, `${n}.ts`), 'utf8'), { compilerOptions: { target: 'ES2022', module: 'ESNext' } }).outputText.replace(/(from|import\()\s*'\.\/([a-z]+)(\.ts)?'/g, "$1 '/m/$2.js'");
const rutas = new Map([
  ['/', ['text/html; charset=utf-8', () => PAGINA]], ['/pagina.js', [JS, () => `(${pagina})()`.replace('__CAMPOS__', JSON.stringify(CAMPOS))]],
  ...['cuf', 'interpretar', 'paginas', 'leer'].map((n) => [`/m/${n}.js`, [JS, () => modulo(n)]]),
  ['/m/jsqr.js', [JS, () => `const module={exports:{}},exports=module.exports;${fs.readFileSync(path.join(carpeta('jsqr'), 'dist/jsQR.js'), 'utf8')};export default module.exports.default??module.exports;`]],
  ['/m/pdfjs.js', [JS, () => lee(path.join(carpeta('pdfjs-dist'), 'build/pdf.min.mjs'))]], ['/m/tesseract.js', [JS, () => "import T from '/m/tesseract-motor.js';export const {createWorker,OEM}=T;"]], ['/m/tesseract-motor.js', [JS, () => lee(path.join(carpeta('tesseract.js'), 'dist/tesseract.esm.min.js'))]],
  ['/lectura/pdf.worker.min.mjs', [JS, () => lee(path.join(carpeta('pdfjs-dist'), 'build/pdf.worker.min.mjs'))]], ['/lectura/worker.min.js', [JS, () => lee(path.join(carpeta('tesseract.js'), 'dist/worker.min.js'))]],
  ['/lectura/spa.traineddata.gz', ['application/octet-stream', () => lee(path.join(carpeta('@tesseract.js-data/spa'), '4.0.0_best_int/spa.traineddata.gz'))]],
  ...['', '-simd', '-relaxedsimd'].map((v) => [`/lectura/tesseract-core${v}-lstm.wasm.js`, [JS, () => lee(path.join(nucleo, `tesseract-core${v}-lstm.wasm.js`))]]),
]);
const CAMPOS = [['cuf', 'CUF'], ['emisor_nit', 'NIT del emisor'], ['numero', 'Número'], ['fecha_emision', 'Fecha'], ['comprador', 'Comprador'], ['comprador_nit', 'NIT del comprador'], ['moneda', 'Moneda'], ['tipo_cambio', 'Tipo de cambio'], ['mercaderia', 'Mercadería'], ['flete_nacional', 'Flete nacional'], ['flete_internacional', 'Flete internacional'], ['otros_gastos', 'Otros gastos'], ['descuento', 'Descuento'], ['total', 'Total'], ['total_bob', 'Total en Bs'], ['lineas', 'Renglones']];
const PAGINA = `<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Prueba local de lectura</title>
<script type="importmap">{"imports":{"jsqr":"/m/jsqr.js","pdfjs-dist":"/m/pdfjs.js","tesseract.js":"/m/tesseract.js"}}</script>
<style>body{font:15px system-ui;margin:0 auto;max-width:900px;padding:20px;color:#222}section{border:1px solid #ccc;border-radius:8px;padding:12px;margin:14px 0}td{padding:4px 8px;vertical-align:top;border-top:1px solid #eee;overflow-wrap:anywhere}td:first-child{color:#666;white-space:nowrap}.aviso{background:#fff3d6;padding:8px;border-radius:6px}button,input,select{font:inherit}pre{background:#f5f5f5;padding:10px;overflow:auto}</style>
<h1>Prueba local de lectura de facturas</h1><p class="aviso">Desconecte internet antes de elegir archivos. Se leen en este equipo, no se guardan y se borran de la pantalla al cerrarla. Compare cada dato con el original y marque si está bien.</p>
<input type="file" id="archivos" disabled multiple accept=".pdf,.jpg,.jpeg,.png,.webp"><p id="estado" role="status">Preparando el lector…</p><div id="facturas"></div>
<section><h2>Resumen sin datos</h2><p>Solo dice qué se leyó bien o mal. No lleva nombres de archivo, NIT, CUF, clientes, números ni importes. Léalo antes de compartirlo.</p><button id="resumen">Preparar resumen</button> <button id="bajar" hidden>Descargar</button><pre id="texto"></pre></section><script type="module" src="/pagina.js"></script></html>`;
/** Corre en el navegador. */
async function pagina() {
  const CAMPOS = __CAMPOS__; // eslint-disable-line no-undef
  const { leerFactura } = await import('/m/leer.js'); const { leerCuf } = await import('/m/cuf.js'); const { resumenPaginas } = await import('/m/paginas.js'); const { noCuadra } = await import('/m/interpretar.js');
  const $ = (i) => document.getElementById(i); const nodo = (t, x, p) => { const e = document.createElement(t); if (x !== undefined) e.textContent = x; if (p) p.append(e); return e; }; const todas = [];
  const cufDice = (l) => { const de = (m) => l.lecturas.filter((x) => x.metodo === m).map((x) => x.cuf); const q = de('qr'); const t = [...de('texto'), ...de('ocr').filter((x) => leerCuf(x))]; if (new Set(q).size > 1 || new Set(de('texto').map((x) => leerCuf(x)?.numero ?? x)).size > 1) return 'más de una factura'; if (q[0] && t[0]) return t.includes(q[0]) ? (leerCuf(q[0])?.completo ? 'coinciden' : 'coinciden con otro largo') : 'distintas'; const u = q[0] ?? t[0]; return !u ? 'ninguna' : `${q[0] ? 'solo QR' : 'solo texto'}${leerCuf(u) ? (leerCuf(u).completo ? '' : ', otro largo') : ', no se descifra'}`; };
  $('archivos').onchange = async (e) => {
    for (const a of e.target.files) {
      const f = { n: `F${String(todas.length + 1).padStart(2, '0')}`, marcas: {} }; todas.push(f); const s = nodo('section', undefined, $('facturas')); nodo('h2', `${f.n} · ${a.name}`, s); const t0 = performance.now();
      try {
        const l = await leerFactura(a, (x) => { $('estado').textContent = `${f.n}: ${x}`; }); const c = leerCuf(l.lecturas.find((x) => leerCuf(x.cuf))?.cuf);
        Object.assign(f, { formato: /\.pdf$/i.test(a.name) ? 'pdf' : 'imagen', segundos: Math.round((performance.now() - t0) / 100) / 10, paginas: l.paginas.map((p) => p.clase), cuf: cufDice(l), largo_final_cuf: c ? c.control.length : null, sector: c ? c.sector : null, cuentas_cuadran: noCuadra(l.datos).length === 0, renglones: l.datos.lineas.length });
        nodo('p', `${resumenPaginas(l.paginas).texto} CUF: ${f.cuf}. ${noCuadra(l.datos).join(' ')} ${l.avisos.join(' ')}`, s); const tb = nodo('table', undefined, s);
        for (const [k, nombre] of CAMPOS) {
          const v = l.datos[k]; const r = nodo('tr', undefined, tb); nodo('td', nombre, r); nodo('td', k === 'lineas' ? v.map((x) => `${x.cantidad} ${x.unidad} · ${x.descripcion} · ${x.precio} · ${x.importe}`).join('\n') || '—' : v === null || v === '' ? '—' : String(v), r).style.whiteSpace = 'pre-wrap';
          const m = nodo('select', undefined, nodo('td', undefined, r)); m.setAttribute('aria-label', `${f.n} ${nombre}`); for (const o of ['sin revisar', 'bien', 'mal', 'no figura en la factura']) nodo('option', o, m); m.onchange = () => { f.marcas[k] = m.value; }; f.marcas[k] = 'sin revisar';
        }
      } catch (x) { f.error = 'no se pudo leer'; nodo('p', `No se pudo leer: ${x.message}`, s); }
    }
    $('estado').textContent = `${todas.length} leídas.`; e.target.value = '';
  };
  $('archivos').disabled = false; $('estado').textContent = 'Listo para leer.';
  $('resumen').onclick = () => { $('texto').textContent = JSON.stringify({ prueba: 'GD-03 lectura local', navegador: navigator.userAgent.match(/(Firefox|Edg|Chrome|Version)\/\d+/)?.[0] ?? '', facturas: todas }, null, 1); $('bajar').hidden = false; };
  $('bajar').onclick = () => { const u = URL.createObjectURL(new Blob([$('texto').textContent], { type: 'application/json' })); const a = nodo('a'); a.href = u; a.download = 'resumen-lectura-sin-datos.json'; a.click(); URL.revokeObjectURL(u); };
}
const CSP = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval' 'sha256-__MAPA__'; worker-src 'self'; connect-src 'self' data:; style-src 'unsafe-inline'; img-src blob: data:; font-src data:; form-action 'none'; base-uri 'none'; frame-ancestors 'none'";
const { createHash } = await import('node:crypto'); const mapa = /<script type="importmap">(.*?)<\/script>/s.exec(PAGINA)[1]; const csp = CSP.replace('__MAPA__', createHash('sha256').update(mapa).digest('base64'));
const puerto = Number(process.env.PUERTO ?? 4780);
http.createServer((q, s) => {
  const x = q.method === 'GET' && /^(127\.0\.0\.1|localhost):\d+$/.test(q.headers.host ?? '') ? rutas.get(new URL(q.url, 'http://x').pathname) : null;
  if (!x) { s.writeHead(q.method === 'GET' ? 404 : 405); return s.end(); }
  s.writeHead(200, { 'Content-Type': x[0], 'Content-Security-Policy': csp, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' }); s.end(x[1]());
}).listen(puerto, '127.0.0.1', () => console.log(`Listo. Desconecte internet y abra http://127.0.0.1:${puerto} · Para terminar: Ctrl+C`));
