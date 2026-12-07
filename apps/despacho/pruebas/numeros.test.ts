import { test } from 'node:test';
import assert from 'node:assert/strict';
import { leerNumero } from '../src/lib/numeros.ts';

test('punto de miles (costumbre boliviana)', () => {
  assert.equal(leerNumero('1.500'), 1500);
  assert.equal(leerNumero('1.395'), 1395);
  assert.equal(leerNumero('1.045.650'), 1045650);
  assert.equal(leerNumero('1.395,50'), 1395.5);
});

test('coma decimal y decimales con punto', () => {
  assert.equal(leerNumero('12,5'), 12.5);
  assert.equal(leerNumero('12.5'), 12.5);
  assert.equal(leerNumero('0.500'), 0.5);
  assert.equal(leerNumero('29,25'), 29.25);
  assert.equal(leerNumero('1,395.50'), 1395.5);
  assert.equal(leerNumero('1,045,650'), 1045650);
});

test('unidades, espacios y vacíos', () => {
  assert.equal(leerNumero(' 580 t '), 580);
  assert.equal(leerNumero('US$ 1.395'), 1395);
  assert.equal(leerNumero('5 %'), 5);
  assert.equal(leerNumero('1 500'), 1500);
  assert.equal(leerNumero(''), null);
  assert.equal(leerNumero(null), null);
  assert.ok(Number.isNaN(leerNumero('abc') as number));
  assert.ok(Number.isNaN(leerNumero('1.2.3') as number));
});
