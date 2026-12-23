import test from 'node:test';
import assert from 'node:assert/strict';
import { comparar, leerCuotas, resumen, sumarDias, tramos, type Prevision, type Previsto } from '../src/lib/prevision.ts';

const fila = (fecha: string, sentido: 'entrada' | 'salida', monto: number, clase: Previsto['clase'] = 'saldo', moneda: 'BOB' | 'USD' = 'BOB'): Previsto =>
  ({ fecha, vence: fecha, sentido, moneda, monto, concepto: null, titular: null, clase, origen_tipo: 'x', origen_id: 'x', probable: false });
const base = (dias: number, flujo: Previsto[], minimos = {}): Prevision =>
  ({ hoy: '2026-12-28', dias, hasta: sumarDias('2026-12-28', dias - 1), tc: 7, paga: true, inicial: { BOB: 100, USD: 0 }, caja_chica: 0, sin_apertura: 0, minimos, flujo, despues: [], fuera: [] });
// A15: hoy hay 100; el lunes salen 150 y el viernes entran 200.
const a15 = [fila('2026-12-28', 'salida', 150), fila('2027-01-01', 'entrada', 200)];

test('A15: mínimo −50 y cierre 150, también vistos por semana', () => {
  for (const dias of [7, 30, 91]) {
    const r = resumen(base(dias, a15), 'BOB');
    assert.deepEqual([r.minimo, r.diaMinimo, r.final, r.bajoMinimo], [-50, '2026-12-28', 150, '2026-12-28']);
  }
  const s = tramos(base(91, a15), 'BOB');
  assert.equal(s.length, 13);
  assert.deepEqual([s[0]!.final, s[0]!.minimo, s[0]!.hasta, s[12]!.hasta], [150, -50, '2027-01-03', '2027-03-28']);
});

test('cada tramo empieza donde terminó el anterior y los centavos no se pierden', () => {
  const t = tramos(base(30, Array.from({ length: 30 }, (_, i) => fila(sumarDias('2026-12-28', i), 'entrada', 0.1))), 'BOB');
  t.slice(1).forEach((x, i) => assert.equal(x.inicial, t[i]!.final));
  assert.equal(t[29]!.final, 103);
});

test('el saldo mínimo fijado avisa el primer día que se cruza', () => {
  const r = resumen(base(91, [fila('2026-12-29', 'salida', 30), fila('2026-12-31', 'salida', 40)], { BOB: 80 }), 'BOB');
  assert.deepEqual([r.bajoMinimo, r.diaMinimo, r.minimo], ['2026-12-29', '2026-12-31', 30]);
});

test('las estimaciones y la otra moneda no cambian el saldo', () => {
  const p = base(7, [fila('2026-12-30', 'entrada', 900, 'estimacion'), fila('2026-12-30', 'salida', 5, 'saldo', 'USD')]);
  assert.equal(resumen(p, 'BOB').final, 100);
  assert.equal(resumen(p, 'BOB', true).final, 1000);
  assert.equal(resumen(p, 'USD').final, -5);
});

test('previsto y realizado por semana, hasta hoy', () => {
  const c = comparar(base(91, a15), [{ fecha: '2026-12-29', moneda: 'BOB', entrada: 0, salida: '140.00' }, { fecha: '2027-01-05', moneda: 'BOB', entrada: 200, salida: 0 }], '2027-01-05', 'BOB');
  assert.deepEqual(c.map((x) => [x.preveSale, x.salio, x.preveEntra, x.entro, x.enCurso]), [[150, 140, 200, 0, false], [0, 0, 0, 200, true]]);
});

test('plan de cuotas pegado', () => {
  assert.deepEqual(leerCuotas('30/01/2027 4.000 200\n28/02/2027;6.000,50;120,25;15'), { error: null, cuotas: [{ vence: '2027-01-30', capital: 4000, interes: 200, cargos: 0 }, { vence: '2027-02-28', capital: 6000.5, interes: 120.25, cargos: 15 }] });
  assert.equal(leerCuotas('30/01/2027 0 200').cuotas[0]!.capital, 0);
  assert.match(leerCuotas('31/02/2027 100').error!, /Línea 1: la fecha/);
  assert.match(leerCuotas('30/01/2027 100\n30/02 x').error!, /Línea 2/);
  assert.match(leerCuotas('30/01/2027').error!, /capital/);
  assert.match(leerCuotas('').error!, /una por línea/);
});
