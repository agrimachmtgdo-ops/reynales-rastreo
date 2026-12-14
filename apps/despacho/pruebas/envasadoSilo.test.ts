import { test } from 'node:test';
import assert from 'node:assert/strict';
import { codigoPt, estadoTope, leerCantidad, maxUnidades, pctSale, topeKg, topeLocal } from '../src/lib/envasadoSilo.ts';

// Caso real del 13/12/2026: EX-01 con 1.190 kg (lote HIS-261213-01) y un intento de 50 sacos (2.500 kg).
test('obs. 48: tope = saldo del silo + 2 %; con conteo firmado, el mayor de los dos', () => {
  assert.equal(topeKg(1190, 2), 1213.8);
  assert.equal(topeKg(1190, 2, 1500), 1530);
  assert.equal(topeKg(1190, 2, 900), 1213.8, 'un conteo menor no baja el tope');
  assert.deepEqual(topeLocal(1190), { activo: true, saldo_kg: 1190, tolerancia_pct: 2, tope_kg: 1213.8, conteo_kg: null, conteo_en: null });
});

test('obs. 48: máximo de sacos y estado frente al tope', () => {
  assert.equal(maxUnidades(1213.8, 50), 24);
  assert.equal(maxUnidades(1190, 50), 23);
  assert.equal(maxUnidades(1200, 1200), 1);
  assert.equal(maxUnidades(100, 0), 0);
  const t = topeLocal(1190);
  assert.equal(estadoTope(1000, t), 'ok');
  assert.equal(estadoTope(1200, t), 'sobre');
  assert.equal(estadoTope(2500, t), 'excede');
  assert.equal(estadoTope(2500, { ...t, activo: false }), 'sobre', 'con el tope apagado, pasa como ajuste');
});

test('obs. 49: código PT- del lote de silo, con -2, -3 si se repite', () => {
  assert.equal(codigoPt('HIS-261213-01'), 'PT-HIS-261213-01');
  assert.equal(codigoPt('his-261213-01', ['PT-HIS-261213-01']), 'PT-HIS-261213-01-2');
  assert.equal(codigoPt('HIS-261213-01', ['PT-HIS-261213-01', 'pt-his-261213-01-2']), 'PT-HIS-261213-01-3');
  assert.equal(codigoPt('X'.repeat(50)).length, 36);
});

test('resumen: porcentaje que sale y lectura de la cantidad', () => {
  assert.equal(pctSale(1000, 1190), 84);
  assert.equal(pctSale(2500, 1190), 100);
  assert.equal(pctSale(0, 0), 0);
  assert.equal(leerCantidad('1.200'), 1200);
  assert.equal(leerCantidad(' 20 '), 20);
  assert.equal(leerCantidad('abc'), 0);
  assert.equal(leerCantidad(''), 0);
});
