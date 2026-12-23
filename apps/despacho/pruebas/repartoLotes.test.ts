import { test } from 'node:test';
import assert from 'node:assert/strict';
import { repartir, type LoteReparto } from '../src/lib/repartoLotes.ts';

const L = (id: string, vence: string, saldo: number, estado = 'liberado', presentacion = 'saco_50'): LoteReparto =>
  ({ id, codigo: id, vence, fecha_produccion: '2026-12-01', presentacion, estado, saldo_unidades: saldo, saldo_kg: saldo * 50 });
const HOY = '2026-12-12';

test('reparte primero el que vence antes y sigue con el siguiente', () => {
  const r = repartir([L('b', '2027-06-08', 56), L('a', '2027-06-07', 202), L('c', '2027-06-09', 80)], 300, HOY);
  assert.deepEqual(r.lineas.map((x) => [x.id, x.cantidad]), [['a', 202], ['b', 56], ['c', 42]]);
  assert.equal(r.falta, 0);
});

test('no usa lotes en análisis ni vencidos', () => {
  const r = repartir([L('a', '2026-12-01', 100), L('b', '2027-06-01', 100, 'en_analisis'), L('c', '2027-07-01', 50)], 80, HOY);
  assert.deepEqual(r.lineas.map((x) => x.id), ['c']);
  assert.equal(r.falta, 30);
  assert.equal(r.disponible, 50);
});

test('no mezcla presentaciones', () => {
  const r = repartir([L('a', '2027-06-01', 10), L('bb', '2027-06-02', 5, 'liberado', 'big_bag_1200')], 12, HOY);
  assert.deepEqual(r.lineas.map((x) => x.id), ['a']);
  assert.equal(r.falta, 2);
});

test('cantidad vacía o cero no reparte', () => {
  assert.equal(repartir([L('a', '2027-06-01', 10)], 0, HOY).lineas.length, 0);
  assert.equal(repartir([L('a', '2027-06-01', 10)], Number.NaN, HOY).lineas.length, 0);
});

test('toma primero lo reservado para el pedido y respeta lo retenido y lo de otra venta', () => {
  const r = repartir([
    { ...L('a', '2027-06-01', 300), libre_kg: 5000, propio_kg: 0 },
    { ...L('b', '2027-07-01', 500), libre_kg: 20000, propio_kg: 15000 },
    { ...L('c', '2027-05-01', 90), libre_kg: 0, propio_kg: 0 },
  ], 450, HOY);
  assert.deepEqual(r.lineas.map((x) => [x.id, x.cantidad]), [['b', 400], ['a', 50]]);
  assert.equal(r.disponible, 500);
  assert.equal(r.falta, 0);
});
