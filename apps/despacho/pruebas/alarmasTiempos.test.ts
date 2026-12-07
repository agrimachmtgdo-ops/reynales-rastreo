import { test } from 'node:test';
import assert from 'node:assert/strict';
import { AREAS } from '../src/lib/alarmas.ts';
import { AREAS_TIEMPOS, atajosTiempos, calcularTiempos, duracion, filtrarArea, leerFiltrosTiempos, mediana, periodoAnterior, textoMeta, type FilaTiempo } from '../src/lib/alarmasTiempos.ts';

const base: FilaTiempo = {
  id: 'x', tipo: 't', nombre: 'Lote sin liberar', area: 'produccion', nivel: 'resumen', nivel_origen: 'resumen', titulo: 'x', estado: 'resuelta',
  creada_en: '2026-11-03T12:00:00Z', tomada_en: null, resuelta_en: '2026-11-03T13:00:00Z', resuelta_como: 'origen', escalada_en: null,
  plazo_min: 120, min_laborales: 60, min_toma: 60, a_tiempo: true,
};
const f = (c: Partial<FilaTiempo>): FilaTiempo => ({ ...base, ...c });

test('mediana y duración', () => {
  assert.equal(mediana([]), null);
  assert.equal(mediana([5, 1, 3]), 3);
  assert.equal(mediana([1, 2, 3, 4]), 2.5);
  assert.equal(duracion(48), '48 min');
  assert.equal(duracion(65), '1 h 05 min');
  assert.equal(duracion(120), '2 h');
});

test('a tiempo, escaladas, por área y «usted»', () => {
  const t = calcularTiempos([
    f({ id: '1' }),
    f({ id: '2', a_tiempo: false, min_laborales: 200, escalada_en: '2026-11-03T14:00:00Z', nivel: 'escalada' }),
    f({ id: '3', area: 'precios', nombre: 'WhatsApp', estado: 'abierta', resuelta_en: null, resuelta_como: null, a_tiempo: null, min_laborales: 10 }),
    f({ id: '4', nivel_origen: 'decidir', plazo_min: null, a_tiempo: null, min_laborales: 30 }),
    f({ id: '5', nivel_origen: 'urgente', plazo_min: null, a_tiempo: null, min_toma: 6 }),
    f({ id: '6', resuelta_como: 'tipo_apagado', a_tiempo: null }),
  ]);
  assert.equal(t.equipo, 3);
  assert.equal(t.evaluadas, 2);
  assert.equal(t.aTiempo, 1);
  assert.equal(t.pct, 0.5);
  assert.equal(t.escaladas, 1);
  assert.equal(t.urgentes, 1);
  assert.equal(t.medianaUrgentes, 6);
  assert.deepEqual(t.usted, { alarmas: 1, mediana: 30, abiertas: 0 });
  assert.equal(t.areas[0]!.area, 'Producción');
  assert.equal(t.areas[0]!.escalaron, 1);
  assert.equal(t.areas.find((a) => a.area === 'Comercial')!.mediana, null, 'abierta: sin tiempo de resolución');
  assert.equal(filtrarArea([f({ area: 'precios' }), f({})], 'Comercial').length, 1);
});

test('filtros, período anterior y meta', () => {
  assert.deepEqual(leerFiltrosTiempos({}, '2026-12-05'), { desde: '2026-12-01', hasta: '2026-12-05', area: null });
  assert.deepEqual(leerFiltrosTiempos({ desde: '2026-12-09', hasta: '2026-11-01', area: 'Nada' }, '2026-12-05'), { desde: '2026-11-01', hasta: '2026-12-05', area: null });
  assert.deepEqual(periodoAnterior({ desde: '2026-11-01', hasta: '2026-11-30', area: null }), { desde: '2026-10-01', hasta: '2026-10-31' });
  assert.deepEqual(periodoAnterior({ desde: '2026-12-01', hasta: '2026-12-05', area: null }), { desde: '2026-11-26', hasta: '2026-11-30' });
  assert.equal(textoMeta(0.86, 90), 'Meta ≥ 90 % · 4 puntos debajo');
  assert.equal(textoMeta(0.95, 90), 'Meta ≥ 90 % · cumple');
});

test('áreas iguales a las de Pendientes y atajos', () => {
  assert.deepEqual(AREAS_TIEMPOS, AREAS);
  const a = atajosTiempos('2026-12-05');
  assert.deepEqual(a.map((x) => [x.desde, x.hasta]), [['2026-11-30', '2026-12-05'], ['2026-12-01', '2026-12-05'], ['2026-11-01', '2026-11-30'], ['2026-11-06', '2026-12-05']]);
});
