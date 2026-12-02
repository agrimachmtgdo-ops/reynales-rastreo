import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lunesDe, montoEstiba, semanaTerminada, textoSemana, textoUnidades, unidadesEstiba } from '../src/lib/estiba.ts';

test('lunes de la semana', () => {
  assert.equal(lunesDe('2026-12-02'), '2026-11-30'); // miércoles
  assert.equal(lunesDe('2026-11-30'), '2026-11-30'); // lunes
  assert.equal(lunesDe('2026-12-06'), '2026-11-30'); // domingo
});

test('texto de la semana', () => {
  assert.equal(textoSemana('2026-11-23'), '23 al 29 de noviembre');
  assert.equal(textoSemana('2026-11-30'), '30 de noviembre al 6 de diciembre');
  assert.equal(textoSemana('2026-12-28'), '28 de diciembre de 2026 al 3 de enero de 2027');
});

test('la semana se paga desde el lunes siguiente', () => {
  assert.equal(semanaTerminada('2026-11-23', '2026-11-29'), false);
  assert.equal(semanaTerminada('2026-11-23', '2026-11-30'), true);
});

test('se pagan los sacos contados; la diferencia va a la presentación con más unidades', () => {
  const lotes = [
    { presentacion: 'saco_50', unidades: 300, kg: 15000 },
    { presentacion: 'saco_50', unidades: 280, kg: 14000 },
    { presentacion: 'big_bag_1200', unidades: 2, kg: 2400 },
  ];
  assert.deepEqual(unidadesEstiba(lotes, 584), { saco_50: 582, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba(lotes, null), { saco_50: 580, big_bag_1200: 2 });
  assert.deepEqual(unidadesEstiba([{ presentacion: 'granel', unidades: null, kg: 26000 }], null), { granel: 26 });
});

test('monto con tarifas; sin tarifa no hay monto', () => {
  assert.equal(montoEstiba({ saco_50: 582, big_bag_1200: 2 }, { saco_50: 0.5, big_bag_1200: 7 }), 305);
  assert.equal(montoEstiba({ granel: 26 }, { saco_50: 0.5 }), null);
  assert.equal(textoUnidades({ saco_50: 580, big_bag_1200: 1, granel: 26 }), '580 sacos de 50 kg · 1 big bag · 26 t a granel');
});
