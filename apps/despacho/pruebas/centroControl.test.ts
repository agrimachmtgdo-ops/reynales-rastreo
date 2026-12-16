import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cuentaEnVivo, duracion, horas, horaLaPaz, reloj, tiempoEnEstado, valor, vistaEstado } from '../src/lib/centroControl.ts';

test('estado: sin señal manda sobre el último estado', () => {
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 10 }).clave, 'operando');
  assert.equal(vistaEstado({ state: 'STOPPED', edad_s: 30 }).clave, 'detenida');
  assert.equal(vistaEstado({ state: 'FAULT', edad_s: 0 }).clave, 'falla');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 45 }).clave, 'operando');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 46 }).clave, 'sin-senal');
  assert.equal(vistaEstado({ state: 'RUNNING', edad_s: 46 }).texto, 'Sin conexión');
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

test('reloj en vivo: hh:mm:ss y se detiene a los 45 s sin envío', () => {
  assert.equal(reloj(0), '00:00:00');
  assert.equal(reloj(3 * 3600 + 7 * 60 + 9), '03:07:09');
  assert.equal(reloj(26 * 3600 + 190), '26:03:10');
  assert.equal(reloj(null), '—');
  assert.deepEqual(cuentaEnVivo(100, 10, 5), { segundos: 105, conectado: true });
  assert.deepEqual(cuentaEnVivo(100, 10, 35), { segundos: 135, conectado: true });
  assert.deepEqual(cuentaEnVivo(100, 10, 50), { segundos: 135, conectado: false });
  assert.deepEqual(cuentaEnVivo(100, 60, 3), { segundos: 100, conectado: false });
});
