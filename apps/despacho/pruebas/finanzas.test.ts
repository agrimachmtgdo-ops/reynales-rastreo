import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  desdePorDefecto, diasAtraso, filtrarSaldos, leerSaldos, tablaAntiguedad, textoSaldo, totalesPorMoneda, vencidoBs,
} from '../src/lib/finanzas.ts';

const saldos = leerSaldos([
  { tercero_id: 'a', nombre: 'Granja Ñandú', documento: '123', roles: ['cliente'], moneda: 'BOB', nos_deben: '1200', les_debemos: '0', neto: '1200', vencido_cobrar: '700', vencido_pagar: '0', partidas: 2, proximo_vence: null },
  { tercero_id: 'b', nombre: 'Soya del Sur', documento: null, roles: null, moneda: 'USD', nos_deben: 0, les_debemos: 500, neto: -500, vencido_cobrar: 0, vencido_pagar: 0, partidas: 1, proximo_vence: '2026-12-20' },
  { tercero_id: 'c', nombre: 'Cuadrilla Uno', documento: null, roles: ['cuadrilla'], moneda: 'BOB', nos_deben: 0, les_debemos: 800, neto: -800, vencido_cobrar: 0, vencido_pagar: 300, partidas: 1, proximo_vence: null },
]);

test('leerSaldos convierte textos a números y roles vacíos a lista', () => {
  assert.equal(saldos[0].nos_deben, 1200);
  assert.deepEqual(saldos[1].roles, []);
});

test('totales por moneda: Bs primero y sin mezclar monedas', () => {
  const t = totalesPorMoneda(saldos);
  assert.deepEqual(t.map((x) => x.moneda), ['BOB', 'USD']);
  assert.equal(t[0].nosDeben, 1200);
  assert.equal(t[0].lesDebemos, 800);
  assert.equal(t[0].neto, 400);
  assert.equal(t[0].vencidoPagar, 300);
  assert.equal(t[1].neto, -500);
});

test('buscar ignora acentos y mayúsculas y busca por documento', () => {
  assert.equal(filtrarSaldos(saldos, 'nandu').length, 1);
  assert.equal(filtrarSaldos(saldos, '123')[0].tercero_id, 'a');
  assert.equal(filtrarSaldos(saldos, '  ').length, 3);
});

test('antigüedad: fila por moneda y total en Bs solo si hay dólares', () => {
  const filas = [
    { moneda: 'BOB' as const, tramo: '31_60' as const, saldo: 700, saldo_bs: 700, partidas: 1 },
    { moneda: 'BOB' as const, tramo: 'por_vencer' as const, saldo: 500, saldo_bs: 500, partidas: 1 },
  ];
  const t = tablaAntiguedad(filas);
  assert.equal(t.length, 1);
  assert.equal(t[0].total, 1200);
  assert.equal(vencidoBs(filas), 700);
  const conUsd = tablaAntiguedad([...filas, { moneda: 'USD', tramo: 'mas_90', saldo: 100, saldo_bs: 696, partidas: 1 }]);
  assert.deepEqual(conUsd.map((f) => f.moneda), ['BOB', 'USD', 'BS_TOTAL']);
  assert.equal(conUsd[2].total, 1896);
});

test('textos y fechas', () => {
  assert.equal(textoSaldo(10), 'Nos debe');
  assert.equal(textoSaldo(-10), 'Le debemos');
  assert.equal(textoSaldo(0.001), 'Al día');
  assert.equal(diasAtraso('2026-12-04', '2026-12-14'), 10);
  assert.equal(diasAtraso('2026-12-20', '2026-12-14'), 0);
  assert.equal(diasAtraso(null, '2026-12-14'), 0);
  assert.equal(desdePorDefecto('2026-12-14'), '2026-10-01');
  assert.equal(desdePorDefecto('2027-01-05'), '2026-11-01');
  assert.equal(desdePorDefecto('2027-02-28'), '2026-12-01');
});
