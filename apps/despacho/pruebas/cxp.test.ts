import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  antiguedadPorTercero, calcularRetencion, leerCuotasSaldo, leerRetenciones, quienAprueba, repartirCuotas, requiereBancarizar,
  resumenDeuda, sumaCuotas, tramoDe, venceRetencion, propuestaOrdenada, pagosPorTercero, problemasPago, type CuotaSaldo,
} from '../src/lib/cxp.ts';

test('quién aprueba: por debajo de Bs 1.000 basta registrar; luego 1, 2 y propietario', () => {
  assert.equal(quienAprueba(999.99).aprobaciones, 0);
  assert.equal(quienAprueba(1000).aprobaciones, 1);
  assert.equal(quienAprueba(19999).aprobaciones, 1);
  assert.equal(quienAprueba(20000).aprobaciones, 2);
  assert.equal(quienAprueba(20000).propietario, false);
  assert.equal(quienAprueba(100000).propietario, true);
});

test('bancarización desde Bs 50.000', () => {
  assert.equal(requiereBancarizar(49999.99), false);
  assert.equal(requiereBancarizar(50000), true);
  assert.equal(requiereBancarizar(30000, 25000), true);
});

test('retención: solo con tasas leídas; 8 % sobre 1.000 deja 920', () => {
  const r = leerRetenciones({ bienes: { validada: true, iue: 5, it: 3 } });
  assert.equal(r.bienes.validada, true);
  assert.equal(r.servicios.validada, false);
  assert.equal(r.servicios.iue, 12.5);
  assert.deepEqual(calcularRetencion(1000, 'bienes', r), { tasa: 8, monto: 80, neto: 920 });
  assert.deepEqual(calcularRetencion(1000, 'ninguna', r), { tasa: 0, monto: 0, neto: 1000 });
  assert.deepEqual(calcularRetencion(333.33, 'bienes', r), { tasa: 8, monto: 26.67, neto: 306.66 });
});

test('vencimiento de la retención: 15 del mes siguiente (diciembre pasa de año)', () => {
  assert.equal(venceRetencion('2027-01-20'), '2027-02-15');
  assert.equal(venceRetencion('2027-12-03'), '2028-01-15');
});

test('repartir cuotas: la última absorbe los centavos y suman el total', () => {
  const c = repartirCuotas(1000, 3, '2027-01-10', 30);
  assert.deepEqual(c.map((x) => x.monto), [333.33, 333.33, 333.34]);
  assert.deepEqual(c.map((x) => x.vence), ['2027-01-10', '2027-02-09', '2027-03-11']);
  assert.equal(sumaCuotas(c), 1000);
  assert.equal(repartirCuotas(500, 0, '2027-01-10', 30).length, 1);
});

test('tramos de antigüedad por fecha programada', () => {
  assert.equal(tramoDe('2027-01-11', '2027-01-10'), 'por_vencer');
  assert.equal(tramoDe('2027-01-10', '2027-01-10'), 'hoy');
  assert.equal(tramoDe('2027-01-03', '2027-01-10'), 'd1_7');
  assert.equal(tramoDe('2026-12-31', '2027-01-10'), 'd8_15');
  assert.equal(tramoDe('2026-10-01', '2027-01-10'), 'd90');
});

const cuotas = leerCuotasSaldo([
  { cuota_id: '1', documento_id: 'd1', documento: 'CXP-1', tercero_id: 'a', tercero: 'Alfa', destino: 'proveedor', moneda: 'BOB', monto: '800', saldo: '800',
    vence_contractual: '2026-12-31', vence_el: '2026-12-31', reprogramada: false, prioridad: 'normal', en_disputa: true, requiere_bancarizar: false, concepto: 'EGR', centro: null },
  { cuota_id: '2', documento_id: 'd2', documento: 'CXP-2', tercero_id: 'a', tercero: 'Alfa', destino: 'proveedor', moneda: 'BOB', monto: '2000', saldo: '2000',
    vence_contractual: '2027-01-12', vence_el: '2027-01-12', reprogramada: false, prioridad: 'alta', en_disputa: false, requiere_bancarizar: false, concepto: 'EGR', centro: null },
  { cuota_id: '3', documento_id: 'd3', documento: 'CXP-3', tercero_id: 'b', tercero: 'Beta', destino: 'proveedor', moneda: 'USD', monto: '4000', saldo: '4000',
    vence_contractual: '2027-03-01', vence_el: '2027-03-01', reprogramada: false, prioridad: 'normal', en_disputa: false, requiere_bancarizar: true, concepto: 'EGR', centro: null },
  { cuota_id: '4', documento_id: 'd4', documento: 'CXP-4', tercero_id: 'c', tercero: 'Impuestos Nacionales (retención de Gama)', destino: 'retencion', moneda: 'BOB', monto: '40', saldo: '40',
    vence_contractual: '2027-02-15', vence_el: '2027-02-15', reprogramada: false, prioridad: 'alta', en_disputa: false, requiere_bancarizar: false, concepto: 'EGR', centro: null },
]);

test('resumen por moneda: debemos, vencido, 7 días y disputa', () => {
  const r = resumenDeuda(cuotas, '2027-01-10');
  assert.equal(r[0]!.moneda, 'BOB');
  assert.equal(r[0]!.debemos, 2840);
  assert.equal(r[0]!.vencido, 800);
  assert.equal(r[0]!.proximos7, 2000);
  assert.equal(r[0]!.enDisputa, 800);
  assert.equal(r[1]!.moneda, 'USD');
  assert.equal(r[1]!.debemos, 4000);
  assert.equal(r[1]!.vencido, 0);
});

test('antigüedad por tercero: la retención va aparte y lo vencido primero', () => {
  const a = antiguedadPorTercero(cuotas, '2027-01-10');
  assert.equal(a.length, 3);
  assert.equal(a[0]!.tercero, 'Alfa');
  assert.equal(a[0]!.vencido, 800);
  assert.equal(a[0]!.tramos.d8_15, 800);
  assert.equal(a[0]!.tramos.por_vencer, 2000);
  assert.equal(a[0]!.total, 2800);
  assert.ok(a.some((x) => x.destino === 'retencion' && x.total === 40));
});

// --- E5b · propuesta de pagos --------------------------------------------------
const cuota = (x: Partial<CuotaSaldo>): CuotaSaldo => ({
  cuota_id: 'c', documento_id: 'd', documento: 'CXP-2027-0001', tercero_id: 't1', tercero: 'Alfa', destino: 'proveedor', moneda: 'BOB',
  monto: 1000, saldo: 1000, vence_contractual: '2027-01-10', vence_el: '2027-01-10', reprogramada: false, prioridad: 'normal',
  en_disputa: false, requiere_bancarizar: false, concepto: 'Servicios', centro: null, ...x,
});

test('propuesta: sin disputa, filtra por «vence hasta», vencido y prioridad alta primero', () => {
  const l = propuestaOrdenada([
    cuota({ cuota_id: 'a', vence_el: '2027-01-20' }),
    cuota({ cuota_id: 'b', vence_el: '2027-01-05', prioridad: 'baja' }),
    cuota({ cuota_id: 'c', vence_el: '2027-01-05', prioridad: 'alta' }),
    cuota({ cuota_id: 'd', vence_el: '2027-01-01', en_disputa: true }),
  ], null);
  assert.deepEqual(l.map((c) => c.cuota_id), ['c', 'b', 'a']);
  assert.deepEqual(propuestaOrdenada([cuota({ cuota_id: 'a', vence_el: '2027-01-20' }), cuota({ cuota_id: 'b', vence_el: '2027-01-05' })], '2027-01-10').map((c) => c.cuota_id), ['b']);
});

test('pago agrupado: un pago por tercero y la retención aparte', () => {
  const g = pagosPorTercero([
    { cuota: cuota({ cuota_id: 'a', documento: 'CXP-1' }), monto: 600 },
    { cuota: cuota({ cuota_id: 'b', documento: 'CXP-2' }), monto: 500.5 },
    { cuota: cuota({ cuota_id: 'c', documento: 'CXP-2', destino: 'retencion' }), monto: 80 },
    { cuota: cuota({ cuota_id: 'e', tercero_id: 't2', tercero: 'Beta', documento: 'CXP-3' }), monto: 100 },
  ]);
  assert.equal(g.length, 3);
  const alfa = g.find((x) => x.tercero === 'Alfa' && x.destino === 'proveedor')!;
  assert.equal(alfa.monto, 1100.5);
  assert.deepEqual(alfa.documentos, ['CXP-1', 'CXP-2']);
  assert.equal(g.find((x) => x.destino === 'retencion')!.monto, 80);
});

test('problemas del pago: moneda, medio y caja, bancarización y montos', () => {
  const banco = { moneda: 'BOB' as const, clase: 'banco' as const };
  const caja = { moneda: 'BOB' as const, clase: 'caja' as const };
  assert.deepEqual(problemasPago([{ cuota: cuota({}), monto: 1000 }], banco, 'transferencia'), []);
  assert.ok(problemasPago([], banco, 'transferencia').includes('Elija al menos una cuota.'));
  assert.ok(problemasPago([{ cuota: cuota({}), monto: 10 }], null, 'transferencia').some((p) => p.includes('cuenta o caja')));
  assert.ok(problemasPago([{ cuota: cuota({ moneda: 'USD' }), monto: 10 }], banco, 'transferencia').some((p) => p.includes('otra moneda')));
  assert.ok(problemasPago([{ cuota: cuota({}), monto: 10 }], banco, 'efectivo').some((p) => p.includes('caja')));
  assert.ok(problemasPago([{ cuota: cuota({}), monto: 10 }], caja, 'cheque').some((p) => p.includes('banco')));
  assert.ok(problemasPago([{ cuota: cuota({ requiere_bancarizar: true }), monto: 10 }], caja, 'efectivo').some((p) => p.includes('bancarización')));
  assert.ok(problemasPago([{ cuota: cuota({}), monto: 1000.5 }], banco, 'transferencia').some((p) => p.includes('montos')));
  assert.ok(problemasPago([{ cuota: cuota({}), monto: 0 }], banco, 'transferencia').some((p) => p.includes('montos')));
});
