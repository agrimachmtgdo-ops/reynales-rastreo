// Regenera los íconos del panel instalable (PWA). Desde la raíz del repo:
//   node apps/despacho/scripts/generar-iconos.js
// Diseño: «R» blanca (Montserrat 900) sobre café #5A371B con franja dorada #E2A900.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const raiz = path.join(__dirname, '../../..');
const salida = path.join(__dirname, '../public/iconos');
const fuente = fs.readFileSync(path.join(raiz, 'node_modules/@expo-google-fonts/montserrat/900Black/Montserrat_900Black.ttf')).toString('base64');

/** escala: tamaño de la figura (1 = normal; menor deja margen para el recorte redondo de Android). redondo: esquinas redondeadas. */
const svg = (escala, redondo) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" width="100%" height="100%">
<style>@font-face{font-family:M;src:url(data:font/ttf;base64,${fuente})}</style>
<defs>
  <linearGradient id="f" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#6b4424"/><stop offset="1" stop-color="#4a2c15"/></linearGradient>
  ${redondo ? '<clipPath id="c"><rect width="108" height="108" rx="24"/></clipPath>' : ''}
</defs>
<g ${redondo ? 'clip-path="url(#c)"' : ''}>
  <rect width="108" height="108" fill="url(#f)"/>
  <g transform="translate(54 54) scale(${escala}) translate(-54 -54)">
    <text x="54" y="78" font-family="M" font-weight="900" font-size="74" fill="#fff" text-anchor="middle">R</text>
    <rect x="22" y="84" width="64" height="8" rx="4" fill="#E2A900"/>
  </g>
</g>
</svg>`;

const piezas = [
  ['icono-192.png', 192, svg(1, true)],
  ['icono-512.png', 512, svg(1, true)],
  ['icono-maskable-512.png', 512, svg(0.78, false)],
  ['apple-touch-icon.png', 180, svg(0.9, false)],
  ['icono-32.png', 32, svg(1, true)],
];

(async () => {
  fs.mkdirSync(salida, { recursive: true });
  const b = await chromium.launch();
  for (const [nombre, px, s] of piezas) {
    const p = await b.newPage({ viewport: { width: px, height: px } });
    await p.setContent(`<html><body style="margin:0;background:transparent">${s}</body></html>`);
    await p.waitForTimeout(300);
    await p.screenshot({ path: path.join(salida, nombre), omitBackground: true });
    await p.close();
  }
  await b.close();
})();
