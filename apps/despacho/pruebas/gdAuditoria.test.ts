import assert from 'node:assert/strict';
import { test } from 'node:test';
import { crc32 } from 'node:zlib';
import { cambioCuadra, cambioImplicito, interpretar, monedaDe, noCuadra, observar, type DatosLeidos, type Pagina, type Palabra } from '../src/lib/gd/lectura/interpretar.ts';
import { cifra, enderezar } from '../src/lib/gd/lectura/texto.ts';
import { puntaje, zonaTabla } from '../src/lib/gd/lectura/detalle.ts';
import { libro } from '../src/lib/gd/lectura/libro.ts';
import { raizCuf, repetidas, resumenEnTexto, resumir, type Marca } from '../src/lib/gd/lectura/resumen.ts';
import { controlar, cufDe, facturaAnulada, hojasDeVerificacion, pendientes, relacionar, respaldos, venta, type Documento } from '../src/lib/gd/lectura/verificacion.ts';
import { anulacionPdf, cufFicticio, facturaPdf, modeloPdf, type Modelo } from './facturasFicticias.ts';

/** Lo que encontró la auditoría independiente de la prueba local del 23 de diciembre de 2026, reproducido con documentos ficticios. */
async function paginas(pdf: Uint8Array): Promise<Pagina[]> {
  const { getDocument } = await import('pdfjs-dist/legacy/build/pdf.mjs'); const d = await getDocument({ data: pdf, verbosity: 0 }).promise; const r: Pagina[] = [];
  for (let n = 1; n <= d.numPages; n++) { const p = await d.getPage(n); const v = p.getViewport({ scale: 1 }); const c = await p.getTextContent(); r.push({ n, ancho: v.width, palabras: c.items.flatMap((i) => ('str' in i && i.str.trim() ? [{ t: i.str, x: i.transform[4], y: v.height - i.transform[5] - i.height, w: i.width, h: i.height || 8 }] : [])) }); }
  return r;
}
const lee = async (f: Modelo) => interpretar(await paginas(await modeloPdf(f)));
const HARINA = { codigo: 'PT-011', cantidad: 40, unidad: 'TONELADA', descripcion: 'HARINA INTEGRAL DE SOYA', precio: 300 }; const ACEITE = { codigo: 'PT-020', cantidad: 1250, unidad: 'KILOGRAMO', descripcion: 'ACEITE CRUDO DE SOYA EN TAMBOR DE 200 KG, CALIDAD 1 PARA ALIMENTO BALANCEADO DE USO INDUSTRIAL', precio: 8, descuento: 200 }; const SOYA = { codigo: '1201.90.00.00', cantidad: 58, unidad: 'TONELADA METRICA', descripcion: 'SOYA EN GRANO', precio: 540.12345 };
const EXPO: Modelo = { numero: 201, exportacion: true, cliente: '2046', tipoCambio: '11.67400', tasa: 11.674, lineas: [SOYA], nacionales: [['FLETE PLANTA - FRONTERA', 200]], internacionales: [['FLETE FRONTERA - PUNO', 1200]] };

test('1. nacionales: los productos salen con títulos en varios renglones, columnas pegadas o sin títulos', async () => {
  const espera = [HARINA, ACEITE].map((l) => ({ ...l, descuento: l === ACEITE ? 200 : 0, importe: l === ACEITE ? 9800 : 12000, clase: 'producto' }));
  for (const titulos of ['centrados', 'arriba', 'abajo', 'ninguno'] as const) for (const apretada of [true, false]) for (const decimal of ['.', ','] as const) {
    const d = await lee({ numero: 101, titulos, apretada, decimal, lineas: [HARINA, ACEITE] }); assert.deepEqual(d.lineas, espera, `${titulos} ${apretada} ${decimal}`); assert.deepEqual([d.moneda, d.total, d.subtotal], ['BOB', 21800, 21800]); assert.deepEqual(noCuadra(d), []); assert.equal(observar(d).some((x) => /No se leyeron los títulos/.test(x)), titulos === 'ninguno');
  }
});
test('1. la segunda hoja que no repite los títulos usa las columnas de la primera', async () => {
  const p = await paginas(await facturaPdf({ numero: 47, dosPaginas: true, lineas: Array.from({ length: 6 }, (_, i) => ({ ...HARINA, codigo: `PT-0${i}`, cantidad: i + 1 })) })); const d = interpretar([p[0]!, { ...p[1]!, palabras: p[1]!.palabras.filter((w) => w.y > 70) }]); assert.deepEqual(d.lineas.map((x) => [x.codigo, x.cantidad, x.unidad, x.descripcion, x.importe]), Array.from({ length: 6 }, (_, i) => [`PT-0${i}`, i + 1, 'TONELADA', 'HARINA INTEGRAL DE SOYA', 300 * (i + 1)])); assert.deepEqual(noCuadra(d), []);
  // Aunque en la segunda hoja un importe no dé la cuenta, sus columnas se conocen por la primera.
  const m = interpretar([p[0]!, { ...p[1]!, palabras: p[1]!.palabras.filter((w) => w.y > 70).map((w) => (w.t === '1,500.00' ? { ...w, t: '1,999.00' } : w)) }]); assert.deepEqual(m.lineas.map((x) => x.importe), [300, 600, 900, 1200, 1999, 1800]); assert.equal(m.notas.length, 0); assert.equal(noCuadra(m).filter((x) => x.startsWith('Renglón')).length, 1);
});
test('1. si no se reconoció un título, o hay otro número cerca, la cuenta dice cuál es cuál', async () => {
  const p = (await paginas(await modeloPdf({ numero: 101, lineas: [HARINA, ACEITE] })))[0]!; const sin = (re: RegExp) => interpretar([{ ...p, palabras: p.palabras.filter((w) => !(re.test(w.t) && w.y < 200)) }]).lineas.map((l) => [l.codigo, l.cantidad, l.unidad, l.precio, l.descuento, l.importe]);
  const bien = [['PT-011', 40, 'TONELADA', 300, 0, 12000], ['PT-020', 1250, 'KILOGRAMO', 8, 200, 9800]]; for (const re of [/^SUBTOTAL$/, /^(PRECIO|UNITARIO)$/, /^DESCUENTO$/, /^(UNIDAD DE|MEDIDA)$/, /^(CÓDIGO|PRODUCTO \/|SERVICIO)$/, /^(SUBTOTAL|UNIDAD DE|MEDIDA|DESCUENTO)$/]) assert.deepEqual(sin(re), bien, String(re));
  const y = p.palabras.find((w) => w.t === 'PT-011')!.y; const q = p.palabras.find((w) => /^40\.00/.test(w.t))!; const ruido = interpretar([{ ...p, palabras: [...p.palabras, { t: '7', x: q.x + q.w + 3, y, w: 4, h: 7.5 }] }]); assert.deepEqual([ruido.lineas[0]!.cantidad, ruido.lineas[0]!.importe], [40, 12000]);
});
test('1. si la cuenta no da, se muestra lo impreso y se avisa: no se elige otro número', async () => {
  const p = await paginas(await modeloPdf({ numero: 101, apretada: true, lineas: [HARINA] })); const cambiado = p.map((x) => ({ ...x, palabras: x.palabras.map((w) => (w.t === '300.00' ? { ...w, t: '350.00' } : w)) })); const d = interpretar(cambiado); assert.equal(d.lineas[0]!.precio, 350); assert.match(noCuadra(d)[0]!, /Renglón 1: cantidad por precio da 14\.000,00 y dice 12\.000,00/);
  const sin = interpretar(p.map((x) => ({ ...x, palabras: x.palabras.map((w) => ({ ...w, t: w.t.replace(/^40\.00 ?/, '') })) }))); assert.deepEqual([sin.lineas[0]!.cantidad, sin.lineas[0]!.precio, sin.lineas[0]!.importe], [null, 300, 12000]); assert.match(observar(sin).join(), /Renglón 1: no se leyó la cantidad\. Complételo con el original\. El importe entre el precio da 40\./);
  assert.match(observar({ ...d, lineas: [] }).join(), /No se leyó ningún renglón/);
});
test('2. exportaciones: el rótulo del total se parte en dos y ya no pasa por un gasto', async () => {
  for (const monedaTotal of ['DÓLAR ESTADOUNIDENSE', 'DOLAR', 'USD', 'DOLARES AMERICANOS']) {
    const d = await lee({ ...EXPO, monedaTotal }); assert.deepEqual([d.mercaderia, d.flete_nacional, d.flete_internacional, d.otros_gastos, d.total, d.total_bob], [31327.16, 200, 1200, null, 32727.16, 382056.87], monedaTotal); assert.deepEqual(noCuadra(d), []);
  }
  const s = await lee({ ...EXPO, valorBruto: true, internacionales: [['FLETE FRONTERA - PUNO', 1200], ['SEGURO HASTA PUNO', 50]] }); assert.deepEqual([s.otros_gastos, s.total], [50, 32777.16]); assert.match(s.notas.join(), /«PRECIO VALOR BRUTO» repite la suma de lo anterior/); assert.deepEqual(s.gastos.map((g) => g.campo), ['flete_nacional', 'subtotal', 'subtotal', 'flete_internacional', 'otros_gastos', 'subtotal']);
  // Un flete que vale justo lo mismo que la mercadería sigue siendo un flete.
  const f = await lee({ ...EXPO, lineas: [{ ...SOYA, cantidad: 1, precio: 200 }], nacionales: [['FLETE PLANTA - FRONTERA', 200]] }); assert.deepEqual([f.mercaderia, f.flete_nacional, f.otros_gastos], [200, 200, null]);
});
test('3. tipo de cambio: es el de su rótulo, no el código de cliente del mismo renglón', async () => {
  const d = await lee(EXPO); assert.deepEqual([d.tipo_cambio, d.tipo_cambio_impreso], [11.674, '11.67400']); assert.ok(Math.abs(cambioImplicito(d)! - 11.674) < 1e-4); assert.deepEqual(observar(d), []);
  assert.equal((await lee({ ...EXPO, decimal: ',', tipoCambio: '20.46', tasa: 20.46 })).tipo_cambio, 20.46); assert.equal(cifra('20.46', ','), 20.46); assert.equal(cifra('2.046', ','), 2046); assert.equal(cifra('6.500,00', '.'), 6500); assert.equal(cifra('2,046', '.'), 2046);
  // «11.674» se puede leer de dos maneras: deciden los dos totales impresos, no un valor fijo.
  for (const decimal of ['.', ','] as const) for (const tipoCambio of ['11.674', '11,674']) assert.equal((await lee({ ...EXPO, decimal, tipoCambio })).tipo_cambio, 11.674, `${decimal} ${tipoCambio}`);
  const dudoso = await lee({ ...EXPO, tipoCambio: '2.046', cliente: 'C-01' }); assert.match(observar(dudoso).join(), /se puede leer como 2,046 o como 2046/);
});
test('3. un tipo de cambio que no concuerda se avisa y no se corrige', async () => {
  const d = await lee({ ...EXPO, tipoCambio: '2046' }); assert.equal(d.tipo_cambio, 2046); assert.match(observar(d).join(), /El tipo de cambio leído es 2046, y los dos totales implican 11,674\. No se corrigió/); const m = await lee({ ...EXPO, tipoCambio: '6.96000' }); assert.equal(m.tipo_cambio, 6.96); assert.equal(observar(m).length, 1);
  assert.equal(cambioCuadra(11.67, 32727.16, 382056.87, 2), true); assert.equal(cambioCuadra(11.67, 32727.16, 382056.87, 5), false); assert.equal(cambioImplicito({ total: null, total_bob: 5 }), null);
});
test('4. moneda de origen, total en divisa, tipo de cambio y total en bolivianos, cada uno en su lugar', async () => {
  for (const [moneda, monedaTotal] of [['DÓLAR ESTADOUNIDENSE', 'DÓLAR ESTADOUNIDENSE'], ['', 'DÓLAR ESTADOUNIDENSE'], ['DÓLAR', 'MONEDA DE ORIGEN']] as const) { const d = await lee({ ...EXPO, moneda, monedaTotal }); assert.deepEqual([d.moneda, d.total, d.total_bob], ['USD', 32727.16, 382056.87], `${moneda}/${monedaTotal}`); }
  const e = await lee({ ...EXPO, moneda: 'EURO', monedaTotal: 'EURO' }); assert.deepEqual([e.moneda, e.moneda_impresa, e.total], ['', 'EURO', 32727.16]); assert.match(observar(e).join(), /está en EURO/); const c = await lee({ ...EXPO, moneda: 'EURO' }); assert.equal(c.moneda, ''); assert.match(observar(c).join(), /más de una manera: EUR y USD/);
  const u = await lee({ ...EXPO, monedaTotal: 'EURO' }); assert.equal(u.moneda, ''); assert.match(observar(u).join(), /USD y EUR/);
  assert.deepEqual(['US$', '$us', 'Dólares americanos', 'Bs', 'BOLIVIANOS', 'Nuevos soles', 'DOLAR CANADIENSE', 'C-01'].map(monedaDe), ['USD', 'USD', 'USD', 'BOB', 'BOB', 'PEN', '', '']);
  const p = await paginas(await modeloPdf(EXPO)); const sin = interpretar(p.map((x) => ({ ...x, palabras: x.palabras.filter((w) => !/ESTADOUNIDENSE|D[ÓO]LAR/.test(w.t)) }))); assert.equal(sin.total === sin.total_bob, false); assert.match(observar(sin).join(), /No se identificó la moneda/);
});

let serie = 0; const doc = (datos: DatosLeidos, m: Partial<Documento> = {}): Documento => { const n = m.n ?? ++serie; return { n, archivo: `ficticio-${n}.pdf`, datos, paginas: 'Se leyó su única página: 1 con texto.', motivos: observar(datos), formato: 'digital', leida: true, parcial: false, aviso: false, qr_ajeno: false, segundos: 1, qr: datos.cuf, texto: datos.cuf, igual: '', resolvio: '', huella: `h${n}`, marcas: { cuf: 'bien', total: 'bien' } as Record<string, Marca>, ...m }; };
const anula = async (x: Parameters<typeof anulacionPdf>[0]) => interpretar(await paginas(await anulacionPdf(x)));
test('5. anulación: se reconoce, se vincula por el CUF y nunca es una venta', async () => {
  const a = await anula({ numero: 306, sucursal: 1 }); assert.deepEqual([a.documento, a.cuf, a.numero, a.emisor_nit, a.fecha_emision, a.fecha_anulacion, a.motivo_anulacion], ['anulacion', cufFicticio(306, { sucursal: 1 }), '306', '1000000600', '2026-06-14', '2026-06-20', 'FACTURA MAL EMITIDA']); assert.deepEqual(observar(a), []);
  for (const [titulo, frase] of [['ANULACIÓN DE DOCUMENTO FISCAL', ''], ['Sistema de facturación', 'Le comunicamos que la factura ha sido ANULADA.'], ['SOLICITUD DE ANULACIÓN DE FACTURA', '']] as const) assert.equal((await anula({ numero: 9, titulo, frase })).documento, 'anulacion', titulo);
  const [f0, f1] = await Promise.all([lee({ numero: 306, lineas: [HARINA] }), lee({ numero: 306, sucursal: 1, lineas: [ACEITE] })]); const xs = [doc(f0), doc(f1), doc(a)]; const r = relacionar(xs);
  assert.equal(facturaAnulada(xs[2]!, xs).factura, xs[1]); assert.deepEqual(xs.slice(0, 2).map((x) => venta(x, r.get(x)!)), ['Sí, sin confirmar ante el SIN', `Apartada: respaldo de anulación en el documento ${xs[2]!.n}, sin confirmar ante el SIN`]); assert.equal(r.get(xs[2]!)!.repite, null);
  // Sin CUF, el número no alcanza: se sugieren las dos y no se vincula ninguna.
  const s = doc(await anula({ numero: 306, conCuf: false })); const v = facturaAnulada(s, [...xs, s]); assert.equal(v.factura, null); assert.deepEqual(v.posibles, xs.slice(0, 2)); assert.match(v.texto, /^Posible coincidencia con la factura \d+ o la factura \d+, pendiente de revisión: no se leyó el CUF y solo coincide el número/); assert.equal(venta(xs[0]!, relacionar([...xs, s]).get(xs[0]!)!), 'Sí, sin confirmar ante el SIN');
  assert.match(facturaAnulada(doc(await anula({ numero: 7 })), xs).texto, /^Sin su factura/); const otra = facturaAnulada(doc(await anula({ numero: 306, sucursal: 2 })), xs); assert.deepEqual([otra.factura, otra.posibles], [null, []]);
  // El CUF puede venir sin su rótulo, dentro de una frase: vale solo si está completo.
  const frase = (k: string) => interpretar([{ n: 1, ancho: 600, palabras: [`Se registró la anulación de la factura con código ${k} a solicitud del emisor`, 'Gracias'].map((t, i) => ({ t, x: 40, y: 40 + i * 20, w: t.length * 5, h: 9 })) }]); const k = cufFicticio(306); assert.deepEqual([frase(k).documento, frase(k).cuf, frase(k.slice(0, -1)).cuf], ['anulacion', k, '']);
});
test('auditoría de la Rev. 5: un respaldo con el CUF recortado o con otro final no se vincula ni quita la venta', async () => {
  const [f, g, a] = await Promise.all([lee({ numero: 306, lineas: [HARINA] }), lee({ numero: 306, sucursal: 1, lineas: [ACEITE] }), anula({ numero: 306 })]); const K = cufFicticio(306); const cambiado = `${K.slice(0, -1)}${K.endsWith('A') ? 'B' : 'A'}`;
  for (const [cuf, porque] of [[cambiado, 'el CUF empieza igual y termina distinto'], [K.slice(0, -1), 'el CUF de este respaldo puede estar recortado'], [K.slice(0, -8), 'el CUF de este respaldo puede estar recortado']] as const) {
    const xs = [doc(f), doc(g), doc({ ...a, cuf })]; const v = facturaAnulada(xs[2]!, xs); assert.deepEqual([v.factura, v.posibles], [null, [xs[0]!]]); assert.equal(v.texto, `Posible coincidencia con la factura ${xs[0]!.n}, pendiente de revisión: ${porque}`); const r = relacionar(xs);
    assert.deepEqual(xs.slice(0, 2).map((x) => venta(x, r.get(x)!)), ['Sí, sin confirmar ante el SIN', 'Sí, sin confirmar ante el SIN']); assert.deepEqual([r.get(xs[0]!)!.anulaciones, r.get(xs[0]!)!.posibles, r.get(xs[1]!)!.posibles], [[], [xs[2]!], []]); assert.match(pendientes(r.get(xs[0]!)!).join(), /Posible anulación .* no la quita de las ventas/); assert.deepEqual(respaldos(xs), { hay: 1, unidas: 0, por_revisar: 1 });
    const h = hojasDeVerificacion(xs, {}, 'hoy'); const fila = h[0]!.filas[0]!; const col = (t: string) => fila[h[0]!.columnas.findIndex(([c]) => c === t)]; assert.deepEqual([col('¿Cuenta como venta?'), col('Respaldo de anulación')], ['Sí, sin confirmar ante el SIN', `Por revisar: posible, en el documento ${xs[2]!.n}`]); assert.equal(h[5]!.filas[0]![h[5]!.columnas.findIndex(([c]) => c === 'Factura')], undefined);
  }
  // Tampoco si el QR y lo impreso del respaldo se contradicen, ni si la incompleta es la factura. Idéntico, se vincula y se cuenta una vez aunque esté dos veces.
  const mal = doc(a, { texto: cambiado }); assert.match(facturaAnulada(mal, [doc(f), mal]).texto, /el QR y el CUF impreso de este respaldo no dicen lo mismo/); const corta = doc({ ...f, cuf: K.slice(0, -1) }); const b = doc(a); assert.match(facturaAnulada(b, [corta, b]).texto, /el CUF de la factura puede estar recortado/); assert.equal(venta(corta, relacionar([corta, b]).get(corta)!), 'Sí, sin confirmar ante el SIN');
  const dos = [doc(f), doc(a), doc(a)]; assert.equal(facturaAnulada(dos[1]!, dos).texto, `Vinculada con la factura ${dos[0]!.n}: CUF completo e idéntico`); assert.deepEqual(respaldos(dos), { hay: 1, unidas: 1, por_revisar: 0 });
  // Dos facturas con el mismo comienzo de CUF: ninguna sale de las ventas sola.
  const par = [doc(f), doc({ ...f, cuf: cambiado })]; const rp = relacionar(par); assert.deepEqual(par.map((x) => venta(x, rp.get(x)!)), ['Sí, sin confirmar ante el SIN', 'Sí, sin confirmar ante el SIN']); assert.equal(de(controlar(par[1]!, rp.get(par[1]!)!), 'CUF parecido').resultado, 'Por revisar'); assert.deepEqual(rp.get(par[1]!)!.mismoNumero, []);
});
test('1. ubicación de columnas: un número ajeno a la derecha o en la descripción no desplaza a los de la factura', async () => {
  const cifras = (d: DatosLeidos) => d.lineas.map((l) => [l.codigo, l.cantidad, l.precio, l.descuento, l.importe]);
  // Un número suelto a la derecha del importe, como el folio de un sello: la cuenta dice cuál es el importe.
  const p = (await paginas(await modeloPdf({ numero: 101, lineas: [HARINA] })))[0]!; const s = p.palabras.find((w) => w.t === '12,000.00')!; assert.deepEqual(cifras(interpretar([{ ...p, palabras: [...p.palabras, { ...s, t: '7', x: s.x + s.w + 6, w: 4 }] }])), [['PT-011', 40, 300, 0, 12000]]);
  // El código por un número de la descripción también da el importe (150 × 80): mandan los títulos.
  for (const apretada of [true, false]) assert.deepEqual(cifras(await lee({ numero: 101, apretada, lineas: [{ ...HARINA, codigo: '150', descripcion: 'BOLSA DE 80 UNIDADES' }] })), [['150', 40, 300, 0, 12000]], String(apretada));
});
test('2. si el rótulo partido sigue con una palabra que parece otro rótulo, el paréntesis abierto dice que es el mismo', async () => {
  for (const monedaTotal of ['DÓLARES, PRECIO DE VENTA', 'DÓLAR ESTADOUNIDENSE VALOR FINAL']) { const d = await lee({ ...EXPO, monedaTotal }); assert.deepEqual([d.mercaderia, d.flete_nacional, d.flete_internacional, d.otros_gastos, d.descuento ?? 0, d.total, d.total_bob], [31327.16, 200, 1200, null, 0, 32727.16, 382056.87], monedaTotal); assert.deepEqual(d.gastos.map((g) => g.campo), ['flete_nacional', 'subtotal', 'flete_internacional', 'subtotal'], monedaTotal); assert.ok(d.gastos.at(-1)!.rotulo.startsWith('SUBTOTAL (')); }
});
test('5. la factura con el sello «ANULADA» sigue siendo la factura, y no cuenta como venta', async () => {
  const d = await lee({ numero: 101, sello: 'ANULADA', lineas: [HARINA] }); assert.deepEqual([d.documento, d.anulada, d.lineas.length], ['factura', true, 1]); const x = doc(d); assert.match(venta(x, relacionar([x]).get(x)!), /^Apartada: la factura dice «anulada»/); assert.equal((await lee({ numero: 101, lineas: [HARINA] })).anulada, false);
  const e = await lee({ numero: 101, sello: 'ANULADA', selloEn: 188, lineas: [HARINA, ACEITE] }); assert.deepEqual([e.anulada, e.lineas.map((l) => l.importe)], [true, [12000, 9800]]);
});
test('6. el CUF identifica: mismo número en otra sucursal es otra factura; sin CUF no se da por repetida', async () => {
  const [a, b] = await Promise.all([lee({ numero: 306, lineas: [HARINA] }), lee({ numero: 306, sucursal: 1, lineas: [HARINA] })]); const xs = [doc(a), doc(b), doc(a), doc(b, { qr: '', texto: '' })]; assert.deepEqual(repetidas(xs), [-1, -1, 0, -1]); const r = relacionar(xs);
  assert.notEqual(raizCuf(xs[0]!), raizCuf(xs[1]!)); assert.deepEqual(r.get(xs[0]!)!.mismoNumero, [xs[1]!]); assert.equal(venta(xs[2]!, r.get(xs[2]!)!), `Repetida: es la factura ${xs[0]!.n}`); assert.equal(venta(xs[3]!, r.get(xs[3]!)!), 'Por revisar: sin CUF'); assert.equal(r.get(xs[3]!)!.quiza.length, 3); assert.equal(cufDe(xs[3]!), '');
  const c = controlar(xs[1]!, r.get(xs[1]!)!).find((x) => x.control === 'Número repetido con otro CUF')!; assert.equal(c.resultado, 'Permitido'); assert.match(c.detalle, /sucursal 0.*Esta es de la sucursal 1/);
});
const de = (cs: ReturnType<typeof controlar>, t: string) => cs.find((x) => x.control.startsWith(t))!;
test('7. controles: cada cuenta dice lo esperado, lo leído y la diferencia', async () => {
  const x = doc(await lee(EXPO)); const cs = controlar(x, relacionar([x]).get(x)!); assert.deepEqual(cs.filter((c) => c.resultado !== 'Cumple').map((c) => c.control), []); assert.ok(cs.length >= 12);
  const y = doc({ ...x.datos!, otros_gastos: 32727.16, moneda: '', moneda_impresa: '', tipo_cambio: 2046, tipo_cambio_impreso: '2046' }, { qr: x.qr, texto: `${x.qr.slice(0, -1)}${x.qr.endsWith('0') ? '1' : '0'}` }); const k = controlar(y, relacionar([y]).get(y)!);
  assert.deepEqual(['CUF: QR', 'Otros gastos', 'Moneda', 'Renglones + gastos', 'Tipo de cambio'].map((t) => de(k, t).resultado), ['Distintos: bloqueada', 'No cumple', 'No cumple', 'No cumple', 'No cumple']); assert.equal(de(k, 'Renglones + gastos').diferencia, -32727.16); assert.deepEqual([de(k, 'Tipo de cambio').esperado, de(k, 'Tipo de cambio').leido], [11.674, 2046]); assert.equal(venta(y, relacionar([y]).get(y)!), 'Por revisar: discrepancia del CUF');
  assert.equal(de(controlar(doc({ ...x.datos!, tipo_cambio: 11.67, tipo_cambio_impreso: '11.67' }), relacionar([x]).get(x)!), 'Tipo de cambio').resultado, 'Redondeo'); assert.equal(de(controlar(doc({ ...x.datos!, tipo_cambio: null }), relacionar([x]).get(x)!), 'Tipo de cambio').resultado, 'No se puede comprobar'); assert.equal(controlar({ ...x, datos: null }, relacionar([x]).get(x)!)[0]!.resultado, 'No cumple');
});
test('7. el Excel abre, tiene sus hojas y guarda CUF y números como texto', async () => {
  const { default: leer } = await import('read-excel-file/node'); const xs = [doc(await lee({ numero: 306, sucursal: 1, lineas: [HARINA, ACEITE] })), doc(await lee({ ...EXPO, lineas: [{ ...SOYA, descripcion: 'GRANO <SOYA> & "A"' }] }), { marcas: { cuf: 'mal', total: 'sin revisar' } }), doc(await anula({ numero: 306, sucursal: 1 }))];
  xs[1]!.datos!.comprador = '=1+1'; const hs = hojasDeVerificacion(xs, { cuf: 'CUF', total: 'Total' }, 'hoy'); assert.deepEqual(hs.map((h) => h.nombre), ['Facturas', 'Productos', 'Controles', 'Diferencias', 'Observaciones', 'Anulaciones']); const b = libro(hs); const todas = (await leer(Buffer.from(b))) as unknown as { sheet: string; data: unknown[][] }[]; const h = (n: string) => todas.find((x) => x.sheet === n)!.data; assert.equal(todas.length, 6); const v = new DataView(b.buffer); const n = v.getUint16(26, true); assert.equal(v.getUint32(14, true), crc32(b.slice(30 + n, 30 + n + v.getUint32(22, true))));
  const [f, p, a] = [h('Facturas'), h('Productos'), h('Anulaciones')]; assert.match(String(f[1]![0]), /^PRIVADO/); assert.equal(f.length, 5); assert.equal(f[3]![2], xs[0]!.qr); assert.equal(f[3]![1], '306'); assert.match(String(f[3]![5]), /^Apartada/); assert.deepEqual(['Respaldo de anulación', 'Anulación ante el SIN'].map((c) => f[3]![f[2]!.indexOf(c)]), [`Vinculada con el documento ${xs[2]!.n}`, 'Por revisar: no comprobada']); assert.ok(!f[4]![f[2]!.indexOf('Respaldo de anulación')]); assert.equal(a[3]![a[2]!.indexOf('Confirmación ante el SIN')], 'Por revisar: no comprobada'); assert.equal(f[4]![f[2]!.indexOf('Total en moneda de origen')], 32727.16); assert.equal(f[4]![f[2]!.indexOf('Tipo de cambio impreso')], 11.674); assert.ok(f[3]![f[2]!.indexOf('Fecha')] instanceof Date);
  assert.equal(p.length, 6); assert.equal(p[5]![6], 'GRANO <SOYA> & "A"'); assert.equal(f[4]![f[2]!.indexOf('Comprador')], '=1+1'); assert.equal(a.length, 4); assert.equal(a[3]![5], xs[0]!.n); assert.ok(h('Diferencias').some((x) => x[4] === 'Mal leído, según la persona')); assert.ok(h('Observaciones').some((x) => /No es una venta/.test(String(x[5]))));
});
test('resumen: los respaldos de anulación se dicen aparte y no entran en la cuenta de facturas', async () => {
  const xs = Array.from({ length: 6 }, (_, i) => { const k = cufFicticio(700 + i); return doc({ ...interpretar([]), cuf: k }, { qr: k, texto: k, motivos: [] }); }); const t = resumenEnTexto(resumir(xs, { hay: 2, unidas: 1, por_revisar: 1 })!, {}, {}); assert.match(t, /no se cuentan como ventas: menos de 3\. Con el CUF completo e idéntico al de su factura: menos de 3\. Por revisar: 1\. Ninguna anulación está confirmada ante el SIN/); assert.match(t, /Facturas distintas: 6 de 20/); assert.match(resumenEnTexto(resumir(xs)!, {}, {}), /como ventas: ninguna/);
});
test('hoja torcida: se endereza antes de armar los renglones', async () => {
  const [p] = await paginas(await modeloPdf({ numero: 101, apretada: true, lineas: [HARINA, ACEITE] })); const inclina = (m: number): Pagina => ({ ...p!, palabras: p!.palabras.map((x): Palabra => ({ ...x, y: x.y + m * (x.x + x.w / 2) })) });
  for (const m of [0.02, -0.015, 0.008]) { const d = interpretar([enderezar(inclina(m))]); assert.deepEqual(d.lineas.map((l) => [l.cantidad, l.unidad, l.importe]), [[40, 'TONELADA', 12000], [1250, 'KILOGRAMO', 9800]], String(m)); } assert.deepEqual(enderezar(p!), p);
  const z = zonaTabla(p!)!; const y = (t: string) => p!.palabras.find((x) => x.t === t)!.y; assert.ok(z.y0 < y('CANTIDAD') && z.y1 > y('PT-020') && z.y1 < y('DESCUENTO Bs')); const l = interpretar([p!]).lineas; assert.ok(puntaje(l, 21800) > puntaje(l, 5) && puntaje(l, 5) > puntaje(l.slice(1), 5) && puntaje([{ ...l[0]!, cantidad: null }], 5) < puntaje([l[0]!], 5));
});
