import { test } from 'node:test';
import assert from 'node:assert/strict';
import { hace, horaLaPaz, ordenar, plazoTexto, type Alarma } from '../src/lib/alarmas.ts';

const ahora = Date.parse('2026-12-05T19:00:00Z');
const hacer = (min: number) => new Date(ahora - min * 60_000).toISOString();

test('hace: minutos, horas con minutos y días', () => {
  assert.equal(hace(hacer(0), ahora), 'ahora');
  assert.equal(hace(hacer(6), ahora), 'hace 6 min');
  assert.equal(hace(hacer(120), ahora), 'hace 2 h');
  assert.equal(hace(hacer(155), ahora), 'hace 2 h 35 min');
  assert.equal(hace(hacer(3 * 24 * 60), ahora), 'hace 3 días');
});

test('horaLaPaz: UTC−4', () => {
  assert.equal(horaLaPaz('2026-12-05T18:42:00Z'), '14:42');
});

test('ordenar: lo que más espera, primero', () => {
  const a = (id: string, desde: string) => ({ id, desde }) as Alarma;
  assert.deepEqual(ordenar([a('b', hacer(5)), a('a', hacer(60))]).map((x) => x.id), ['a', 'b']);
});

test('plazo de escalada en palabras', () => {
  assert.equal(plazoTexto(null), 'Sin escalada');
  assert.equal(plazoTexto(30), '30 min');
  assert.equal(plazoTexto(120), '2 h');
  assert.equal(plazoTexto(90), '1 h 30 min');
});
