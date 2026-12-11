import { test } from 'node:test';
import assert from 'node:assert/strict';
import { revisarPiso, textoPisoLista } from '../src/lib/cotizaciones.ts';

test('USD: compara directo, como antes', () => {
  assert.equal(revisarPiso(490, 500, 'USD', null).bajo, true);
  assert.equal(revisarPiso(500, 500, 'USD', null).bajo, false);
  assert.equal(revisarPiso(490, 500, 'USD', null).texto, 'USD 490,00 (piso USD 500,00)');
});

test('Bs bajo el piso: el neto se pasa a USD con el tipo de cambio', () => {
  const r = revisarPiso(3430, 500, 'BOB', 7);
  assert.equal(r.bajo, true);
  assert.equal(r.netoUsd, 490);
  assert.equal(r.texto, 'Bs 3.430,00 (USD 490,00), piso Bs 3.500,00 (USD 500,00)');
});

test('Bs sobre el piso o justo en el piso: no espera a gerencia', () => {
  assert.equal(revisarPiso(3570, 500, 'BOB', 7).bajo, false);
  assert.equal(revisarPiso(3500, 500, 'BOB', 7).bajo, false);
});

test('Bs: redondea a 2 decimales igual que la base de datos', () => {
  // 3479,97 / 6,96 = 499,9957… → 500,00: no queda bajo el piso.
  assert.equal(revisarPiso(3479.97, 500, 'BOB', 6.96).netoUsd, 500);
  assert.equal(revisarPiso(3479.97, 500, 'BOB', 6.96).bajo, false);
  assert.equal(revisarPiso(3479.9, 500, 'BOB', 6.96).bajo, true);
});

test('Bs sin tipo de cambio: no se puede comparar y se marca la falta', () => {
  const r = revisarPiso(3430, 500, 'BOB', null);
  assert.equal(r.bajo, false);
  assert.equal(r.faltaTc, true);
  assert.equal(revisarPiso(3430, 500, 'BOB', 0).faltaTc, true);
  // Aun sin piso falta el tipo de cambio: la base no emite en Bs sin él, y la ficha lo avisa antes.
  assert.equal(revisarPiso(3430, null, 'BOB', null).faltaTc, true);
  assert.equal(revisarPiso(3430, null, 'BOB', 7).faltaTc, false);
});

test('lista: el piso en Bs lleva el USD entre paréntesis', () => {
  assert.equal(textoPisoLista(500, 'BOB', 7), 'Bs 3.500 (USD 500)');
  assert.equal(textoPisoLista(500, 'USD', 7), 'USD 500');
  assert.equal(textoPisoLista(500, 'BOB', null), 'USD 500');
});
