import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cambioImportante, columnasCambiadas, conPosicionesVivas, posicionDe } from '../src/lib/enVivo.ts';

test('solo la posición o el teléfono no obligan a recargar la misión', () => {
  const previa = { id: 'a', etapa: 'en_ruta', ultima_lat: -17.1, ultima_lon: -63.1, tel_bateria: 80, actualizado_en: '1' };
  const nueva = { ...previa, ultima_lat: -17.2, tel_bateria: 79, actualizado_en: '2' };
  assert.deepEqual(columnasCambiadas(previa, nueva).sort(), ['actualizado_en', 'tel_bateria', 'ultima_lat']);
  assert.equal(cambioImportante(previa, nueva, 'en_ruta'), false);
});

test('un cambio de etapa, emergencia o precinto sí recarga', () => {
  const previa = { id: 'a', etapa: 'en_ruta', emergencia_en: null, precinto: null };
  assert.equal(cambioImportante(previa, { ...previa, etapa: 'en_frontera' }, 'en_ruta'), true);
  assert.equal(cambioImportante(previa, { ...previa, emergencia_en: '2026-12-11T10:00:00Z' }, 'en_ruta'), true);
  assert.equal(cambioImportante(previa, { ...previa, precinto: 'P-1' }, 'en_ruta'), true);
});

test('primer aviso de un camión: recarga solo si la etapa difiere de la mostrada', () => {
  assert.equal(cambioImportante(undefined, { id: 'a', etapa: 'en_ruta' }, 'en_ruta'), false);
  assert.equal(cambioImportante(undefined, { id: 'a', etapa: 'entregado' }, 'en_ruta'), true);
  assert.equal(cambioImportante(undefined, { id: 'a', etapa: 'en_ruta' }, undefined), false);
});

test('posicionDe y conPosicionesVivas usan solo posiciones más recientes', () => {
  assert.equal(posicionDe({ id: 'a', ultima_lat: null, ultima_lon: 1 }), null);
  const viva = posicionDe({ id: 'a', ultima_lat: -17, ultima_lon: -63, ultima_velocidad_kmh: 60, ultima_senal: '2026-12-11T10:05:00Z' })!;
  const camion = { id: 'a', ultima_lat: -16, ultima_lon: -62, ultima_velocidad_kmh: 0, ultima_senal: '2026-12-11T10:00:00Z' };
  assert.deepEqual(conPosicionesVivas([camion], { a: viva })[0], { id: 'a', ultima_lat: -17, ultima_lon: -63, ultima_velocidad_kmh: 60, ultima_senal: '2026-12-11T10:05:00Z' });
  const vieja = { ...viva, senal: '2026-12-11T09:00:00Z' };
  assert.equal(conPosicionesVivas([camion], { a: vieja })[0], camion);
});
