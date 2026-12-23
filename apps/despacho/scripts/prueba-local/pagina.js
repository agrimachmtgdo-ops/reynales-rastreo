// Corre en el navegador, desde el archivo abierto con doble clic. Los motores vienen dentro del mismo archivo: no hay nada que descargar.
const $ = (i) => document.getElementById(i); const nodo = (t, x, p, m = {}) => { const e = document.createElement(t); if (x !== undefined) e.textContent = x; Object.assign(e, m); if (p) p.append(e); return e; };
const bytes = (i) => { const s = atob($(i).textContent); const b = new Uint8Array(s.length); for (let k = 0; k < s.length; k++) b[k] = s.charCodeAt(k); return b; }; const letras = (i) => new TextDecoder().decode(bytes(i));
const direccion = (x, tipo = 'text/javascript') => URL.createObjectURL(new Blob([x], { type: tipo })); const mods = {};
for (const n of ['jsqr', 'pdfjs', 'tesseractmotor', 'tesseract', 'cuf', 'paginas', 'interpretar', 'resumen', 'leer', 'reporte', 'archivo']) mods[n] = direccion(letras(`m-${n}`).replace(/@@([a-z]+)@@/g, (_, d) => mods[d]));
const [{ leerFactura }, { leerCuf }, { resumenPaginas }, { noCuadra }, { resumir, resumenEnTexto, compararCuf, MINIMO }, { estructura, estructuraEnTexto }, { abrirReporte }, pdfjs] = await Promise.all(['leer', 'cuf', 'paginas', 'interpretar', 'resumen', 'reporte', 'archivo', 'pdfjs'].map((n) => import(mods[n])));
const wasm = { 'jbig2.wasm': bytes('b-jbig2'), 'openjpeg.wasm': bytes('b-openjpeg') };
class DeAdentro { async fetch({ filename }) { const b = wasm[filename]; if (!b) throw new Error('No incluido.'); return b.slice(); } }
// Abierto como archivo suelto, un hilo aparte no puede leer lo que la página tiene en memoria: cada hilo recibe entero lo que necesita.
const hilo = new pdfjs.PDFWorker({ port: new Worker(direccion(bytes('b-pdftrabajador'))) });
const motores = { pdfTrabajador: '', pdf: { worker: hilo, BinaryDataFactory: DeAdentro, useWorkerFetch: false, wasmUrl: 'adentro/' }, // «#»: el lector agrega «/spa.traineddata.gz» al final, y así sigue siendo la misma dirección en memoria.
  ocr: { langPath: `data:;base64,${$('b-spa').textContent}#`, workerPath: direccion(`${letras('b-nucleo')};\n${letras('b-lector')}`), corePath: 'adentro.js', workerBlobURL: false } };
const CAMPOS = [['cuf', 'CUF'], ['emisor_nit', 'NIT del emisor'], ['numero', 'Número'], ['fecha_emision', 'Fecha'], ['comprador', 'Comprador'], ['comprador_nit', 'NIT del comprador'], ['moneda', 'Moneda'], ['tipo_cambio', 'Tipo de cambio'], ['mercaderia', 'Mercadería'], ['flete_nacional', 'Flete nacional'], ['flete_internacional', 'Flete internacional'], ['otros_gastos', 'Otros gastos'], ['descuento', 'Descuento'], ['total', 'Total'], ['total_bob', 'Total en bolivianos'], ['lineas', 'Productos: cantidad, unidad, precio e importe']];
const LEIDO = [['bien', 'Bien'], ['mal', 'Mal']]; const NO_LEIDO = [['no figura', 'La factura no lo trae'], ['mal', 'Sí lo trae: no lo leyó']];
const todas = []; let listo = false; let ocupado = false; let forzado = false; let volvio = 0;

const libre = () => !navigator.onLine || forzado;
function mirarRed() {
  const r = $('red'); r.className = navigator.onLine ? 'red mal' : 'red'; r.textContent = navigator.onLine ? (listo ? 'Hay conexión: apague el wifi y quite el cable de red antes de elegir archivos' : 'Hay conexión: por ahora no importa, primero compruebe el equipo') : 'Sin conexión';
  if (forzado && navigator.onLine) r.textContent = 'Usted confirmó que apagó el wifi y quitó el cable';
  $('desconectar').hidden = !listo; $('forzar').hidden = !navigator.onLine; for (const i of ['archivos', 'reporte']) $(i).disabled = !(listo && libre() && !ocupado);
  if (listo && !ocupado && !todas.length) $('estado').textContent = libre() ? 'Listo: elija las facturas.' : 'Desconecte internet para continuar.'; if (listo && $('caja-sin').hidden) $('estado-sin').textContent = libre() ? 'Listo: elija el archivo.' : 'Desconecte internet para continuar.';
}
addEventListener('online', () => { if (todas.length || ocupado) volvio++; mirarRed(); }); addEventListener('offline', mirarRed); $('confirmo').onchange = (e) => { forzado = e.target.checked; mirarRed(); };
addEventListener('beforeunload', (e) => { if (todas.length) e.preventDefault(); });
for (const [boton, ver, ocultar, otro] of [['ver-facturas', 'parte-facturas', 'parte-sin', 'ver-sin'], ['ver-sin', 'parte-sin', 'parte-facturas', 'ver-facturas']]) $(boton).onclick = () => { $(ver).hidden = false; $(ocultar).hidden = true; $(boton).ariaPressed = 'true'; $(otro).ariaPressed = 'false'; };

/** Las páginas dibujadas, para comparar sin salir de aquí. */
async function dibujar(archivo, donde, ancho = 900) {
  const b = new Uint8Array(await archivo.arrayBuffer());
  if (b[0] !== 0x25) { const i = nodo('img', undefined, donde, { alt: 'Factura original' }); i.src = URL.createObjectURL(archivo); await i.decode(); URL.revokeObjectURL(i.src); return; }
  const t = pdfjs.getDocument({ ...motores.pdf, data: b }); const d = await t.promise;
  for (let n = 1; n <= Math.min(d.numPages, 10); n++) { const p = await d.getPage(n); const v = p.getViewport({ scale: ancho / p.getViewport({ scale: 1 }).width }); const c = nodo('canvas', undefined, donde, { width: v.width, height: v.height }); await p.render({ canvas: c, viewport: v }).promise; }
  await t.destroy();
}
const excel = async (f) => { const x = await globalThis.readXlsxFile(f); const h = Array.isArray(x) && x[0]?.data ? x : [{ data: x }]; return { hojas: h.length, filas: h[0].data }; };

$('comprobar').onclick = async () => {
  $('comprobar').disabled = true; const di = (x) => { $('equipo').textContent = x; };
  try {
    const pdf = new File([bytes('b-ejemplo')], 'ejemplo.pdf'); const a = await leerFactura(pdf, di, motores); const caja = document.createElement('div'); await dibujar(pdf, caja, 1700);
    const foto = await new Promise((ok) => { caja.querySelector('canvas').toBlob(ok, 'image/jpeg', 0.9); }); const b = await leerFactura(new File([foto], 'ejemplo.jpg'), di, motores);
    const bien = (l) => l.datos.numero === '45' && l.datos.total === 12000 && l.lecturas.some((x) => x.metodo === 'qr'); if (!bien(a) || !bien(b)) throw new Error('la lectura de ejemplo no dio lo esperado');
    listo = true; di('Equipo listo: leyó bien la factura ficticia, como PDF y como foto.');
  } catch (e) { di(`Este equipo no pudo hacer la prueba: ${e.message}. Use Chrome o Edge actualizado y avise a Gerencia. No siga con facturas reales.`); $('equipo').className = 'error'; $('comprobar').disabled = false; }
  mirarRed();
};

function mostrar(f, archivo, l) {
  const d = nodo('details', undefined, $('facturas')); const s = nodo('summary', `Factura ${f.n} · ${archivo.name} `, d); const cuenta = nodo('small', '', s); const cuerpo = nodo('div', undefined, d); const falta = () => Object.values(f.marcas).filter((x) => x === 'sin revisar').length;
  const contar = () => { cuenta.textContent = f.leida ? (falta() ? `faltan ${falta()} datos por revisar` : 'revisada') : 'no se pudo leer'; };
  contar(); $('paso4').hidden = false; if (!l) return;
  nodo('p', resumenPaginas(l.paginas).texto, cuerpo, { className: f.parcial ? 'aviso' : '' }); const comparado = compararCuf(f.qr, f.texto); nodo('p', comparado === 'iguales' ? 'El CUF del código QR y el del texto son iguales.' : `CUF: ${comparado}. Revíselo letra por letra.`, cuerpo, { className: comparado === 'iguales' ? '' : 'aviso' });
  for (const x of [...noCuadra(l.datos), ...l.avisos]) nodo('p', x, cuerpo, { className: 'aviso' });
  const dos = nodo('div', undefined, cuerpo, { className: 'dos' }); const datos = nodo('div', undefined, dos); const original = nodo('div', undefined, dos, { className: 'original', tabIndex: 0, ariaLabel: 'Factura original' });
  for (const [k, nombre] of CAMPOS) {
    const v = k === 'cuf' && f.qr && f.texto && f.qr !== f.texto ? `QR: ${f.qr}\nTexto: ${f.texto}` : k === 'cuf' ? f.qr || f.texto : l.datos[k]; const caja = nodo('div', undefined, datos, { className: 'dato' }); nodo('b', nombre, caja); const nada = v === null || v === '' || (k === 'lineas' && !v.length);
    nodo('div', nada ? '(no leyó nada)' : k === 'lineas' ? v.map((x) => `${x.cantidad ?? '?'} ${x.unidad} de ${x.descripcion}, a ${x.precio ?? '?'}, importe ${x.importe ?? '?'}`).join('\n') : k === 'fecha_emision' ? v.split('-').reverse().join('/') : typeof v === 'number' ? v.toLocaleString('es-BO', { maximumFractionDigits: 10 }) : String(v), caja, { className: 'valor' }); if (k === 'cuf' && !nada && f.final) nodo('div', `Compare con cuidado los últimos ${f.final}: ${(f.qr || f.texto).slice(-f.final).replace(/(.{4})(?=.)/g, '$1 ')}`, caja, { className: 'aviso' });
    const m = nodo('div', undefined, caja, { className: 'marcas', role: 'radiogroup', ariaLabel: nombre }); f.marcas[k] = 'sin revisar';
    for (const [valor, t] of nada ? NO_LEIDO : LEIDO) { const e = nodo('label', undefined, m, { className: valor === 'mal' ? 'no' : '' }); nodo('input', undefined, e, { type: 'radio', name: `${f.n}-${k}`, value: valor }).onchange = () => { f.marcas[k] = valor; contar(); }; e.append(t); }
  }
  // Ni el CUF ni lo que no se leyó se dan por buenos de una vez: hay que mirarlos.
  nodo('button', 'Los demás datos leídos están bien', datos).onclick = () => { for (const [k] of CAMPOS) if (k !== 'cuf' && f.marcas[k] === 'sin revisar') d.querySelector(`input[name="${f.n}-${k}"][value="bien"]`)?.click(); };
  contar(); d.ontoggle = () => { original.replaceChildren(); if (d.open) dibujar(archivo, original).catch(() => nodo('p', 'No se pudo mostrar: ábrala aparte.', original)); };
}
$('archivos').onchange = async (e) => {
  const lista = [...e.target.files]; ocupado = true; mirarRed(); let parada = false;
  for (const [i, archivo] of lista.entries()) {
    if (!libre()) { parada = true; break; }
    const f = { n: todas.length + 1, leida: false, parcial: false, aviso: false, formato: 'digital', segundos: 0, sector: null, qr: '', texto: '', final: null, base: null, marcas: {} }; todas.push(f); const t0 = performance.now(); let l = null;
    try {
      l = await leerFactura(archivo, (x) => { $('estado').textContent = `Factura ${i + 1} de ${lista.length}. ${x}`; }, motores); const de = (m) => l.lecturas.filter((x) => m.includes(x.metodo)).map((x) => x.cuf); f.qr = de(['qr'])[0] ?? ''; const leidos = [...de(['texto']), ...de(['ocr'])]; f.texto = leidos.find((x) => leerCuf(x)) ?? leidos[0] ?? '';
      const k = leerCuf(f.qr) ?? leerCuf(f.texto); const cual = leerCuf(f.qr) ? f.qr : f.texto; const c = l.paginas.filter((p) => p.clase !== 'en_blanco'); const digital = c.filter((p) => p.como === 'texto del PDF').length; const pdf = archivo.type === 'application/pdf' || /\.pdf$/i.test(archivo.name);
      Object.assign(f, { leida: true, parcial: resumenPaginas(l.paginas).parcial, qr_ajeno: l.avisos.length > 0, aviso: noCuadra(l.datos).length > 0 || l.avisos.length > 0 || compararCuf(f.qr, f.texto) !== 'iguales', formato: !pdf ? 'foto' : digital === c.length ? 'digital' : digital ? 'mixta' : 'escaneada', sector: k?.sector ?? null, final: k ? k.control.length : null, base: k ? cual.length - k.control.length : null });
    } catch (x) { console.error(x); }
    f.segundos = Math.round((performance.now() - t0) / 100) / 10; mostrar(f, archivo, l);
  }
  e.target.value = ''; ocupado = false; mirarRed(); $('estado').textContent = parada ? 'Volvió la conexión y la lectura se detuvo. Desconecte internet y elija las que faltan.' : `${todas.length} leídas. Abra cada una, compárela con el original y marque cada dato.`;
};
const equipo = () => ({ Navegador: navigator.userAgent.match(/(Edg|Firefox|Chrome)\/\d+/)?.[0]?.replace('Edg/', 'Edge/') ?? 'otro', 'Conexión durante la prueba': volvio ? 'volvió en algún momento; la lectura se detuvo' : forzado ? 'la persona confirmó que la quitó' : 'ninguna' });
const guardar = (nombre, t) => { const a = nodo('a', undefined, undefined, { href: direccion(`\ufeff${t.replaceAll('\n', '\r\n')}`, 'text/plain;charset=utf-8'), download: nombre }); a.click(); };
$('resumen').onclick = () => {
  const r = resumir(todas); const sin = todas.reduce((s, f) => s + Object.values(f.marcas).filter((x) => x === 'sin revisar').length, 0); $('texto').hidden = $('bajar').hidden = !r;
  $('falta').textContent = !r ? `Hacen falta al menos ${MINIMO} facturas: con menos, el resumen podría describir a una sola.` : sin ? `Faltan ${sin} datos por revisar. Puede guardarlo así, pero sirve menos.` : 'Todo revisado.'; if (r) $('texto').textContent = resumenEnTexto(r, Object.fromEntries(CAMPOS), equipo());
};
$('bajar').onclick = () => guardar('Resumen_prueba_facturas.txt', $('texto').textContent);
$('reporte').onchange = async (e) => {
  const f = e.target.files[0]; if (!f) return; $('caja-sin').hidden = true;
  try { const { filas, archivo } = await abrirReporte(f, excel); const x = estructura(filas, archivo); $('texto-sin').textContent = `${estructuraEnTexto(x)}\n\n${Object.entries(equipo()).map(([k, v]) => `${k}: ${v}`).join('\n')}`; $('caja-sin').hidden = false; $('estado-sin').textContent = x.reconocido ? 'Analizado.' : 'Analizado, pero no se encontró el renglón de los títulos.'; } catch (x) { $('estado-sin').textContent = x.message; }
  e.target.value = '';
};
$('bajar-sin').onclick = () => guardar('Estructura_ventas_SIN.txt', $('texto-sin').textContent);
$('comprobar').disabled = false; mirarRed();
