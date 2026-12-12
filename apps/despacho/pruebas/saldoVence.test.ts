import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fechaCorta, opcionesSaldoVence, saldoVence, textoPago } from '../src/lib/comercial.ts';
import { avisosCotizacion } from '../src/lib/cotizaciones.ts';

test('F1 · datos anteriores (sin saldo_vence) se leen por los días, como siempre', () => {
  assert.equal(saldoVence({ terminos_pago: 'anticipo_y_saldo', saldo_dias: 0 }), 'antes_embarque');
  assert.equal(saldoVence({ terminos_pago: 'anticipo_y_saldo', saldo_dias: 30 }), 'dias_desde');
  assert.equal(saldoVence({ terminos_pago: 'credito', saldo_dias: 45 }), 'dias_desde');
  assert.equal(saldoVence({ terminos_pago: 'anticipado', saldo_dias: null }), null);
  assert.equal(saldoVence({ terminos_pago: 'contra_documentos', saldo_dias: null }), null);
  // El texto de un dato anterior no cambia.
  assert.equal(textoPago({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 0 }).detalle, 'Saldo antes de cada embarque');
  assert.equal(textoPago({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 30 }).detalle, 'Saldo a 30 días');
  assert.equal(textoPago({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: 45 }).detalle, 'A 45 días');
});

test('F1 · los cuatro casos del saldo en el texto', () => {
  const base = { terminos_pago: 'anticipo_y_saldo' as const, anticipo_pct: 40 };
  assert.equal(textoPago({ ...base, saldo_dias: 0, saldo_vence: 'antes_embarque' }).detalle, 'Saldo antes de cada embarque');
  assert.equal(textoPago({ ...base, saldo_dias: 30, saldo_vence: 'dias_desde', saldo_desde: 'factura' }).detalle, 'Saldo a 30 días desde la fecha de factura');
  assert.equal(textoPago({ ...base, saldo_dias: null, saldo_vence: 'contra_documentos' }).detalle, 'Saldo contra documentos');
  assert.equal(textoPago({ ...base, saldo_dias: null, saldo_vence: 'fecha', saldo_fecha: '2026-12-23' }).detalle, 'Saldo el 23/12/2026');
  assert.equal(textoPago({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: null, saldo_vence: 'fecha', saldo_fecha: '2027-01-15' }).detalle, 'Hasta el 15/01/2027');
});

test('F1 · con crédito solo valen «a días» y «fecha fija»', () => {
  assert.deepEqual(opcionesSaldoVence('credito').map((o) => o.id), ['dias_desde', 'fecha']);
  assert.deepEqual(opcionesSaldoVence('anticipo_y_saldo').map((o) => o.id), ['antes_embarque', 'dias_desde', 'contra_documentos', 'fecha']);
  assert.deepEqual(opcionesSaldoVence('anticipado'), []);
});

test('F1 · el aviso de «desde cuándo» solo vale cuando el saldo va a días', () => {
  const sinDesde = (extra: object) => avisosCotizacion({ comercial_id: 'x', terminos_pago: 'anticipo_y_saldo', ...extra }, []).some((a) => a.id === 'saldo-desde');
  assert.equal(sinDesde({ saldo_dias: 30 }), true);
  assert.equal(sinDesde({ saldo_dias: null, saldo_vence: 'contra_documentos' }), false);
  assert.equal(sinDesde({ saldo_dias: null, saldo_vence: 'fecha' }), false);
  assert.equal(sinDesde({ saldo_dias: 0 }), false);
});

test('F1 · fecha corta sin cambio de zona horaria', () => {
  assert.equal(fechaCorta('2026-12-23'), '23/12/2026');
  assert.equal(fechaCorta(null), '');
});
