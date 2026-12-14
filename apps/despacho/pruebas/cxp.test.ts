import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  antiguedadPorTercero, calcularRetencion, leerCuotasSaldo, leerRetenciones, quienAprueba, repartirCuotas, requiereBancarizar,
  resumenDeuda, sumaCuotas, tramoDe, venceRetencion,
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
