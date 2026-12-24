/**
 * Facturas FICTICIAS con la disposición de la representación gráfica del SIN: emisor, compradores, números y CUF inventados. El CUF se arma con
 * el algoritmo público. Dicen «FICTICIA» en grande para que nadie las confunda. No hay facturas reales en el repositorio.
 */
import PDFDocument from 'pdfkit';
import QRCode from 'qrcode';

export function cufFicticio(numero: number, { sector = 1, tipo = sector === 1 ? 1 : 2, fecha = '20260614101500123', nit = 1000000600, sucursal = 0, control = 'A19E23EF34124CD' } = {}): string {
  const b = String(nit).padStart(13, '0') + fecha + String(sucursal).padStart(4, '0') + `11${tipo}` + String(sector).padStart(2, '0') + String(numero).padStart(10, '0') + '0000';
  let s = 0; for (let k = 1; k <= 53; k++) s += Number(b[53 - k]) * [2, 3, 4, 5, 6, 7, 8, 9][(k - 1) % 8]!;
  return BigInt(b + (s % 11 === 10 ? 1 : s % 11)).toString(16).toUpperCase() + control;
}
export interface Ficticia {
  numero: number; cuf?: string; cufQr?: string | null; exportacion?: boolean; comprador?: string; compradorNit?: string; estilo?: 'ingles' | 'latino'; dosPaginas?: boolean;
  lineas: { codigo: string; cantidad: number; unidad: string; descripcion: string; precio: number; descuento?: number; importe?: number; decimales?: number }[];
  fleteNacional?: number; fleteInternacional?: number; seguro?: number; descuento?: number; tipoCambio?: number; total?: number; totalBob?: number; rotuloCuf?: string;
}
export const urlQr = (cuf: string, numero: number, nit = 1000000600) => `https://siat.impuestos.gob.bo/consulta/QR?nit=${nit}&cuf=${cuf}&numero=${numero}&t=2`;

export async function facturaPdf(f: Ficticia): Promise<Uint8Array> {
  const x = !!f.exportacion; const cuf = f.cuf ?? cufFicticio(f.numero, { sector: x ? 3 : 1 });
  const n = (v: number, d = 2) => v.toLocaleString(f.estilo === 'latino' ? 'de-DE' : 'en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
  const doc = new PDFDocument({ size: 'LETTER', margin: 40, info: { Title: 'Factura ficticia de prueba' } }); const trozos: Buffer[] = []; doc.on('data', (b: Buffer) => trozos.push(b));
  const fin = new Promise<Uint8Array>((ok) => doc.on('end', () => ok(new Uint8Array(Buffer.concat(trozos)))));
  const t = (s: string, a: number, b: number, w: number, o: PDFKit.Mixins.TextOptions = {}, fuente = 'Helvetica', cuerpo = 8) => doc.font(fuente).fontSize(cuerpo).text(s, a, b, { width: w, ...o });
  t('EMPRESA FICTICIA DE PRUEBA S.R.L.', 40, 40, 220, { align: 'center' }, 'Helvetica-Bold', 9); t('CASA MATRIZ', 40, 54, 220, { align: 'center' }); t('No. Punto de Venta 0', 40, 65, 220, { align: 'center' }); t('Calle Inventada 123, Ciudad Imaginaria', 40, 76, 220, { align: 'center' });
  t('NIT', 370, 40, 80, {}, 'Helvetica-Bold'); t('1000000600', 460, 40, 112); t('FACTURA N°', 370, 53, 80, {}, 'Helvetica-Bold'); t(String(f.numero), 460, 53, 112); t(f.rotuloCuf ?? 'CÓD. AUTORIZACIÓN', 370, 66, 88, {}, 'Helvetica-Bold');
  (cuf.match(/.{1,19}/g) ?? []).forEach((c, i) => t(c, 460, 66 + i * 10, 118));
  t(x ? 'FACTURA COMERCIAL DE EXPORTACIÓN' : 'FACTURA', 40, 112, 532, { align: 'center' }, 'Helvetica-Bold', 13); t(x ? '(Sin Derecho a Crédito Fiscal)' : '(Con Derecho a Crédito Fiscal)', 40, 128, 532, { align: 'center' }); t('FICTICIA, SIN VALOR', 40, 139, 532, { align: 'center' }, 'Helvetica-Bold');
  t('Fecha:', 40, 160, 90, {}, 'Helvetica-Bold'); t('14/06/2026 10:15 AM', 135, 160, 180); t('NIT/CI/CEX:', 360, 160, 80, {}, 'Helvetica-Bold'); t(f.compradorNit ?? '2000000700', 445, 160, 120);
  t('Nombre/Razón Social:', 40, 173, 95, {}, 'Helvetica-Bold'); t(f.comprador ?? 'Balanceados Inventados S.R.L.', 135, 173, 215); t('Cod. Cliente:', 360, 173, 80, {}, 'Helvetica-Bold'); t('C-01', 445, 173, 120);
  let y = 190; if (x) { t('INCOTERM:', 40, y, 90, {}, 'Helvetica-Bold'); t('CPT Puno', 135, y, 150); t('Tipo de Cambio:', 360, y, 80, {}, 'Helvetica-Bold'); t(n(f.tipoCambio ?? 6.96), 445, y, 100); y += 14; }
  const cols = x ? [['NANDINA', 40, 62], ['CANTIDAD', 104, 56], ['UNIDAD DE MEDIDA', 162, 64], ['DESCRIPCIÓN', 228, 160], ['PRECIO UNITARIO', 392, 60], ['DESCUENTO', 454, 52], ['SUBTOTAL', 508, 64]] as const : [['CÓDIGO PRODUCTO', 40, 62], ['CANTIDAD', 104, 56], ['UNIDAD DE MEDIDA', 162, 64], ['DESCRIPCIÓN', 228, 160], ['PRECIO UNITARIO', 392, 60], ['DESCUENTO', 454, 52], ['SUBTOTAL', 508, 64]] as const;
  y += 6; for (const [s, a, w] of cols) t(s, a, y, w, { align: 'center' }, 'Helvetica-Bold', 7); y += 24;
  let suma = 0;
  f.lineas.forEach((l, i) => {
    if (f.dosPaginas && i === Math.ceil(f.lineas.length / 2)) { doc.addPage(); y = 50; for (const [s, a, w] of cols) t(s, a, y, w, { align: 'center' }, 'Helvetica-Bold', 7); y += 24; }
    const imp = l.importe ?? Math.round((l.cantidad * l.precio - (l.descuento ?? 0)) * 100) / 100; suma += imp; const alto = Math.max(14, doc.font('Helvetica').fontSize(8).heightOfString(l.descripcion, { width: 160 }) + 4); const m = y + (alto - 12) / 2; const [c0, c1, c2, c3, c4, c5, c6] = cols;
    t(l.codigo, c0![1], m, c0![2]); t(n(l.cantidad), c1![1], m, c1![2], { align: 'right' }); t(l.unidad, c2![1], m, c2![2], { align: 'center' }, 'Helvetica', 7); t(l.descripcion, c3![1], y, c3![2]); t(n(l.precio, l.decimales ?? 2), c4![1], m, c4![2], { align: 'right' }); t(n(l.descuento ?? 0), c5![1], m, c5![2], { align: 'right' }); t(n(imp), c6![1], m, c6![2], { align: 'right' }); y += alto;
  });
  suma = Math.round(suma * 100) / 100; const fila = (s: string, v: number, fuente = 'Helvetica') => { t(s, 330, y, 172, { align: 'right' }, fuente); t(n(v), 508, y, 64, { align: 'right' }, fuente); y += 13; }; y += 8;
  if (x) {
    fila('TOTAL DETALLE USD', suma, 'Helvetica-Bold'); t('DESGLOSE DE COSTOS Y GASTOS NACIONALES', 40, y, 290, {}, 'Helvetica-Bold'); y += 13; if (f.fleteNacional) fila('Flete interno', f.fleteNacional); const fob = suma + (f.fleteNacional ?? 0); fila('TOTAL FOB - FRONTERA', fob);
    t('DESGLOSE DE COSTOS Y GASTOS INTERNACIONALES', 40, y, 290, {}, 'Helvetica-Bold'); y += 13; if (f.fleteInternacional) fila('Flete internacional', f.fleteInternacional); if (f.seguro) fila('Seguro internacional', f.seguro);
    const total = f.total ?? Math.round((fob + (f.fleteInternacional ?? 0) + (f.seguro ?? 0)) * 100) / 100; fila('TOTAL GENERAL USD', total, 'Helvetica-Bold'); fila('TOTAL GENERAL Bs', f.totalBob ?? Math.round(total * (f.tipoCambio ?? 6.96) * 100) / 100, 'Helvetica-Bold');
  } else { fila('SUBTOTAL Bs', suma); fila('DESCUENTO Bs', f.descuento ?? 0); const total = f.total ?? suma - (f.descuento ?? 0); fila('TOTAL Bs', total, 'Helvetica-Bold'); fila('MONTO A PAGAR Bs', total, 'Helvetica-Bold'); fila('IMPORTE BASE CRÉDITO FISCAL Bs', total); }
  t('Son: importe ficticio de prueba 00/100', 40, y - 20, 280); y += 10; t('"ESTA FACTURA ES FICTICIA Y NO TIENE VALOR FISCAL"', 40, y, 400, { align: 'center' }, 'Helvetica-Bold', 7);
  if (f.cufQr !== null) doc.image(await QRCode.toBuffer(urlQr(f.cufQr ?? cuf, f.numero), { margin: 2, scale: 6 }), 470, y, { width: 95 });
  doc.end(); return fin;
}

/**
 * La disposición de los modelos que publica el SIN, con sus rótulos en dos idiomas y partidos en varios renglones, y emisor, compradores, códigos e
 * importes inventados. Reproduce lo que la auditoría de la prueba local encontró mal leído.
 */
export interface Modelo {
  numero: number; exportacion?: boolean; sucursal?: number; cuf?: string; cliente?: string; tipoCambio?: string; moneda?: string; monedaTotal?: string; sinQr?: boolean; sello?: string; selloEn?: number; decimal?: ',' | '.';
  apretada?: boolean; titulos?: 'centrados' | 'arriba' | 'abajo' | 'ninguno'; lineas: { codigo: string; cantidad: number; unidad: string; descripcion: string; precio: number; descuento?: number }[];
  nacionales?: [string, number][]; internacionales?: [string, number][]; descuento?: number; total?: number; totalBob?: number; valorBruto?: boolean; tasa?: number; comprador?: string; compradorNit?: string; fecha?: string;
  /** Cómo se parte una razón social larga: el ancho de su columna, dónde queda el rótulo y si lleva debajo su traducción. */ nombre?: { ancho: number; rotulo?: 'arriba' | 'centro'; traduccion?: boolean; direccion?: string };
}
export async function modeloPdf(f: Modelo): Promise<Uint8Array> {
  const x = !!f.exportacion; const cuf = f.cuf ?? cufFicticio(f.numero, { sector: x ? 3 : 1, sucursal: f.sucursal ?? 0 }); const n = (v: number, d = 2) => v.toLocaleString(f.decimal === ',' ? 'de-DE' : 'en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
  const doc = new PDFDocument({ size: 'LETTER', margin: 20, info: { Title: 'Factura ficticia de prueba' } }); const trozos: Buffer[] = []; doc.on('data', (b: Buffer) => trozos.push(b)); const fin = new Promise<Uint8Array>((ok) => doc.on('end', () => ok(new Uint8Array(Buffer.concat(trozos)))));
  const B = 'Helvetica-Bold'; const t = (s: string, a: number, b: number, w: number, o: PDFKit.Mixins.TextOptions = {}, fuente = 'Helvetica', cuerpo = 7.5) => { doc.font(fuente).fontSize(cuerpo).text(s, a, b, { width: w, ...o }); return doc.heightOfString(s, { width: w, ...o }); };
  t('EMPRESA FICTICIA DE PRUEBA S.R.L.', 30, 30, 200, { align: 'center' }, B, 9); t(f.sucursal ? `SUCURSAL N° ${f.sucursal}` : 'CASA MATRIZ', 30, 42, 200, { align: 'center' }); t('No. Punto de Venta 0', 30, 52, 200, { align: 'center' }); t('Calle Inventada 123, Ciudad Imaginaria', 30, 62, 200, { align: 'center' });
  t('NIT', 390, 30, 70, {}, B); t('1000000600', 470, 30, 110); t('FACTURA N°', 390, 42, 70, {}, B); t(String(f.numero), 470, 42, 110); t('CÓD. AUTORIZACIÓN', 390, 54, 78, {}, B); (cuf.match(/.{1,19}/g) ?? []).forEach((c, i) => t(c, 470, 54 + i * 9, 115));
  t(x ? 'FACTURA COMERCIAL DE EXPORTACIÓN' : 'FACTURA', 30, 98, 552, { align: 'center' }, B, 12); if (x) t('(COMMERCIAL INVOICE)', 30, 111, 552, { align: 'center' }); t(x ? '(Sin Derecho a Crédito Fiscal)' : '(Con Derecho a Crédito Fiscal)', 30, 120, 552, { align: 'center' }); t('FICTICIA, SIN VALOR', 30, 129, 552, { align: 'center' }, B); if (f.sello) t(f.sello, 60, f.selloEn ?? 300, 480, { align: 'center' }, B, 40);
  const buyer = f.comprador ?? (x ? 'Molinos Imaginarios S.A.C.' : 'Balanceados Inventados S.R.L.'); const nw = f.nombre?.ancho ?? 220; doc.font('Helvetica').fontSize(7.5); const nh = doc.heightOfString(buyer, { width: nw }); const uno = doc.heightOfString('X', { width: 50 }); const bajo = f.nombre?.rotulo === 'centro' ? (nh - uno) / 2 : 0;
  let y = 146; t('Fecha:', 30, y, 90, {}, B); t(f.fecha ?? '14/06/2026 10:15 AM', 135, y, 180); t('NIT/CI/CEX:', 380, y, 80, {}, B); t(f.compradorNit ?? '2000000700', 470, y, 110); y += 12; t('Nombre/Razón Social:', 30, y + bajo, 100, {}, B); if (f.nombre?.traduccion) t('(Name/Business Name)', 30, y + bajo + uno, 100); t(buyer, 135, y, nw); if (!x) { t('Cod. Cliente:', 380, y, 80, {}, B); t(f.cliente ?? 'C-01', 470, y, 110); } y += 13 + Math.max(nh, f.nombre?.traduccion ? bajo + uno * 2 : 0) - uno;
  if (x) {
    t('Dirección Comprador:', 30, y, 100, {}, B); t(f.nombre?.direccion ?? 'Av. Supuesta 45, Puno', 135, y, 220); t('INCOTERM:', 380, y, 80, {}, B); t('CPT PUNO - PERÚ', 470, y, 110); y += 12; t('Tipo de Cambio:', 30, y, 100, {}, B); t(f.tipoCambio ?? '6.96000', 135, y, 100); t('Cod. Cliente:', 380, y, 80, {}, B); t(f.cliente ?? 'C-01', 470, y, 110); y += 12;
    t('Moneda de la Transacción Comercial:', 30, y, 150, {}, B); t(f.moneda ?? 'DÓLAR ESTADOUNIDENSE', 185, y + 4, 150); y += 9; t('(Commercial Transaction Currency)', 30, y, 150); y += 13;
  } else y += 4;
  // Títulos de uno, dos y tres renglones, centrados en alto como en el modelo.
  const T: [string, number, number, string][] = x ? [['NANDINA', 30, 62, 'c'], ['DESCRIPCIÓN\n(Description)', 94, 168, 'd'], ['CANTIDAD\n(Quantity)', 264, 66, 'q'], ['UNIDAD MEDIDA\n(Unit of\nMeasurement)', 332, 62, 'u'], ['PRECIO UNITARIO\n(Unit Value)', 396, 82, 'p'], ['SUBTOTAL', 480, 102, 's']]
    : f.apretada ? [['CÓDIGO\nPRODUCTO /\nSERVICIO', 30, 60, 'c'], ['CANTIDAD', 90, 46, 'q'], ['UNIDAD DE\nMEDIDA', 137, 50, 'u'], ['DESCRIPCIÓN', 188, 190, 'd'], ['PRECIO\nUNITARIO', 380, 62, 'p'], ['DESCUENTO', 443, 52, 'r'], ['SUBTOTAL', 496, 86, 's']]
    : [['CÓDIGO\nPRODUCTO /\nSERVICIO', 30, 62, 'c'], ['CANTIDAD', 94, 56, 'q'], ['UNIDAD DE\nMEDIDA', 152, 60, 'u'], ['DESCRIPCIÓN', 214, 160, 'd'], ['PRECIO\nUNITARIO', 378, 62, 'p'], ['DESCUENTO', 442, 56, 'r'], ['SUBTOTAL', 500, 82, 's']];
  const alto = 26; if (f.titulos !== 'ninguno') for (const [s, a, w] of T) { const l = s.split('\n').length * 8.6; const dy = f.titulos === 'arriba' ? 0 : f.titulos === 'abajo' ? alto - l : (alto - l) / 2; t(s, a, y + dy, w, { align: 'center' }, B, 7); } y += alto + 5; let suma = 0;
  for (const l of f.lineas) {
    const imp = Math.round((l.cantidad * l.precio - (l.descuento ?? 0)) * 1e5) / 1e5; suma += imp; const v: Record<string, string> = { c: l.codigo, q: n(l.cantidad, x ? 5 : 2), u: l.unidad, d: l.descripcion, p: n(l.precio, x ? 5 : 2), r: n(l.descuento ?? 0), s: n(imp, x ? 5 : 2) }; const wd = T.find((c) => c[3] === 'd')![2]; const h = Math.max(13, doc.font('Helvetica').fontSize(7.5).heightOfString(l.descripcion, { width: wd }) + 4, doc.heightOfString(l.unidad, { width: 58 }) + 4); const m = y + (h - 11) / 2;
    for (const [, a, w, k] of T) t(v[k]!, a, k === 'd' ? y + 1 : k === 'u' ? y + (h - doc.heightOfString(v.u!, { width: w })) / 2 : m, w, { align: 'qprs'.includes(k) ? 'right' : k === 'd' || (k === 'u' && f.apretada) ? 'left' : 'center' }); y += h;
  }
  suma = Math.round(suma * 100) / 100; y += 4; const mon = f.monedaTotal ?? 'DÓLAR ESTADOUNIDENSE';
  // Rótulo ancho en una columna angosta: se parte, y la cifra queda en el último renglón, como en el modelo del SIN.
  const fila = (s: string, v: number, ancho = 116, fuente = B) => { const h = t(s, 474 - ancho, y, ancho, { align: 'right' }, fuente, 7); t(n(v), 480, y + h - 8.2, 102, { align: 'right' }, fuente); y += h + 4; };
  if (x) {
    fila(`TOTAL DETALLE (${mon}) (Total Detail)`, suma, 300); t('Desglose de Costos y Gastos Nacionales', 30, y, 300, {}, B); y += 9; t('(National Costs and Expenses Detail)', 30, y, 300); y += 11; let a = suma; for (const [s, v] of f.nacionales ?? []) { fila(s, v, 300, 'Helvetica'); a += v; } if (f.valorBruto) fila('PRECIO VALOR BRUTO', a, 300); fila('SUBTOTAL FOB(FRONTERA)', a, 300);
    t('Desglose de Costos y Gastos Internacionales', 30, y, 300, {}, B); y += 9; t('(International Costs and Expenses Detail)', 30, y, 300); y += 11; for (const [s, v] of f.internacionales ?? []) { fila(s, v, 300, 'Helvetica'); a += v; } a = Math.round(a * 100) / 100;
    fila(`SUBTOTAL (${mon})`, a, 160); fila(`DESCUENTO (${mon})`, f.descuento ?? 0, 170); const total = f.total ?? Math.round((a - (f.descuento ?? 0)) * 100) / 100; fila(`TOTAL GENERAL (${mon})`, total); fila('TOTAL GENERAL (BOLIVIANOS)', f.totalBob ?? Math.round(total * (f.tasa ?? 6.96) * 100) / 100, 200); y += 4; t('Número y Descripción de Paquetes (Bultos): 2046 bolsas', 30, y, 400); y += 12;
  } else { const total = Math.round((suma - (f.descuento ?? 0)) * 100) / 100; t(`Son: ${'Cantidad ficticia en letras '.repeat(3)}00/100 Bolivianos`, 30, y, 330); fila('SUBTOTAL Bs', suma); fila('DESCUENTO Bs', f.descuento ?? 0); fila('TOTAL Bs', total); fila('MONTO GIFT CARD Bs', 0); fila('MONTO A PAGAR Bs', total); fila('IMPORTE BASE CRÉDITO FISCAL', total, 130); }
  t('"ESTA FACTURA ES FICTICIA Y NO TIENE VALOR FISCAL"', 30, y + 4, 400, { align: 'center' }, B, 7); if (!f.sinQr) doc.image(await QRCode.toBuffer(urlQr(cuf, f.numero), { margin: 2, scale: 6 }), 484, y + 4, { width: 90 }); doc.end(); return fin;
}
/** Respaldo ficticio de que una factura se anuló. El SIN no publica un modelo: se prueban varias formas de decirlo. */
export async function anulacionPdf({ numero, cuf, sucursal = 0, titulo = 'CONSTANCIA DE ANULACIÓN DE FACTURA', frase = '', motivo = 'FACTURA MAL EMITIDA', qr = false, conCuf = true }: { numero: number; cuf?: string; sucursal?: number; titulo?: string; frase?: string; motivo?: string; qr?: boolean; conCuf?: boolean }): Promise<Uint8Array> {
  const k = cuf ?? cufFicticio(numero, { sucursal }); const doc = new PDFDocument({ size: 'LETTER', margin: 50, info: { Title: 'Anulación ficticia' } }); const trozos: Buffer[] = []; doc.on('data', (b: Buffer) => trozos.push(b)); const fin = new Promise<Uint8Array>((ok) => doc.on('end', () => ok(new Uint8Array(Buffer.concat(trozos)))));
  doc.font('Helvetica-Bold').fontSize(14).text(titulo, { align: 'center' }).fontSize(9).text('FICTICIA, SIN VALOR', { align: 'center' }).moveDown(2); doc.font('Helvetica').fontSize(9); if (frase) doc.text(frase).moveDown();
  for (const [a, b] of [['NIT:', '1000000600'], ['Sucursal:', String(sucursal)], ['Número de Factura:', String(numero)], ...(conCuf ? [['Código de Autorización (CUF):', k]] : []), ['Fecha de emisión:', '14/06/2026'], ['Fecha de anulación:', '20/06/2026 09:12'], ['Motivo de anulación:', motivo], ['Monto total Bs:', '12,000.00'], ['Estado:', 'ANULADA']]) { const y = doc.y; doc.font('Helvetica-Bold').text(a!, 50, y, { width: 150 }); doc.font('Helvetica').text(b!, 205, y, { width: 360 }); doc.moveDown(0.5); }
  if (qr) doc.image(await QRCode.toBuffer(urlQr(k, numero), { margin: 2, scale: 6 }), 440, doc.y, { width: 95 }); doc.end(); return fin;
}

/** Hojas sueltas para probar archivos mixtos: con texto, tapadas por una imagen, con un logotipo o en blanco. */
export async function hojaPdf(hojas: ('texto' | 'imagen' | 'logo' | 'blanco')[]): Promise<Uint8Array> {
  const doc = new PDFDocument({ size: 'LETTER', margin: 40, autoFirstPage: false }); const trozos: Buffer[] = []; doc.on('data', (b: Buffer) => trozos.push(b)); const fin = new Promise<Uint8Array>((ok) => doc.on('end', () => ok(new Uint8Array(Buffer.concat(trozos)))));
  const dibujo = await QRCode.toBuffer('IMAGEN FICTICIA', { scale: 4 });
  for (const h of hojas) { doc.addPage(); if (h === 'texto') doc.fontSize(10).text('Lista de empaque ficticia. '.repeat(30)); if (h === 'imagen') doc.image(dibujo, 0, 0, { width: 612, height: 792 }); if (h === 'logo') doc.image(dibujo, 40, 40, { width: 70 }); }
  doc.end(); return fin;
}
