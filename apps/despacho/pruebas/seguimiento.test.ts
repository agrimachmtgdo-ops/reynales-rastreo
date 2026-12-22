import { test } from 'node:test';
import assert from 'node:assert/strict';
import { aplicacionVerificada, dentroDeHoras, estadoExcepcion, nombreOpcion, pideAtencion, RESULTADOS_CONTACTO, type SeguimientoCamion } from '../src/lib/seguimiento.ts';
import { accionCamion, estadoCorto } from '../src/lib/franjaTablero.ts';

const AHORA = Date.parse('2026-12-22T14:00:00Z');
const s = (x: Partial<SeguimientoCamion>) => ({ situacion: 'sin_app', en_bloqueo: false, verificacion_vencida: false, escalado: false, proxima_verificacion: null, ...x }) as SeguimientoCamion;
const camion = { etapa: 'en_ruta' as const, ultima_senal: null, tel_estado_en: null, detenido_desde: null, emergencia_en: null, emergencia_motivo: null, desvio_desde: null, bloqueo_id: null };
const texto = (seg: SeguimientoCamion | null, c = camion) => estadoCorto(c, accionCamion(c, AHORA, undefined, undefined, undefined, seg), AHORA, undefined, seg);

test('la próxima verificación se calcula desde ahora y tiene tope de 72 h', () => {
  assert.equal(dentroDeHoras('4', AHORA), '2026-12-22T18:00:00.000Z');
  for (const v of [null, '', '0', '-1', '73', 'x']) assert.equal(dentroDeHoras(v, AHORA), null);
});

test('pide atención: sin app, sin posición o señal perdida; el manual solo si venció o escaló', () => {
  for (const situacion of ['sin_app', 'sin_gps', 'sin_senal'] as const) assert.equal(pideAtencion(s({ situacion })), true);
  assert.equal(pideAtencion(s({ situacion: 'en_linea', verificacion_vencida: true })), false);
  assert.equal(pideAtencion(s({ situacion: 'manual' })), false);
  assert.equal(pideAtencion(s({ situacion: 'manual', verificacion_vencida: true })), true);
  assert.equal(pideAtencion(s({ en_bloqueo: true })), false);
});

test('el tablero dice por qué no hay señal', () => {
  assert.equal(texto(null), 'Llamar · nunca envió');
  assert.equal(texto(s({ situacion: 'sin_app' })), 'Llamar · app sin vincular');
  assert.equal(texto(s({ situacion: 'sin_gps' })), 'Llamar · sin primera posición');
});

test('el seguimiento manual no pide llamar hasta que vence la verificación', () => {
  const alDia = s({ situacion: 'manual', proxima_verificacion: '2026-12-22T15:00:00Z' });
  assert.equal(accionCamion(camion, AHORA, undefined, undefined, undefined, alDia), 'sin_senal');
  assert.equal(texto(alDia), 'Seguimiento manual');
  assert.equal(texto(s({ situacion: 'manual', proxima_verificacion: '2026-12-22T13:00:00Z' })), 'Manual · verificar ahora');
  assert.equal(accionCamion({ ...camion, emergencia_en: '2026-12-22T13:00:00Z' }, AHORA, undefined, undefined, undefined, alDia), 'emergencia', 'una emergencia siempre manda');
});

test('la lista muestra el resultado sin la aclaración del formulario', () => {
  assert.equal(nombreOpcion(RESULTADOS_CONTACTO, 'con_problema'), 'Con un problema');
});

test('sin cobertura autorizada no pide llamar; al vencer la base vuelve a «sin señal»', () => {
  const sc = s({ situacion: 'sin_cobertura', verificacion_vencida: true });
  assert.equal(pideAtencion(sc), false);
  assert.equal(accionCamion(camion, AHORA, undefined, undefined, undefined, sc), 'sin_senal');
  assert.equal(texto(sc), 'Sin cobertura autorizada');
});

test('una excepción autorizada que venció ya no se muestra como vigente', () => {
  const e = (estado: 'pedida' | 'autorizada' | 'rechazada' | 'retirada', vence_en: string) => estadoExcepcion({ estado, vence_en }, AHORA);
  assert.equal(e('autorizada', '2026-12-22T15:00:00Z'), 'Autorizada');
  assert.equal(e('autorizada', '2026-12-22T14:00:00Z'), 'Venció');
  assert.equal(e('pedida', '2026-12-22T13:00:00Z'), 'Venció sin respuesta');
  assert.equal(e('rechazada', '2026-12-22T15:00:00Z'), 'Rechazada');
});

test('la aplicación está verificada solo si el teléfono se comunicó en las últimas 24 h', () => {
  assert.equal(aplicacionVerificada(null, null, AHORA), false);
  assert.equal(aplicacionVerificada(null, '2026-12-22T09:00:00Z', AHORA), true);
  assert.equal(aplicacionVerificada('2026-12-21T13:59:00Z', null, AHORA), false);
});
