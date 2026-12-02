import { test } from 'node:test';
import assert from 'node:assert/strict';
import { diaBo, formatoEspera, horaBo, llegadaEfectiva, minutosEntre, semaforo } from '../src/lib/patio.ts';

test('semáforo del tiempo en planta', () => {
  assert.equal(semaforo(0), 'verde');
  assert.equal(semaforo(119), 'verde');
  assert.equal(semaforo(120), 'amarillo');
  assert.equal(semaforo(239), 'amarillo');
  assert.equal(semaforo(240), 'rojo');
  assert.equal(semaforo(100, 90, 180), 'amarillo');
});

test('formato de espera', () => {
  assert.equal(formatoEspera(45), '45 min');
  assert.equal(formatoEspera(125), '2 h 05');
  assert.equal(formatoEspera(27 * 60), '1 d 3 h');
});

test('minutos entre instantes, nunca negativos', () => {
  assert.equal(minutosEntre('2026-12-02T08:00:00-04:00', '2026-12-02T10:20:00-04:00'), 140);
  assert.equal(minutosEntre('2026-12-02T10:00:00-04:00', '2026-12-02T08:00:00-04:00'), 0);
});

test('llegada efectiva: registrada, o primera señal en planta', () => {
  assert.deepEqual(llegadaEfectiva({ llegada_fabrica: '2026-12-02T11:00:00Z', inicio_carga: '2026-12-02T10:00:00Z' }), { hora: '2026-12-02T11:00:00Z', registrada: true });
  assert.deepEqual(llegadaEfectiva({ llegada_fabrica: null, inicio_carga: '2026-12-02T13:00:00Z' }, ['2026-12-02T12:30:00Z']), { hora: '2026-12-02T12:30:00Z', registrada: false });
  assert.equal(llegadaEfectiva({ llegada_fabrica: null }), null);
});

test('hora y día en Bolivia', () => {
  assert.equal(horaBo('2026-12-02T12:05:00Z'), '08:05');
  assert.equal(diaBo('2026-12-02T02:00:00Z'), '2026-12-01');
});
