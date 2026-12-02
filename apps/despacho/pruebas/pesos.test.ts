import { test } from 'node:test';
import assert from 'node:assert/strict';
import { controlPeso, pesoReferencia } from '../src/lib/pesos.ts';

const ajustes = [{ clave: 'tara_tolerancia_pct', valor: 3 }, { clave: 'tara_viajes_minimos', valor: 3 }];

test('pesos de referencia de la Ley 441', () => {
  assert.equal(pesoReferencia('C2'), 18000);
  assert.equal(pesoReferencia('T3S3'), 45000);
  assert.equal(pesoReferencia('X'), null);
});

test('tara dentro de la tolerancia: sin aviso', () => {
  const r = controlPeso({ taraKg: 15200, brutoKg: 44000, maximoKg: 45000, habitual: { mediana: 15000, viajes: 5 }, ajustes });
  assert.equal(r.avisos.length, 0);
  assert.equal(r.datos.length, 2);
});

test('tara fuera de lo habitual y sobrepeso', () => {
  const r = controlPeso({ taraKg: 16000, brutoKg: 47000, maximoKg: 45000, habitual: { mediana: 15000, viajes: 5 }, ajustes });
  assert.equal(r.avisos.length, 2);
  assert.match(r.avisos[0], /6,7 % por encima/);
  assert.match(r.avisos[1], /Fuera de la tolerancia/);
});

test('con pocos viajes no compara la tara', () => {
  const r = controlPeso({ taraKg: 20000, brutoKg: null, maximoKg: null, habitual: { mediana: 15000, viajes: 2 }, ajustes });
  assert.equal(r.avisos.length, 0);
});
