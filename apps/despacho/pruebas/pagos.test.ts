import { test } from 'node:test';
import assert from 'node:assert/strict';
import { firmasPropuesta, leerPagables, leerPagosSemana, porMoneda, semanaDe } from '../src/lib/pagos.ts';

test('semana de lunes a domingo', () => {
  assert.deepEqual(semanaDe('2026-12-14'), { lunes: '2026-12-14', domingo: '2026-12-20' });
  assert.deepEqual(semanaDe('2026-12-20'), { lunes: '2026-12-14', domingo: '2026-12-20' });
  assert.deepEqual(semanaDe('2027-01-01'), { lunes: '2026-12-28', domingo: '2027-01-03' });
});

test('firmas de la propuesta según el total en Bs', () => {
  assert.equal(firmasPropuesta(500).firmas, 1);
  assert.match(firmasPropuesta(500).texto, /otra persona/);
  assert.match(firmasPropuesta(20000).texto, /gerencia/);
  assert.equal(firmasPropuesta(99999.99).firmas, 1);
  assert.equal(firmasPropuesta(100000).firmas, 2);
});

test('pagables y pagos de la semana se leen como números y se suman por moneda', () => {
  const p = leerPagables([
    { cuota_id: 'a', moneda: 'USD', saldo: '100.5' }, { cuota_id: 'b', moneda: 'BOB', saldo: '800' }, { cuota_id: 'c', moneda: 'BOB', saldo: 0.105 },
  ]);
  assert.equal(p[0]!.saldo, 100.5);
  assert.deepEqual(porMoneda(p, (x) => x.saldo), [{ moneda: 'BOB', monto: 800.11 }, { moneda: 'USD', monto: 100.5 }]);
  const s = leerPagosSemana([{ via: 'propuesta', moneda: 'BOB', monto: '65800', vencido: null, partidas: '3' }]);
  assert.equal(s[0]!.vencido, 0);
  assert.equal(s[0]!.partidas, 3);
});
