import { test } from 'node:test';
import assert from 'node:assert/strict';
import { conSigno, diasDelRango, extremos, leerEstado, leerTc, mesesConDatos, nombreMes, proximaLectura, variacion } from '../src/lib/tipoCambio.ts';

const DIAS = [
  { fecha: '2026-12-01', bs_por_usd: 11.91 },
  { fecha: '2026-12-02', bs_por_usd: 11.8 },
  { fecha: '2026-12-03', bs_por_usd: 12.03 },
  { fecha: '2026-12-04', bs_por_usd: 12.07 },
  { fecha: '2026-12-05', bs_por_usd: 12.1 },
];

test('lee el tipo de cambio con coma o punto, solo entre 1 y 50', () => {
  assert.equal(leerTc('12,07'), 12.07);
  assert.equal(leerTc(' 12.07 '), 12.07);
  assert.equal(leerTc('0,5'), null);
  assert.equal(leerTc('abc'), null);
  assert.equal(leerTc(''), null);
});

test('la variación de hoy no usa el valor de mañana', () => {
  const v = variacion(DIAS, '2026-12-04')!;
  assert.equal(v.anterior, 12.03);
  assert.ok(Math.abs(v.dif - 0.04) < 1e-9);
  assert.equal(conSigno(v.pct, 1), '+0,3');
  assert.equal(variacion(DIAS.slice(0, 1), '2026-12-04'), null);
});

test('rango del gráfico hasta hoy', () => {
  assert.equal(diasDelRango(DIAS, '2026-12-04', 'todo').length, 4);
  assert.equal(diasDelRango(DIAS, '2026-12-04', '30').length, 4);
  const e = extremos(DIAS)!;
  assert.equal(e.max.fecha, '2026-12-05');
  assert.equal(e.min.fecha, '2026-12-02');
});

test('meses del historial, del más nuevo al más antiguo', () => {
  assert.deepEqual(mesesConDatos([{ fecha: '2026-11-30' }, ...DIAS]), ['2026-12', '2026-11']);
  assert.equal(nombreMes('2026-12'), 'Diciembre 2026');
});

test('estado de Supabase con números como texto', () => {
  const e = leerEstado({ hoy: '2026-12-04', valor_hoy: '12.07', tiene_hoy: true, fuente_hoy: 'bcb', manana: null, en_revision: 0, ultima_lectura: { leido_en: '2026-12-04T07:26:00Z', ok: true }, alerta: false })!;
  assert.equal(e.valor_hoy, 12.07);
  assert.equal(e.manana, null);
  assert.equal(e.ultima_lectura?.ok, true);
  assert.equal(leerEstado(null), null);
});

test('próxima lectura en hora de La Paz', () => {
  assert.equal(proximaLectura(new Date('2026-12-04T07:33:00Z')), 'hoy 07:00'); // 03:33 La Paz
  assert.equal(proximaLectura(new Date('2026-12-04T15:00:00Z')), 'hoy 19:00'); // 11:00
  assert.equal(proximaLectura(new Date('2026-12-05T00:30:00Z')), 'hoy 22:00'); // 20:30
  assert.equal(proximaLectura(new Date('2026-12-05T02:30:00Z')), 'mañana 07:00'); // 22:30
});
