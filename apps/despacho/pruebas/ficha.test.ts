import assert from 'node:assert/strict';
import { test } from 'node:test';
import { antiguedad, operacionesDe, type Operacion, type Partida } from '../src/lib/ficha.ts';

const p = (rubro: string, moneda: 'BOB' | 'USD', vence: string | null, saldo: number) => ({ rubro, moneda, vence, saldo }) as Partida;
const o = (clase: Operacion['clase'], mas: Partial<Operacion> = {}) => ({ clase, detalle: null, archivo: null, ...mas }) as Operacion;

test('antigüedad por tramo, sin mezclar monedas ni lados, y sin inventar vencimientos', () => {
  const r = antiguedad([p('por_cobrar', 'BOB', '2026-12-31', 10), p('por_cobrar', 'BOB', '2026-12-30', 1), p('por_cobrar', 'BOB', '2026-12-01', 2), p('por_cobrar', 'BOB', '2026-11-30', 4), p('por_cobrar', 'BOB', '2026-10-02', 8), p('por_cobrar', 'BOB', '2026-10-01', 16),
    p('por_cobrar', 'BOB', null, 32), p('por_cobrar', 'USD', '2026-12-01', 5), p('por_pagar', 'BOB', null, 7), p('anticipos_clientes', 'BOB', null, 99)], '2026-12-31');
  assert.deepEqual(r, [
    { rubro: 'por_cobrar', moneda: 'BOB', tramos: [10, 3, 4, 8, 16, 32], total: 73 },
    { rubro: 'por_cobrar', moneda: 'USD', tramos: [0, 5, 0, 0, 0, 0], total: 5 },
    { rubro: 'por_pagar', moneda: 'BOB', tramos: [0, 0, 0, 0, 0, 7], total: 7 },
  ]);
});

test('cada operación va a su pestaña', () => {
  const ops = [o('factura'), o('compra', { detalle: 'Factura 12' }), o('compra', { detalle: 'Bolsas' }), o('liquidacion'), o('cobro'), o('pago', { archivo: 'x' }), o('anticipo'), o('nota_credito'), o('documento')];
  const n = (x: Parameters<typeof operacionesDe>[0]) => operacionesDe(x, ops).length;
  assert.deepEqual([n('documentos'), n('facturas'), n('liquidaciones'), n('cobros'), n('pagos'), n('anticipos'), n('notas'), n('comprobantes'), n('historial')], [6, 2, 1, 1, 1, 1, 1, 1, 9]);
});
