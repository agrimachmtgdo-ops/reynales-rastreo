import { test } from 'node:test';
import assert from 'node:assert/strict';
import { coberturaPrograma, mapaBase, diasEntre, ordenarFefo, resumenInventario, saldoTexto, situacionVencimiento, toneladas } from '../src/lib/lotesProducidos.ts';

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

test('coberturaPrograma: variantes suman a su producto base y el quiebre dice desde qué día falta', () => {
  const baseDe = mapaBase([{ id: 's' }, { id: 's1', producto_base_id: 's' }, { id: 's2', producto_base_id: 's' }, { id: 'h' }]);
  const lotes = [
    { producto_id: 's1', estado: 'liberado', saldo_kg: 45000, vence: null },
    { producto_id: 's2', estado: 'liberado', saldo_kg: 57000, vence: null },
  ] as Parameters<typeof coberturaPrograma>[1];
  const r = coberturaPrograma([
    { producto_id: 's', kg: 60000, fecha: '2026-11-30' },
    { producto_id: 's', kg: 59000, fecha: '2026-12-03' },
    { producto_id: 's', kg: 29000, fecha: '2026-12-05' },
    { producto_id: 's', kg: 290000, fecha: null, hasta: '2027-01-29' },
  ], lotes, '2026-12-02', baseDe);
  assert.equal(r.length, 1);
  const s = r[0];
  assert.equal(s.producto_id, 's');
  assert.equal(s.liberadoKg, 102000);
  assert.equal(s.programaKg, 148000);
  assert.equal(s.atrasadoKg, 60000);
  assert.equal(s.sinFechaKg, 290000);
  assert.equal(s.sinFechaHasta, '2027-01-29');
  assert.equal(s.faltaKg, 46000);
  assert.deepEqual(s.quiebre, { fecha: '2026-12-03', faltaKg: 17000 });
});

test('coberturaPrograma: sin faltante no hay quiebre; solo sin fecha también se muestra', () => {
  const r = coberturaPrograma([{ producto_id: 'h', kg: 10000, fecha: '2026-12-04' }, { producto_id: 'x', kg: 5000, fecha: null }],
    [{ producto_id: 'h', estado: 'liberado', saldo_kg: 20000, vence: null }] as Parameters<typeof coberturaPrograma>[1], '2026-12-02');
  assert.equal(r.find((c) => c.producto_id === 'h')!.quiebre, null);
  assert.equal(r.find((c) => c.producto_id === 'x')!.sinFechaKg, 5000);
});
