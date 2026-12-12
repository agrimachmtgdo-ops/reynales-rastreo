import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calendarioCobro, condicionesPago, seguimientoSugerido, textoPago, TERMINOS_PAGO } from '../src/lib/comercial.ts';

const lc = { terminos_pago: 'carta_credito' as const, anticipo_pct: null, saldo_dias: null, medio_pago: 'carta_credito' };

test('F4 · Las cinco formas de pago, en el orden de las tarjetas', () => {
  assert.deepEqual(TERMINOS_PAGO.map((t) => t.tarjeta), ['Todo por adelantado', 'Anticipo y saldo', 'Crédito', 'Contra documentos', 'Carta de crédito']);
});

test('F4 · Carta de crédito a la vista, sin confirmador: una sola fila con bancos y fecha para abrirla', () => {
  const p = condicionesPago({ ...lc, lc_plazo: 'a_la_vista', lc_banco_emisor: 'BCP Lima', lc_apertura_hasta: '2026-12-19' }, { total: 23690, moneda: 'USD' });
  assert.equal(p.texto, '100 % (USD 23.690,00) con carta de crédito a la vista, emitida por BCP Lima. El comprador abre la carta de crédito hasta el 19/12/2026.');
  assert.deepEqual(p.partes.map((x) => x.titulo), ['Términos de pago']);
});

test('F4 · Carta de crédito a 60 días, confirmada', () => {
  const p = condicionesPago({ ...lc, lc_plazo: 'dias', lc_dias: 60, lc_banco_emisor: 'BCP Lima', lc_banco_confirmador: 'Banco Mercantil Santa Cruz', lc_apertura_hasta: '2026-12-19' },
    { total: 23690, moneda: 'USD' });
  assert.equal(p.texto, '100 % (USD 23.690,00) con carta de crédito a 60 días desde la presentación de los documentos, emitida por BCP Lima, confirmada por Banco Mercantil Santa Cruz. El comprador abre la carta de crédito hasta el 19/12/2026.');
  assert.deepEqual(textoPago({ ...lc, lc_plazo: 'dias', lc_dias: 60 }), { principal: 'Carta de crédito', detalle: 'A 60 días' });
});

test('F8 · Calendario de cobro: anticipo y saldo con montos y cuándo (144/26)', () => {
  const cal = calendarioCobro({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 40, saldo_dias: null, medio_pago: 'transferencia', anticipo_vence: 'antes_despacho',
    saldo_vence: 'contra_documentos', documentos_modo: 'copias_electronicas' }, { total: 23690 });
  assert.deepEqual(cal, [
    { titulo: 'Anticipo 40 %', monto: 9476, cuando: 'antes del despacho' },
    { titulo: 'Saldo 60 %', monto: 14214, cuando: 'contra entrega de copias electrónicas de los documentos de embarque' },
  ]);
});

test('F8 · Calendario de cobro: avisa lo que falta y cubre las demás formas', () => {
  const sinPlazo = calendarioCobro({ terminos_pago: 'anticipo_y_saldo', anticipo_pct: 30, saldo_dias: null, medio_pago: 'transferencia' }, { total: 1000 });
  assert.equal(sinPlazo[0]!.cuando, 'falta el plazo');
  assert.equal(calendarioCobro({ terminos_pago: 'anticipado', anticipo_pct: null, saldo_dias: null, medio_pago: 'transferencia' }, { total: 1000 })[0]!.cuando, 'antes del despacho');
  assert.equal(calendarioCobro({ ...lc, lc_plazo: 'a_la_vista' }, { total: 1000 })[0]!.cuando, 'al presentar los documentos al banco');
  assert.equal(calendarioCobro({ terminos_pago: 'credito', anticipo_pct: null, saldo_dias: 30, saldo_vence: 'dias_desde', saldo_desde: 'documento_transporte', medio_pago: 'transferencia' },
    { total: 1000, maritima: true })[0]!.cuando, 'a 30 días desde la fecha del B/L');
});

test('F7 · Seguimiento sugerido: siguiente día hábil a las 10:00 (salta fin de semana y feriados)', () => {
  assert.equal(seguimientoSugerido('2026-12-10'), '2026-12-11T10:00');
  assert.equal(seguimientoSugerido('2026-12-11'), '2026-12-14T10:00');
  assert.equal(seguimientoSugerido('2026-12-24', ['2026-12-25']), '2026-12-28T10:00');
});
