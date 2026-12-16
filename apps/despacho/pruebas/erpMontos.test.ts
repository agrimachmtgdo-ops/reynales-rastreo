import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerMonto } from '../src/lib/erp.ts';

test('leerMonto: punto de miles boliviano', () => {
  assert.equal(leerMonto('20.000'), 20000);
  assert.equal(leerMonto('1.234.567,50'), 1234567.5);
  assert.equal(leerMonto('Bs 1.500'), 1500);
});

test('leerMonto: decimales con coma o con punto', () => {
  assert.equal(leerMonto('6,96'), 6.96);
  assert.equal(leerMonto('6.96'), 6.96);
  assert.equal(leerMonto('0.100'), 0.1);
  assert.equal(leerMonto('20,000.50'), 20000.5);
});

test('leerMonto: vacío o sin cifras es null', () => {
  assert.equal(leerMonto(''), null);
  assert.equal(leerMonto(null), null);
  assert.equal(leerMonto(undefined), null);
  assert.equal(leerMonto('Bs'), null);
});
