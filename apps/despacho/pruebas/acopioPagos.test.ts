import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  aCentavos, centavosTexto, convertirCts, diasParaVencer, disponiblePago, estadoDeCuenta, fechaLaPaz, montoParaSaldar, numeroComprobante, abonoCts, excesoTolerable, bandaTipoCambio, textoTipoCambio,
  saldoCuenta, saldosPorMoneda, sugerenciaFifo, textoPlazoPago, venceDesdeAprobacion, leerPlazoDias, type AplicacionMov, type CuentaAbierta, type CuentaMov, type PagoMov,
} from '../src/lib/acopioPagos.ts';

// Fase 1 · D · Cuentas por pagar a productores. Las cuentas están hechas a mano en cada caso; las mismas conversiones
// las prueba la base en supabase/tests/436_acopio_pagos_apagado.sql y 437_acopio_pagos_encendido.sql.

test('conversión en centavos con el tipo de cambio, redondeo una vez desde ,5 hacia arriba', () => {
  assert.equal(convertirCts(10000, 'BOB', 'USD', 6.96), 1437); // 100 ÷ 6,96 = 14,3678… → 14,37
  assert.equal(convertirCts(1437, 'USD', 'BOB', 6.96), 10002); // 14,37 × 6,96 = 100,0152 → 100,02
  assert.equal(convertirCts(87, 'BOB', 'USD', 6.96), 13); // 0,87 ÷ 6,96 = 0,125 → 0,13 (desde ,5 hacia arriba)
  assert.equal(convertirCts(86, 'BOB', 'USD', 6.96), 12); // 0,1235… → 0,12
  assert.equal(convertirCts(1000, 'USD', 'BOB', 6.9), 6900); // 10 × 6,90 = 69,00
  assert.equal(convertirCts(500, 'USD', 'BOB', 6.96), 3480); // 5 × 6,96 = 34,80
  assert.equal(convertirCts(500, 'BOB', 'BOB', null), 500);
  // Montos grandes sin perder centavos (BigInt): 1.000.000,01 USD × 6,96 = 6.960.000,0696 → 6.960.000,07 Bs.
  assert.equal(convertirCts(100000001, 'USD', 'BOB', 6.96), 696000007);
  assert.throws(() => convertirCts(100, 'USD', 'BOB', null), /Falta el tipo de cambio/);
});

test('monto del pago para saldar una cuenta en la otra moneda: el abono no pasa el saldo', () => {
  assert.equal(montoParaSaldar(9850, 'BOB', 'BOB', null), 9850);
  // Cuenta 98,50 Bs pagada en USD a 6,96: 14,15 USD = 98,48 Bs (faltarían 0,02 Bs); 14,16 USD = 98,55 Bs pasa el saldo por
  // 0,05 Bs, menos de 1 centavo de USD (0,0696 Bs): la base topa el abono en 98,50 y la cuenta se cierra.
  assert.equal(montoParaSaldar(9850, 'BOB', 'USD', 6.96), 1416);
  assert.equal(convertirCts(1416, 'USD', 'BOB', 6.96), 9855);
  assert.equal(abonoCts(1416, 'USD', 'BOB', 6.96, 9850), 9850);
  // Cuenta 184,13 USD pagada en Bs: 184,13 × 6,96 = 1.281,5448 → 1.281,54 Bs = 184,1293… → 184,13 USD justo.
  assert.equal(montoParaSaldar(18413, 'USD', 'BOB', 6.96), 128154);
  assert.equal(convertirCts(128154, 'BOB', 'USD', 6.96), 18413);
  assert.equal(montoParaSaldar(0, 'USD', 'BOB', 6.96), 0);
});

const cuenta = (id: string, numero: number, fecha: string, moneda: 'USD' | 'BOB', saldo: number, extra: Partial<CuentaAbierta> = {}): CuentaAbierta =>
  ({ id, numero, fecha, moneda, saldo_cts: saldo, estado: 'vigente', avisos: null, vence_el: null, ...extra });

test('sugerencia: lo más antiguo primero, cada una hasta su saldo; el resto queda a favor', () => {
  const cuentas = [
    cuenta('c3', 3, '2026-12-05', 'USD', 20000),
    cuenta('c1', 1, '2026-12-01', 'USD', 10000),
    cuenta('c2', 2, '2026-12-01', 'USD', 5000),
  ];
  // 250,00 USD: L-00001 100,00; L-00002 50,00; L-00003 100,00 de 200,00.
  assert.deepEqual(sugerenciaFifo(cuentas, 25000, 'USD', null), {
    aplicaciones: [
      { cuenta_id: 'c1', numero: 1, monto_cts: 10000, credito_cts: 10000, moneda: 'USD' },
      { cuenta_id: 'c2', numero: 2, monto_cts: 5000, credito_cts: 5000, moneda: 'USD' },
      { cuenta_id: 'c3', numero: 3, monto_cts: 10000, credito_cts: 10000, moneda: 'USD' },
    ],
    resto: 0,
  });
  // 400,00 USD: salda las tres (350,00) y quedan 50,00 a favor.
  assert.equal(sugerenciaFifo(cuentas, 40000, 'USD', null).resto, 5000);
});

test('sugerencia: salta las cuentas con avisos, anuladas, saldadas y, sin tipo de cambio, las de la otra moneda', () => {
  const cuentas = [
    cuenta('a', 1, '2026-12-01', 'USD', 10000, { avisos: 'Microlote ML-000001-1 cambió a retenido' }),
    cuenta('b', 2, '2026-12-02', 'USD', 10000, { estado: 'anulada' }),
    cuenta('c', 3, '2026-12-03', 'USD', 0),
    cuenta('d', 4, '2026-12-04', 'BOB', 9850),
    cuenta('e', 5, '2026-12-05', 'USD', 3000),
  ];
  assert.deepEqual(sugerenciaFifo(cuentas, 5000, 'USD', null),
    { aplicaciones: [{ cuenta_id: 'e', numero: 5, monto_cts: 3000, credito_cts: 3000, moneda: 'USD' }], resto: 2000 });
  // Con tipo de cambio, 20,00 USD a 6,96: a L-00004 (98,50 Bs) van 14,16 USD, abono topado en 98,50 Bs; a L-00005 lo que queda, 5,84 USD.
  assert.deepEqual(sugerenciaFifo(cuentas, 2000, 'USD', 6.96), {
    aplicaciones: [
      { cuenta_id: 'd', numero: 4, monto_cts: 1416, credito_cts: 9850, moneda: 'BOB' },
      { cuenta_id: 'e', numero: 5, monto_cts: 584, credito_cts: 584, moneda: 'USD' },
    ],
    resto: 0,
  });
  // Anticipo de 100,00 Bs a una cuenta en USD de 184,13: 100,00 Bs = 14,37 USD.
  assert.deepEqual(sugerenciaFifo([cuenta('x', 1, '2026-12-01', 'USD', 18413)], 10000, 'BOB', 6.96).aplicaciones,
    [{ cuenta_id: 'x', numero: 1, monto_cts: 10000, credito_cts: 1437, moneda: 'USD' }]);
});

// Caso hecho a mano: liquidación L-00001 de 200,00 USD aprobada el 01/12; anticipo CP-00001 de 700,00 Bs el 28/11
// (tipo de cambio 6,96) aplicado el 02/12 a L-00001: 700,00 Bs = 100,57 USD. Pago CP-00002 de 50,00 USD el 03/12 a
// L-00001, anulado el 04/12 (cheque rechazado).
const cuentas: CuentaMov[] = [{ id: 'L1', numero: 1, moneda: 'USD', monto_cts: 20000, aprobada_en: '2026-12-01T14:00:00Z', estado: 'vigente', anulada_en: null }];
const pagos: PagoMov[] = [
  { id: 'A1', numero: 1, tipo: 'anticipo', fecha: '2026-11-28', moneda: 'BOB', monto_cts: 70000, medio: 'efectivo', referencia: null, registrado_en: '2026-11-28T15:00:00Z', anulado_en: null },
  { id: 'P2', numero: 2, tipo: 'pago', fecha: '2026-12-03', moneda: 'USD', monto_cts: 5000, medio: 'cheque', referencia: 'CH-15', registrado_en: '2026-12-03T15:00:00Z', anulado_en: '2026-12-04T13:00:00Z' },
];
const aplicaciones: AplicacionMov[] = [
  { id: 1, pago_id: 'A1', cuenta_id: 'L1', monto_pago_cts: 70000, monto_cts: 10057, al_registrar: false, aplicado_en: '2026-12-02T16:00:00Z', anulada_en: null },
  { id: 2, pago_id: 'P2', cuenta_id: 'L1', monto_pago_cts: 5000, monto_cts: 5000, al_registrar: true, aplicado_en: '2026-12-03T15:00:00Z', anulada_en: '2026-12-04T13:00:00Z' },
];

test('saldo de la cuenta y disponible de cada pago (lo anulado no cuenta)', () => {
  assert.equal(convertirCts(70000, 'BOB', 'USD', 6.96), 10057); // 700 ÷ 6,96 = 100,574… → 100,57
  assert.equal(saldoCuenta(cuentas[0], aplicaciones), 9943); // 200,00 − 100,57
  assert.equal(disponiblePago(pagos[0], aplicaciones), 0);
  assert.equal(disponiblePago(pagos[1], aplicaciones), 0);
  assert.deepEqual(saldosPorMoneda(cuentas, pagos, aplicaciones), [
    { moneda: 'USD', porPagar: 9943, aFavor: 0, saldo: 9943 },
    { moneda: 'BOB', porPagar: 0, aFavor: 0, saldo: 0 },
  ]);
  // Sin aplicar el anticipo: 200,00 USD por pagar y 700,00 Bs a favor de la empresa.
  assert.deepEqual(saldosPorMoneda(cuentas, pagos, []), [
    { moneda: 'USD', porPagar: 20000, aFavor: 0, saldo: 20000 },
    { moneda: 'BOB', porPagar: 0, aFavor: 70000, saldo: -70000 },
  ]);
});

test('estado de cuenta: movimientos en orden con el saldo acumulado por moneda', () => {
  const m = estadoDeCuenta(cuentas, pagos, aplicaciones);
  assert.deepEqual(m.map((x) => [x.fecha, x.concepto, x.cambio, x.saldo]), [
    ['2026-11-28', 'Anticipo CP-00001', { BOB: -70000 }, { BOB: -70000 }],
    ['2026-12-01', 'Liquidación L-00001 aprobada', { USD: 20000 }, { BOB: -70000, USD: 20000 }],
    ['2026-12-02', 'Aplicación CP-00001 → L-00001', { BOB: 70000, USD: -10057 }, { BOB: 0, USD: 9943 }],
    ['2026-12-03', 'Pago CP-00002', { USD: -5000 }, { BOB: 0, USD: 4943 }],
    ['2026-12-03', 'Aplicación CP-00002 → L-00001', { USD: 0 }, { BOB: 0, USD: 4943 }],
    ['2026-12-04', 'Aplicación CP-00002 → L-00001 anulada', { USD: 0 }, { BOB: 0, USD: 4943 }],
    ['2026-12-04', 'Pago CP-00002 anulado', { USD: 5000 }, { BOB: 0, USD: 9943 }],
  ]);
  assert.equal(m[2].detalle, '700,00 Bs = 100,57 USD');
  assert.equal(m[3].detalle, 'Cheque CH-15');
  // El saldo final de cada moneda es el de saldosPorMoneda.
  const fin = m[m.length - 1].saldo;
  for (const s of saldosPorMoneda(cuentas, pagos, aplicaciones)) assert.equal(fin[s.moneda], s.saldo);
});

test('estado de cuenta: liquidación anulada (sin pagos aplicados) vuelve el saldo a cero', () => {
  const c: CuentaMov[] = [{ id: 'L4', numero: 4, moneda: 'USD', monto_cts: 4980, aprobada_en: '2026-12-01T12:00:00Z', estado: 'anulada', anulada_en: '2026-12-02T12:00:00Z' }];
  const m = estadoDeCuenta(c, [], []);
  assert.deepEqual(m.map((x) => x.saldo.USD), [4980, 0]);
  assert.deepEqual(saldosPorMoneda(c, [], []), [{ moneda: 'USD', porPagar: 0, aFavor: 0, saldo: 0 }]);
});

test('fecha en La Paz, montos escritos, textos y vencimiento', () => {
  assert.equal(fechaLaPaz('2026-12-02T03:30:00Z'), '2026-12-01'); // 23:30 del 1 en La Paz (UTC−4)
  assert.equal(aCentavos('1.234'), NaN);
  assert.equal(aCentavos('1234,5'), 123450);
  assert.equal(aCentavos('29.50'), 2950);
  assert.equal(aCentavos('0,01'), 1);
  assert.equal(aCentavos(''), null);
  assert.ok(Number.isNaN(aCentavos('0')));
  assert.ok(Number.isNaN(aCentavos('1,005')));
  assert.ok(Number.isNaN(aCentavos('mil')));
  assert.equal(numeroComprobante(12), 'CP-00012');
  assert.equal(centavosTexto(123456, 'USD'), '1.234,56 USD');
  assert.equal(centavosTexto(-1230, 'BOB'), '−12,30 Bs');
  assert.equal(diasParaVencer('2026-12-31', '2026-12-13'), 18);
  assert.equal(diasParaVencer('2026-12-10', '2026-12-13'), -3);
  assert.equal(diasParaVencer(null, '2026-12-13'), null);
});

test('polvo entre monedas: el abono se topa en el saldo si lo pasa por menos de un centavo del pago', () => {
  // 998,50 Bs pagados en USD a 6,96: 143,47 USD dan 998,55 Bs (5 centavos de Bs de más, menos de 1 centavo de USD = 6,96 cts de Bs).
  assert.equal(excesoTolerable(5, 'BOB', 'USD', 6.96), true);
  assert.equal(excesoTolerable(7, 'BOB', 'USD', 6.96), false);
  assert.equal(abonoCts(14347, 'USD', 'BOB', 6.96, 99850), 99850);
  // 143,48 USD dan 998,62 Bs: 12 centavos de más, la base lo niega; aquí se devuelve lo convertido.
  assert.equal(abonoCts(14348, 'USD', 'BOB', 6.96, 99850), 99862);
  assert.equal(montoParaSaldar(99850, 'BOB', 'USD', 6.96), 14347);
  // En la misma moneda nunca se topa.
  assert.equal(excesoTolerable(1, 'BOB', 'BOB', 6.96), false);
});

test('tipo de cambio del pago: banda de tesorería y texto con el oficial al lado', () => {
  const banda = bandaTipoCambio({ valor: 6.96, vigente: true, toleranciaPct: 2 });
  assert.ok(banda && Math.abs(banda[0] - 6.8208) < 1e-9 && Math.abs(banda[1] - 7.0992) < 1e-9);
  assert.equal(bandaTipoCambio({ valor: 6.96, vigente: false, toleranciaPct: 2 }), null);
  assert.equal(textoTipoCambio({ tipo_cambio: null }), null);
  assert.match(textoTipoCambio({ tipo_cambio: 6.96, tipo_cambio_fuente: 'tipos_cambio', tipo_cambio_fecha: '2026-12-01' }) ?? '', /cargado del 01\/12\/2026/);
  const manual = textoTipoCambio({
    tipo_cambio: 7.5, tipo_cambio_fuente: 'manual', tipo_cambio_motivo: 'cambio del banco', tipo_cambio_oficial: 6.96,
    tipo_cambio_oficial_fecha: '2026-12-01', tc_fuera_banda: true, tipo_cambio_puesto_en: '2026-12-02T10:00:00Z',
  }) ?? '';
  assert.match(manual, /escrito a mano \(oficial 6,96 del 01\/12\/2026\)/);
  assert.match(manual, /cambio del banco · FUERA DE BANDA · puesto después por gerencia/);
  assert.match(textoTipoCambio({ tipo_cambio: 6.9, tipo_cambio_fuente: 'manual', tipo_cambio_motivo: 'x' }) ?? '', /sin oficial cargado/);
});

// Plazo de pago pactado y por liquidación (20271211000100): los mismos casos prueba la base en 436 y 437.
test('plazo de pago: al contado, a N días o sin plazo, y el vencimiento desde la aprobación en La Paz', () => {
  assert.equal(textoPlazoPago(0), 'Pago: al contado');
  assert.equal(textoPlazoPago(1), 'Pago a 1 día');
  assert.equal(textoPlazoPago(30), 'Pago a 30 días');
  assert.equal(textoPlazoPago(null), 'Sin plazo');
  // Aprobada el 13/12 a las 22:30 de La Paz (14/12 02:30 UTC): al contado vence el 13/12, a 20 días el 02/01.
  assert.equal(venceDesdeAprobacion('2026-12-14T02:30:00Z', 0), '2026-12-13');
  assert.equal(venceDesdeAprobacion('2026-12-14T02:30:00Z', 20), '2027-01-02');
  assert.equal(venceDesdeAprobacion('2026-12-14T02:30:00Z', null), null);
  assert.equal(leerPlazoDias(''), null);
  assert.equal(leerPlazoDias(' 0 '), 0);
  assert.equal(leerPlazoDias('365'), 365);
  assert.ok(Number.isNaN(leerPlazoDias('366')));
  assert.ok(Number.isNaN(leerPlazoDias('7,5')));
  assert.ok(Number.isNaN(leerPlazoDias('-1')));
});
