import { test } from 'node:test';
import assert from 'node:assert/strict';
import { contarAlertas, evaluarMetas, leerMetas, leerTurnos, METAS_INICIALES, porDiaYTurno, puertaAPuerta, salioATiempo, turnoDe, type AlertaAlmacen } from '../src/lib/almacenIndicadores.ts';

const t = { dia: '06:00', noche: '18:00' };

test('turno de día, de noche y noche que pasa la medianoche', () => {
  assert.deepEqual(turnoDe('2026-12-01T14:00:00Z', t), { turno: 'dia', fecha: '2026-12-01' }); // 10:00 La Paz
  assert.deepEqual(turnoDe('2026-12-01T23:30:00Z', t), { turno: 'noche', fecha: '2026-12-01' }); // 19:30
  assert.deepEqual(turnoDe('2026-12-02T06:00:00Z', t), { turno: 'noche', fecha: '2026-12-01' }); // 02:00 del 2
});

test('toneladas por día y turno con días vacíos', () => {
  const r = porDiaYTurno([
    { id: 'a', salida: '2026-12-01T15:00:00Z', fin_carga: '2026-12-01T14:00:00Z', llegada_fabrica: null, toneladas_cargadas: 29, fecha_programada: null },
    { id: 'b', salida: '2026-12-02T07:00:00Z', fin_carga: '2026-12-02T06:00:00Z', llegada_fabrica: null, toneladas_cargadas: 28.5, fecha_programada: null },
  ], '2026-12-01', '2026-12-03', t);
  assert.equal(r.length, 3);
  assert.equal(r[0]!.dia, 29);
  assert.equal(r[0]!.noche, 28.5);
  assert.equal(r[0]!.camiones, 2);
  assert.equal(r[2]!.camiones, 0);
});

test('puerta a puerta y salida a tiempo', () => {
  assert.equal(puertaAPuerta({ llegada_fabrica: '2026-12-01T12:00:00Z', salida: '2026-12-01T14:30:00Z' }), 2.5);
  assert.equal(puertaAPuerta({ llegada_fabrica: null, salida: '2026-12-01T14:30:00Z' }), null);
  assert.equal(salioATiempo({ salida: '2026-12-02T02:00:00Z', fecha_programada: '2026-12-01' }), true); // 22:00 del 1 en La Paz
  assert.equal(salioATiempo({ salida: '2026-12-02T14:00:00Z', fecha_programada: '2026-12-01' }), false);
  assert.equal(salioATiempo({ salida: '2026-12-02T14:00:00Z', fecha_programada: null }), null);
});

test('ajustes con valores iniciales si faltan', () => {
  assert.deepEqual(leerMetas(null), METAS_INICIALES);
  assert.equal(leerMetas({ puerta_horas: 2.5 }).puerta_horas, 2.5);
  assert.deepEqual(leerTurnos({ dia: '7:00' }), { dia: '06:00', noche: '18:00' });
});

test('metas con semáforo', () => {
  const r = evaluarMetas(METAS_INICIALES, { puertaMediana: 2.67, conPuerta: 10, aTiempo: 9, conFecha: 10, lotesFuera: 1, conBalanza: 10, sinLiberar: 0, sinMuestra: 2, salidas: 10 });
  assert.deepEqual(r.map((x) => x.cumple), [true, false, false, true, false]);
  assert.equal(r[0]!.valor, '2 h 40');
  const vacio = evaluarMetas(METAS_INICIALES, { puertaMediana: null, conPuerta: 0, aTiempo: 0, conFecha: 0, lotesFuera: 0, conBalanza: 0, sinLiberar: 0, sinMuestra: 0, salidas: 0 });
  assert.ok(vacio.every((x) => x.cumple === null));
});

test('alertas por motivo y transportista', () => {
  const a = (motivo: AlertaAlmacen['motivo'], tr: string): AlertaAlmacen => ({ motivo, ocurrido_en: '', asignacion_id: '', mision_id: '', mision: '', placa: '', transportista_id: tr, transportista: tr });
  const r = contarAlertas([a('sobrepeso', 'T1'), a('sobrepeso', 'T2'), a('tara_anomala', 'T1')]);
  assert.equal(r.porMotivo.find((x) => x.motivo === 'sobrepeso')!.veces, 2);
  assert.equal(r.porMotivo.length, 8);
  assert.equal(r.porTransportista[0]!.transportista, 'T1');
  assert.equal(r.porTransportista[0]!.total, 2);
});
