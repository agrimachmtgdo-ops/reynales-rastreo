import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cantidadTexto, horaLocalAIso, mover, repartirKg, repartoDia, unidadDe } from '../src/lib/borradorMermas.ts';

test('Unidad por destino: aprovechado en big bag; descarte y reproceso en bolsas', () => {
  assert.equal(unidadDe('his_ext'), 'big_bag');
  assert.equal(unidadDe('partido'), 'big_bag');
  assert.equal(unidadDe('descarte'), 'bolsa');
  assert.equal(unidadDe('reproceso'), 'bolsa');
});

test('Cada toque mueve ¼ de big bag o 1 bolsa, sin bajar de 0', () => {
  assert.equal(mover(1.5, 'big_bag', 1), 1.75);
  assert.equal(mover(0, 'big_bag', -1), 0);
  assert.equal(mover(8, 'bolsa', 1), 9);
  assert.equal(mover(20, 'big_bag', 1), 20);
});

test('Texto de la cantidad', () => {
  assert.equal(cantidadTexto(1.75, 'big_bag'), '1 ¾ big bag');
  assert.equal(cantidadTexto(0.75, 'big_bag'), '¾ big bag');
  assert.equal(cantidadTexto(2, 'big_bag'), '2 big bag');
  assert.equal(cantidadTexto(9, 'bolsa'), '9 bolsas');
  assert.equal(cantidadTexto(1, 'bolsa'), '1 bolsa');
  assert.equal(cantidadTexto(0, 'bolsa'), '0');
});

test('Repartir como la base: el último lleva el resto', () => {
  assert.deepEqual(repartirKg(5297, [1.5, 1.75, 2]), [1513.4, 1765.7, 2017.9]);
  assert.deepEqual(repartirKg(788.9, [8, 9, 12]), [217.6, 244.8, 326.5]);
  assert.deepEqual(repartirKg(30, [0, 0, 0]), [10, 10, 10]);
});

test('Reparto del día: por borrador si todos lo dejaron; si no, por lo envasado', () => {
  const turnos = [
    { envasado_kg: 10000, guardado_en: 'x', cantidades: { p: 1.5, g: 8 } },
    { envasado_kg: 8000, guardado_en: 'x', cantidades: { p: 1.75, g: 9 } },
    { envasado_kg: 12000, guardado_en: 'x', cantidades: { p: 2, g: 12 } },
  ];
  const r = repartoDia(turnos, [{ motivo_id: 'p', kg: 5297 }, { motivo_id: 'g', kg: 788.9 }, { motivo_id: 's', kg: 30 }]);
  assert.equal(r.completo, true);
  assert.equal(r.filas[0]!.por, 'borrador');
  assert.deepEqual(r.filas[0]!.kg, [1513.4, 1765.7, 2017.9]);
  // «s» sin cantidades en ningún borrador: va por lo envasado.
  assert.equal(r.filas[2]!.por, 'envasado');
  assert.deepEqual(r.filas[2]!.kg, [10, 8, 12]);
  assert.deepEqual(r.mermaTurno, [1741, 2018.5, 2356.4]);
  const sinUno = repartoDia([turnos[0]!, { ...turnos[1]!, guardado_en: null }, turnos[2]!], [{ motivo_id: 'p', kg: 3000 }]);
  assert.equal(sinUno.completo, false);
  assert.deepEqual(sinUno.filas[0]!.kg, [1000, 800, 1200]);
});

test('Hora del pesaje en La Paz', () => {
  assert.equal(horaLocalAIso('2026-12-18T07:20'), '2026-12-18T07:20:00-04:00');
  assert.equal(horaLocalAIso('ayer'), null);
});
