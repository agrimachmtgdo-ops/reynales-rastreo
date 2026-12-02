import { test } from 'node:test';
import assert from 'node:assert/strict';
import { coberturaPrograma, diasEntre, ordenarFefo, resumenInventario, saldoTexto, situacionVencimiento, toneladas } from '../src/lib/lotesProducidos.ts';

test('días entre fechas', () => {
  assert.equal(diasEntre('2026-12-01', '2027-03-01'), 90);
  assert.equal(diasEntre('2026-12-01', '2026-11-30'), -1);
});

test('situación del vencimiento', () => {
  assert.equal(situacionVencimiento(null, '2026-12-01'), null);
  assert.deepEqual(situacionVencimiento('2026-11-30', '2026-12-01'), { tipo: 'vencido', dias: -1 });
  assert.deepEqual(situacionVencimiento('2026-12-31', '2026-12-01'), { tipo: 'por_vencer', dias: 30 });
  assert.deepEqual(situacionVencimiento('2027-01-01', '2026-12-01'), { tipo: 'vigente', dias: 31 });
});

test('saldo en texto', () => {
  assert.equal(saldoTexto('saco_50', 580, 29000), '580 sacos');
  assert.equal(saldoTexto('saco_50', 1, 50), '1 saco');
  assert.equal(saldoTexto('big_bag_1200', 1, 1200), '1 big bag');
  assert.equal(saldoTexto('granel', null, 12500), '12.500 kg');
});

test('resumen del inventario', () => {
  const r = resumenInventario([
    { estado: 'liberado', saldo_kg: 32000, vence: '2027-05-26' },
    { estado: 'en_produccion', saldo_kg: 29000, vence: '2026-12-20' },
    { estado: 'retenido', saldo_kg: 4000, vence: '2026-11-30' },
    { estado: 'liberado', saldo_kg: 0, vence: '2026-11-01' },
  ], '2026-12-01');
  assert.deepEqual(r, { liberadoKg: 32000, enProcesoKg: 29000, retenidoKg: 4000, porVencer: 1, vencidos: 1, agotados: 1 });
});

test('orden FEFO', () => {
  const l = ordenarFefo([
    { codigo: 'B', vence: null, fecha_produccion: '2026-11-01' },
    { codigo: 'C', vence: '2027-03-01', fecha_produccion: '2026-12-01' },
    { codigo: 'A', vence: '2027-02-25', fecha_produccion: '2026-11-25' },
  ]);
  assert.deepEqual(l.map((x) => x.codigo), ['A', 'C', 'B']);
});

test('toneladas', () => {
  assert.equal(toneladas(87500), '87,5 t');
});

test('coberturaPrograma: liberado, en proceso y faltante por producto', () => {
  const lotes = [
    { producto_id: 'h', estado: 'liberado', saldo_kg: 20000, vence: '2027-03-01' },
    { producto_id: 'h', estado: 'en_analisis', saldo_kg: 10000, vence: '2027-03-01' },
    { producto_id: 'h', estado: 'retenido', saldo_kg: 50000, vence: '2027-03-01' },
    { producto_id: 'h', estado: 'liberado', saldo_kg: 9000, vence: '2026-11-01' },
    { producto_id: 's', estado: 'liberado', saldo_kg: 90000, vence: null },
  ] as Parameters<typeof coberturaPrograma>[1];
  const r = coberturaPrograma([{ producto_id: 'h', kg: 58000 }, { producto_id: 's', kg: 29000 }, { producto_id: null, kg: 1 }], lotes, '2026-12-01');
  const h = r.find((x) => x.producto_id === 'h')!;
  assert.equal(h.liberadoKg, 20000);
  assert.equal(h.enProcesoKg, 10000);
  assert.equal(h.faltaKg, 28000);
  assert.equal(r.find((x) => x.producto_id === 's')!.faltaKg, 0);
  assert.equal(r.length, 2);
});
