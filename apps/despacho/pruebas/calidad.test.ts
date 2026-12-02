import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fueraDeLimite, leerValor, minutosSinPrueba, textoLimite, textoValor } from '../src/lib/calidad.ts';

const n = (minimo: number | null, maximo: number | null) => ({ tipo: 'numero' as const, minimo, maximo, aceptado: null, unidad: '%', referencia: null });

test('texto del límite', () => {
  assert.equal(textoLimite({ ...n(0.05, 0.2), unidad: 'ΔpH' }), '0,05 a 0,2 ΔpH');
  assert.equal(textoLimite(n(null, 13)), 'máx. 13 %');
  assert.equal(textoLimite({ ...n(null, null), referencia: 'Según ficha técnica' }), 'Según ficha técnica');
  assert.equal(textoLimite(n(null, null)), 'Informativo');
  assert.equal(textoLimite({ tipo: 'si_no', minimo: null, maximo: null, aceptado: false, unidad: null, referencia: 'Ausencia' }), 'debe ser No · Ausencia');
});

test('fuera de límite', () => {
  assert.equal(fueraDeLimite(n(0.05, 0.2), 0.25), true);
  assert.equal(fueraDeLimite(n(0.05, 0.2), 0.08), false);
  assert.equal(fueraDeLimite(n(null, 2), 2), false);
  assert.equal(fueraDeLimite(n(null, null), 99), null);
  assert.equal(fueraDeLimite(n(null, 2), null), null);
  assert.equal(fueraDeLimite({ tipo: 'si_no', minimo: null, maximo: null, aceptado: false }, true), true);
  assert.equal(fueraDeLimite({ tipo: 'si_no', minimo: null, maximo: null, aceptado: null }, true), null);
});

test('leer y mostrar valores', () => {
  assert.equal(leerValor('11,2'), 11.2);
  assert.equal(leerValor(' '), null);
  assert.ok(Number.isNaN(leerValor('once')));
  assert.equal(textoValor({ tipo: 'numero', unidad: '%' }, 11.2), '11,2 %');
  assert.equal(textoValor({ tipo: 'si_no', unidad: null }, false), 'No');
});

test('minutos sin prueba', () => {
  const ahora = new Date('2026-12-01T12:00:00Z');
  assert.equal(minutosSinPrueba('2026-12-01T10:30:00Z', '2026-12-01T06:00:00Z', ahora), 90);
  assert.equal(minutosSinPrueba(null, '2026-12-01T09:00:00Z', ahora), 180);
});
