import { test } from 'node:test';
import assert from 'node:assert/strict';
import { atrasoUltimoEnvio, diagnosticoTelefono, nivelBateria, nivelSinContacto, ultimoContacto } from '../src/lib/tipos.ts';

// Caso real MSN-P3698QVE (2026-12-03): último punto 13:01 UTC, contacto 13:37 con 94 puntos desde las 05:01.
const caso = {
  ultima_senal: '2026-12-03T13:01:33+00:00',
  tel_estado_en: '2026-12-03T13:37:01.454066+00:00',
  tel_lote_puntos: 94,
  tel_lote_desde: '2026-12-03T05:01:56+00:00',
  tel_version: '0.2.0', tel_bateria: 37, tel_cargando: false, tel_gps: true, tel_permiso: true,
};

test('el último contacto es el más reciente entre GPS y envío', () => {
  assert.equal(ultimoContacto(caso), caso.tel_estado_en);
  assert.equal(ultimoContacto({ ultima_senal: caso.ultima_senal, tel_estado_en: null }), caso.ultima_senal);
  assert.equal(ultimoContacto({ ultima_senal: null, tel_estado_en: null }), null);
});

test('niveles sin contacto: gris, amarillo a las 2 h, rojo a las 4 h', () => {
  const base = Date.parse(caso.tel_estado_en);
  assert.equal(nivelSinContacto(caso, base + 60 * 60000).nivel, 'sin_senal');
  assert.equal(nivelSinContacto(caso, base + 150 * 60000).nivel, 'sin_contacto');
  const rojo = nivelSinContacto(caso, base + 320 * 60000);
  assert.equal(rojo.nivel, 'llamar');
  assert.equal(rojo.minutos, 320);
  assert.equal(nivelSinContacto(caso, base + 90 * 60000, { aviso: 60, alerta: 120 }).nivel, 'sin_contacto');
  assert.equal(nivelSinContacto({ ultima_senal: null, tel_estado_en: null }).nivel, 'llamar');
});

test('detecta los puntos atrasados del último envío', () => {
  assert.deepEqual(atrasoUltimoEnvio(caso), { puntos: 94, minutos: 515, desde: caso.tel_lote_desde });
  assert.equal(atrasoUltimoEnvio({ ...caso, tel_lote_puntos: 3 }), null);
  assert.equal(atrasoUltimoEnvio({ ...caso, tel_lote_desde: '2026-12-03T13:30:00+00:00' }), null);
});

test('batería: verde, amarillo bajo 30 %, rojo bajo 15 %', () => {
  assert.equal(nivelBateria({ tel_bateria: 37, tel_cargando: false }), 'ok');
  assert.equal(nivelBateria({ tel_bateria: 24, tel_cargando: false }), 'baja');
  assert.equal(nivelBateria({ tel_bateria: 10, tel_cargando: false }), 'critica');
  assert.equal(nivelBateria({ tel_bateria: 10, tel_cargando: true }), 'ok');
  assert.equal(nivelBateria({ tel_bateria: null, tel_cargando: null }), null);
});

test('diagnóstico: zona sin cobertura, batería y ahorro', () => {
  const d = diagnosticoTelefono(caso);
  assert.ok(d && !d.grave && /zona sin cobertura/.test(d.texto) && /94 puntos/.test(d.texto));
  assert.ok(diagnosticoTelefono({ ...caso, tel_bateria: 24 })?.grave);
  assert.match(diagnosticoTelefono({ ...caso, tel_ahorro: true })!.texto, /ahorro de batería/);
  assert.match(diagnosticoTelefono({ ...caso, tel_datos: false })!.texto, /datos móviles/);
  assert.match(diagnosticoTelefono({ ...caso, tel_gps: false })!.texto, /GPS apagado/);
});
