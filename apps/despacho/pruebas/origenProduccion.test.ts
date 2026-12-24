import test from 'node:test';
import assert from 'node:assert/strict';
import { estadoComprobacion, horasEntre, silosExcedidos, type SiloComprobado } from '../src/lib/origenProduccion.ts';

test('horas entre arranque y parada, también al cruzar la medianoche', () => {
  assert.equal(horasEntre('15:00', '03:00'), 12);
  assert.equal(horasEntre('04:00', '14:30'), 10.5);
  assert.equal(horasEntre('08:00', '08:00'), null);
  assert.equal(horasEntre('08:00', ''), null);
  assert.equal(horasEntre('25:00', '03:00'), null);
});

test('un conteo posterior no comprueba la producción del turno: hace falta evidencia en todos sus silos', () => {
  const c = { tipo: 'cierre' as const, fecha: '2026-01-01T00:00:00Z' };
  assert.equal(estadoComprobacion([{ silo: 'A', kg: 1, control: null }]).texto, 'Estimada');
  assert.equal(estadoComprobacion([{ silo: 'A', kg: 1, control: null, posterior: c, falta: 'Falta un conteo inicial del silo' }]).texto, 'Estimada');
  assert.equal(estadoComprobacion([{ silo: 'A', kg: 1, control: c }, { silo: 'B', kg: 1, control: null }]).texto, 'Comprobada en parte');
  assert.equal(estadoComprobacion([{ silo: 'A', kg: 1, control: c }]).texto, 'Comprobada');
  assert.equal(estadoComprobacion([]).texto, 'Sin producción en silo');
});

test('solo avisa los silos que pasan su capacidad', () => {
  const f = (silo: string, exceso_kg: number | null) => ({ silo, exceso_kg }) as SiloComprobado;
  assert.deepEqual(silosExcedidos([f('A', null), f('B', 0), f('C', 10)]).map((x) => x.silo), ['C']);
});
