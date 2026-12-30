import { test } from 'node:test';
import assert from 'node:assert/strict';
import { alEscribirHora, alSalirHora, partirMomento, unirMomento } from '../src/lib/hora24.ts';

test('la hora se escribe con cifras y queda en 24 horas', () => {
  assert.deepEqual(['1', '19', '190', '1905', '19:05', '19:', '7:05', '19h05', '190512'].map(alEscribirHora), ['1', '19', '19:0', '19:05', '19:05', '19:', '7:05', '19:05', '19:05']);
  assert.deepEqual(['19:05', '7:05', '70:5', '24:00', '19:60', '9', ''].map(alSalirHora), ['19:05', '07:05', '07:05', '24:00', '19:60', '9', '']);
});

test('fecha y hora juntas solo si las dos están completas', () => {
  assert.deepEqual(partirMomento('2030-01-05T19:05'), ['2030-01-05', '19:05']);
  assert.deepEqual(partirMomento(''), ['', '']);
  assert.equal(unirMomento('2030-01-05', '19:05'), '2030-01-05T19:05');
  assert.equal(unirMomento('2030-01-05', '19:0'), '');
  assert.equal(unirMomento('', '19:05'), '');
});
