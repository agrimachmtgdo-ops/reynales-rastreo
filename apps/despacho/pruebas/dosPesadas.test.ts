import { test } from 'node:test';
import assert from 'node:assert/strict';
import { alertasSalida, espera, mediana, sugerenciaMiles, tarasHabituales } from '../src/lib/recepciones.ts';

test('mediana de taras', () => {
  assert.equal(mediana([]), null);
  assert.equal(mediana([15000, 15200]), 15100);
  assert.equal(mediana([14000, 16000, 15000]), 15000);
});

test('tara habitual: últimas 10 cerradas por placa, sin anuladas ni en planta', () => {
  const filas = [
    { placa: '1960-aaa', tara_kg: 15000 }, { placa: '1960-AAA ', tara_kg: 15200 },
    { placa: '1960-AAA', tara_kg: 99999, anulada_en: '2026-12-01' }, { placa: '1960-AAA', tara_kg: null, estado: 'en_planta' },
    ...Array.from({ length: 12 }, () => ({ placa: 'X-1', tara_kg: 10000 })), { placa: 'X-1', tara_kg: 50000 },
  ];
  const t = tarasHabituales(filas);
  assert.deepEqual(t['1960-AAA'], { mediana: 15100, viajes: 2 });
  assert.deepEqual(t['X-1'], { mediana: 10000, viajes: 10 });
});

test('alertas de la salida (mismas reglas que la base)', () => {
  const base = { tipo: 'soya' as const, placa: '1960-AAA', bruto: 40500, habitual: { mediana: 15100, viajes: 2 }, tolerancia: 10, silo: null };
  assert.deepEqual(alertasSalida({ ...base, tara: 15500 }), []);
  assert.deepEqual(alertasSalida({ ...base, tara: 18000 }).map((a) => a.tipo), ['tara_habitual']);
  assert.ok(alertasSalida({ ...base, tara: 15.1 }).some((a) => a.tipo === 'tara_baja'));
  assert.ok(alertasSalida({ ...base, tara: 38000 }).some((a) => a.tipo === 'neto_fuera'));
  assert.deepEqual(alertasSalida({ ...base, tara: 15000, habitual: { mediana: 20000, viajes: 1 } }), [], 'con un solo viaje no compara');
  assert.deepEqual(alertasSalida({ ...base, tara: 15000, habitual: null, silo: { codigo: 'S1', capacidadKg: 12000, saldoKg: 0 } }).map((a) => a.tipo), ['silo_lleno']);
  assert.deepEqual(alertasSalida({ ...base, tipo: 'aditivo', bruto: 600, tara: 100, habitual: null }), []);
});

test('¿quiso decir…? cuando falta el punto de miles', () => {
  assert.equal(sugerenciaMiles(14.18, 40000, true), 14180);
  assert.equal(sugerenciaMiles(14180, 40000, true), null);
  assert.equal(sugerenciaMiles(45, 40000, true), null, '45.000 no es menor que el bruto');
  assert.equal(sugerenciaMiles(14.18, 40000, false), null);
});

test('tiempo en planta', () => {
  const ahora = Date.parse('2026-12-04T12:00:00Z');
  assert.equal(espera('2026-12-04T11:25:00Z', ahora), '35 min');
  assert.equal(espera('2026-12-04T09:55:00Z', ahora), '2 h 05 min');
});
