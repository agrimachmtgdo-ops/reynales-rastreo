import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisoHorometro, repartoFifo } from '../src/lib/estimado.ts';

const lotes = [
  { id: 'a', codigo: 'HI-1112', fecha_produccion: '2026-12-11', saldo_kg: 4000 },
  { id: 'b', codigo: 'HI-1212', fecha_produccion: '2026-12-12', saldo_kg: 3000 },
];

test('envasado desde silo: sale primero el lote más antiguo', () => {
  const r = repartoFifo(lotes, 5000);
  assert.deepEqual(r.partes.map((p) => [p.codigo, p.kg]), [['HI-1112', 4000], ['HI-1212', 1000]]);
  assert.equal(r.falta, 0);
});

test('envasado desde silo: lo que pasa del saldo queda como ajuste', () => {
  const r = repartoFifo(lotes, 7600);
  assert.equal(r.partes.length, 2);
  assert.equal(r.falta, 600);
});

test('envasado desde silo: silo vacío, todo es ajuste', () => {
  assert.deepEqual(repartoFifo([], 500), { partes: [], falta: 500 });
});

test('horómetro: avisa solo si la diferencia pasa de 30 minutos', () => {
  assert.equal(avisoHorometro(30), false);
  assert.equal(avisoHorometro(-31), true);
  assert.equal(avisoHorometro(null), false);
});
