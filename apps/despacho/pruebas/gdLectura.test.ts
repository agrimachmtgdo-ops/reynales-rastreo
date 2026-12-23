import assert from 'node:assert/strict';
import { test } from 'node:test';
import { leerCuf, leerQrSin } from '../src/lib/gd/lectura/cuf.ts';
import { cifra, interpretar, noCuadra, separador, type Pagina } from '../src/lib/gd/lectura/interpretar.ts';
import { cufFicticio, facturaPdf, urlQr, type Ficticia } from './facturasFicticias.ts';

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
  assert.deepEqual(leerCuf('8727F63A15F8976591FDDE5B387C5D015A29E06A1A19E23EF34124CD'), { nit: '123456789', fecha: '2019-01-13', sucursal: 0, tipoFactura: 1, sector: 1, numero: '1', puntoVenta: 0, control: 'A19E23EF34124CD' });
  const k = cufFicticio(74, { sector: 3 }); assert.equal(leerCuf(k)?.sector, 3); assert.equal(leerCuf(`${k.slice(0, 20)} \n ${k.slice(20).toLowerCase()}`)?.numero, '74');
  assert.equal(leerCuf(k.slice(0, 35)), null); assert.equal(leerCuf(k.slice(0, 10) + (k[10] === 'A' ? 'B' : 'A') + k.slice(11)), null); assert.equal(leerCuf(''), null);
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
