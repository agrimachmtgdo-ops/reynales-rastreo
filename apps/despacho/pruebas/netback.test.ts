import { test } from 'node:test';
import assert from 'node:assert/strict';
import { calcularNetback, elegirTarifa, fleteUsdPorTn, netoUsd, type TarifaFlete } from '../src/lib/netback.ts';

const tarifa = (x: Partial<TarifaFlete>): TarifaFlete => ({
  tarifa: 100, tarifa_tipo: 'tonelada', moneda: 'USD', kg_por_unidad: 1000, origen_id: null, transportista_id: null, vigente_desde: '2026-12-01', ...x,
});

test('O5 · flete por tonelada según el tipo de tarifa', () => {
  assert.equal(fleteUsdPorTn(tarifa({ tarifa: 40 }), null, 29), 40);
  assert.equal(fleteUsdPorTn(tarifa({ tarifa: 2900, tarifa_tipo: 'viaje', kg_por_unidad: null }), null, 29), 100, 'por viaje: entre las t de un camión');
  assert.equal(fleteUsdPorTn(tarifa({ tarifa: 2, tarifa_tipo: 'bolsa', kg_por_unidad: 50 }), null, 29), 40, 'por bolsa de 50 kg');
  assert.equal(fleteUsdPorTn(tarifa({ tarifa: 696, moneda: 'BOB' }), 6.96, 29), 100, 'en Bs con tipo de cambio');
  assert.equal(fleteUsdPorTn(tarifa({ moneda: 'BOB' }), null, 29), null, 'en Bs sin tipo de cambio no se calcula');
});

test('O5 · tarifa de referencia: del lugar de carga, general y más reciente', () => {
  const planta = 'planta';
  const ts = [
    tarifa({ tarifa: 50, origen_id: null }),
    tarifa({ tarifa: 60, origen_id: planta, transportista_id: 't1' }),
    tarifa({ tarifa: 55, origen_id: planta, vigente_desde: '2026-11-01' }),
    tarifa({ tarifa: 58, origen_id: planta, vigente_desde: '2026-12-05' }),
  ];
  assert.equal(elegirTarifa(ts, planta)?.tarifa, 58);
  assert.equal(elegirTarifa(ts, 'otro')?.tarifa, 50, 'sin tarifa del origen: la sin origen');
  assert.equal(elegirTarifa([tarifa({ tarifa: 60, transportista_id: 't1' }), tarifa({ tarifa: 70, transportista_id: 't2' })], null)?.tarifa, 70,
    'solo de transportistas: la más alta');
  assert.equal(elegirTarifa([], planta), null);
});

test('O5 · netback y comparación con el piso de la planta', () => {
  const n = calcularNetback(520, 95.5, 12, 45, 350);
  assert.equal(n.netback, 367.5);
  assert.equal(n.diferencia, 17.5);
  assert.equal(n.sobrePiso, true);
  assert.equal(calcularNetback(400, 95.5, 12, 45, 350).sobrePiso, false);
  assert.equal(calcularNetback(400, 0, 0, 0, null).diferencia, null);
  assert.equal(netoUsd(3480, 'BOB', 6.96), 500);
  assert.equal(netoUsd(3480, 'BOB', null), null);
});
