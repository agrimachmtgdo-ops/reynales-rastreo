import { test } from 'node:test';
import assert from 'node:assert/strict';
import { diferenciaReferencia, filasBalance, textoDiferencia, textoObservacion, type Balance } from '../src/lib/balance.ts';

const base: Balance = {
  linea_id: 'l', linea: 'Harina integral', codigo: 'harina', base_seca: true, tolerancia_pct: 1,
  observacion_hasta: '2027-02-02', en_observacion: true, turnos: 1, abiertos: 0,
  entradas: { soya_kg: 10000, aditivos_kg: 0, subproducto_kg: 0, total_kg: 10000, humedad_pct: 13 },
  consumos: [{ clase: 'materia_prima', codigo: 'RS-0401-02', kg: 10000, humedad_pct: 13, silo: 'C-01' }],
  mermas: [{ etapa: 'Limpieza', orden: 3, estimada: false, kg: 200, motivos: [{ motivo: 'Polvo', kg: 150 }, { motivo: 'Polvo', kg: 50 }] }],
  envasado: [{ producto: 'Harina Integral', presentacion: 'saco_50', kg: 9000, unidades: 180, lotes: ['HI-0501-01'] }],
  merma_kg: 200, merma_estimada_kg: 0, envasado_kg: 9000, envasado_unidades: 180, transferido_kg: 0,
  humedad_salida: { pct: 7, origen: 'medida', etapa: 'Enfriado y mezcla', cuando: '2027-01-05T16:00:00Z' },
  agua_kg: 620.7, diferencia_kg: 79.3, diferencia_pct: 0.79, diferencia_ms_kg: 69, diferencia_ms_pct: 0.79,
  materia_seca_entrada_kg: 8700, semaforo: 'verde', rendimiento_pct: 90, rendimiento_soya_pct: 90,
  transferido_pct: null, merma_pct: 2, parada_min: 0, kwh: null, kwh_t: null, avisos: [],
};

test('filas en el orden del proceso, con materia seca', () => {
  const f = filasBalance(base);
  assert.deepEqual(f.map((x) => x.titulo), ['Entrada · Soya consumida', 'Total entradas', 'Mermas · Limpieza',
    'Extrusado y enfriado · Agua evaporada', 'Salida · Envasado Harina Integral']);
  assert.equal(f[0]!.ms, (8700).toLocaleString('es-BO'));
  assert.equal(f[2]!.detalle, 'Polvo 200 kg');
  assert.equal(f[2]!.medicion, 'Pesado');
  assert.match(f[3]!.detalle, /medida en Enfriado y mezcla/);
  assert.match(f[4]!.detalle, /180 sacos de 50 kg · lote HI-0501-01/);
});

test('base húmeda: sin agua ni materia seca; transferencia como salida', () => {
  const f = filasBalance({ ...base, base_seca: false, humedad_salida: null, transferido_kg: 100 });
  assert.ok(!f.some((x) => x.clave === 'agua'));
  assert.ok(f.every((x) => x.ms === ''));
  assert.equal(f.at(-1)!.titulo, 'Salida · Subproducto a silo');
});

test('textos de cabecera', () => {
  assert.match(textoDiferencia(base), /^79 kg · 0,79 %$/);
  assert.equal(textoDiferencia({ ...base, semaforo: 'sin_datos', diferencia_kg: null }), 'Sin consumos registrados');
  assert.match(textoObservacion(base)!, /En observación hasta el 2 de febrero/);
  assert.equal(textoObservacion({ ...base, en_observacion: false }), null);
  assert.equal(diferenciaReferencia({ diferencia_ms_pct: null, diferencia_pct: 3 }), 3);
});
