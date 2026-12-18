import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoRendimiento } from '../src/lib/cierreDia.ts';

// Ejemplo de la opción A (17-dic): 24.000 kg envasados, 4.800 de descarte y 1.200 de HIS-EXT → salida 30.000 kg.
test('fase 2 · opción A: avisa cuando el rendimiento del día queda bajo el de la línea', () => {
  assert.deepEqual(avisoRendimiento(24000, 30000, 98), { pct: 80, plan: 98, faltaKg: 5400 });
  assert.equal(avisoRendimiento(29400, 30000, 98), null, 'el 98 % justo no avisa');
  assert.equal(avisoRendimiento(29700, 30000, 98), null, 'sobre el 98 % no avisa');
  assert.deepEqual(avisoRendimiento(29000, 30000, 98), { pct: 96.7, plan: 98, faltaKg: 400 });
});

test('fase 2 · opción A: sin salida o sin rendimiento de la línea no hay aviso', () => {
  assert.equal(avisoRendimiento(0, 0, 98), null);
  assert.equal(avisoRendimiento(1000, 2000, null), null);
  assert.equal(avisoRendimiento(1000, 2000, undefined), null);
  assert.equal(avisoRendimiento(1000, 2000, 0), null);
  assert.deepEqual(avisoRendimiento(1000, 2000, 97.5), { pct: 50, plan: 97.5, faltaKg: 950 });
});
