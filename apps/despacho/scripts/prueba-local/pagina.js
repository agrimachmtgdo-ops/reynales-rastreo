// Corre en el navegador, desde el archivo abierto con doble clic. Los motores vienen dentro del mismo archivo: no hay nada que descargar.
const $ = (i) => document.getElementById(i); const nodo = (t, x, p, m = {}) => { const e = document.createElement(t); if (x !== undefined) e.textContent = x; Object.assign(e, m); if (p) p.append(e); return e; };
const bytes = (i) => { const s = atob($(i).textContent); const b = new Uint8Array(s.length); for (let k = 0; k < s.length; k++) b[k] = s.charCodeAt(k); return b; }; const letras = (i) => new TextDecoder().decode(bytes(i));
const direccion = (x, tipo = 'text/javascript') => URL.createObjectURL(new Blob([x], { type: tipo })); const mods = {};
for (const n of ['jsqr', 'pdfjs', 'tesseractmotor', 'tesseract', 'cuf', 'paginas', 'texto', 'detalle', 'interpretar', 'ampliada', 'resumen', 'libro', 'verificacion', 'leer', 'reporte', 'archivo']) mods[n] = direccion(letras(`m-${n}`).replace(/@@([a-z]+)@@/g, (_, d) => mods[d]));
const [{ leerFactura, QR_AJENO }, { leerCuf }, { resumenPaginas }, { noCuadra, observar }, { resumir, resumenEnTexto, compararCuf, repetidas, unicas, revisada, faltan, discrepa, composicion, observacionesDe, dudosas, ESTADO, MINIMO, MUESTRA }, { estructura, estructuraEnTexto, nombreMes }, { abrirReporte }, { hojasDeVerificacion, relacionar, facturaAnulada, respaldos, pendientes, esAnulacion, venta, cufDe }, { libro }, pdfjs] = await Promise.all(['leer', 'cuf', 'paginas', 'interpretar', 'resumen', 'reporte', 'archivo', 'verificacion', 'libro', 'pdfjs'].map((n) => import(mods[n])));
const wasm = { 'jbig2.wasm': bytes('b-jbig2'), 'openjpeg.wasm': bytes('b-openjpeg') };
class DeAdentro { async fetch({ filename }) { const b = wasm[filename]; if (!b) throw new Error('No incluido.'); return b.slice(); } }
// Abierto como archivo suelto, un hilo aparte no puede leer lo que la página tiene en memoria: cada hilo recibe entero lo que necesita.
const hilo = new pdfjs.PDFWorker({ port: new Worker(direccion(bytes('b-pdftrabajador'))) });
const motores = { pdfTrabajador: '', pdf: { worker: hilo, BinaryDataFactory: DeAdentro, useWorkerFetch: false, wasmUrl: 'adentro/' }, // «#»: el lector agrega «/spa.traineddata.gz» al final, y así sigue siendo la misma dirección en memoria.
  ocr: { langPath: `data:;base64,${$('b-spa').textContent}#`, workerPath: direccion(`${letras('b-nucleo')};\n${letras('b-lector')}`), corePath: 'adentro.js', workerBlobURL: false } };
const CAMPOS = [['cuf', 'CUF'], ['emisor_nit', 'NIT del emisor'], ['numero', 'Número'], ['fecha_emision', 'Fecha'], ['comprador', 'Comprador'], ['comprador_nit', 'NIT del comprador'], ['moneda', 'Moneda de origen'], ['tipo_cambio', 'Tipo de cambio impreso'], ['mercaderia', 'Mercadería'], ['flete_nacional', 'Flete nacional'], ['flete_internacional', 'Flete internacional'], ['otros_gastos', 'Otros gastos'], ['descuento', 'Descuento'], ['total', 'Total en la moneda de origen'], ['total_bob', 'Total en bolivianos'], ['lineas', 'Productos: cantidad, unidad, precio e importe']];
const REVISION = 'Rev. 6'; // sale en la pantalla, en el resumen y en el Excel, para saber qué programa los hizo
const MES_SIN = '2026-11'; // el que autorizó Gerencia
const LEIDO = [['bien', 'Bien'], ['mal', 'Mal']]; const NO_LEIDO = [['no figura', 'La factura no lo trae'], ['mal', 'Sí lo trae: no lo leyó']];
const todas = []; /** Los respaldos de anulación se leen y se vinculan, pero no son facturas de la muestra. */ const facturas = () => todas.filter((x) => !esAnulacion(x)); /** regresion: los mismos 20 documentos de la prueba anterior. integral: 20 facturas distintas con su composición. */ const modalidad = () => document.querySelector('input[name=modalidad]:checked').value; const distintas = () => unicas(facturas()).length + (modalidad() === 'regresion' ? respaldos(todas).hay : 0); let listo = false; let ocupado = false; let forzado = false; let volvio = 0;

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

const etiqueta = (caja, nombre, valor, texto, marcado, alCambiar, no) => { const e = nodo('label', undefined, caja, { className: no ? 'no' : '' }); nodo('input', undefined, e, { type: 'radio', name: nombre, value: valor, checked: marcado }).onchange = alCambiar; e.append(texto); };
/** Las letras en las que un CUF no coincide con el otro, destacadas. */
function pintarCuf(t, otro, p) { const c = nodo('span', undefined, p, { className: 'cuf' }); [...t].forEach((x, i) => { if (x === otro[i]) c.append(x); else nodo('mark', x, c); }); }

/** Todo lo que se ve del avance sale de aquí, y se vuelve a calcular con cada marca. */
let guardado = null;
function recalcular() {
  const fs = facturas(); const rel = relacionar(todas); const reps = repetidas(fs); const u = unicas(fs); const listas = u.filter(revisada).length; const revisables = u.filter((x) => x.leida); const alerta = revisables.filter((x) => atencion(x).length && !revisada(x));
  for (const f of todas) f.estado.textContent = !f.datos ? '' : esAnulacion(f) ? `${facturaAnulada(f, todas).texto}. No es una venta.` : [`¿Cuenta como venta? ${venta(f, rel.get(f))}.`, ...pendientes(rel.get(f)), ...rel.get(f).mismoNumero.map((y) => `Tiene el mismo número que la factura ${y.n}, con otro CUF: es otra factura.`), ...rel.get(f).quiza.map((y) => `Tiene el mismo número que la factura ${y.n}, pero falta un CUF para saber si es la misma: compárelas.`)].join(' ');
  for (const f of todas.filter(esAnulacion)) { const { factura: v, posibles } = facturaAnulada(f, todas); f.caja.className = v ? 'lista' : 'alerta'; f.letrero.className = `marca ${v ? 'lista' : 'alerta'}`; f.letrero.textContent = rel.get(f).repite ? `repetida: es el mismo respaldo que el documento ${rel.get(f).repite.n}` : v ? `vinculada con la factura ${v.n}` : posibles.length ? 'por revisar: posible coincidencia' : 'por revisar: sin vincular'; }
  fs.forEach((f, i) => { const d = f.caja; const r = reps[i]; const a = atencion(f); const lista = revisada(f); d.className = r >= 0 ? 'repetida' : !f.leida ? 'alerta' : lista ? 'lista' : a.length ? 'alerta' : ''; f.letrero.className = `marca ${r >= 0 ? '' : lista ? 'lista' : !f.leida || a.length ? 'alerta' : ''}`;
    f.letrero.textContent = r >= 0 ? `repetida: es la misma que la factura ${fs[r].n}, no se cuenta` : !f.leida ? 'no se pudo leer' : lista ? 'revisada' : `${a.length ? 'requiere atención · ' : ''}${faltan(f) === 1 ? 'falta 1 dato' : `faltan ${faltan(f)} datos`}`; });
  $('avance').hidden = $('paso4').hidden = !todas.length; const quedan = revisables.length - listas;
  $('cuenta').textContent = `Revisadas ${listas} de ${revisables.length}. ${quedan ? `Falta${quedan === 1 ? '' : 'n'} ${quedan}.` : revisables.length ? 'No falta ninguna.' : ''}`; $('barra').max = Math.max(1, revisables.length); $('barra').value = listas;
  $('alertas').textContent = alerta.length ? `Requieren atención: ${alerta.length}` : ''; $('alertas').className = alerta.length ? 'marca alerta' : ''; $('siguiente').hidden = !quedan;
  const integral = modalidad() === 'integral'; const an = respaldos(todas); $('requisitos').textContent = integral ? 'Hacen falta 20 facturas distintas, con al menos 3 digitales, 3 escaneadas, 3 fotografías, 3 nacionales y 3 de exportación. Los respaldos de anulación van aparte.' : 'Elija los mismos 20 documentos de la prueba anterior, con sus respaldos de anulación. No se exige ningún formato.';
  $('muestra').textContent = `${integral ? `Prueba integral: ${u.length} de ${MUESTRA} facturas distintas` : `Prueba de regresión: ${u.length + an.hay} de ${MUESTRA} documentos, ${u.length} facturas y ${an.hay} respaldos de anulación`}. Por tipo: ${composicion(fs).map((c) => `${c.nombre}: ${c.hay}${integral && c.faltan ? ` (falta${c.faltan === 1 ? '' : 'n'} ${c.faltan})` : ''}`).join(' · ')}${integral && an.hay ? ` · respaldos de anulación: ${an.hay}, aparte` : ''}`;
  const r = resumir(fs, an, modalidad()); $('excel').hidden = !todas.some((f) => f.datos); $('texto').hidden = $('bajar').hidden = !r; const texto = r ? resumenEnTexto(r, Object.fromEntries(CAMPOS), equipo()) : ''; $('texto').textContent = texto;
  $('falta').className = !r ? 'aviso' : `estado-final ${r.estado}`; $('falta').textContent = !fs.length ? 'Todavía no hay facturas.' : !r ? `Hacen falta al menos ${MINIMO} facturas distintas: con menos, el resumen podría describir a una sola.` : `${ESTADO[r.estado]}. ${r.estado === 'parcial' ? `Falta: ${r.falta.join('; ')}.` : r.estado === 'observaciones' ? 'No falta trabajo, pero hay casos que mirar.' : 'Todo está revisado y sin observaciones.'}`;
  // Aquí sí se dice cuál es cada una, porque esta lista no sale de la pantalla.
  const dud = dudosas(u); const casos = [...u.flatMap((f, i) => observacionesDe(f, dud[i]).map((t) => [f, t])), ...todas.filter((f) => esAnulacion(f) && !rel.get(f).repite && !facturaAnulada(f, todas).factura).map((f) => [f, facturaAnulada(f, todas).texto])]; $('casos').hidden = !casos.length;
  $('contadores').textContent = r ? `Ilegibles: ${r.no_se_pudieron_leer} · Lecturas parciales: ${r.lecturas_parciales} · Errores críticos: ${r.errores_criticos} · Discrepancias pendientes: ${r.cuf.sin_resolver}` : ''; $('lista-casos').replaceChildren(...casos.map(([f, t]) => nodo('li', `${esAnulacion(f) ? 'Anulación' : 'Factura'} ${f.n} (${f.archivo}): ${t}`)));
  $('bajar').textContent = r && r.estado !== 'parcial' ? `Guardar el resumen ${ESTADO[r.estado].toLowerCase()}` : 'Guardar un resumen parcial'; $('bajar').className = r && r.estado !== 'parcial' ? 'fuerte' : '';
  $('guardado').hidden = guardado === null; $('guardado').textContent = guardado === texto ? 'Guardado. Está en la carpeta Descargas.' : 'Hubo cambios después de guardar: el archivo guardado ya no vale. Bórrelo y guarde otra vez.';
}
for (const i of document.querySelectorAll('input[name=modalidad]')) i.onchange = recalcular;
/** Por qué hay que mirar una factura antes que las demás. */
const atencion = (f) => [...(discrepa(f) ? ['El QR no dice lo mismo que el CUF impreso.'] : []), ...(f.parcial ? ['Hay páginas que no se pudieron leer.'] : []), ...f.motivos];
$('siguiente').onclick = () => { const u = unicas(facturas()).filter((x) => x.leida && !revisada(x)); const f = u.find((x) => atencion(x).length) ?? u[0]; if (!f) return; for (const x of todas) x.caja.open = x === f; requestAnimationFrame(() => { scrollTo(0, f.caja.getBoundingClientRect().top + scrollY - $('avance').offsetHeight - 60); f.caja.querySelector('summary').focus({ preventScroll: true }); }); };

function mostrar(f, archivo, l) {
  const d = nodo('details', undefined, $('facturas')); const s = nodo('summary', `${l?.datos.documento === 'anulacion' ? 'Anulación' : 'Factura'} ${f.n} · ${archivo.name} `, d); f.caja = d; f.letrero = nodo('span', '', s); const cuerpo = nodo('div', undefined, d); f.estado = nodo('p', '', cuerpo, { className: 'estado' });
  const conQuitar = (donde) => { const quitar = nodo('button', 'Quitar de la muestra', nodo('p', undefined, donde)); quitar.onclick = () => { if (quitar.dataset.seguro !== 'si') { quitar.dataset.seguro = 'si'; quitar.textContent = 'Pulse otra vez para quitarla'; return; } todas.splice(todas.indexOf(f), 1); d.remove(); recalcular(); }; };
  if (!l) { nodo('p', 'No se pudo leer. Cuenta como un resultado de la prueba; si el archivo estaba dañado, quítela y agregue otra.', cuerpo); conQuitar(cuerpo); return; }
  const dos = nodo('div', undefined, cuerpo, { className: 'dos' }); const datos = nodo('div', undefined, dos); const original = nodo('div', undefined, dos, { className: 'original', tabIndex: 0, ariaLabel: 'Factura original' });
  nodo('p', resumenPaginas(l.paginas).texto, datos, { className: f.parcial ? 'aviso' : '' }); for (const x of f.motivos) nodo('p', x, datos, { className: 'aviso' });
  const abrir = () => { d.ontoggle = () => { original.replaceChildren(); if (d.open) dibujar(archivo, original).catch(() => nodo('p', 'No se pudo mostrar: ábrala aparte.', original)); }; };
  if (l.datos.documento === 'anulacion') { // no se revisa dato por dato: basta con que sea el respaldo de esa factura
    for (const [nombre, v] of [['CUF de la factura anulada', cufDe(f) || f.qr || f.texto], ...(f.qr && f.texto && f.qr !== f.texto ? [['CUF impreso: distinto del QR', f.texto]] : []), ['Número', l.datos.numero], ['NIT del emisor', l.datos.emisor_nit], ['Fecha de anulación', l.datos.fecha_anulacion.split('-').reverse().join('/')], ['Motivo', l.datos.motivo_anulacion]]) { const c = nodo('div', undefined, datos, { className: 'dato' }); nodo('b', nombre, c); nodo('div', v || '(no leyó nada)', c, { className: nombre.startsWith('CUF') && v ? 'valor cuf' : 'valor' }); }
    conQuitar(datos); abrir(); return;
  }
  if (f.formato !== 'digital') { const c = nodo('div', undefined, datos, { className: 'dato' }); nodo('b', 'Cómo se obtuvo esta imagen', c); const m = nodo('div', undefined, c, { className: 'marcas', role: 'radiogroup', ariaLabel: 'Cómo se obtuvo' }); for (const [v, t] of [['escaneada', 'Con un escáner'], ['foto', 'Con un celular o cámara']]) etiqueta(m, `${f.n}-formato`, v, t, f.formato === v, () => { f.formato = v; recalcular(); }); }
  // El CUF: si el QR y lo impreso se contradicen, se elige cuál es el del papel y queda dicho quién lo resolvió.
  const bloqueo = nodo('div', undefined, datos, { className: 'bloqueo' }); nodo('b', 'Discrepancia del CUF: bloqueada', bloqueo); nodo('p', 'La resuelve Contabilidad o Gerencia, comparando letra por letra con el CUF impreso en el original.', bloqueo);
  if (f.qr && f.texto && f.qr !== f.texto) {
    nodo('p', 'Código QR:', bloqueo); pintarCuf(f.qr, f.texto, bloqueo); nodo('p', 'Lo que se leyó del papel:', bloqueo); pintarCuf(f.texto, f.qr, bloqueo); nodo('p', '¿Cuál es idéntico al impreso?', bloqueo); const m = nodo('div', undefined, bloqueo, { className: 'marcas', role: 'radiogroup', ariaLabel: 'Cuál es idéntico al impreso' });
    for (const [v, t] of [['qr', 'El del QR'], ['texto', 'El otro'], ['ninguno', 'Ninguno']]) etiqueta(m, `${f.n}-igual`, v, t, false, () => { f.igual = v; f.marcas.cuf = v === 'qr' ? 'bien' : 'mal'; recalcular(); }, v !== 'qr');
  }
  nodo('p', '¿Quién la resolvió?', bloqueo); const quien = nodo('div', undefined, bloqueo, { className: 'marcas', role: 'radiogroup', ariaLabel: 'Quién la resolvió' }); for (const [v, t] of [['contabilidad', 'Contabilidad'], ['gerencia', 'Gerencia']]) etiqueta(quien, `${f.n}-resolvio`, v, t, false, () => { f.resolvio = v; recalcular(); });
  const verBloqueo = () => { bloqueo.hidden = !discrepa(f); }; for (const [k] of CAMPOS) f.marcas[k] = 'sin revisar'; verBloqueo();
  for (const [k, nombre] of CAMPOS) {
    if (k === 'cuf' && f.qr && f.texto && f.qr !== f.texto) continue;
    const v = k === 'cuf' ? f.qr || f.texto : l.datos[k]; const caja = nodo('div', undefined, datos, { className: 'dato' }); nodo('b', nombre, caja); const nada = v === null || v === '' || (k === 'lineas' && !v.length);
    nodo('div', nada ? '(no leyó nada)' : k === 'lineas' ? v.map((x) => `${x.cantidad ?? '?'} ${x.unidad} de ${x.descripcion}, a ${x.precio ?? '?'}, importe ${x.importe ?? '?'}`).join('\n') : k === 'moneda' && l.datos.moneda_impresa ? `${v} (dice «${l.datos.moneda_impresa}»)` : k === 'fecha_emision' ? v.split('-').reverse().join('/') : typeof v === 'number' ? v.toLocaleString('es-BO', { maximumFractionDigits: 10 }) : String(v), caja, { className: k === 'cuf' && !nada ? 'valor cuf' : 'valor' });
    if (k === 'cuf' && !nada) nodo('div', `${compararCuf(f.qr, f.texto) === 'iguales' ? 'El QR y lo impreso dicen lo mismo.' : f.qr ? 'Salió solo del QR: lo impreso no se pudo leer bien.' : 'No se encontró el QR: salió solo de lo impreso.'} Compárelo entero con el que está debajo del número de factura, y con más cuidado el final: ${v.slice(-15).replace(/(.{5})(?=.)/g, '$1 ')}`, caja, { className: 'aviso' });
    const m = nodo('div', undefined, caja, { className: 'marcas', role: 'radiogroup', ariaLabel: nombre });
    for (const [valor, t] of nada ? NO_LEIDO : LEIDO) etiqueta(m, `${f.n}-${k}`, valor, t, false, () => { f.marcas[k] = valor; if (k === 'cuf') { f.igual = valor === 'mal' ? 'ninguno' : ''; if (valor !== 'mal') { f.resolvio = ''; for (const x of quien.querySelectorAll('input')) x.checked = false; } verBloqueo(); if (valor === 'mal') caja.after(bloqueo); } recalcular(); }, valor === 'mal');
  }
  // Ni el CUF ni lo que no se leyó se dan por buenos de una vez: hay que mirarlos.
  nodo('button', 'Los demás datos leídos están bien', datos).onclick = () => { for (const [k] of CAMPOS) if (k !== 'cuf' && f.marcas[k] === 'sin revisar') d.querySelector(`input[name="${f.n}-${k}"][value="bien"]`)?.click(); };
  conQuitar(datos);
  abrir();
}
let ultima = 0;
$('archivos').onchange = async (e) => {
  const lista = [...e.target.files]; ocupado = true; mirarRed(); let parada = false; let sobran = 0;
  for (const [i, archivo] of lista.entries()) {
    if (!libre()) { parada = true; break; } if (distintas() >= MUESTRA) { sobran = lista.length - i; break; }
    const f = { n: ++ultima, archivo: archivo.name, datos: null, paginas: '', leida: false, parcial: false, aviso: false, qr_ajeno: false, formato: 'digital', segundos: 0, qr: '', texto: '', igual: '', resolvio: '', huella: '', motivos: [], marcas: {} }; const t0 = performance.now(); let l = null;
    try {
      l = await leerFactura(archivo, (x) => { $('estado').textContent = `Factura ${i + 1} de ${lista.length}. ${x}`; }, motores); const de = (m) => l.lecturas.filter((x) => m === x.metodo).map((x) => x.cuf); f.qr = de('qr')[0] ?? '';
      // Como en la base: lo que el OCR no logra descifrar no discute con nadie. El texto de un PDF digital sí, porque no confunde letras.
      f.texto = de('texto').find((x) => leerCuf(x)) ?? de('texto')[0] ?? de('ocr').find((x) => leerCuf(x)) ?? ''; const c = l.paginas.filter((p) => p.clase !== 'en_blanco'); const pdf = archivo.type === 'application/pdf' || /\.pdf$/i.test(archivo.name); const o = l.datos; const varias = ['qr', 'texto'].some((m) => new Set(de(m).map((x) => leerCuf(x)?.numero).filter(Boolean)).size > 1);
      Object.assign(f, { leida: true, varias, parcial: resumenPaginas(l.paginas).parcial, qr_ajeno: l.avisos.includes(QR_AJENO), motivos: [...(varias ? ['El archivo trae más de una factura: quítelo y agregue cada una por separado.'] : []), ...observar(o), ...(o.documento === 'anulacion' ? [] : noCuadra(o)), ...l.avisos], formato: !pdf ? 'foto' : c.every((p) => p.como === 'texto del PDF') ? 'digital' : 'escaneada', huella: l.sha256, datos: o, paginas: resumenPaginas(l.paginas).texto });
      f.aviso = f.motivos.length > 0 || compararCuf(f.qr, f.texto) !== 'iguales';
    } catch (x) { console.error(x); }
    f.segundos = Math.round((performance.now() - t0) / 100) / 10; mostrar(f, archivo, l); todas.push(f); recalcular();
  }
  e.target.value = ''; ocupado = false; mirarRed(); $('estado').textContent = parada ? 'Volvió la conexión y la lectura se detuvo. Desconecte internet y elija las que faltan.' : `${todas.length} leídas.${sobran ? ` Ya hay ${MUESTRA} ${modalidad() === 'regresion' ? 'documentos' : 'facturas distintas'}: ${sobran === 1 ? 'no se leyó 1 archivo' : `no se leyeron ${sobran} archivos`}.` : ''} Pulse «Ir a la siguiente» y compárelas con el original.`;
};
const equipo = () => ({ Programa: `Lector GD-03 ${REVISION}`, Navegador: navigator.userAgent.match(/(Edg|Firefox|Chrome)\/\d+/)?.[0]?.replace('Edg/', 'Edge/') ?? 'otro', 'Conexión durante la prueba': volvio ? 'volvió en algún momento; la lectura se detuvo' : forzado ? 'la persona confirmó que la quitó' : 'ninguna' });
const guardar = (nombre, t) => { const a = nodo('a', undefined, undefined, { href: direccion(`\ufeff${t.replaceAll('\n', '\r\n')}`, 'text/plain;charset=utf-8'), download: nombre }); a.click(); };
$('bajar').onclick = () => { recalcular(); const r = resumir(facturas(), respaldos(todas), modalidad()); if (!r) return; guardado = $('texto').textContent; guardar(`Resumen_${r.modalidad}_${ESTADO[r.estado].replaceAll(' ', '_')}.txt`, guardado); recalcular(); };
$('excel').onclick = () => {
  const b = libro(hojasDeVerificacion(todas, Object.fromEntries(CAMPOS), `${new Date().toLocaleString('es-BO', { dateStyle: 'short', timeStyle: 'short' }).replace(/\.$/, '')}, con el lector GD-03 ${REVISION}`)); const a = nodo('a', undefined, undefined, { href: direccion(b, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'), download: 'Verificacion_facturas_PRIVADO.xlsx' }); a.click(); $('excel-guardado').hidden = false;
};
$('reporte').onchange = async (e) => {
  const f = e.target.files[0]; if (!f) return; $('caja-sin').hidden = true;
  try { const { filas, archivo } = await abrirReporte(f, excel); const x = estructura(filas, archivo, MES_SIN); if (x.mes && !x.mes.filas) throw new Error(`Este archivo no tiene facturas de ${nombreMes(MES_SIN)}, que es el único mes autorizado. No se analizó.`); $('texto-sin').textContent = `${estructuraEnTexto(x)}\n\n${Object.entries(equipo()).map(([k, v]) => `${k}: ${v}`).join('\n')}`; $('caja-sin').hidden = false; $('estado-sin').textContent = x.reconocido ? 'Analizado.' : 'Analizado, pero no se encontró el renglón de los títulos.'; } catch (x) { $('estado-sin').textContent = x.message; }
  e.target.value = '';
};
$('bajar-sin').onclick = () => guardar('Estructura_ventas_SIN.txt', $('texto-sin').textContent);
$('comprobar').disabled = false; $('revision').textContent = REVISION; mirarRed(); recalcular();
