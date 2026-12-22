import test from 'node:test';
import assert from 'node:assert/strict';
import { avisosCompra, diferenciaDocs, filtrarRecorrido, identificacion, MATRIZ_DOCUMENTOS, partesReparto, respaldoIncompleto, sinDocumento, totalesRecorrido, type Obligacion } from '../src/lib/recorridoCompras.ts';

const o = (x: Partial<Obligacion>): Obligacion => ({
  tipo: 'compra', id: '1', documento: 'Compra 1', tercero_id: 't', tercero: 'Taller Ñandú', detalle: null, fecha: '2026-12-01', estado: 'recibida', moneda: 'BOB', recibido_kg: null, descuento_kg: null, pendiente_kg: null,
  importe: 100000, deuda: 100000, anticipos: 15000, pagado: 40000, saldo: 45000, docs: 0, docs_monto: null, docs_otra_moneda: false, docs_numeros: null, docs_tipos: [], factura_recepcion: null, vence: null, revisar_el: null, ref_moneda: null, estimado: null, precio_propuesto: false, ...x,
});
const soya = (kg: number, x: Partial<Obligacion> = {}) => o({ tipo: 'soya', documento: 'Soya L-1', moneda: null, recibido_kg: kg, pendiente_kg: kg, importe: null, deuda: null, anticipos: 0, pagado: 0, saldo: 0, ...x });
const bs = (v: number, m: string) => `${m} ${v}`;

test('A04 y A05: los kilos sin precio no llevan importe y una parte valorizada no se cuenta dos veces', () => {
  const t = totalesRecorrido([soya(474640), soya(808018)]);
  assert.deepEqual(t, { recibido: 1282658, pendiente: 1282658, porMoneda: {} });
  const p = totalesRecorrido([soya(474640, { pendiente_kg: 374640 }), soya(808018), soya(0, { recibido_kg: null, pendiente_kg: null, moneda: 'BOB', deuda: 300000, saldo: 300000 })]);
  assert.equal(p.recibido, 1282658); assert.equal(p.pendiente, 1182658); assert.equal(p.porMoneda.BOB!.saldo, 300000);
});

test('A08: deuda, anticipos, pagos y saldo por moneda, exactos al centavo', () => {
  assert.deepEqual(totalesRecorrido([o({})]).porMoneda, { BOB: { deuda: 100000, anticipos: 15000, pagado: 40000, saldo: 45000 } });
  const t = totalesRecorrido([o({ deuda: 0.1, saldo: 0.1 }), o({ deuda: 0.2, saldo: 0.2 }), o({ moneda: 'USD', deuda: 5, saldo: 5 })]);
  assert.equal(t.porMoneda.BOB!.deuda, 0.3); assert.equal(t.porMoneda.USD!.deuda, 5);
});

test('el documento del proveedor se compara solo en la misma moneda', () => {
  assert.equal(diferenciaDocs(o({ docs: 1, docs_monto: 99500 })), -500);
  assert.equal(diferenciaDocs(o({ docs: 1, docs_monto: 100000 })), 0);
  assert.equal(diferenciaDocs(o({ docs: 1, docs_monto: 99500, docs_otra_moneda: true })), null);
  assert.equal(diferenciaDocs(soya(10, { docs_monto: 10 })), null);
});

test('avisos: lo vencido primero; la factura anotada al recibir cuenta como respaldo', () => {
  assert.deepEqual(avisosCompra(o({ vence: '2026-12-10' }), '2026-12-22', bs).map((a) => a.texto), ['Pago vencido', 'Sin documento']);
  assert.equal(sinDocumento(o({ factura_recepcion: 'F-1' })), false);
  assert.deepEqual(avisosCompra(soya(10, { revisar_el: '2026-12-20' }), '2026-12-22', bs).map((a) => a.texto), ['Revisión de precio atrasada', 'Sin precio']);
  assert.deepEqual(avisosCompra(soya(10, { precio_propuesto: true }), '2026-12-22', bs).map((a) => a.texto), ['Precio por aprobar']);
  assert.match(avisosCompra(o({ saldo: -10, docs: 1 }), '2026-12-22', bs)[0]!.texto, /Pagado de más: BOB 10/);
});

test('filtros: sin acentos, por tipo y por situación', () => {
  const l = [o({}), o({ id: '2', deuda: null, saldo: 0, estado: 'aprobada' }), soya(10), o({ id: '4', saldo: 0, docs: 1, docs_monto: 100000 }), o({ id: '5', docs: 1, docs_monto: 1 })];
  const ids = (f: Parameters<typeof filtrarRecorrido>[1]) => filtrarRecorrido(l, f).length;
  assert.equal(ids({ q: 'nandu' }), 5); assert.equal(ids({ tipo: 'soya' }), 1); assert.equal(ids({ estado: 'por_recibir' }), 1); assert.equal(ids({ estado: 'por_pagar' }), 2);
  assert.equal(ids({ estado: 'pagada' }), 1); assert.equal(ids({ estado: 'difiere' }), 1); assert.equal(ids({ estado: 'sin_precio' }), 1); assert.equal(ids({ estado: 'sin_documento' }), 1);
});

test('respaldo por operación: solo avisa y acepta las alternativas propuestas', () => {
  const falta = (x: Partial<Obligacion>) => respaldoIncompleto(o(x));
  assert.equal(falta({ docs_tipos: ['factura'] }), null);
  assert.equal(falta({ docs_tipos: ['recibo'] }), 'Falta factura o recibo con retención');
  assert.equal(falta({ docs_tipos: ['recibo', 'retencion'] }), null);
  assert.equal(falta({ tipo: 'estiba', docs_tipos: ['recibo'] }), null, 'a la estiba no se le exige factura');
  assert.equal(falta({ tipo: 'soya', docs_tipos: ['liquidacion'] }), null, 'la materia prima acepta la liquidación');
  assert.equal(falta({ docs_tipos: [] }), null, 'sin ningún documento ya se avisa aparte');
  assert.equal(falta({ deuda: null, docs_tipos: ['recibo'] }), null, 'sin deuda no se pide respaldo');
  assert.equal(MATRIZ_DOCUMENTOS.length, 7);
  for (const x of [o({ detalle: 'Servicio · Planta' }), o({ detalle: 'Insumos y repuestos' }), o({ tipo: 'flete' }), o({ tipo: 'estiba' }), soya(1)]) assert.equal(MATRIZ_DOCUMENTOS.filter((r) => r.aplica?.(x)).length, 1);
});

test('una factura para varias compras: cada una muestra su parte y lo que falta respaldar', () => {
  assert.deepEqual(avisosCompra(o({ docs: 1, docs_monto: 60000, docs_tipos: ['factura'] }), '2026-12-22', bs), [{ texto: 'Falta respaldar BOB 40000', grave: false }]);
  assert.deepEqual(avisosCompra(o({ docs: 1, docs_monto: 100001, docs_tipos: ['factura'] }), '2026-12-22', bs), [{ texto: 'Respaldo de más: BOB 1', grave: true }]);
  assert.deepEqual(partesReparto([{ obligacion: 'soya:a', monto: 120000 }, { obligacion: 'soya:b', monto: null }, { obligacion: null, monto: 5 }]), [{ tipo: 'soya', id: 'a', monto: 120000 }]);
  assert.match(identificacion({ cuf: 'A'.repeat(60), autorizacion: null, sin_codigo: null })!, /^CUF A+…A+$/);
  assert.equal(identificacion({ cuf: null, autorizacion: null, sin_codigo: 'manual' }), 'Factura manual');
});
