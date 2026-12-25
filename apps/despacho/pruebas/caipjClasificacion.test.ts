import assert from 'node:assert/strict';
import { test } from 'node:test';
import { conCaipj, conPrecio, deCaipj, INICIAL, type CatalogoCaipj, type PrecioReferencia } from '../src/lib/gd/caipj/referencias.ts';
import { clasificarCaipj, pendientesCaipj, type Lista } from '../src/lib/gd/caipj/clasificar.ts';
import { hojasCaipj } from '../src/lib/gd/caipj/hojas.ts';
import { deArchivo, enArchivo, VACIO, type Catalogo } from '../src/lib/gd/catalogo/catalogo.ts';
import { interpretar, type DatosLeidos } from '../src/lib/gd/lectura/interpretar.ts';
import type { Documento } from '../src/lib/gd/lectura/verificacion.ts';
import { conciliar } from '../src/lib/gd/sin/conciliar.ts';
import { cufFicticio } from './facturasFicticias.ts';

/** CAIPJ-02. Un mes ficticio. La misma regla se prueba en la base (608). */
interface F { n: number; dia: number; expo?: boolean; bs: number; estado?: string }
const cuf = (f: F) => cufFicticio(f.n, { sector: f.expo ? 3 : 1, fecha: `202606${String(f.dia).padStart(2, '0')}101500123` }); const TIT = ['NRO.', 'FECHA DE LA FACTURA', 'Nro. DE LA FACTURA', 'CODIGO DE AUTORIZACIÓN', 'NIT / CI CLIENTE', 'COMPLEMENTO', 'NOMBRE O RAZON SOCIAL', 'IMPORTE TOTAL DE LA VENTA', 'EXPORTACIONES Y OPERACIONES EXENTAS', 'DESCUENTOS BONIFICACIONES Y REBAJAS SUJETAS AL IVA', 'ESTADO'];
const fila = (f: F) => [String(f.n), `${String(f.dia).padStart(2, '0')}/06/2026`, String(f.n), cuf(f), '2000000700', '', 'Molinos Inventados S.A.', f.bs.toFixed(2), f.expo ? f.bs.toFixed(2) : '0.00', '0.00', f.estado ?? 'V']; const NADA = interpretar([]);
const L = (descripcion: string, cantidad: number, importe: number, m: Partial<DatosLeidos['lineas'][number]> = {}): DatosLeidos['lineas'][number] => ({ codigo: 'P', descripcion, unidad: 'TONELADA', cantidad, precio: importe / cantidad, descuento: 0, importe, clase: 'producto', ...m });
const doc = (f: F, lineas: DatosLeidos['lineas'], d: Partial<DatosLeidos> = {}): Documento => ({ n: f.n, archivo: `ficticio-${f.n}.pdf`, datos: { ...NADA, cuf: cuf(f), emisor_nit: '1000000600', numero: String(f.n), fecha_emision: `2026-06-${String(f.dia).padStart(2, '0')}`, comprador: 'Molinos Inventados S.A.', comprador_nit: '2000000700', exportacion: !!f.expo, moneda: f.expo ? 'USD' : 'BOB', total: f.expo ? f.bs / 10 : f.bs, total_bob: f.bs, tipo_cambio: f.expo ? 10 : null, lineas, ...d }, paginas: '', motivos: [], formato: 'digital', leida: true, parcial: false, aviso: false, qr_ajeno: false, segundos: 1, qr: cuf(f), texto: cuf(f), igual: '', resolvio: '', huella: `h${f.n}`, marcas: { lineas: 'bien', toneladas: 'bien' } });
const A: F = { n: 1, dia: 15, bs: 11200 }; const B: F = { n: 2, dia: 16, bs: 2800 }; const X: F = { n: 3, dia: 30, expo: true, bs: 80000 }; const Z: F = { n: 4, dia: 5, bs: 700, estado: 'A' }; const H = 'HARINA INTEGRAL DE SOYA';
const P: PrecioReferencia = { estado: 'aprobado', fuente: '', valida: 'Contadora ficticia', codigo: 'CAIPJ-HIS', desde: '2026-06-01', hasta: '2026-06-30', moneda: 'USD', unidad: 'TM', operacion: 'venta_nacional', valor: 100, respaldo: 'Comunicado ficticio', autoriza: 'Gerencia' }; const CON: CatalogoCaipj = { ...INICIAL, precios: [P], criterios: [{ codigo: '', precio: 'referencia', desde: '2026-01-01', hasta: '2026-12-31', respaldo: 'Respuesta ficticia', autoriza: 'Gerencia' }] };
const docs = () => [doc(A, [L(`${H} (Glycine max) 200 BOLSAS DE 50 KG`, 10, 7000), L('SOYA EN GRANO', 5, 2000), L('SERVICIO DE SELECCION', 5, 100, { clase: 'servicio' }), L('HARINA DE SOYA', 3, 2100)]), doc(B, [L(H, 4, 2800)]), doc(X, [L(H, 16, 8000)]), doc(Z, [L(H, 1, 700)])]; const mes = (ds = docs(), fs = [A, B, X, Z]) => conciliar(ds, [TIT, ...fs.map(fila)], '2026-06');
const total = (k: ReturnType<typeof clasificarCaipj>, q: number, lista: Lista, codigo = 'CAIPJ-HIS') => k.totales.find((t) => t.quincena === q && t.lista === lista && t.codigo === codigo)!;

test('cada renglón va a una sola lista, y ninguno se pierde', () => {
  const k = clasificarCaipj(mes(), VACIO, CON); assert.deepEqual(k.ventas.map((v) => [v.numero, v.m.n, v.lista].join(' ')).sort(), ['1 1 nacional', '1 2 excluida', '1 3 excluida', '1 4 por_validar', '2 1 nacional', '3 1 exportacion', '4 1 excluida']); const por = (n: string, i: number) => k.ventas.find((v) => v.numero === n && v.m.n === i)!.por;
  assert.match(por('1', 2), /controles de grano/); assert.equal(por('1', 3), 'Es un servicio'); assert.equal(por('4', 1), 'Anulada según el SIN');
});
test('quincenas por fecha de emisión; lo que no se vendió sale en cero', () => {
  const k = clasificarCaipj(mes(), VACIO, CON); assert.deepEqual([total(k, 1, 'nacional').tm, total(k, 2, 'nacional').tm, total(k, 1, 'exportacion').tm, total(k, 2, 'exportacion').tm], [10, 4, 0, 16]); for (const c of ['CAIPJ-ACS', 'CAIPJ-EXP']) for (const q of [1, 2]) assert.deepEqual([total(k, q, 'nacional', c).tm, total(k, q, 'nacional', c).facturas], [0, 0]); assert.equal(k.totales.length, 12);
});
test('el precio de la factura y el de referencia conviven, y la factura no cambia', () => {
  const ds = docs(); const antes = JSON.stringify(ds); const k = clasificarCaipj(mes(ds), VACIO, CON); const v = k.ventas.find((x) => x.numero === '1' && x.m.n === 1)!; assert.deepEqual([v.fiscal_tm, v.fiscal_bs, v.referencia_tm, v.referencia_moneda, v.importe_referencia, v.referencia_respaldo], [700, 7000, 100, 'USD', 1000, 'Comunicado ficticio']); assert.deepEqual(v.falta, []);
  assert.deepEqual([total(k, 1, 'nacional').fiscal_bs, total(k, 1, 'nacional').importe_referencia], [7000, 1000]); const x = k.ventas.find((y) => y.lista === 'exportacion')!; assert.deepEqual([x.referencia_tm, x.importe_referencia, x.fiscal_bs], [null, null, 80000]); assert.equal(JSON.stringify(ds), antes);
});
test('sin precio, sin toneladas o sin decidir el producto, la quincena queda pendiente', () => {
  const sin = clasificarCaipj(mes(), VACIO, INICIAL); assert.equal(total(sin, 1, 'nacional').importe_referencia, null); assert.ok(pendientesCaipj(sin, 1).some((t) => t.startsWith('Precio de referencia: 1'))); assert.ok(!pendientesCaipj(clasificarCaipj(mes(), VACIO, CON), 2).some((t) => t.startsWith('Precio')));
  const qq = clasificarCaipj(mes([doc(B, [L(H, 80, 2800, { unidad: 'QUINTAL' })])], [B]), VACIO, CON); assert.equal(total(qq, 2, 'nacional').tm, 0); assert.ok(pendientesCaipj(qq, 2).includes('Cantidad en toneladas: 1 renglón')); const eq: Catalogo = { ...VACIO, equivalencias: [{ unidad: 'quintal', producto: '', kilos: 50, desde: '2026-01-01', hasta: '', respaldo: 'Memorándum ficticio', autoriza: 'Gerencia' }] }; assert.equal(total(clasificarCaipj(mes([doc(B, [L(H, 80, 2800, { unidad: 'QUINTAL' })])], [B]), eq, CON), 2, 'nacional').importe_referencia, 400);
});
test('una venta vigente sin su PDF o sin productos no desaparece', () => {
  const k = clasificarCaipj(mes([doc(A, [L(H, 10, 11200)])], [A, B]), VACIO, CON); assert.equal(k.sin_detalle.length, 1); assert.deepEqual(pendientesCaipj(k, 2), ['Facturas sin productos leídos: 1']);
  const fuera = clasificarCaipj(mes([doc(A, [L(H, 10, 11200)]), doc(B, [L(H, 4, 2800)])], [A]), VACIO, CON).ventas.find((v) => v.numero === '2')!; assert.equal(fuera.lista, 'por_validar'); assert.match(fuera.por, /no está en el sin/i);
});
test('las hojas del Excel llevan los datos del punto 11 y cada venta una sola vez', () => {
  const k = clasificarCaipj(mes(), VACIO, CON); const hs = hojasCaipj(k, 'Nota'); const h = (n: string) => hs.find((x) => x.nombre === n)!; const cel = (n: string, i: number, t: string) => h(n).filas[i]![h(n).columnas.findIndex(([x]) => x === t)]; for (const t of ['Identificación del comprador', 'Razón social', 'Número de factura', 'CUF', 'Fecha de emisión', 'Producto', 'Cantidad', 'Unidad original', 'Cantidad en TM', 'Precio fiscal por TM, en Bs', 'Precio de referencia por TM', 'Importe con precio de referencia', 'Documento de respaldo']) assert.ok(h('CAIPJ nacionales').columnas.some(([x]) => x === t), t);
  assert.deepEqual([h('CAIPJ nacionales').filas.length, h('CAIPJ exportaciones').filas.length, h('CAIPJ otros').filas.length], [2, 1, 4]); assert.deepEqual(['Cantidad en TM', 'Importe fiscal, en Bs', 'Importe con precio de referencia'].map((t) => cel('CAIPJ nacionales', 0, t)), [10, 7000, 1000]); assert.equal(cel('CAIPJ otros', 0, 'Situación'), 'Por validar'); assert.equal(cel('CAIPJ resumen', 1, 'Estado'), 'Sin movimiento'); for (const x of hs) for (const f of x.filas) assert.ok(f.length <= x.columnas.length, x.nombre);
});
test('el catálogo guardado conserva nombres y precios, y un precio no pisa a otro', () => {
  const t = conCaipj(enArchivo(VACIO, 'hoy'), CON); assert.deepEqual(deCaipj(t), CON); assert.deepEqual(deArchivo(t), VACIO); assert.deepEqual(deCaipj(enArchivo(VACIO, 'hoy')), INICIAL); assert.deepEqual(deCaipj(JSON.stringify({ caipj: { correspondencias: [{ texto: 'X', codigo: 'OTRO' }], precios: [{ ...P, valor: '100' }, { ...P, desde: 'ayer' }] } })), { correspondencias: [], precios: [], criterios: [] });
  const R = { ...P, estado: 'respaldado' as const }; assert.throws(() => conPrecio(CON, { ...R, desde: '2026-06-30', hasta: '2026-07-31' }), /Ya hay un precio/); assert.throws(() => conPrecio(INICIAL, { ...R, respaldo: '' }), /Ministerio/); assert.throws(() => conPrecio(INICIAL, { ...R, hasta: '2027-01-15' }), /misma gestión/); assert.equal(conPrecio(CON, { ...R, desde: '2026-07-01', hasta: '2026-07-31' }).precios.length, 2);
});
test('una instrucción verbal deja comparar y bloquea; la discrepancia bloquea aunque el precio esté aprobado', () => {
  const de = (c: CatalogoCaipj) => clasificarCaipj(mes(), VACIO, c).ventas.find((x) => x.numero === '1' && x.m.n === 1)!; const verbal = de({ ...INICIAL, precios: [{ ...P, estado: 'verbal', respaldo: '', fuente: 'Comunicación verbal ficticia' }] }); assert.deepEqual([verbal.importe_referencia, verbal.fiscal_bs, verbal.referencia_estado, verbal.precio_que_va], [1000, 7000, 'verbal', '']); assert.deepEqual(verbal.falta, ['Aprobar el precio de referencia: es una instrucción verbal pendiente de respaldo', 'Resolver qué precio se declara: la factura y la referencia no dicen lo mismo']);
  assert.deepEqual(de({ ...INICIAL, precios: [P] }).falta, ['Resolver qué precio se declara: la factura y la referencia no dicen lo mismo']); assert.deepEqual(de({ ...INICIAL, precios: [{ ...P, moneda: 'BOB', valor: 700 }] }).falta, []); assert.deepEqual([de(CON).falta, de(CON).precio_que_va], [[], 'referencia']);
  assert.deepEqual(deCaipj(JSON.stringify({ caipj: { correspondencias: [], precios: [{ ...P, estado: undefined }] } })).precios[0]!.estado, 'respaldado', 'un catálogo anterior vuelve a pasar por Contabilidad y Gerencia');
});
