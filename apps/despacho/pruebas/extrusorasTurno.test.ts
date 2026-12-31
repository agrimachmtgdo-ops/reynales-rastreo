import { test } from 'node:test';
import assert from 'node:assert/strict';
import { marchaParaCierre, pasoExtrusora, type ExtrusoraTurno } from '../src/lib/extrusorasTurno.ts';
import { situacionEquipo, textoRequisito } from '../src/lib/calidadOperativa.ts';

const e = (x: Partial<ExtrusoraTurno>): ExtrusoraTurno => ({ id: 'a', nombre: 'Extrusora A', arranque: null, parada: null, sin_trabajo: null, rojo_fenol: false, registros: [], ...x });
const DIEZ = '2030-01-05T14:10:00Z'; const TARDE = '2030-01-05T22:00:00Z';

test('cada extrusora pide un solo paso a la vez', () => {
  assert.deepEqual(pasoExtrusora(e({})), { texto: 'Falta el arranque', tono: 'alerta', sigue: 'arranque' });
  assert.equal(pasoExtrusora(e({ arranque: DIEZ })).sigue, 'parada');
  assert.match(pasoExtrusora(e({ arranque: DIEZ })).texto, /10:10/);
  assert.deepEqual(pasoExtrusora(e({ arranque: DIEZ, parada: TARDE })), { texto: 'De 10:10 a 18:00', tono: 'gris', sigue: null });
  assert.equal(pasoExtrusora(e({ sin_trabajo: 'Sin materia prima' })).sigue, null);
});

test('el cierre propone lo declarado y no inventa horas', () => {
  const m = { obligatorio: false, equipos: [e({ arranque: DIEZ, parada: TARDE }), e({ id: 'b', sin_trabajo: 'Sin materia prima' }), e({ id: 'c' }), e({ id: 'd', arranque: DIEZ })] };
  assert.deepEqual(marchaParaCierre(m, 'a'), { arranque: '10:10', parada: '18:00' });
  assert.deepEqual(marchaParaCierre(m, 'b'), { horas: 0 });
  assert.equal(marchaParaCierre(m, 'c'), null);
  assert.deepEqual(marchaParaCierre(m, 'd'), { arranque: '10:10', parada: '' });
  assert.equal(marchaParaCierre(null, 'a'), null);
});

test('una extrusora que no trabajó no figura atrasada ni sin arranque', () => {
  const s = situacionEquipo({ id: 'b', nombre: 'B', arranque: null, parado: false, ultima: null, resultado: null, cuenta_desde: null, sin_trabajo: true }, { estado: 'abierto', intervalo: 120 }, Date.now());
  assert.deepEqual([s.tipo, s.texto], ['parado', 'No trabajó en el turno']);
});

test('sin límites ni datos no se afirma que los valores están dentro de límite', () => {
  assert.equal(textoRequisito('Valores dentro de límite'), 'Ningún valor fuera de límite');
  assert.equal(textoRequisito('Control de planta completo'), 'Control de planta completo');
});
