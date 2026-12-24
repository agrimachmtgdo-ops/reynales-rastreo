import assert from 'node:assert/strict';
import { test } from 'node:test';
import { inflateRawSync } from 'node:zlib';
import { llenarFormulario, type PedidoFormulario, type VentaFormulario } from '../src/lib/gd/caipj/formulario.ts';
import { abrirPlantilla } from '../src/lib/gd/caipj/plantilla.ts';
import { armarZip, plantillaImpresa, plantillaPlana } from './plantillasFicticias.ts';

/** CAIPJ-03. Plantillas y ventas ficticias: se escribe solo en las celdas de ingreso y todo lo demás vuelve igual. */
const V = (m: Partial<VentaFormulario> = {}): VentaFormulario => ({ codigo: 'CAIPJ-HIS', nit: '2000000700', nombre: 'Molinos & Cía. <Ficticios>', numero: '12', fecha: '2026-06-20', tm: 10, fiscal_tm: 700, moneda: 'BOB', referencia_tm: 100, moneda_referencia: 'USD', estado_referencia: 'aprobado', ...m });
const Q: PedidoFormulario = { gestion: 2026, mes: 6, quincena: 2, precio: 'referencia' }; const cambio = { valor: 7, fuente: 'Publicación ficticia' };
function partes(b: Uint8Array): Map<string, { crudo: string; texto: string }> {
  const x = Buffer.from(b); const fin = x.lastIndexOf(Buffer.from([0x50, 0x4b, 5, 6])); let p = x.readUInt32LE(fin + 16); const r = new Map<string, { crudo: string; texto: string }>();
  for (let i = 0; i < x.readUInt16LE(fin + 10); i++) { const n = x.toString('utf8', p + 46, p + 46 + x.readUInt16LE(p + 28)); const l = x.readUInt32LE(p + 42); const en = l + 30 + x.readUInt16LE(l + 26) + x.readUInt16LE(l + 28); const z = x.subarray(en, en + x.readUInt32LE(p + 20)); r.set(n, { crudo: z.toString('base64'), texto: inflateRawSync(z).toString('latin1') }); p += 46 + x.readUInt16LE(p + 28) + x.readUInt16LE(p + 30) + x.readUInt16LE(p + 32); } return r;
}
const hoja = async (b: Uint8Array, n: string) => (await abrirPlantilla(b)).hojas.find((h) => h.nombre === n)!; const fila = (h: Awaited<ReturnType<typeof hoja>>, cs: string, n: number) => [...cs].map((c) => h.celda(c + n).valor);
/** La hoja sin lo que se escribió: celdas de ingreso, valores mostrados por las fórmulas. */
const esqueleto = (x: string) => x.replace(/<v>[^<]*<\/v>|<v\/>|<is>.*?<\/is>/g, '').replace(/ t="[a-zA-Z]+"/g, '').replace(/(<c [^>]*)><\/c>/g, '$1/>');

test('llena la hoja plana, y lo demás del libro vuelve byte por byte', async () => {
  const p = plantillaPlana(); const r = await llenarFormulario(p, [V(), V({ numero: '9', fecha: '2026-06-16', tm: 4.5 }), V({ numero: '99', fecha: '2026-06-15' })], Q); const h = await hoja(r.archivo, 'HIS');
  assert.deepEqual(fila(h, 'ABCDEFGH', 2), [2000000700, 'Molinos & Cía. <Ficticios>', 9, 46189, 'Harina integral de soya', 4.5, 100, 450]); assert.deepEqual(fila(h, 'CDFGH', 3), [12, 46193, 10, 100, 1000]); assert.deepEqual(fila(h, 'AFGH', 7), ['TOTAL', 14.5, 100, 1450]); assert.equal(h.celda('H3').formula, 'F3*G3'); assert.equal(h.celda('H7').formula, 'SUM(H2:H6)'); assert.deepEqual(r.tablas.find((t) => t.codigo === 'CAIPJ-HIS'), { hoja: 'HIS', codigo: 'CAIPJ-HIS', ventas: 2, tm: 14.5, total: 1450 }); assert.deepEqual(r.avisos, []); assert.match(r.nombre, /^BORRADOR_/);
  const a = partes(p); const d = partes(r.archivo); assert.deepEqual([...d.keys()], [...a.keys()]); const cambiadas = [...a.keys()].filter((k) => a.get(k)!.crudo !== d.get(k)!.crudo); assert.deepEqual(cambiadas.sort(), ['xl/workbook.xml', 'xl/worksheets/sheet2.xml', 'xl/worksheets/sheet3.xml', 'xl/worksheets/sheet4.xml']);
  for (const k of cambiadas.slice(1)) assert.equal(esqueleto(d.get(k)!.texto), esqueleto(a.get(k)!.texto), k); assert.equal(d.get('xl/workbook.xml')!.texto, a.get('xl/workbook.xml')!.texto.replace('<calcPr calcId="162913"/>', '<calcPr calcId="162913" fullCalcOnLoad="1"/>'));
});
test('sin ventas, la hoja plana dice «SIN MOVIMIENTO» y la impresa queda en blanco', async () => {
  const h = await hoja((await llenarFormulario(plantillaPlana(), [], { ...Q, quincena: 1 })).archivo, 'ACS'); assert.deepEqual(fila(h, 'ABCDEFGH', 2), ['SIN MOVIMIENTO', 'SIN MOVIMIENTO', 0, 46174, 'SIN MOVIMIENTO', 0, 0, 0]); assert.deepEqual(fila(h, 'FGH', 7), [0, '', 0]); assert.equal(h.celda('G7').formula, 'H7/F7');
  const i = await hoja((await llenarFormulario(plantillaImpresa(), [], Q)).archivo, 'HARINA INTEGRAL'); assert.deepEqual(fila(i, 'BCDEFGH', 8), ['', '', '', '', '', '', '']); assert.deepEqual([i.celda('C4').valor, i.celda('E4').valor, i.celda('C3').valor], ['Junio', '2 da. Quincena', 'Empresa Ficticia S.R.L.']);
});
test('la hoja impresa: cada producto en su tabla, sin mostrar filas ocultas ni tocar la cascarilla', async () => {
  const p = plantillaImpresa(); const r = await llenarFormulario(p, [V({ nit: '123456789012' }), V({ codigo: 'CAIPJ-ACS', numero: '20', tm: 2 }), V({ codigo: 'CAIPJ-EXP', numero: '21' })], Q); const h = await hoja(r.archivo, 'HARINA INTEGRAL'); assert.deepEqual(fila(h, 'BDEFGHI', 8), ['123456789012', 12, 46193, 'Harina integral de soya', 10, 100, 1000]); assert.deepEqual(fila(h, 'GI', 11), [10, 1000]);
  assert.deepEqual(fila(h, 'DFGHI', 22), [20, 'ACEITE CRUDO DE SOYA', 2, 100, 200]); assert.deepEqual(fila(h, 'BDGHI', 16), ['', '', '', '', '']); assert.ok(h.ocultas.has(22)); assert.equal(h.celda('I22').formula, null); const t = r.avisos.join(' | '); assert.match(t, /aceite de soya está en filas ocultas/); assert.match(t, /no trae fórmula para las toneladas/); assert.match(t, /no tiene tabla para expeller de soya: 1 ventas quedan fuera/);
  assert.equal(esqueleto(partes(r.archivo).get('xl/worksheets/sheet2.xml')!.texto), esqueleto(partes(p).get('xl/worksheets/sheet2.xml')!.texto));
});
test('dos borradores: con el precio de la factura, que pide el tipo de cambio, y con el de referencia', async () => {
  await assert.rejects(llenarFormulario(plantillaPlana(), [V()], { ...Q, precio: 'fiscal' }), /tipo de cambio y de dónde sale/); await assert.rejects(llenarFormulario(plantillaPlana(), [V()], { ...Q, precio: 'fiscal', cambio: { valor: 7, fuente: '' } }), /de dónde sale/);
  const f = await llenarFormulario(plantillaPlana(), [V(), V({ numero: '13', moneda: 'USD', fiscal_tm: 90 })], { ...Q, precio: 'fiscal', cambio }); const h = await hoja(f.archivo, 'HIS'); assert.deepEqual([fila(h, 'GH', 2), fila(h, 'GH', 3)], [[100, 1000], [90, 900]]); assert.match(f.nombre, /precio-factura/);
  const v = await llenarFormulario(plantillaPlana(), [V({ estado_referencia: 'verbal' })], Q); assert.deepEqual(v.avisos, ['El precio de referencia todavía no está aprobado.']);
});
test('no inventa ni acomoda: se detiene y dice por qué', async () => {
  const no = (p: Uint8Array, vs: VentaFormulario[], e: RegExp, q: Partial<PedidoFormulario> = {}) => assert.rejects(llenarFormulario(p, vs, { ...Q, ...q }), e);
  await no(plantillaPlana(), [V({ tm: null })], /factura 12 no tiene su cantidad/); await no(plantillaPlana(), [V({ referencia_tm: null })], /Falta el precio de referencia/); await no(plantillaPlana({ filas: 1 }), [V(), V({ numero: '13' })], /tiene 1 filas y hay 2 ventas/); await no(plantillaPlana({ lleno: true }), [V()], /ya trae datos en «EXP», fila 2/); await no(plantillaPlana({ hojas: ['OTRA'] }), [V()], /no tiene ninguna tabla/); await no(plantillaPlana(), [V()], /mes y la quincena/, { mes: 13 });
  await no(new Uint8Array([1, 2, 3]), [V()], /no es un Excel/); await no(armarZip([['otro.txt', 'x']]), [V()], /no es un Excel/); const roto = plantillaPlana().slice(); const en = Buffer.from(roto).indexOf('xl/worksheets/sheet3.xml') + 80; roto[en] = roto[en]! ^ 255; await assert.rejects(llenarFormulario(roto, [V()], Q)); await no(plantillaPlana().slice(0, -30), [V()], /no es un Excel/);
  const h = (await abrirPlantilla(plantillaPlana())).hojas[1]!; assert.throws(() => h.escribir('H2', 1), /fórmula/); assert.throws(() => h.escribir('F2', NaN), /Falta el valor/);
});
test('una plantilla que ya se llenó sin movimiento se puede volver a usar, y sin calcPr también se recalcula', async () => {
  const r = await llenarFormulario(plantillaPlana(), [], Q); const s = await llenarFormulario(r.archivo, [V()], Q); assert.deepEqual(fila(await hoja(s.archivo, 'HIS'), 'ACH', 2), [2000000700, 12, 1000]); assert.match(partes((await llenarFormulario(plantillaImpresa({ calc: '' }), [V()], Q)).archivo).get('xl/workbook.xml')!.texto, /<\/definedNames><calcPr fullCalcOnLoad="1"\/><\/workbook>$/);
});
