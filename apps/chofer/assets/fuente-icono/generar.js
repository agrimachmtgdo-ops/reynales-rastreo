// Regenera los íconos: desde la raíz del repo, node apps/chofer/assets/fuente-icono/generar.js B1 apps/chofer/assets
const { chromium } = require('playwright');
const fs = require('fs');
const { opciones, defs } = require('./disenos.js');
const [k, out] = process.argv.slice(2);
const o = opciones[k];
const fuente = fs.readFileSync(require('path').join(__dirname,'../../../../node_modules')+'/@expo-google-fonts/montserrat/900Black/Montserrat_900Black.ttf').toString('base64');
const svg = (c) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108" width="100%" height="100%"><style>@font-face{font-family:M;src:url(data:font/ttf;base64,${fuente})}</style>${defs}${c}</svg>`;
// Capa del frente: el camión al 80 % (zona segura del ícono adaptable), bajado 4 para apoyar las ruedas en la carretera del fondo.
const frente = `<g transform="translate(54 58) scale(.8) translate(-54 -54)">${o.figura(false)}</g>`;
const silueta = `<g transform="translate(54 54) scale(1.2) translate(-55 -52)">${o.figura(true)}</g>`;
const piezas = [
  ['icono.png', 1024, svg(o.fondo(false) + o.figura(false))],
  ['icono-fondo.png', 1024, svg(o.fondo(false))],
  ['icono-frente.png', 1024, svg(frente)],
  ['icono-notificacion.png', 96, svg(silueta)],
];
(async () => {
  const b = await chromium.launch();
  for (const [nombre, px, s] of piezas) {
    const p = await b.newPage({ viewport: { width: px, height: px } });
    await p.setContent(`<html><body style="margin:0;background:transparent">${s}</body></html>`);
    await p.waitForTimeout(300);
    await p.screenshot({ path: `${out}/${nombre}`, omitBackground: true });
    await p.close();
  }
  await b.close();
})();
