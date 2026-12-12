import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aplicarCambio, decidirCambio, FILTRO_CERRADOS, filtroEnViaje } from '../src/lib/tableroEnVivo.ts';
import type { AsignacionEnVivo } from '../src/lib/tipos.ts';

const camion = (extra: Partial<AsignacionEnVivo> = {}) => ({
  id: 'a', etapa: 'en_ruta', emergencia_en: null, ultima_lat: -17, ultima_lon: -63, ultima_velocidad_kmh: 50,
  ultima_senal: '2026-12-11T10:00:00Z', tel_bateria: 80, ...extra,
}) as unknown as AsignacionEnVivo;

test('los filtros del tiempo real separan viajes en curso y cerrados', () => {
  assert.equal(filtroEnViaje(['programado', 'en_ruta', 'entregado', 'cancelado'] as never), 'etapa=in.(programado,en_ruta)');
  assert.equal(FILTRO_CERRADOS, 'etapa=in.(entregado,cancelado)');
});

test('decidirCambio según lo que el tablero muestra ahora', () => {
  const actuales = [camion()];
  assert.equal(decidirCambio(actuales, { id: 'a', etapa: 'entregado' }), 'quitar');
  assert.equal(decidirCambio(actuales, { id: 'a' }, true), 'quitar');
  assert.equal(decidirCambio(actuales, { id: 'b', etapa: 'en_ruta' }), 'consultar');
  assert.equal(decidirCambio(actuales, { id: 'a', etapa: 'en_frontera' }), 'consultar');
  assert.equal(decidirCambio(actuales, { id: 'a', etapa: 'en_ruta', emergencia_en: '2026-12-11T10:01:00Z' }), 'consultar');
  assert.equal(decidirCambio(actuales, { id: 'a', etapa: 'en_ruta', ultima_senal: '2026-12-11T09:00:00Z' }), 'ignorar');
  assert.equal(decidirCambio(actuales, { id: 'a', etapa: 'en_ruta', ultima_senal: '2026-12-11T10:05:00Z' }), 'aplicar');
});

test('aplicarCambio mueve la posición y copia el estado del teléfono', () => {
  const [r] = aplicarCambio([camion()], { id: 'a', etapa: 'en_ruta', ultima_lat: -18, ultima_senal: '2026-12-11T10:05:00Z', tel_bateria: 40 } as never);
  assert.equal(r.ultima_lat, -18);
  assert.equal(r.ultima_lon, -63);
  assert.equal((r as unknown as { tel_bateria: number }).tel_bateria, 40);
  const [sinCambio] = aplicarCambio([camion()], { id: 'a', ultima_lat: -20, ultima_senal: '2026-12-11T09:00:00Z' });
  assert.equal(sinCambio.ultima_lat, -17);
});
