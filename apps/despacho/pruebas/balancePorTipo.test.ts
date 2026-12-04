import { test } from 'node:test';
import assert from 'node:assert/strict';
import { entradasPorTipo, filasBalance, resumenEntradas, type Balance } from '../src/lib/balance.ts';

const base: Balance = {
  linea_id: 'l', linea: 'Harina integral', codigo: 'harina', base_seca: false, tolerancia_pct: 1,
  observacion_hasta: null, en_observacion: false, turnos: 1, abiertos: 0,
  entradas: { soya_kg: 20000, aditivos_kg: 600, subproducto_kg: 0, total_kg: 20600, humedad_pct: 13 },
  consumos: [
    { clase: 'materia_prima', codigo: 'SI-0312-01', kg: 10000, humedad_pct: 13, silo: 'SL-02', producto: 'Soya en grano industria', producto_id: 'si', no_marcado: false },
    { clase: 'materia_prima', codigo: 'SI-0412-02', kg: 8000, humedad_pct: 13.5, silo: 'SL-02', producto: 'Soya en grano industria', producto_id: 'si', no_marcado: false },
    { clase: 'materia_prima', codigo: 'SH-0412-03', kg: 2000, humedad_pct: 12.8, silo: 'SL-01', producto: 'Soya en grano hilum blanco', producto_id: 'sh', no_marcado: true },
    { clase: 'aditivo', codigo: 'EM-0212-01', kg: 600, humedad_pct: 9, silo: 'AL-01', producto: 'Expeller de maní', producto_id: 'em', no_marcado: false },
  ],
  por_tipo: [
    { clase: 'aditivo', producto_id: 'em', producto: 'Expeller de maní', kg: 600, pct: 2.9, humedad_pct: 9, lotes: 1, silos: ['AL-01'], no_marcado: false },
    { clase: 'materia_prima', producto_id: 'sh', producto: 'Soya en grano hilum blanco', kg: 2000, pct: 9.7, humedad_pct: 12.8, lotes: 1, silos: ['SL-01'], no_marcado: true },
    { clase: 'materia_prima', producto_id: 'si', producto: 'Soya en grano industria', kg: 18000, pct: 87.4, humedad_pct: 13.22, lotes: 2, silos: ['SL-02'], no_marcado: false },
  ],
  mermas: [], envasado: [],
  merma_kg: 0, merma_estimada_kg: 0, envasado_kg: 0, envasado_unidades: 0, transferido_kg: 0,
  humedad_salida: null, agua_kg: 0, diferencia_kg: 0, diferencia_pct: 0, diferencia_ms_kg: null, diferencia_ms_pct: null,
  materia_seca_entrada_kg: null, semaforo: 'verde', rendimiento_pct: null, rendimiento_soya_pct: null,
  transferido_pct: null, merma_pct: null, parada_min: 0, kwh: null, kwh_t: null, avisos: [],
};

test('una fila de entrada por tipo; el no marcado lleva aviso', () => {
  const f = filasBalance(base);
  assert.deepEqual(f.map((x) => x.titulo), ['Entrada · Soya en grano hilum blanco', 'Entrada · Soya en grano industria',
    'Entrada · Expeller de maní', 'Total entradas']);
  assert.equal(f[0]!.aviso, true);
  assert.match(f[0]!.detalle, /no marcado para esta línea/);
  assert.equal(f[1]!.detalle, 'Lotes SI-0312-01, SI-0412-02 · silo SL-02');
  assert.equal(f[1]!.kg, (18000).toLocaleString('es-BO'));
  assert.equal(f[1]!.aviso, undefined);
});

test('total con el reparto de la soya', () => {
  assert.equal(resumenEntradas(base), `Soya ${(20000).toLocaleString('es-BO')} kg (10 % hilum blanco · 90 % industria) · aditivos 600 kg`);
});

test('balance aprobado antes de R2 (sin tipo): una fila por clase', () => {
  const viejo: Balance = { ...base, por_tipo: undefined,
    consumos: base.consumos.map(({ producto: _p, producto_id: _i, no_marcado: _n, ...c }) => c) };
  assert.deepEqual(filasBalance(viejo).map((x) => x.titulo), ['Entrada · Soya consumida', 'Entrada · Aditivos', 'Total entradas']);
  const t = entradasPorTipo(viejo);
  assert.deepEqual(t.map((x) => [x.producto, x.kg, x.lotes]), [['Soya consumida', 20000, 3], ['Aditivos', 600, 1]]);
  assert.equal(resumenEntradas(viejo), `Soya ${(20000).toLocaleString('es-BO')} kg · aditivos 600 kg`);
});
