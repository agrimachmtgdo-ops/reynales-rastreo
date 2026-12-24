// Corre en el navegador, desde el archivo abierto con doble clic. Los motores vienen dentro del mismo archivo: no hay nada que descargar.
const $ = (i) => document.getElementById(i); const nodo = (t, x, p, m = {}) => { const e = document.createElement(t); if (x !== undefined) e.textContent = x; Object.assign(e, m); if (p) p.append(e); return e; };
const bytes = (i) => { const s = atob($(i).textContent); const b = new Uint8Array(s.length); for (let k = 0; k < s.length; k++) b[k] = s.charCodeAt(k); return b; }; const letras = (i) => new TextDecoder().decode(bytes(i));
const direccion = (x, tipo = 'text/javascript') => URL.createObjectURL(new Blob([x], { type: tipo })); const mods = {};
for (const n of ['jsqr', 'pdfjs', 'tesseractmotor', 'tesseract', 'cuf', 'paginas', 'texto', 'detalle', 'interpretar', 'ampliada', 'resumen', 'libro', 'verificacion', 'leer', 'unidades', 'productos', 'correcciones', 'catalogo', 'reporte', 'archivo', 'conciliar', 'ventas', 'informe', 'referencias', 'plantilla', 'formulario', 'clasificar', 'hojas']) mods[n] = direccion(letras(`m-${n}`).replace(/@@([a-z]+)@@/g, (_, d) => mods[d]));
const [{ leerFactura, QR_AJENO }, { leerCuf }, { resumenPaginas }, { noCuadra, observar }, { resumir, resumenEnTexto, compararCuf, repetidas, unicas, revisada, faltan, discrepa, composicion, observacionesDe, dudosas, ESTADO, MINIMO, MUESTRA }, { estructura, estructuraEnTexto, nombreMes }, { abrirReporte }, { hojasDeVerificacion, relacionar, facturaAnulada, respaldos, pendientes, esAnulacion, venta, cufDe }, { libro }, { conciliar, mesesDe, cuentas, estadoDe, SITUACION, ESTADO_CONCILIACION }, { quienComprueba, revisionDocumental, consolidado, movimientos, alertaEnTexto }, { conciliacionEnTexto, hojasDeConciliacion, paraRevisar, respaldosSueltos }, { unidadDe, POR }, { CLASE }, { CORRECCION, pedir, pasar, pasosDe, estadoDeCorreccion }, { VACIO, rangoDe, enArchivo, deArchivo }, { INICIAL, PRODUCTOS_CAIPJ, ESTADO_PRECIO, estadoReal, conPrecio, avanzarPrecio, conCriterio, conCaipj, deCaipj }, { clasificarCaipj, pendientesCaipj, ventasDelFormulario }, { hojasCaipj }, { llenarFormulario }, pdfjs] = await Promise.all(['leer', 'cuf', 'paginas', 'interpretar', 'resumen', 'reporte', 'archivo', 'verificacion', 'libro', 'conciliar', 'ventas', 'informe', 'unidades', 'productos', 'correcciones', 'catalogo', 'referencias', 'clasificar', 'hojas', 'formulario', 'pdfjs'].map((n) => import(mods[n])));
const wasm = { 'jbig2.wasm': bytes('b-jbig2'), 'openjpeg.wasm': bytes('b-openjpeg') };
class DeAdentro { async fetch({ filename }) { const b = wasm[filename]; if (!b) throw new Error('No incluido.'); return b.slice(); } }
// Abierto como archivo suelto, un hilo aparte no puede leer lo que la página tiene en memoria: cada hilo recibe entero lo que necesita.
const hilo = new pdfjs.PDFWorker({ port: new Worker(direccion(bytes('b-pdftrabajador'))) });
const motores = { pdfTrabajador: '', pdf: { worker: hilo, BinaryDataFactory: DeAdentro, useWorkerFetch: false, wasmUrl: 'adentro/' }, // «#»: el lector agrega «/spa.traineddata.gz» al final, y así sigue siendo la misma dirección en memoria.
  ocr: { langPath: `data:;base64,${$('b-spa').textContent}#`, workerPath: direccion(`${letras('b-nucleo')};\n${letras('b-lector')}`), corePath: 'adentro.js', workerBlobURL: false } };
const CAMPOS = [['cuf', 'CUF'], ['emisor_nit', 'NIT del emisor'], ['numero', 'Número'], ['fecha_emision', 'Fecha'], ['comprador', 'Comprador'], ['comprador_nit', 'NIT del comprador'], ['moneda', 'Moneda de origen'], ['tipo_cambio', 'Tipo de cambio impreso'], ['mercaderia', 'Mercadería'], ['flete_nacional', 'Flete nacional'], ['flete_internacional', 'Flete internacional'], ['otros_gastos', 'Otros gastos'], ['descuento', 'Descuento'], ['total', 'Total en la moneda de origen'], ['total_bob', 'Total en bolivianos'], ['lineas', 'Productos: cantidad, unidad, precio e importe']];
/** Se marcan solo al conciliar un mes: así la prueba de regresión sigue siendo la misma. */ const APARTE = [['toneladas', 'Toneladas métricas de cada producto'], ['incoterm', 'Incoterm']];
const REVISION = 'Rev. 8.2 con CAIPJ-03'; // sale en la pantalla, en el resumen y en el Excel, para saber qué programa los hizo
const MES_SIN = '2026-11'; // el único cuya estructura autorizó analizar Gerencia
let sin = null; /** Lo último que se concilió. */ let hecho = null; const delMes = () => modalidad() === 'mes';
const LEIDO = [['bien', 'Bien'], ['mal', 'Mal']]; const NO_LEIDO = [['no figura', 'La factura no lo trae'], ['mal', 'Sí lo trae: no lo leyó']];
const todas = []; /** Los respaldos de anulación se leen y se vinculan, pero no son facturas de la muestra. */ const facturas = () => todas.filter((x) => !esAnulacion(x)); /** mes: todas las de un mes, para conciliarlas con el SIN. regresion: los mismos 20 documentos de la prueba anterior. integral: 20 facturas distintas con su composición. */ const modalidad = () => document.querySelector('input[name=modalidad]:checked').value; const distintas = () => unicas(facturas()).length + (modalidad() === 'regresion' ? respaldos(todas).hay : 0); let listo = false; let ocupado = false; let forzado = false; let volvio = 0;

const libre = () => !navigator.onLine || forzado;
function mirarRed() {
  const r = $('red'); r.className = navigator.onLine ? 'red mal' : 'red'; r.textContent = navigator.onLine ? (listo ? 'Hay conexión: apague el wifi y quite el cable de red antes de elegir archivos' : 'Hay conexión: por ahora no importa, primero compruebe el equipo') : 'Sin conexión';
  if (forzado && navigator.onLine) r.textContent = 'Usted confirmó que apagó el wifi y quitó el cable';
  $('desconectar').hidden = !listo; $('forzar').hidden = !navigator.onLine; for (const i of ['archivos', 'reporte']) $(i).disabled = !(listo && libre() && !ocupado);
  if (listo && !ocupado && !todas.length) $('estado').textContent = libre() ? 'Listo: elija las facturas.' : 'Desconecte internet para continuar.'; if (listo && !sin) $('estado-sin').textContent = libre() ? 'Listo: elija el archivo.' : 'Desconecte internet para continuar.';
}
addEventListener('online', () => { if (todas.length || ocupado) volvio++; mirarRed(); }); addEventListener('offline', mirarRed); $('confirmo').onchange = (e) => { forzado = e.target.checked; mirarRed(); };
addEventListener('beforeunload', (e) => { if (todas.length) e.preventDefault(); });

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
let guardado = null; let conteos = null;
/*CATALOGO*/
/** La conciliación, que se rehace con cada factura, archivo o marca. */
function verConciliacion() {
  hecho = null; const hay = sin && delMes() && $('mes').value; $('resultado').hidden = !hay; if (!hay) return; const c = conciliar(todas, sin, $('mes').value); hecho = c; const e = estadoDe(c); const k = [1, 2, null].map((q) => cuentas(c, q)); const sueltas = cuentas(c, 0); const mes = nombreMes(c.mes); const m = k[2];
  $('veredicto').className = e; $('veredicto').textContent = `${ESTADO_CONCILIACION[e]}. ${m.situaciones.conciliada + m.situaciones.observacion} de ${m.validas} facturas válidas de ${mes} coinciden con su PDF.`;
  const t = $('tabla'); t.replaceChildren(); const fila = (cs, tag = 'td', clase = '') => { const r = nodo('tr', undefined, t, { className: clase }); for (const x of cs) nodo(tag, String(x), r); }; const bs = (n) => n.toLocaleString('es-BO', { minimumFractionDigits: 2, maximumFractionDigits: 2 }); const con = (q) => [...(sueltas.total ? [q(sueltas)] : [])];
  fila(['', 'Primera quincena', 'Segunda quincena', ...con(() => 'Sin ubicar'), 'Mes completo'], 'th'); const linea = (n, q, clase) => fila([n, q(k[0]), q(k[1]), ...con(q), q(m)], 'td', clase); linea('Válidas según el SIN', (x) => x.validas, 'total'); for (const [s, n] of Object.entries(SITUACION)) if (m.situaciones[s] || s === 'conciliada') linea(n, (x) => x.situaciones[s]);
  linea('Bs según el SIN', (x) => bs(x.sin_bs), 'total'); linea('Bs según los PDF', (x) => bs(x.pdf_bs)); linea('Diferencia en Bs', (x) => bs(x.diferencia_bs));
  const g = consolidado(c, cat); for (const n of ['Nacional', 'Exportación', 'Por clasificar']) { const q = [1, 2, 0, null].map((x) => cuentas(c, x, n)); if (!q[3].validas && n === 'Por clasificar') continue; const tm = (x) => g.filter((y) => y.mercado === n && (x === null || y.quincena === x)).reduce((s, y) => s + y.tm, 0).toLocaleString('es-BO', { maximumFractionDigits: 3 }); const f = (i, x) => `${q[i].validas} · ${tm(x)} t`; fila([`${n}: facturas y toneladas`, f(0, 1), f(1, 2), ...con(() => f(2, 0)), f(3, null)]); }
  $('coinciden').textContent = Object.entries(m.campos).map(([d, v]) => `${d}: ${v.bien} de ${v.de}`).join(' · '); const nombre = (x) => `Factura ${x.fila?.numero || x.doc?.datos?.numero || 'sin número'}${x.fila ? `, fila ${x.fila.fila} del SIN` : ''}${x.doc ? `, documento ${x.doc.n} (${x.doc.archivo})` : ''}`; const v = (x) => (x === null || x === '' ? 'nada' : typeof x === 'number' ? bs(x) : x);
  const ver = [...c.avisos, ...c.renglones.filter((x) => x.situacion !== 'conciliada').map((x) => `${nombre(x)}. ${SITUACION[x.situacion]}. ${[...x.campos.filter((y) => !['Coincide', 'Equivalente'].includes(y.resultado)).map((y) => `${y.dato}: el SIN dice «${v(y.sin)}» y el PDF «${v(y.pdf)}»${y.detalle ? ` (${y.detalle})` : ''}`), ...x.notas].join('. ')}`.trim()), ...respaldosSueltos(c).map((a) => `Respaldo de anulación, documento ${a.n} (${a.archivo}). Por revisar a mano: no se pudo identificar sin dudas su factura.`), ...(c.pdf_de_otros_meses.length ? [`${c.pdf_de_otros_meses.length === 1 ? 'Un PDF es' : `${c.pdf_de_otros_meses.length} PDF son`} de otro mes y no se usaron: ${c.pdf_de_otros_meses.map((x) => x.archivo).join(', ')}.`] : [])];
  $('caja-mirar').hidden = !ver.length; $('mirar').replaceChildren(...ver.map((x) => nodo('li', x))); $('texto-conciliacion').textContent = conciliacionEnTexto(c, mes, equipo(), cat);
  $('conciliacion-guardada').hidden = conteos === null; $('conciliacion-guardada').textContent = conteos === $('texto-conciliacion').textContent ? 'Guardado. Está en la carpeta Descargas.' : 'Hubo cambios después de guardar: el archivo guardado ya no vale. Bórrelo y guarde otra vez.';
}
function recalcular() {
  const fs = facturas(); const rel = relacionar(todas); const reps = repetidas(fs); const u = unicas(fs); const listas = u.filter(revisada).length; const revisables = u.filter((x) => x.leida); const alerta = revisables.filter((x) => atencion(x).length && !revisada(x));
  for (const f of todas) f.estado.textContent = !f.datos ? '' : esAnulacion(f) ? `${facturaAnulada(f, todas).texto}. No es una venta.` : [`¿Cuenta como venta? ${venta(f, rel.get(f))}.`, ...pendientes(rel.get(f)), ...rel.get(f).mismoNumero.map((y) => `Tiene el mismo número que la factura ${y.n}, con otro CUF: es otra factura.`), ...rel.get(f).quiza.map((y) => `Tiene el mismo número que la factura ${y.n}, pero falta un CUF para saber si es la misma: compárelas.`)].join(' ');
  for (const f of todas.filter(esAnulacion)) { const { factura: v, posibles } = facturaAnulada(f, todas); f.caja.className = v ? 'lista' : 'alerta'; f.letrero.className = `marca ${v ? 'lista' : 'alerta'}`; f.letrero.textContent = rel.get(f).repite ? `repetida: es el mismo respaldo que el documento ${rel.get(f).repite.n}` : v ? `vinculada con la factura ${v.n}` : posibles.length ? 'por revisar: posible coincidencia' : 'por revisar: sin vincular'; }
  fs.forEach((f, i) => { const d = f.caja; const r = reps[i]; const a = atencion(f); const lista = revisada(f); d.className = r >= 0 ? 'repetida' : !f.leida ? 'alerta' : lista ? 'lista' : a.length ? 'alerta' : ''; f.letrero.className = `marca ${r >= 0 ? '' : lista ? 'lista' : !f.leida || a.length ? 'alerta' : ''}`;
    f.letrero.textContent = r >= 0 ? `repetida: es la misma que la factura ${fs[r].n}, no se cuenta` : !f.leida ? 'no se pudo leer' : lista ? 'revisada' : `${a.length ? 'requiere atención · ' : ''}${faltan(f) === 1 ? 'falta 1 dato' : `faltan ${faltan(f)} datos`}`; });
  verConciliacion(); verCatalogo(); verCaipj(); for (const a of todas) if (esAnulacion(a) && a.leida) verVinculo(a); verToneladas(); const mes = delMes(); if (!hecho) $('caja-catalogo').hidden = $('caja-caipj').hidden = true; $('parte-sin').hidden = !mes; $('caja-resumen').hidden = mes;
  const letrero = (x, t, bien) => { x.letrero.textContent = t; x.letrero.className = `marca ${bien ? 'lista' : 'alerta'}`; x.caja.className = bien ? 'lista' : 'alerta'; };
  if (hecho) { for (const x of hecho.renglones) { if (x.doc) letrero(x.doc, `${SITUACION[x.situacion].replace(/^\S/, (y) => y.toLowerCase())}${paraRevisar(hecho).includes(x) ? ` · revisión del documento: ${revisionDocumental(x).texto.toLowerCase()}` : ''}`, x.situacion === 'conciliada'); for (const a of x.respaldos) letrero(a, x.situacion === 'anulada' ? `respalda la factura ${x.fila.numero}, anulada según el SIN` : 'por revisar: el SIN no tiene anulada su factura', x.situacion === 'anulada'); for (const { doc: a } of x.auxiliares) letrero(a, `vinculada con la factura ${x.fila.numero}, anulada según el SIN`, true); } for (const x of hecho.pdf_de_otros_meses) letrero(x, 'es de otro mes', false); }
  else if (mes) for (const x of fs) if (x.leida && !atencion(x).length) letrero(x, 'leída', true);
  verQuien(); const porMirar = hecho ? paraRevisar(hecho) : []; const hechas = porMirar.filter((x) => !revisionDocumental(x).faltan).length; $('avance').hidden = $('paso4').hidden = mes ? !porMirar.length : !todas.length; $('paso4').querySelector('h2').textContent = mes ? 'Paso 6. Mirar en el original lo que el SIN no trae' : 'Paso 4. Comparar cada dato con el original'; $('muestra').hidden = mes;
  $('paso4').querySelector('p').textContent = mes ? 'El número, la fecha, el comprador y el importe ya los comprobó el archivo del SIN. Falta mirar productos, cantidades, toneladas y precio, y en las exportaciones, además, moneda, tipo de cambio, fletes e Incoterm. Si guarda el Excel antes de terminar, dirá cuáles faltan.' : 'Pulse «Ir a la siguiente», mire el original a la derecha y marque cada dato. Las que requieren atención van primero.';
  const quedan = mes ? porMirar.length - hechas : revisables.length - listas;
  const [van, de] = mes ? [hechas, porMirar.length] : [listas, revisables.length]; $('cuenta').textContent = `Revisadas ${van} de ${de}. ${quedan ? `Falta${quedan === 1 ? '' : 'n'} ${quedan}.` : de ? 'No falta ninguna.' : ''}`; $('barra').max = Math.max(1, de); $('barra').value = van;
  $('alertas').textContent = !mes && alerta.length ? `Requieren atención: ${alerta.length}` : ''; $('alertas').className = !mes && alerta.length ? 'marca alerta' : ''; $('siguiente').hidden = !quedan;
  const integral = modalidad() === 'integral'; const an = respaldos(todas); $('bajar-rotulos').hidden = !todas.some((x) => x.datos?.rotulos); $('requisitos').textContent = mes ? 'Elija todos los PDF de facturas del mes y sus respaldos de anulación. No hay límite.' : integral ? 'Hacen falta 20 facturas distintas, con al menos 3 digitales, 3 escaneadas, 3 fotografías, 3 nacionales y 3 de exportación. Los respaldos de anulación van aparte.' : 'Elija los mismos 20 documentos de la prueba anterior, con sus respaldos de anulación. No se exige ningún formato.';
  $('muestra').textContent = `${integral ? `Prueba integral: ${u.length} de ${MUESTRA} facturas distintas` : `Prueba de regresión: ${u.length + an.hay} de ${MUESTRA} documentos, ${u.length} facturas y ${an.hay} ${an.hay === 1 ? 'respaldo' : 'respaldos'} de anulación`}. Por tipo: ${composicion(fs).map((c) => `${c.nombre}: ${c.hay}${integral && c.faltan ? ` (falta${c.faltan === 1 ? '' : 'n'} ${c.faltan})` : ''}`).join(' · ')}${integral && an.hay ? ` · respaldos de anulación: ${an.hay}, aparte` : ''}`;
  const r = mes ? null : resumir(fs, an, modalidad()); $('excel').hidden = !todas.some((f) => f.datos); $('texto').hidden = $('bajar').hidden = !r; const texto = r ? resumenEnTexto(r, Object.fromEntries(CAMPOS), equipo()) : ''; $('texto').textContent = texto;
  $('falta').className = !r ? 'aviso' : `estado-final ${r.estado}`; $('falta').textContent = !fs.length ? 'Todavía no hay facturas.' : !r ? `Hacen falta al menos ${MINIMO} facturas distintas: con menos, el resumen podría describir a una sola.` : `${ESTADO[r.estado]}. ${r.estado === 'parcial' ? `Falta: ${r.falta.join('; ')}.` : r.estado === 'observaciones' ? 'No falta trabajo, pero hay casos que mirar.' : 'Todo está revisado y sin observaciones.'}`;
  // Aquí sí se dice cuál es cada una, porque esta lista no sale de la pantalla.
  const dud = dudosas(u); const casos = [...u.flatMap((f, i) => observacionesDe(f, dud[i]).map((t) => [f, t])), ...todas.filter((f) => esAnulacion(f) && !rel.get(f).repite && !facturaAnulada(f, todas).factura).map((f) => [f, facturaAnulada(f, todas).texto])]; $('casos').hidden = !casos.length;
  $('contadores').textContent = r ? `Ilegibles: ${r.no_se_pudieron_leer} · Lecturas parciales: ${r.lecturas_parciales} · Errores críticos: ${r.errores_criticos} · Discrepancias pendientes: ${r.cuf.sin_resolver}` : ''; $('lista-casos').replaceChildren(...casos.map(([f, t]) => nodo('li', `${esAnulacion(f) ? 'Anulación' : 'Factura'} ${f.n} (${f.archivo}): ${t}`)));
  $('bajar').textContent = r && r.estado !== 'parcial' ? `Guardar el resumen ${ESTADO[r.estado].toLowerCase()}` : 'Guardar un resumen parcial'; $('bajar').className = r && r.estado !== 'parcial' ? 'fuerte' : '';
  $('guardado').hidden = guardado === null; $('guardado').textContent = guardado === texto ? 'Guardado. Está en la carpeta Descargas.' : 'Hubo cambios después de guardar: el archivo guardado ya no vale. Bórrelo y guarde otra vez.';
}
for (const i of document.querySelectorAll('input[name=modalidad]')) i.onchange = recalcular;
/** Las toneladas de cada producto, con la equivalencia o la corrección que se usó. */
function verToneladas() {
  for (const x of hecho?.renglones ?? []) { const v = x.doc?.cajas?.toneladas?.valor; if (v) v.textContent = movimientos({ ...hecho, renglones: [x] }, cat).filter((m) => !m.servicio || m.tm_procesadas !== null).map((m) => `${cif(m.tm ?? m.tm_procesadas) || `pendiente (${m.conversion.motivo.toLowerCase()})`}${m.corregido ? ', con corrección autorizada' : m.conversion.por === 'unidad' || !m.conversion.por ? '' : `, ${POR[m.conversion.por].toLowerCase()}: ${cif(m.conversion.factor)} kg`}${m.servicio ? ', procesadas como servicio' : ''}: ${m.producto}`).join('\n') || '(no corresponde)'; }
}
/** Al conciliar, cada dato muestra quién lo comprueba. Lo que ya comprobó el archivo del SIN no se marca como revisado por una persona: son dos controles. */
function verQuien() {
  const de = new Map(hecho?.renglones.filter((x) => x.doc).map((x) => [x.doc, x]));
  for (const f of facturas()) for (const k in f.cajas ?? {}) { const { caja, marcas, sello } = f.cajas[k]; const q = de.has(f) ? quienComprueba(de.get(f), k) : k in f.aparte ? 'no aplica' : 'persona'; caja.hidden = q === 'no aplica'; marcas.hidden = q === 'sin'; sello.hidden = q !== 'sin'; }
}
/** Por qué hay que mirar una factura antes que las demás. */
const atencion = (f) => [...(discrepa(f) ? ['El QR no dice lo mismo que el CUF impreso.'] : []), ...(f.parcial ? ['Hay páginas que no se pudieron leer.'] : []), ...f.motivos];
$('siguiente').onclick = () => { const u = hecho ? paraRevisar(hecho).filter((x) => revisionDocumental(x).faltan).map((x) => x.doc) : unicas(facturas()).filter((x) => x.leida && !revisada(x)); const f = u.find((x) => atencion(x).length) ?? u[0]; if (!f) return; for (const x of todas) x.caja.open = x === f; requestAnimationFrame(() => { scrollTo(0, f.caja.getBoundingClientRect().top + scrollY - $('avance').offsetHeight - 60); f.caja.querySelector('summary').focus({ preventScroll: true }); }); };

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
  const verBloqueo = () => { bloqueo.hidden = !discrepa(f); }; for (const [k] of CAMPOS) f.marcas[k] = 'sin revisar'; f.aparte = Object.fromEntries(APARTE.map(([k]) => [k, 'sin revisar'])); f.cajas = {}; verBloqueo();
  for (const [k, nombre] of [...CAMPOS, ...APARTE]) {
    if (k === 'cuf' && f.qr && f.texto && f.qr !== f.texto) continue;
    const v = k === 'cuf' ? f.qr || f.texto : k === 'toneladas' ? 'Se calculan al conciliar': l.datos[k]; const caja = nodo('div', undefined, datos, { className: 'dato' }); nodo('b', nombre, caja); const nada = v === null || v === '' || (k === 'lineas' && !v.length);
    nodo('div', nada ? '(no leyó nada)' : k === 'lineas' ? v.map((x) => `${x.cantidad ?? '?'} ${x.unidad} de ${x.descripcion}, a ${x.precio ?? '?'}, importe ${x.importe ?? '?'}`).join('\n') : k === 'moneda' && l.datos.moneda_impresa ? `${v} (dice «${l.datos.moneda_impresa}»)` : k === 'fecha_emision' ? v.split('-').reverse().join('/') : typeof v === 'number' ? v.toLocaleString('es-BO', { maximumFractionDigits: 10 }) : String(v), caja, { className: k === 'cuf' && !nada ? 'valor cuf' : 'valor' });
    if (k === 'cuf' && !nada) nodo('div', `${compararCuf(f.qr, f.texto) === 'iguales' ? 'El QR y lo impreso dicen lo mismo.' : f.qr ? 'Salió solo del QR: lo impreso no se pudo leer bien.' : 'No se encontró el QR: salió solo de lo impreso.'} Compárelo entero con el que está debajo del número de factura, y con más cuidado el final: ${v.slice(-15).replace(/(.{5})(?=.)/g, '$1 ')}`, caja, { className: 'aviso' });
    const m = nodo('div', undefined, caja, { className: 'marcas', role: 'radiogroup', ariaLabel: nombre }); const sello = nodo('div', 'Coincide con el archivo del SIN', caja, { className: 'sello', hidden: true }); f.cajas[k] = { caja, marcas: m, sello, valor: caja.querySelector('.valor') };
    for (const [valor, t] of nada ? NO_LEIDO : LEIDO) etiqueta(m, `${f.n}-${k}`, valor, t, false, () => { (k in f.aparte ? f.aparte : f.marcas)[k] = valor; if (k === 'cuf') { f.igual = valor === 'mal' ? 'ninguno' : ''; if (valor !== 'mal') { f.resolvio = ''; for (const x of quien.querySelectorAll('input')) x.checked = false; } verBloqueo(); if (valor === 'mal') caja.after(bloqueo); } recalcular(); }, valor === 'mal');
  }
  // Ni el CUF ni lo que no se leyó se dan por buenos de una vez: hay que mirarlos.
  nodo('button', 'Los demás datos leídos están bien', datos).onclick = () => { for (const [k] of [...CAMPOS, ...APARTE]) if (k !== 'cuf' && (f.aparte[k] ?? f.marcas[k]) === 'sin revisar' && f.cajas[k] && !f.cajas[k].caja.hidden && !f.cajas[k].marcas.hidden) d.querySelector(`input[name="${f.n}-${k}"][value="bien"]`)?.click(); };
  conQuitar(datos);
  abrir();
}
let ultima = 0;
$('archivos').onchange = async (e) => {
  const lista = [...e.target.files]; ocupado = true; mirarRed(); let parada = false; let sobran = 0;
  for (const [i, archivo] of lista.entries()) {
    if (!libre()) { parada = true; break; } if (!delMes() && distintas() >= MUESTRA) { sobran = lista.length - i; break; }
    const f = { n: ++ultima, archivo: archivo.name, datos: null, paginas: '', leida: false, parcial: false, aviso: false, qr_ajeno: false, formato: 'digital', segundos: 0, qr: '', texto: '', igual: '', resolvio: '', huella: '', motivos: [], marcas: {} }; const t0 = performance.now(); let l = null;
    try {
      l = await leerFactura(archivo, (x) => { $('estado').textContent = `Factura ${i + 1} de ${lista.length}. ${x}`; }, motores); const de = (m) => l.lecturas.filter((x) => m === x.metodo).map((x) => x.cuf); f.qr = de('qr')[0] ?? '';
      // Como en la base: lo que el OCR no logra descifrar no discute con nadie. El texto de un PDF digital sí, porque no confunde letras.
      f.texto = de('texto').find((x) => leerCuf(x)) ?? de('texto')[0] ?? de('ocr').find((x) => leerCuf(x)) ?? ''; const c = l.paginas.filter((p) => p.clase !== 'en_blanco'); const pdf = archivo.type === 'application/pdf' || /\.pdf$/i.test(archivo.name); const o = l.datos; const varias = ['qr', 'texto'].some((m) => new Set(de(m).map((x) => leerCuf(x)?.numero).filter(Boolean)).size > 1);
      Object.assign(f, { leida: true, varias, parcial: resumenPaginas(l.paginas).parcial, qr_ajeno: l.avisos.includes(QR_AJENO), motivos: [...(varias ? ['El archivo trae más de una factura: quítelo y agregue cada una por separado.'] : []), ...observar(o), ...(o.documento === 'anulacion' ? [] : noCuadra(o)), ...l.avisos], formato: !pdf ? 'foto' : c.every((p) => p.como === 'texto del PDF') ? 'digital' : 'escaneada', huella: l.sha256, datos: o, paginas: resumenPaginas(l.paginas).texto });
      f.aviso = f.motivos.length > 0 || compararCuf(f.qr, f.texto) !== 'iguales';
    } catch (x) { console.error(x); }
    f.segundos = Math.round((performance.now() - t0) / 100) / 10; mostrar(f, archivo, l); todas.push(f); if (!delMes()) recalcular();
  }
  e.target.value = ''; ocupado = false; if (delMes()) recalcular(); mirarRed(); $('estado').textContent = parada ? 'Volvió la conexión y la lectura se detuvo. Desconecte internet y elija las que faltan.' : `${todas.length} leídas.${sobran ? ` Ya hay ${MUESTRA} ${modalidad() === 'regresion' ? 'documentos' : 'facturas distintas'}: ${sobran === 1 ? 'no se leyó 1 archivo' : `no se leyeron ${sobran} archivos`}.` : ''} ${delMes() ? (sin ? 'La conciliación está abajo.' : 'Ahora elija el archivo de ventas del SIN.') : 'Pulse «Ir a la siguiente» y compárelas con el original.'}`;
};
const equipo = () => ({ Programa: `Lector GD-03 ${REVISION}`, Navegador: navigator.userAgent.match(/(Edg|Firefox|Chrome)\/\d+/)?.[0]?.replace('Edg/', 'Edge/') ?? 'otro', 'Conexión durante la prueba': volvio ? 'volvió en algún momento; la lectura se detuvo' : forzado ? 'la persona confirmó que la quitó' : 'ninguna' });
const guardar = (nombre, t) => { const a = nodo('a', undefined, undefined, { href: direccion(`\ufeff${t.replaceAll('\n', '\r\n')}`, 'text/plain;charset=utf-8'), download: nombre }); a.click(); };
$('bajar').onclick = () => { recalcular(); const r = resumir(facturas(), respaldos(todas), modalidad()); if (!r) return; guardado = $('texto').textContent; guardar(`Resumen_${r.modalidad}_${ESTADO[r.estado].replaceAll(' ', '_')}.txt`, guardado); recalcular(); };
const cuando = () => `${new Date().toLocaleString('es-BO', { dateStyle: 'short', timeStyle: 'short' }).replace(/\.$/, '')}, con el lector GD-03 ${REVISION}`;
const guardarExcel = (hojas, nombre) => nodo('a', undefined, undefined, { href: direccion(libro(hojas), 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'), download: nombre }).click();
$('excel').onclick = () => { guardarExcel(hojasDeVerificacion(todas, Object.fromEntries(CAMPOS), cuando()), 'Verificacion_facturas_PRIVADO.xlsx'); $('excel-guardado').hidden = false; };
$('bajar-conciliacion').onclick = () => { recalcular(); conteos = $('texto-conciliacion').textContent; guardarExcel([...hojasDeConciliacion(hecho, nombreMes(hecho.mes), cuando(), cat), ...hojasCaipj(clasificarCaipj(hecho, cat, propio), `PRIVADO: lleva datos fiscales. Queda en este equipo; no se envía ni se comparte sin autorización de Gerencia. ${nombreMes(hecho.mes)}. Guardado: ${cuando()}`)], `Conciliacion_SIN_${hecho.mes}_PRIVADO.xlsx`); recalcular(); };
$('bajar-conteos').onclick = () => { recalcular(); conteos = $('texto-conciliacion').textContent; guardar(`Resumen_conciliacion_${hecho.mes}.txt`, conteos); recalcular(); };
$('bajar-rotulos').onclick = () => guardar('Rotulos_respaldos_anulacion.txt', `CÓMO ESTÁN HECHOS LOS RESPALDOS DE ANULACIÓN\nSolo palabras de formulario. Los números, nombres, fechas y códigos se reemplazaron por su tipo.\n\n${todas.filter((x) => x.datos?.rotulos).map((x, i) => `RESPALDO ${i + 1}, ${x.formato}\n${x.datos.rotulos.join('\n')}`).join('\n\n')}\n\nPrograma: Lector GD-03 ${REVISION}`);
$('mes').onchange = () => { recalcular(); };
$('reporte').onchange = async (e) => {
  const f = e.target.files[0]; if (!f) return; sin = null; $('caja-sin').hidden = $('elegir-mes').hidden = true; $('mes').replaceChildren();
  try {
    const { filas, archivo } = await abrirReporte(f, excel); const meses = mesesDe(filas); if (!meses.length) conciliar([], filas, ''); if (!meses.length) throw new Error('El archivo no trae ninguna factura con fecha.');
    for (const m of meses) nodo('option', nombreMes(m), $('mes'), { value: m }); $('elegir-mes').hidden = meses.length < 2; sin = filas; $('estado-sin').textContent = `Archivo leído: ${meses.map(nombreMes).join(', ')}.${todas.length ? '' : ' Ahora elija las facturas de ese mes.'}`;
    if (meses.includes(MES_SIN)) { $('texto-sin').textContent = `${estructuraEnTexto(estructura(filas, archivo, MES_SIN))}\n\n${Object.entries(equipo()).map(([k, v]) => `${k}: ${v}`).join('\n')}`; $('caja-sin').hidden = false; }
  } catch (x) { sin = null; $('estado-sin').textContent = x.message; }
  e.target.value = ''; recalcular();
};
$('bajar-sin').onclick = () => guardar('Estructura_ventas_SIN.txt', $('texto-sin').textContent);
$('comprobar').disabled = false; $('revision').textContent = REVISION; mirarRed(); recalcular();
