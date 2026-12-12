import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  agruparPorLinea, duracionMin, fechaSugerida, horarioTexto, horasTexto, metaTurno, nombreConLinea, resumenHoras, turnoDeAhora, turnosDeLinea,
  type PlantillaTurno,
} from '../src/lib/turnosLinea.ts';
import { finTurno, horarioTurno } from '../src/lib/turnos.ts';

const SOYA = 'l-soya', HARINA = 'l-harina', OTRA = 'l-otra';
const plantillas: PlantillaTurno[] = [
  { id: 's1', nombre: 'Mañana', hora_inicio: '03:00:00', hora_fin: '11:00:00', linea_id: SOYA, orden: 1 },
  { id: 's2', nombre: 'Tarde', hora_inicio: '11:00:00', hora_fin: '19:00:00', linea_id: SOYA, orden: 2 },
  { id: 's3', nombre: 'Noche', hora_inicio: '19:00:00', hora_fin: '03:00:00', linea_id: SOYA, orden: 3 },
  { id: 'h1', nombre: 'Día', hora_inicio: '07:00:00', hora_fin: '19:00:00', linea_id: HARINA, orden: 1 },
  { id: 'h2', nombre: 'Noche', hora_inicio: '19:00:00', hora_fin: '07:00:00', linea_id: HARINA, orden: 2 },
  { id: 'h3', nombre: 'Vieja', hora_inicio: '01:00:00', hora_fin: '02:00:00', linea_id: HARINA, orden: 3, activo: false },
  { id: 'g1', nombre: 'Mañana - SG', hora_inicio: '06:00:00', hora_fin: '14:00:00', orden: 1 },
  { id: 'g2', nombre: 'Tarde - SG', hora_inicio: '14:00:00', hora_fin: '22:00:00', linea_id: null, orden: 2 },
];
const min = (h: string) => Number(h.slice(0, 2)) * 60 + Number(h.slice(3, 5));

test('duración y horario: un turno que pasa la medianoche termina al día siguiente', () => {
  assert.equal(duracionMin(plantillas[2]), 480);
  assert.equal(duracionMin(plantillas[4]), 720);
  assert.equal(horasTexto(720), '12 h');
  assert.equal(horasTexto(450), '7 h 30 min');
  assert.equal(horarioTexto(plantillas[4]), '19:00 a 07:00 (día siguiente)');
  assert.equal(horarioTexto(plantillas[0]), '03:00 a 11:00');
  assert.equal(resumenHoras(plantillas.filter((p) => p.linea_id === SOYA)), '3 turnos · 24 h');
  assert.equal(resumenHoras(plantillas.filter((p) => p.linea_id === HARINA)), '2 turnos · 24 h');
});

test('turnos de la línea: los propios activos o, si no tiene, los generales', () => {
  assert.deepEqual(turnosDeLinea(plantillas, SOYA).map((p) => p.id), ['s1', 's2', 's3']);
  assert.deepEqual(turnosDeLinea(plantillas, HARINA).map((p) => p.id), ['h1', 'h2']);
  assert.deepEqual(turnosDeLinea(plantillas, OTRA).map((p) => p.id), ['g1', 'g2']);
});

test('turno sugerido según la línea, incluido el de 12 h que pasa la medianoche (19:00–07:00)', () => {
  const hoy = '2026-12-12', ayer = '2026-12-11';
  // 05:30: en Soya es la Mañana (03–11); en Harina sigue la Noche de 12 h, que empezó ayer.
  assert.equal(turnoDeAhora(turnosDeLinea(plantillas, SOYA), min('05:30'))?.id, 's1');
  const noche = turnoDeAhora(turnosDeLinea(plantillas, HARINA), min('05:30'));
  assert.equal(noche?.id, 'h2');
  assert.equal(fechaSugerida(noche, min('05:30'), hoy, ayer), ayer);
  // 20:00: la Noche de Harina empieza hoy.
  assert.equal(fechaSugerida(turnoDeAhora(turnosDeLinea(plantillas, HARINA), min('20:00')), min('20:00'), hoy, ayer), hoy);
  // 12:00: el Día de Harina es de hoy.
  const dia = turnoDeAhora(turnosDeLinea(plantillas, HARINA), min('12:00'));
  assert.equal(dia?.id, 'h1');
  assert.equal(fechaSugerida(dia, min('12:00'), hoy, ayer), hoy);
  // Una línea sin turnos propios: a las 23:00 ningún general corresponde.
  assert.equal(turnoDeAhora(turnosDeLinea(plantillas, OTRA), min('23:00')), undefined);
  assert.equal(fechaSugerida(undefined, min('23:00'), hoy, ayer), hoy);
});

test('meta del turno proporcional a sus horas', () => {
  const soya = turnosDeLinea(plantillas, SOYA), harina = turnosDeLinea(plantillas, HARINA);
  // 3 turnos de 8 h: 1/3 del plan. 2 de 12 h: 1/2.
  const m8 = metaTurno(30_000, soya[0], soya);
  assert.equal(Math.round(m8.kg), 10_000);
  assert.deepEqual([m8.turnoMin, m8.totalMin], [480, 1440]);
  const m12 = metaTurno(30_000, harina[1], harina);
  assert.equal(m12.kg, 15_000);
  assert.deepEqual([m12.turnoMin, m12.totalMin], [720, 1440]);
  // Turnos que no cubren las 24 h: 8 de 16 h del plan = 1/2.
  const generales = turnosDeLinea(plantillas, OTRA);
  assert.equal(metaTurno(20_000, generales[0], generales).kg, 10_000);
  // Sin plan o sin turnos: 0.
  assert.equal(metaTurno(0, soya[0], soya).kg, 0);
  assert.equal(metaTurno(1000, soya[0], []).kg, 0);
});

test('«Línea · Turno» solo cuando el turno es propio de una línea', () => {
  const nombre = (id: string) => ({ [SOYA]: 'Soya para leche', [HARINA]: 'Harina integral' } as Record<string, string>)[id];
  assert.equal(nombreConLinea(plantillas[4], nombre), 'Harina integral · Noche');
  assert.equal(nombreConLinea(plantillas[2], nombre), 'Soya para leche · Noche');
  assert.equal(nombreConLinea(plantillas[6], nombre), 'Mañana - SG');
  const grupos = agruparPorLinea(plantillas, [{ id: HARINA, nombre: 'Harina integral' }, { id: SOYA, nombre: 'Soya para leche' }]);
  assert.deepEqual(grupos.map((g) => [g.titulo, g.turnos.length]), [['Harina integral', 3], ['Soya para leche', 3], ['Todas las líneas (generales)', 2]]);
});

test('el turno registrado usa su horario guardado, no el de la plantilla', () => {
  // La plantilla se corrigió después a 08:00–20:00, pero el turno se abrió con 07:00–19:00.
  const t = { fecha: '2026-12-10', turno: { nombre: 'Día', hora_inicio: '08:00:00', hora_fin: '20:00:00' }, hora_inicio: '07:00:00', hora_fin: '19:00:00' };
  assert.deepEqual(horarioTurno(t), { hora_inicio: '07:00:00', hora_fin: '19:00:00' });
  assert.equal(finTurno(t), Date.parse('2026-12-10T23:00:00Z')); // 19:00 La Paz
  // Sin horario guardado (turno viejo sin rellenar), la plantilla es el respaldo.
  assert.equal(finTurno({ ...t, hora_inicio: null, hora_fin: null }), Date.parse('2026-12-11T00:00:00Z'));
  // La noche de 12 h termina al día siguiente.
  assert.equal(finTurno({ fecha: '2026-12-10', turno: null, hora_inicio: '19:00:00', hora_fin: '07:00:00' }), Date.parse('2026-12-11T11:00:00Z'));
});
