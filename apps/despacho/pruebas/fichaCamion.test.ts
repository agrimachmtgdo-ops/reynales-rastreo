import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avancePasos, pasosFicha, textoDiferencia, type DatosPasos } from '../src/lib/fichaCamion.ts';

const base: DatosPasos = { puerta: null, inspeccion: 'pendiente', lotes: null, balanza: null, cierre: null };
const estados = (d: DatosPasos) => pasosFicha(d).map((p) => p.estado);

test('camión recién llegado: la puerta es el paso actual', () => {
  assert.deepEqual(estados(base), ['actual', 'pendiente', 'pendiente', 'pendiente', 'pendiente']);
});

test('puerta comprobada: sigue la inspección', () => {
  const p = pasosFicha({ ...base, puerta: { hora: '07:42', coincide: true } });
  assert.deepEqual(p.map((x) => x.estado), ['hecho', 'actual', 'pendiente', 'pendiente', 'pendiente']);
  assert.equal(p[0]!.detalle, '07:42');
});

test('se inspeccionó sin pasar por la puerta: la puerta queda «Sin comprobar»', () => {
  const p = pasosFicha({ ...base, inspeccion: 'aprobada' });
  assert.equal(p[0]!.estado, 'omitido');
  assert.equal(p[0]!.detalle, 'Sin comprobar');
  assert.equal(p[2]!.estado, 'actual');
});

test('inspección rechazada se marca como error', () => {
  const p = pasosFicha({ ...base, puerta: { hora: '07:42', coincide: true }, inspeccion: 'rechazada' });
  assert.equal(p[1]!.estado, 'error');
  assert.equal(p[1]!.detalle, 'Rechazada');
});

test('todo hecho hasta balanza: el cierre es el actual', () => {
  const p = pasosFicha({
    puerta: { hora: '07:42', coincide: true }, inspeccion: 'aprobada',
    lotes: { n: 2, sacos: 580, kg: 29000 }, balanza: { ticket: '10482', netoKg: 29140 }, cierre: null,
  });
  assert.deepEqual(p.map((x) => x.estado), ['hecho', 'hecho', 'hecho', 'hecho', 'actual']);
  assert.equal(p[2]!.detalle, '2 lotes · 580 sacos');
  assert.equal(p[3]!.detalle, 'Ticket 10482');
  assert.deepEqual(avancePasos(p), { pct: 80, actual: p[4] });
});

test('liberado sin inspección cuenta como omitido', () => {
  const p = pasosFicha({ ...base, puerta: { hora: '07:42', coincide: true }, inspeccion: 'liberado' });
  assert.equal(p[1]!.estado, 'omitido');
  assert.equal(p[2]!.estado, 'actual');
});

test('diferencia de balanza contra lotes', () => {
  assert.equal(textoDiferencia(29000, 29140), '+0,5 %');
  assert.equal(textoDiferencia(29000, 28710), '−1,0 %');
  assert.equal(textoDiferencia(null, 29000), null);
});
