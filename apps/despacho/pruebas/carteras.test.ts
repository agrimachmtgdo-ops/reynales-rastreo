import { test } from 'node:test';
import assert from 'node:assert/strict';
import { carteraClientes, carteraProveedores, conFiltros, documentosPorPagar, filtrarCartera, totalCartera, volverSeguro, type FacturaAbierta } from '../src/lib/carteras.ts';

const HOY = '2026-12-22';
const fac = (tercero: string, moneda: 'BOB' | 'USD', saldo: number, vence: string | null, estado = 'emitida'): FacturaAbierta =>
  ({ tercero_id: tercero, cliente: `Cliente ${tercero}`, moneda, saldo, vence, estado });

test('cartera de clientes: saldo = vencido + por vencer + sin fecha, sin mezclar monedas', () => {
  const filas = carteraClientes([
    fac('2', 'USD', 500, '2026-12-01'), fac('2', 'USD', 400, '2026-12-24'), fac('2', 'USD', 300, null), fac('2', 'BOB', 1000, '2026-12-21'),
    fac('1', 'USD', 700, HOY), fac('3', 'USD', 0, '2026-01-01'), fac('4', 'USD', 900, '2026-01-01', 'anulada'),
  ], [{ tercero_id: '5', cliente: 'Cliente 5', moneda: 'USD', a_favor: 600 }], HOY);
  const c2 = filas.find((f) => f.tercero_id === '2' && f.moneda === 'USD')!;
  assert.deepEqual([c2.saldo, c2.vencido, c2.porVencer, c2.sinFecha, c2.proximo, c2.documentos], [1200, 500, 400, 300, '2026-12-24', 3]);
  // Vence hoy: todavía no está vencida. Pagada y anulada no aparecen. El anticipo se muestra aparte y no se resta.
  assert.equal(filas.find((f) => f.tercero_id === '1')!.vencido, 0);
  assert.ok(!filas.some((f) => f.tercero_id === '3' || f.tercero_id === '4'));
  assert.deepEqual([filas.find((f) => f.tercero_id === '5')!.saldo, filas.find((f) => f.tercero_id === '5')!.anticipo], [0, 600]);
  const t = totalCartera(filas, 'USD');
  assert.deepEqual([t.saldo, t.vencido + t.porVencer + t.sinFecha, t.anticipo, t.terceros], [1900, 1900, 600, 3]);
  assert.equal(totalCartera(filas, 'BOB').saldo, 1000);
});

test('documentos por pagar: solo los que crearon deuda; la orden sin recibir y la soya sin precio no cuentan', () => {
  const docs = documentosPorPagar({
    lotes: [{ id: 'l1', numero: 1, estado: 'aprobado', tercero_id: 'p1', moneda: 'BOB', monto: 5000, pagado: 3000 }, { id: 'l2', numero: 2, estado: 'en_precio', tercero_id: 'p1', monto: 9000 }],
    compras: [
      { id: 'c1', numero: 1, estado: 'recibida', tercero_id: 'p1', moneda: 'BOB', fecha: '2026-12-01', plazo_dias: 10, total: 4000, recibido: 4000, pagado: 0 },
      { id: 'c2', numero: 2, estado: 'aprobada', tercero_id: 'p1', moneda: 'BOB', fecha: '2026-12-01', total: 7000, recibido: 0 },
      { id: 'c3', numero: 3, estado: 'parcial', tercero_id: 'p1', moneda: 'USD', fecha: '2026-12-20', plazo_dias: 30, total: 900, recibido: 400, pagado: 0 },
    ],
    fletes: [{ id: 'f1', numero: 1, estado: 'aprobada', tercero_id: 't1', viajes: 2, total: 1800 }], estiba: [],
    pagos: [{ origen_id: 'f1', estado: 'pagado', monto: 800 }, { origen_id: 'f1', estado: 'aprobado', monto: 1000 }],
  });
  assert.deepEqual(docs.map((d) => [d.titulo, d.saldo, d.vence]), [
    ['Soya L-1', 2000, null], ['Compra 1', 4000, '2026-12-11'], ['Compra 3', 400, '2027-01-19'], ['Fletes F-1', 1000, null],
  ]);
});

test('cartera de proveedores: el saldo es el del libro y nunca muestra más vencido que saldo', () => {
  const docs = documentosPorPagar({ lotes: [], fletes: [], estiba: [], pagos: [], compras: [
    { id: 'c1', numero: 1, estado: 'recibida', tercero_id: 'p1', moneda: 'BOB', fecha: '2026-12-01', plazo_dias: 0, total: 4000, recibido: 4000 },
    { id: 'c2', numero: 2, estado: 'recibida', tercero_id: 'p1', moneda: 'BOB', fecha: '2026-12-20', plazo_dias: 30, total: 1000, recibido: 1000 },
  ] });
  const filas = carteraProveedores([
    { tercero_id: 'p1', nombre: 'Proveedor 1', saldo_bob: 3500, saldo_usd: 0 },
    { tercero_id: 'p2', nombre: 'Proveedor 2', saldo_bob: -800, saldo_usd: 0 },
    { tercero_id: 'p3', nombre: 'Proveedor 3', saldo_bob: 700, saldo_usd: 50 },
    { tercero_id: 'p4', nombre: 'Proveedor 4', saldo_bob: 0, saldo_usd: 0 },
  ], docs, HOY);
  const de = (id: string, m = 'BOB') => filas.find((f) => f.tercero_id === id && f.moneda === m)!;
  // Había 5.000 en documentos y un anticipo de 1.500 ya descontado: cubre lo más antiguo.
  assert.deepEqual([de('p1').saldo, de('p1').vencido, de('p1').porVencer, de('p1').sinFecha], [3500, 2500, 1000, 0]);
  assert.deepEqual([de('p2').saldo, de('p2').anticipo], [0, 800]);
  assert.deepEqual([de('p3').sinFecha, de('p3', 'USD').sinFecha], [700, 50]);
  assert.ok(!filas.some((f) => f.tercero_id === 'p4'));
  assert.deepEqual([totalCartera(filas, 'BOB').saldo, totalCartera(filas, 'BOB').anticipo], [4200, 800]);
});

test('filtros: el total sigue a lo filtrado y la búsqueda ignora acentos', () => {
  const filas = carteraClientes([fac('Añez', 'USD', 5, '2026-01-01'), fac('Boris', 'BOB', 7, null)], [], HOY);
  assert.equal(filtrarCartera(filas, { q: 'anez' }).length, 1);
  assert.equal(filtrarCartera(filas, { moneda: 'BOB' })[0]!.saldo, 7);
  assert.equal(filtrarCartera(filas, { estado: 'vencido' })[0]!.moneda, 'USD');
  assert.equal(filtrarCartera(filas, { estado: 'cualquiera', moneda: 'EUR' }).length, 2);
});

test('volver conserva cliente y filtros, y rechaza otras direcciones', () => {
  const id = '11111111-2222-4333-8444-555555555555';
  assert.equal(volverSeguro(`/erp/cobros?cliente=${id}&moneda=USD&ok=hola`, '/erp'), `/erp/cobros?cliente=${id}&moneda=USD`);
  assert.equal(volverSeguro('/erp?q=soya+norte', '/x'), '/erp?q=soya+norte');
  for (const malo of ['//otro.sitio', 'https://otro.sitio', '/usuarios', '/erp/../usuarios', '/erp/firmas/x', '', null]) assert.equal(volverSeguro(malo, '/erp/cobros'), '/erp/cobros', String(malo));
  assert.equal(conFiltros('/erp', { q: '', moneda: 'BOB', estado: undefined }), '/erp?moneda=BOB');
});
