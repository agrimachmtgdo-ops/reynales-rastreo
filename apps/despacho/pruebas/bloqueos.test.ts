import { test } from 'node:test';
import assert from 'node:assert/strict';
import { horasEntre, isoBolivia, leerCoordenadas, textoCausa, textoHoras } from '../src/lib/bloqueos.ts';

test('coordenadas pegadas de distintas formas', () => {
  assert.deepEqual(leerCoordenadas('-17.5, -67.5'), { lat: -17.5, lon: -67.5 });
  assert.deepEqual(leerCoordenadas('-17.5 -67.5'), { lat: -17.5, lon: -67.5 });
  assert.deepEqual(leerCoordenadas('-17,5 -67,5'), { lat: -17.5, lon: -67.5 });
  assert.deepEqual(leerCoordenadas('https://www.google.com/maps/@-16.5623,-69.0412,15z'), { lat: -16.5623, lon: -69.0412 });
  assert.deepEqual(leerCoordenadas('https://maps.google.com/?q=-16.56,-69.04'), { lat: -16.56, lon: -69.04 });
  assert.equal(leerCoordenadas('Caracollo'), null);
  assert.equal(leerCoordenadas('-117.5, -67.5'), null);
  assert.equal(leerCoordenadas(''), null);
});

test('horas y textos', () => {
  const ahora = Date.parse('2026-12-09T20:00:00Z');
  assert.equal(horasEntre('2026-12-09T17:00:00Z', null, ahora), 3);
  assert.equal(horasEntre('2026-12-09T17:00:00Z', '2026-12-09T17:30:00Z', ahora), 0.5);
  assert.equal(textoHoras(0.5), '30 min');
  assert.equal(textoHoras(3), '3 h');
  assert.equal(textoHoras(3.5), '3 h 30 min');
  assert.equal(textoHoras(28), '1 d 4 h');
  assert.equal(textoCausa('frontera'), 'Frontera o aduana cerrada');
  assert.equal(isoBolivia('2026-12-09T19:30'), '2026-12-09T19:30:00-04:00');
  assert.equal(isoBolivia('ayer'), null);
});
