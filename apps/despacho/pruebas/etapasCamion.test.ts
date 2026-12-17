import { test } from 'node:test';
import assert from 'node:assert/strict';
import { etapasCamion, numeroActual, type FilaEtapas } from '../src/lib/etapasCamion.ts';

const H = 3_600_000;
const ahora = Date.parse('2026-12-17T11:30:00Z'); // 07:30 La Paz
const hace = (h: number) => new Date(ahora - h * H).toISOString();

const base: FilaEtapas = {
  asignacion_id: 'a', tramo: 1, etapa: 'programado', asignado_en: hace(12),
  solicitud_en: hace(12), solicitud_por: 'Rosa', respondida_en: hace(11.99), solicitud_estado: 'confirmado', con_tarifa: true,
  presentacion: hace(12.02),
  llegada_en: null, llegada_por: null, inspeccion_en: null, inspeccion_resultado: null, inspeccion_por: null,
  liberado_en: null, liberado_por: null, lotes: 0, cuadrilla: false, inicio_carga: null, fin_carga: null, con_ticket: false, con_precinto: false,
  salida_en: null, salida_origen: null, salida_por: null, transbordo_llegada_en: null, recepcion_en: null, recepcion_conforme: null,
  entrega_en: null, entrega_origen: null, app_activa: false,
};

test('caso 6273PFK: pedido registrado después, llegada atascada pasada la presentación + 3 h', () => {
  const r = etapasCamion(base, ahora);
  assert.equal(r.pasos.length, 9);
  assert.deepEqual(r.pasos.slice(0, 3).map((p) => p.estado), ['hecha', 'hecha', 'hecha']);
  assert.equal(r.pasos[0]!.tardio, true, 'presentación antes de crear la solicitud');
  assert.equal(r.pasos[1]!.tardio, true, 'respuesta a los segundos');
  assert.equal(r.pasos[3]!.estado, 'atascada');
  assert.match(r.pasos[3]!.nota ?? '', /^vencido 9 h/);
  assert.equal(r.actual?.accion, 'llegada');
  assert.equal(r.actual?.atascado, true);
  assert.equal(numeroActual(r), 4);
  assert.deepEqual(r.pasos.slice(4).map((p) => p.estado), ['pendiente', 'pendiente', 'pendiente', 'pendiente', 'pendiente']);
});

test('antes del plazo, la llegada es el paso actual (dorado), no atascado', () => {
  const r = etapasCamion({ ...base, presentacion: hace(1) }, ahora);
  assert.equal(r.pasos[3]!.estado, 'actual');
  assert.equal(r.actual?.atascado, false);
});

test('salió a mano sin llegada ni carga: los pasos intermedios quedan «no se registró»', () => {
  const r = etapasCamion({ ...base, etapa: 'en_ruta', salida_en: hace(2), salida_origen: 'despacho', salida_por: 'Rosa' }, ahora);
  assert.deepEqual(r.saltados, ['Llegó a planta', 'Inspección', 'Carga y cuadrilla', 'Balanza y cierre']);
  assert.equal(r.pasos[7]!.estado, 'hecha');
  assert.equal(r.pasos[7]!.nota, 'a mano, sin app');
  assert.equal(r.actual?.texto, 'Entregado');
});

test('camión completo y entregado: sin paso actual', () => {
  const r = etapasCamion({
    ...base, respondida_en: hace(10), presentacion: hace(9), solicitud_en: hace(11),
    llegada_en: hace(8), inspeccion_en: hace(7.5), inspeccion_resultado: 'aprobado', lotes: 2, cuadrilla: true, inicio_carga: hace(7),
    fin_carga: hace(6), con_ticket: true, con_precinto: true, salida_en: hace(5.5), salida_origen: 'chofer', entrega_en: hace(1), etapa: 'entregado',
  }, ahora);
  assert.ok(r.pasos.every((p) => p.estado === 'hecha' && !p.tardio));
  assert.equal(r.actual, null);
  assert.equal(numeroActual(r), 9);
});

test('carga con lotes y sin cuadrilla, 9 h en planta: atascado en «Carga y cuadrilla»', () => {
  const r = etapasCamion({ ...base, llegada_en: hace(9), inspeccion_en: hace(8.5), inspeccion_resultado: 'aprobado', lotes: 3 }, ahora);
  assert.equal(r.pasos[5]!.estado, 'atascada');
  assert.equal(r.actual?.falta, 'Falta elegir la cuadrilla.');
  assert.equal(r.actual?.accion, 'carga');
});

test('sin solicitud (camión asignado directo): los 3 primeros pasos no aplican', () => {
  const r = etapasCamion({ ...base, solicitud_en: null, respondida_en: null, solicitud_estado: null, con_tarifa: null, presentacion: null }, ahora);
  assert.deepEqual(r.pasos.slice(0, 3).map((p) => p.estado), ['omitida', 'omitida', 'omitida']);
  assert.equal(r.pasos[3]!.estado, 'actual', 'sin presentación no hay plazo vencido');
});

test('tramo 2 del transbordo: 5 pasos', () => {
  const r = etapasCamion({ ...base, tramo: 2, transbordo_llegada_en: hace(2) }, ahora);
  assert.deepEqual(r.pasos.map((p) => p.texto), ['Asignado', 'Llegó al transbordo', 'Recepción', 'En ruta', 'Entregado']);
  assert.equal(r.actual?.texto, 'Recepción');
});

test('6273PFK: llegada vencida ofrece «Ya salió: regularizar» y avisa que el chofer no activó la app', () => {
  const r = etapasCamion(base, ahora);
  assert.equal(r.ofrecerRegularizar, true);
  assert.equal(r.sinApp, true);
  assert.equal(r.regularizado, null);
});

test('regularizado: datos de planta cargados después de la salida quedan en rayado', () => {
  const r = etapasCamion({
    ...base, etapa: 'en_ruta', salida_en: hace(10), salida_origen: 'porteria_sin_autorizacion', salida_por: 'Guardia',
    registro_tardio_en: hace(1), registro_tardio_por: 'Ronald', registro_tardio_motivo: 'Cargó y salió sin registro',
    llegada_en: hace(0.9), liberado_en: hace(0.8), liberado_por: 'Ronald', lotes: 2, cuadrilla: true, inicio_carga: hace(0.7), fin_carga: hace(0.5),
  }, ahora);
  assert.equal(r.ofrecerRegularizar, false);
  assert.deepEqual(r.regularizado, { en: hace(1), por: 'Ronald', motivo: 'Cargó y salió sin registro' });
  for (const id of ['llegada', 'inspeccion', 'carga', 'cierre']) {
    const p = r.pasos.find((x) => x.id === id)!;
    assert.equal(p.estado, 'hecha', id);
    assert.equal(p.tardio, true, id);
  }
  assert.equal(r.pasos[7]!.nota, 'portería, sin autorización');
  assert.deepEqual(r.saltados, []);
  assert.equal(r.sinApp, false, 'ya salió: no se avisa de la app');
});
