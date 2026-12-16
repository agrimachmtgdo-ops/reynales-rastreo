import { test } from 'node:test';
import assert from 'node:assert/strict';
import { arranquesDesdeMinutos, cuentaEnVivo, duracion, estadoVivo, fechaHoraLaPaz, horas, horaLaPaz, numero, proximoServicio, reloj, tiempoEnEstado, valor, vistaEstado } from '../src/lib/centroControl.ts';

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

test('mantenimiento por horómetro: engrase cada 500 h y aceite cada 1.000 h', () => {
  assert.deepEqual(proximoServicio(14.9, 500), { proximoH: 500, faltanH: 485.1, avancePct: 3, pronto: false });
  assert.deepEqual(proximoServicio(14.9, 1000)?.proximoH, 1000);
  assert.equal(proximoServicio(500, 500)?.proximoH, 1000);
  assert.equal(proximoServicio(455, 500)?.pronto, true);
  assert.equal(proximoServicio(449, 500)?.pronto, false);
  assert.equal(proximoServicio(1950, 1000)?.faltanH, 50);
  assert.equal(proximoServicio(null, 500), null);
});

test('arranques del día desde el resumen por minuto', () => {
  const m = (muestras: number, marcha: number) => ({ muestras, muestras_marcha: marcha });
  assert.equal(arranquesDesdeMinutos([], false), 0);
  assert.equal(arranquesDesdeMinutos([m(12, 0), m(12, 5), m(12, 12)], false), 1);
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(12, 12)], true), 0);
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(12, 4), m(12, 0), m(12, 6), m(12, 12)], true), 1);
  assert.equal(arranquesDesdeMinutos([m(12, 12)], false), 1);
  // Minutos sin datos no cambian el estado.
  assert.equal(arranquesDesdeMinutos([m(12, 12), m(0, 0), m(12, 12)], false), 1);
});

test('estado en vivo de una fila', () => {
  const base = { state: 'RUNNING' as const, edad_s: 5, enEstadoS: 100, marchaHoyS: 3600 };
  const a = estadoVivo(base, 10);
  assert.equal(a.vista.clave, 'operando');
  assert.equal(a.enEstadoS, 110);
  assert.equal(a.marchaHoyS, 3610);
  assert.equal(a.edadS, 15);
  const b = estadoVivo(base, 60);
  assert.equal(b.vista.clave, 'sin-senal');
  assert.equal(b.enEstadoS, 140);
  assert.equal(estadoVivo({ ...base, state: 'STOPPED' }, 10).marchaHoyS, 3600);
  assert.equal(estadoVivo({ ...base, marchaHoyS: null, horas_hoy: 0.5 }, 0).marchaHoyS, 1800);
});

test('fecha y números en español', () => {
  assert.equal(fechaHoraLaPaz(Date.parse('2026-12-16T14:04:12Z')), 'Mié 16 dic 2026 · 10:04:12');
  assert.equal(numero(4782), '4.782');
  assert.equal(numero(14.94, 1), '14,9');
});
