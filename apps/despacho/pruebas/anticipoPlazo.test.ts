import { test } from 'node:test';
import assert from 'node:assert/strict';
import { ANTICIPO_VENCE, partesPago, textoPlazoAnticipo } from '../src/lib/comercial.ts';

test('F3 · montos de la 144/26: 40 % de USD 23.690 = USD 9.476 y saldo USD 14.214', () => {
  assert.deepEqual(partesPago(23690, 40), { anticipo: 9476, saldo: 14214 });
});

test('F3 · anticipo y saldo suman exacto el total, con centavos', () => {
  const p = partesPago(1000.01, 33);
  assert.equal(Math.round((p.anticipo + p.saldo) * 100) / 100, 1000.01);
  assert.equal(p.anticipo, 330);
});

test('F3 · texto del plazo del anticipo', () => {
  assert.equal(textoPlazoAnticipo({ anticipo_vence: 'antes_despacho' }), 'antes del despacho');
  assert.equal(textoPlazoAnticipo({ anticipo_vence: 'dias_desde', anticipo_plazo_dias: 5, anticipo_desde: 'firma_contrato' }), 'en 5 días hábiles desde la firma del contrato');
  assert.equal(textoPlazoAnticipo({ anticipo_vence: 'dias_desde', anticipo_plazo_dias: 1, anticipo_desde: 'emision_proforma' }), 'en 1 día hábil desde la emisión de la proforma');
  assert.equal(textoPlazoAnticipo({ anticipo_vence: 'fecha', anticipo_fecha: '2026-12-20' }), 'hasta el 20/12/2026');
});

test('F3 · dato anterior sin plazo: no agrega texto', () => {
  assert.equal(textoPlazoAnticipo({ anticipo_vence: null }), '');
  assert.equal(textoPlazoAnticipo({}), '');
});

test('F3 · los valores coinciden con el CHECK de la base', () => {
  assert.deepEqual(ANTICIPO_VENCE.map((x) => x.id), ['antes_despacho', 'dias_desde', 'fecha']);
});
