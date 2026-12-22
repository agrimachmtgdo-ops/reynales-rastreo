import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aCampoLocal, atajoFecha, cuandoTarea, deCampoLocal } from '../src/lib/tareas.ts';

test('el campo de fecha se lee en hora de La Paz (UTC−4)', () => {
  assert.equal(deCampoLocal('2026-12-05T15:00'), '2026-12-05T15:00:00-04:00');
  assert.equal(deCampoLocal(''), null);
  assert.equal(deCampoLocal('5/12/2026'), null);
  assert.equal(aCampoLocal(new Date('2026-12-05T19:30:00Z')), '2026-12-05T15:30');
});

test('atajos: mañana, en 3 días y próxima semana a las 9:00; en 1 h desde ahora', () => {
  const ahora = new Date('2026-12-05T23:30:00-04:00');
  assert.equal(atajoFecha('manana', ahora), '2026-12-06T09:00');
  assert.equal(atajoFecha('tres', ahora), '2026-12-08T09:00');
  assert.equal(atajoFecha('semana', ahora), '2026-12-12T09:00');
  assert.equal(atajoFecha('hora', ahora), '2026-12-06T00:30');
});

test('cuándo: hoy solo la hora; mañana y ayer con palabra', () => {
  const ahora = new Date('2026-12-05T10:00:00-04:00');
  assert.equal(cuandoTarea('2026-12-05T15:00:00-04:00', ahora), '15:00');
  assert.equal(cuandoTarea('2026-12-06T09:00:00-04:00', ahora), 'mañana 09:00');
  assert.equal(cuandoTarea('2026-12-04T09:00:00-04:00', ahora), 'ayer 09:00');
  assert.match(cuandoTarea('2026-12-12T09:00:00-04:00', ahora), /^sáb 12\/12\/2026 09:00$/);
});
