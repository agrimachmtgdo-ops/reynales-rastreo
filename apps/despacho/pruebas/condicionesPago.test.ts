import { test } from 'node:test';
import assert from 'node:assert/strict';
import { condicionesPago } from '../src/lib/comercial.ts';

const base = { terminos_pago: 'anticipo_y_saldo' as const, anticipo_pct: 40, saldo_dias: null, medio_pago: 'transferencia' };

test('F5 · 144/26: el texto exacto del encargo', () => {
  const p = condicionesPago({ ...base, anticipo_vence: 'antes_despacho', saldo_vence: 'contra_documentos', documentos_modo: 'copias_electronicas' }, { total: 23690, moneda: 'USD' });
  assert.equal(p.texto, '40 % de anticipo (USD 9.476,00) por transferencia bancaria, antes del despacho. Saldo 60 % (USD 14.214,00) por transferencia bancaria, contra entrega de copias electrónicas de los documentos de embarque.');
  assert.deepEqual(p.partes.map((x) => x.titulo), ['Anticipo', 'Saldo']);
});

test('F5 · medio propio de cada parte y plazo del anticipo en días hábiles', () => {
  const p = condicionesPago({ ...base, anticipo_vence: 'dias_desde', anticipo_plazo_dias: 5, anticipo_desde: 'firma_contrato', anticipo_medio: 'transferencia', saldo_medio: 'carta_credito', saldo_vence: 'dias_desde', saldo_dias: 30, saldo_desde: 'documento_transporte' }, { total: 1000, maritima: true });
  assert.equal(p.partes[0]!.texto, '40 % de anticipo (USD 400,00) por transferencia bancaria, en 5 días hábiles desde la firma del contrato.');
  assert.equal(p.partes[1]!.texto, 'Saldo 60 % (USD 600,00) con carta de crédito, a 30 días desde la fecha del B/L.');
});

test('F5 · datos anteriores (sin F1–F3) dicen lo mismo de siempre', () => {
  assert.equal(condicionesPago({ ...base, anticipo_pct: 30, saldo_dias: 0 }).texto, '30 % de anticipo por transferencia bancaria. Saldo 70 % por transferencia bancaria, antes de cada embarque.');
  assert.equal(condicionesPago({ ...base, anticipo_pct: 30, saldo_dias: 30 }).partes[1]!.texto, 'Saldo 70 % por transferencia bancaria, a 30 días.');
  assert.equal(condicionesPago({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: 45, medio_pago: 'cheque' }).texto, 'Crédito con cheque, a 45 días.');
  assert.equal(condicionesPago({ terminos_pago: 'contra_documentos', anticipo_pct: null, saldo_dias: null, medio_pago: 'transferencia' }).texto,
    '100 % por transferencia bancaria, contra entrega de los documentos de embarque.');
});

test('F5 · adelantado y fecha fija', () => {
  assert.equal(condicionesPago({ terminos_pago: 'anticipado', anticipo_pct: 100, saldo_dias: null, medio_pago: 'transferencia' }, { total: 500, moneda: 'BOB' }).texto,
    '100 % anticipado (Bs 500,00) por transferencia bancaria, antes del despacho.');
  assert.equal(condicionesPago({ ...base, anticipo_vence: 'fecha', anticipo_fecha: '2026-12-20', saldo_vence: 'fecha', saldo_fecha: '2027-01-30' }).texto,
    '40 % de anticipo por transferencia bancaria, hasta el 20/12/2026. Saldo 60 % por transferencia bancaria, hasta el 30/01/2027.');
});
