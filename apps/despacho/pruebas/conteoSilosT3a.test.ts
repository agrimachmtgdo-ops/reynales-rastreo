import { test } from 'node:test';
import assert from 'node:assert/strict';
import { dentroDeTolerancia, diferenciaPct, estadoSilo, kgConSigno, pctConSigno, repartoAjuste, textoSemanaConteo } from '../src/lib/conteoSilos.ts';

test('T3a: diferencia en % y tolerancia de ±0,5 %', () => {
  assert.equal(diferenciaPct(10000, 9960), -0.4);
  assert.equal(diferenciaPct(50000, 45000), -10);
  assert.equal(diferenciaPct(0, 500), null);
  assert.equal(dentroDeTolerancia(10000, 9960), true);
  assert.equal(dentroDeTolerancia(10000, 10051), false);
  assert.equal(dentroDeTolerancia(0, 0), true);
  assert.equal(dentroDeTolerancia(0, 500), false);
});

test('T3a: el faltante se reparte del lote más nuevo al más antiguo; el sobrante entra al más nuevo', () => {
  const lotes = [{ id: 'n', codigo: 'NUEVO', saldo_kg: 20000 }, { id: 'v', codigo: 'VIEJO', saldo_kg: 30000 }];
  assert.deepEqual(repartoAjuste(lotes, -23000), [{ id: 'n', codigo: 'NUEVO', kg: -20000 }, { id: 'v', codigo: 'VIEJO', kg: -3000 }]);
  assert.deepEqual(repartoAjuste(lotes, -500), [{ id: 'n', codigo: 'NUEVO', kg: -500 }]);
  assert.deepEqual(repartoAjuste(lotes, 800), [{ id: 'n', codigo: 'NUEVO', kg: 800 }]);
  assert.deepEqual(repartoAjuste([], -10), []);
});

test('T3a: textos con signo, estado y semana ISO', () => {
  assert.equal(kgConSigno(-2200), '−2.200 kg');
  assert.equal(kgConSigno(500), '+500 kg');
  assert.equal(pctConSigno(-2.3), '−2,3 %');
  assert.equal(pctConSigno(null), '—');
  assert.equal(estadoSilo({ conteo: null }), 'sin_contar');
  assert.equal(textoSemanaConteo('2026-11-30'), 'Semana 49 · 30/11 al 6/12');
});
