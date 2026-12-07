import { test } from 'node:test';
import assert from 'node:assert/strict';
import { claseOee, duracionTexto, horaAhoraBolivia, pctOee } from '../src/lib/oee.ts';
import { resumenEventos, textoEvento, tipoParadaTexto, type EventoTurno } from '../src/lib/turnos.ts';

test('T2c: duración en horas y minutos', () => {
  assert.equal(duracionTexto(465), '7 h 45 min');
  assert.equal(duracionTexto(120), '2 h');
  assert.equal(duracionTexto(40), '40 min');
  assert.equal(duracionTexto(null), '0 min');
});
test('T2c: porcentaje y color del OEE', () => {
  assert.equal(pctOee(null), '—');
  assert.match(pctOee(80), /^80,0\s%$/);
  assert.equal(claseOee(86), 'verde');
  assert.equal(claseOee(70), 'oro');
  assert.equal(claseOee(40), 'rojo');
  assert.equal(claseOee(null), '');
});
test('T2c: hora de La Paz (UTC-4)', () => {
  assert.equal(horaAhoraBolivia(new Date('2026-12-04T13:15:00Z')), '09:15');
});
test('T2c: tipo de parada (las antiguas son no planificadas)', () => {
  assert.equal(tipoParadaTexto(null), 'No planificada');
  assert.equal(tipoParadaTexto('externa'), 'Externa');
});
const base = { id: 'e', turno_id: 't', kg: null, clase: null, valor: null, estimada: false, nota: null, detalle: [], registrado_en: '2026-12-04T13:00:00Z',
  anulado_en: null, motivo_anulacion: null, unidades: null, presentacion: null, motivo: { nombre: 'Falla' } } as const;
test('T2c: parada abierta en «Lo registrado» y en el resumen', () => {
  const inicio = new Date(Date.now() - 40 * 60_000).toISOString();
  const e = { ...base, tipo: 'parada', minutos: null, parada_inicio: inicio, parada_fin: null, parada_tipo: 'no_planificada' } as unknown as EventoTurno;
  assert.match(textoEvento(e).titulo, /^Parada abierta desde/);
  const r = resumenEventos([e]);
  assert.ok(r.paradaMin >= 39 && r.paradaMin <= 41);
});
test('T2c: parada terminada muestra su tramo', () => {
  const e = { ...base, tipo: 'parada', minutos: 30, parada_inicio: '2026-12-04T13:15:00Z', parada_fin: '2026-12-04T13:45:00Z', parada_tipo: 'externa' } as unknown as EventoTurno;
  const t = textoEvento(e);
  assert.equal(t.titulo, 'Parada · 30 min');
  assert.match(t.detalle, /Externa · 09:15 – 09:45/);
});
