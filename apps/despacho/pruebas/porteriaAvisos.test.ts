import { test } from 'node:test';
import assert from 'node:assert/strict';
import { AVISO_CALIDAD, luzPorteria, puertaVencida, textoLotes } from '../src/lib/porteria.ts';

const camion = { salida: null, salida_autorizada: null, llegada: '2027-01-05T12:00:00Z', puede_salir: true };
const avisos = (o: { calidad?: string[]; viaje_sin_puerta?: boolean } = {}) => ({ calidad: [], viaje_sin_puerta: false, ...o });

test('C01, C02: un lote sin liberar pone el camión en ámbar, no en verde ni en rojo', () => {
  assert.equal(luzPorteria(camion, avisos()), 'verde');
  assert.equal(luzPorteria(camion, avisos({ calidad: ['lote X-1 en análisis'] })), 'ambar');
  assert.equal(AVISO_CALIDAD, 'Lote sin liberar por Calidad: consulte antes de dar salida');
  assert.equal(textoLotes(['lote X-1 en análisis', 'lote X-2 retenido']), 'lote X-1 en análisis · lote X-2 retenido');
});

test('si el aviso no se pudo leer no se afirma que puede salir', () => {
  assert.equal(luzPorteria(camion, null), 'ambar');
  assert.equal(luzPorteria({ ...camion, salida: 'x', salida_autorizada: true }, null), 'salio');
});

test('lo que falta manda sobre el aviso; quien no llegó sigue en gris', () => {
  assert.equal(luzPorteria({ ...camion, puede_salir: false }, avisos({ calidad: ['lote X-1 en análisis'] })), 'rojo');
  assert.equal(luzPorteria({ ...camion, puede_salir: false, llegada: null }, avisos()), 'gris');
  assert.equal(luzPorteria({ ...camion, puede_salir: false, llegada: null }, avisos({ viaje_sin_puerta: true })), 'rojo');
});

test('C02: pasadas 12 horas del inicio del viaje la puerta no se marca con la hora de ahora', () => {
  const ahora = Date.parse('2027-01-05T20:00:00Z');
  assert.equal(puertaVencida('2027-01-05T09:00:00Z', ahora), false);
  assert.equal(puertaVencida('2027-01-05T07:00:00Z', ahora), true);
  assert.equal(puertaVencida(null, ahora), false);
});
