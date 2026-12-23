import assert from 'node:assert/strict';
import { test } from 'node:test';
import { leerCuf, leerQrSin } from '../src/lib/gd/lectura/cuf.ts';
import { cifra, interpretar, noCuadra, separador, type Pagina } from '../src/lib/gd/lectura/interpretar.ts';
import { clasePagina, cobertura, PAGINAS, resumenPaginas, type PaginaLeida } from '../src/lib/gd/lectura/paginas.ts';
import { cufFicticio, facturaPdf, hojaPdf, urlQr, type Ficticia } from './facturasFicticias.ts';

/** Texto con posición, igual que en el navegador: el PDF pone el origen abajo. */
async function paginas(pdf: Uint8Array): Promise<Pagina[]> {
  const { getDocument } = await import('pdfjs-dist/legacy/build/pdf.mjs'); const d = await getDocument({ data: pdf, verbosity: 0 }).promise; const r: Pagina[] = [];
  for (let n = 1; n <= d.numPages; n++) { const p = await d.getPage(n); const v = p.getViewport({ scale: 1 }); const c = await p.getTextContent(); r.push({ n, ancho: v.width, palabras: c.items.flatMap((i) => ('str' in i && i.str.trim() ? [{ t: i.str, x: i.transform[4], y: v.height - i.transform[5] - i.height, w: i.width, h: i.height || 8 }] : [])) }); }
  return r;
}
const lee = async (f: Ficticia) => interpretar(await paginas(await facturaPdf(f)));
const HARINA = { codigo: 'PT-011', cantidad: 40, unidad: 'TONELADA', descripcion: 'HARINA INTEGRAL DE SOYA', precio: 300 };
const SOYA = { codigo: '1201.90.00.00', cantidad: 58, unidad: 'TONELADA METRICA', descripcion: 'SOYA EN GRANO', precio: 540 };

test('CUF: el ejemplo oficial del SIN y lo que no se descifra', () => {
  assert.deepEqual(leerCuf('8727F63A15F8976591FDDE5B387C5D015A29E06A1A19E23EF34124CD'), { nit: '123456789', fecha: '2019-01-13', sucursal: 0, tipoFactura: 1, sector: 1, numero: '1', puntoVenta: 0, control: 'A19E23EF34124CD', completo: true });
  const k = cufFicticio(74, { sector: 3 }); assert.equal(leerCuf(k)?.sector, 3); assert.equal(leerCuf(`${k.slice(0, 20)} \n ${k.slice(20).toLowerCase()}`)?.numero, '74');
  assert.equal(leerCuf(k.slice(0, 35)), null); assert.equal(leerCuf(k.slice(0, 10) + (k[10] === 'A' ? 'B' : 'A') + k.slice(11)), null); assert.equal(leerCuf(''), null);
});
test('CUF recortado o alterado: se descifra, pero nunca pasa por íntegro', () => {
  const k = cufFicticio(74); const base = k.length - 15; const cambia = (n: number) => k.slice(0, n) + (k[n] === '0' ? '1' : '0') + k.slice(n + 1);
  for (let n = 1; n < k.length; n++) { const r = leerCuf(k.slice(0, n)); assert.ok(!r?.completo, `recortado en ${n}`); if (n > base) assert.equal(r?.numero, '74'); }
  assert.equal(leerCuf(`${k}A`)?.completo, false);
  // En la primera parte lo nota el verificador; en el final, no: por eso hacen falta dos lecturas iguales.
  for (let n = 0; n < base; n++) assert.notEqual(leerCuf(cambia(n))?.numero === '74' && leerCuf(cambia(n))?.fecha === '2026-06-14' && leerCuf(cambia(n))?.nit === '1000000600' && leerCuf(cambia(n))?.sucursal === 0, true, `cambiado en ${n}`);
  for (let n = base; n < k.length; n++) { assert.equal(leerCuf(cambia(n))?.completo, true); assert.notEqual(cambia(n), k); }
});
test('QR: solo se aceptan direcciones del SIN y nunca se abren', () => {
  const k = cufFicticio(45); assert.deepEqual(leerQrSin(urlQr(k, 45)), { cuf: k, nit: '1000000600', numero: '45' });
  for (const malo of [`https://ejemplo.test/consulta/QR?nit=1&cuf=${k}`, `https://impuestos.gob.bo.ejemplo.test/?cuf=${k}`, `javascript:cuf=${k}`, k, 'https://siat.impuestos.gob.bo/consulta/QR?nit=1']) assert.equal(leerQrSin(malo), null, malo);
});
test('cifras: con punto o con coma, según todo el documento', () => {
  assert.equal(separador(['12,000.00', '40.00']), '.'); assert.equal(separador(['12.000,00', '40,00']), ','); assert.equal(cifra('Bs 12,000.50', '.'), 12000.5); assert.equal(cifra('1.234', ','), 1234); assert.equal(cifra('PT-011', ','), null);
});
test('venta nacional: todos los datos salen del texto', async () => {
  const d = await lee({ numero: 45, lineas: [HARINA] });
  assert.equal(d.cuf, cufFicticio(45)); assert.deepEqual([d.emisor_nit, d.numero, d.fecha_emision, d.comprador, d.comprador_nit, d.moneda, d.total, d.total_bob], ['1000000600', '45', '2026-06-14', 'Balanceados Inventados S.R.L.', '2000000700', 'BOB', 12000, 12000]);
  assert.deepEqual(d.lineas, [{ codigo: 'PT-011', descripcion: 'HARINA INTEGRAL DE SOYA', unidad: 'TONELADA', cantidad: 40, precio: 300, descuento: 0, importe: 12000, clase: 'producto' }]); assert.deepEqual(noCuadra(d), []);
});
test('exportación: moneda, tipo de cambio, fletes, mercadería y dos totales', async () => {
  const d = await lee({ numero: 74, exportacion: true, comprador: 'Molinos Imaginarios S.A.C.', tipoCambio: 11.91, fleteNacional: 200, fleteInternacional: 1200, seguro: 50, lineas: [SOYA] });
  assert.equal(d.cuf, cufFicticio(74, { sector: 3 })); assert.deepEqual([d.moneda, d.tipo_cambio, d.incoterm, d.mercaderia, d.flete_nacional, d.flete_internacional, d.otros_gastos, d.total, d.total_bob], ['USD', 11.91, 'CPT', 31320, 200, 1200, 50, 32770, 390290.7]);
  assert.equal(d.lineas[0]!.unidad, 'TONELADA METRICA'); assert.deepEqual(noCuadra(d), []);
});
test('varios renglones, descripción larga, descuento, flete como servicio y cifras con coma', async () => {
  const d = await lee({ numero: 46, estilo: 'latino', descuento: 100, lineas: [{ ...HARINA, descripcion: 'HARINA INTEGRAL DE SOYA DESACTIVADA PARA ALIMENTO BALANCEADO, EN BOLSAS DE POLIPROPILENO DE CINCUENTA KILOGRAMOS NETOS' }, { codigo: 'PT-020', cantidad: 1250.5, unidad: 'KILOGRAMO', descripcion: 'ACEITE CRUDO DE SOYA', precio: 8, descuento: 204 }, { codigo: 'S-01', cantidad: 1, unidad: 'UNIDAD (SERVICIOS)', descripcion: 'FLETE A PLANTA', precio: 350 }] });
  assert.equal(d.lineas.length, 3); assert.match(d.lineas[0]!.descripcion, /^HARINA INTEGRAL.*KILOGRAMOS NETOS$/); assert.deepEqual([d.lineas[1]!.cantidad, d.lineas[1]!.precio, d.lineas[1]!.descuento, d.lineas[1]!.importe], [1250.5, 8, 204, 9800]); assert.deepEqual(d.lineas.map((x) => x.clase), ['producto', 'producto', 'servicio']); assert.equal(d.descuento, 100); assert.equal(d.total, 22050); assert.deepEqual(noCuadra(d), []);
});
test('dos páginas: se juntan los renglones de ambas', async () => {
  const d = await lee({ numero: 47, dosPaginas: true, lineas: Array.from({ length: 6 }, (_, i) => ({ ...HARINA, codigo: `PT-0${i}`, cantidad: i + 1 })) }); assert.deepEqual(d.lineas.map((x) => x.cantidad), [1, 2, 3, 4, 5, 6]); assert.deepEqual(noCuadra(d), []);
});
test('una suma o una multiplicación que no da se ve al leer', async () => {
  assert.equal(noCuadra(await lee({ numero: 48, lineas: [{ ...HARINA, importe: 11000 }] })).length, 1); assert.equal(noCuadra(await lee({ numero: 49, total: 12500, lineas: [HARINA] })).length, 1);
});
test('lo que no está queda vacío: no se inventa', async () => {
  const d = interpretar([{ n: 1, ancho: 600, palabras: [{ t: 'Carta sin factura', x: 40, y: 40, w: 90, h: 10 }] }]); assert.deepEqual([d.cuf, d.emisor_nit, d.numero, d.moneda, d.total, d.lineas.length], ['', '', '', '', null, 0]);
  const c = await lee({ numero: 50, cuf: cufFicticio(50).slice(0, 38), lineas: [HARINA] }); assert.equal(c.cuf.length, 38); assert.equal(leerCuf(c.cuf), null);
});
test('un archivo con dos facturas entrega el CUF de cada página', async () => {
  const [a, b] = await Promise.all([paginas(await facturaPdf({ numero: 51, lineas: [HARINA] })), paginas(await facturaPdf({ numero: 52, lineas: [HARINA] }))]);
  assert.deepEqual(interpretar([...a, { ...b[0]!, n: 2 }]).cufs, [{ n: 1, cuf: cufFicticio(51) }, { n: 2, cuf: cufFicticio(52) }]); assert.equal(interpretar([...a, { ...a[0]!, n: 2 }]).cufs.length, 1);
});
test('página por página: digital, escaneada, con sello encima, en blanco', () => {
  const c = (letras: number, cob: number, tinta: number) => clasePagina({ letras, cobertura: cob, tinta });
  assert.equal(c(900, 0, 0.04), 'texto'); assert.equal(c(0, 1, 0.05), 'escaneada'); assert.equal(c(0, 0, 0), 'en_blanco'); assert.equal(c(9, 0, 0.001), 'texto');
  assert.equal(c(120, 0.98, 0.05), 'escaneada', 'un sello digital sobre una hoja escaneada no es su texto'); assert.equal(c(900, 0.98, 0.05), 'texto', 'texto que ya puso el escáner'); assert.equal(c(900, 0.1, 0.05), 'texto', 'un logotipo no cambia nada'); assert.equal(c(0, 0, 0.04), 'escaneada', 'letras convertidas en dibujo');
  assert.equal(c(12, 0.4, 0.05), 'escaneada'); assert.equal(c(0, 1, 0.0001), 'en_blanco', 'hoja en blanco escaneada'); assert.equal(clasePagina({ letras: 0, cobertura: 1, tinta: 0, pura: true }), 'omitida', 'una imagen que no se pudo abrir no es una hoja en blanco'); assert.equal(clasePagina({ letras: 0, cobertura: 0, tinta: 0, pura: true }), 'en_blanco');
});
test('cuánto tapa una imagen se mide en el propio PDF', async () => {
  const { getDocument, OPS } = await import('pdfjs-dist/legacy/build/pdf.mjs'); const d = await getDocument({ data: await hojaPdf(['texto', 'imagen', 'logo', 'blanco']), verbosity: 0 }).promise; const r: number[] = [];
  for (let n = 1; n <= d.numPages; n++) { const p = await d.getPage(n); const v = p.getViewport({ scale: 1 }); r.push(cobertura(await p.getOperatorList(), OPS, v.width * v.height)); }
  assert.equal(r[0], 0); assert.ok(r[1]! > 0.95, String(r[1])); assert.ok(r[2]! > 0.005 && r[2]! < 0.05, String(r[2])); assert.equal(r[3], 0);
});
test('una lectura parcial lo dice y nombra las páginas', () => {
  const p = (...c: PaginaLeida['clase'][]) => resumenPaginas(c.map((clase, i) => ({ n: i + 1, clase, como: '', letras: 0 })));
  assert.deepEqual(p('texto', 'escaneada', 'en_blanco'), { parcial: false, texto: 'Se leyeron las 3 páginas: 1 con texto, 1 reconocida de la imagen y 1 en blanco.' }); assert.equal(p('texto').texto, 'Se leyó su única página: 1 con texto.');
  assert.equal(p('texto', 'omitida').parcial, true); assert.match(p('texto', 'omitida', 'texto', 'omitida').texto, /^Lectura parcial: el archivo tiene 4 páginas y no se pudo leer las 2 y 4\./); assert.match(p('omitida').texto, /tiene 1 página y no se pudo leer la 1\./); assert.equal(PAGINAS, 10);
});
