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

/** Hojas sueltas para probar archivos mixtos: con texto, tapadas por una imagen, con un logotipo o en blanco. */
export async function hojaPdf(hojas: ('texto' | 'imagen' | 'logo' | 'blanco')[]): Promise<Uint8Array> {
  const doc = new PDFDocument({ size: 'LETTER', margin: 40, autoFirstPage: false }); const trozos: Buffer[] = []; doc.on('data', (b: Buffer) => trozos.push(b)); const fin = new Promise<Uint8Array>((ok) => doc.on('end', () => ok(new Uint8Array(Buffer.concat(trozos)))));
  const dibujo = await QRCode.toBuffer('IMAGEN FICTICIA', { scale: 4 });
  for (const h of hojas) { doc.addPage(); if (h === 'texto') doc.fontSize(10).text('Lista de empaque ficticia. '.repeat(30)); if (h === 'imagen') doc.image(dibujo, 0, 0, { width: 612, height: 792 }); if (h === 'logo') doc.image(dibujo, 40, 40, { width: 70 }); }
  doc.end(); return fin;
}
