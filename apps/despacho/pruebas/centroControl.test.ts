import { test } from 'node:test';
import assert from 'node:assert/strict';
import { duracion, horas, horaLaPaz, tiempoEnEstado, valor, vistaEstado } from '../src/lib/centroControl.ts';

test('estado: sin señal manda sobre el último estado', () => {
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 10 }).clave, 'operando');
  assert.equal(vistaEstado({ state: 'STOPPED', edad_s: 30 }).clave, 'detenida');
  assert.equal(vistaEstado({ state: 'FAULT', edad_s: 0 }).clave, 'falla');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 31 }).clave, 'sin-senal');
  assert.equal(vistaEstado({ state: 'UNKNOWN', edad_s: 5 }).clave, 'sin-senal');
  assert.equal(vistaEstado({ state: null, edad_s: null }).clave, 'sin-datos');
});

test('duraciones y horas', () => {
  assert.equal(duracion(40), '40 s');
  assert.equal(duracion(12 * 60), '12 min');
  assert.equal(duracion(2 * 3600 + 5 * 60), '2 h 05 min');
  assert.equal(duracion(50 * 3600), '2 d 2 h');
  assert.equal(tiempoEnEstado('2026-12-16T10:00:00Z', new Date('2026-12-16T11:30:00Z')), '1 h 30 min');
  assert.equal(tiempoEnEstado(null, new Date()), null);
  assert.equal(horas(10), '10,0 h');
  assert.equal(horas(null), '—');
  assert.equal(valor(null, 'A'), '—');
  assert.equal(valor(181.4, 'A'), '181 A');
  assert.equal(horaLaPaz('2026-12-16T13:05:09Z'), '09:05:09');
});
