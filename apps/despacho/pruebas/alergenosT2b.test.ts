import { test } from 'node:test';
import assert from 'node:assert/strict';
import { exigeLimpieza, leerLimpieza } from '../src/lib/alergenos.ts';
import { mensajePin } from '../src/lib/turnos.ts';

const pend = { alergeno: 'mani', desde: 'Soya con maní', desde_id: 'x', ultimo_en: '2026-12-04T10:00:00Z', lote: 'SM-261204-01' };

test('T2b: sin alérgeno pendiente no exige limpieza', () => {
  assert.equal(exigeLimpieza(null, 'ninguno'), false);
});
test('T2b: mismo alérgeno no exige limpieza', () => {
  assert.equal(exigeLimpieza(pend, 'mani'), false);
});
test('T2b: otro alérgeno o ninguno exige limpieza', () => {
  assert.equal(exigeLimpieza(pend, 'ninguno'), true);
  assert.equal(exigeLimpieza(pend, 'sesamo'), true);
  assert.equal(exigeLimpieza(pend, undefined), true);
});
test('T2b: leerLimpieza tolera nulos', () => {
  assert.deepEqual(leerLimpieza(null), { pendiente: null, retenido: null, sacos: 0, pasos: [] });
  assert.equal(leerLimpieza({ sacos: 10, pasos: [{ id: 'a', texto: 'Vaciar' }] }).sacos, 10);
});
test('T2b: mensaje de falta de limpieza', () => {
  assert.match(mensajePin({ estado: 'falta_limpieza', desde: 'Soya con maní', hasta: 'Soya' }) ?? '', /pasó de Soya con maní a Soya/);
});
