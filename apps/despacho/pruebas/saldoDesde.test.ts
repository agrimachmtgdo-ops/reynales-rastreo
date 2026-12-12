import { test } from 'node:test';
import assert from 'node:assert/strict';
import { saldoConDias, textoPago, textoSaldoDesde } from '../src/lib/comercial.ts';
import { avisosCotizacion } from '../src/lib/cotizaciones.ts';

test('O2 · texto del encargo: «Saldo a 30 días desde la fecha del B/L»', () => {
  const p = textoPago({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 30, saldo_desde: 'documento_transporte', maritima: true });
  assert.equal(p.detalle, 'Saldo a 30 días desde la fecha del B/L');
});

test('O2 · fuera de las reglas marítimas no se habla de B/L', () => {
  assert.equal(textoSaldoDesde('documento_transporte', false), 'desde la fecha del documento de transporte');
  assert.equal(textoPago({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: 45, saldo_desde: 'factura' }).detalle, 'A 45 días desde la fecha de factura');
  assert.equal(textoPago({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: 45, saldo_desde: 'llegada_destino' }).detalle, 'A 45 días desde la llegada a destino');
});

test('O2 · sin fecha de referencia el texto queda como antes', () => {
  assert.equal(textoPago({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 30 }).detalle, 'Saldo a 30 días');
  assert.equal(textoPago({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: 0, saldo_desde: 'factura' }).detalle, 'Saldo antes de cada embarque');
});

test('O2 · solo hay días que contar con saldo a días o crédito', () => {
  assert.equal(saldoConDias('anticipo_y_saldo', 30), true);
  assert.equal(saldoConDias('anticipo_y_saldo', 0), false);
  assert.equal(saldoConDias('credito', 30), true);
  assert.equal(saldoConDias('anticipado', null), false);
  assert.equal(saldoConDias('contra_documentos', null), false);
});

test('O2 · la ficha avisa cuando falta la fecha de referencia', () => {
  const lineas = [{ producto_id: 'p', nombre: 'Harina', tolerancia_pct: 5, tieneFicha: true }];
  const sin = avisosCotizacion({ comercial_id: 'c', terminos_pago: 'credito', saldo_dias: 30, saldo_desde: null }, lineas);
  assert.ok(sin.some((a) => a.id === 'saldo-desde'));
  const con = avisosCotizacion({ comercial_id: 'c', terminos_pago: 'credito', saldo_dias: 30, saldo_desde: 'factura' }, lineas);
  assert.ok(!con.some((a) => a.id === 'saldo-desde'));
  assert.ok(!avisosCotizacion({ comercial_id: 'c', terminos_pago: 'anticipado', saldo_dias: null }, lineas).some((a) => a.id === 'saldo-desde'));
});
