import { test } from 'node:test';
import assert from 'node:assert/strict';
import { cuadreCaja, cuadreRendicion, devolucionSugerida, leerCajas, leerFondos, resumenFondos } from '../src/lib/fondos.ts';

const fondo = (x: Record<string, unknown>) => ({
  fondo_id: 'f', numero: 'FPR-2027-0001', tercero_id: 't', custodio: 'Carlos', finalidad: 'Viaje', centro: null, fecha: '2027-01-08',
  rinde_hasta: '2027-01-15', moneda: 'BOB', monto: '5000', gastado: '3700', comprobantes: 3, sin_foto: 0, devolucion: '0', reintegro: '0',
  reintegro_pagado: false, estado: 'entregado', dias_atraso: null, cuenta: 'Caja', medio: 'efectivo', aprobaciones_requeridas: 1,
  aprobaciones: 0, requiere_propietario: false, puedo_aprobar: false, puedo_revisar: false, observacion: null, registrado_por: null,
  enviado_por: null, libro_numero: null, libro_estado: null, motivo_cierre: null, ...x,
});

test('cuadre de la rendición: 2.500 + 800 + 400 + devolución 1.300 = 5.000', () => {
  assert.deepEqual(cuadreRendicion(5000, 3700, 1300), { queda: 0, reintegro: 0, devolucionDeMas: false, cuadra: true });
  assert.equal(devolucionSugerida(5000, 3700), 1300);
  assert.deepEqual(cuadreRendicion(5000, 3700, 1000), { queda: 300, reintegro: 0, devolucionDeMas: false, cuadra: false });
});

test('gastó de más: reintegro y sin devolución', () => {
  assert.deepEqual(cuadreRendicion(600, 750, 0), { queda: 0, reintegro: 150, devolucionDeMas: false, cuadra: true });
  assert.equal(cuadreRendicion(600, 750, 50).devolucionDeMas, true);
  assert.equal(devolucionSugerida(600, 750), 0);
});

test('resumen de fondos: en manos, atrasados, por aprobar y reintegros', () => {
  const r = resumenFondos(leerFondos([
    fondo({}), fondo({ fondo_id: 'g', dias_atraso: 12, monto: '1200' }), fondo({ fondo_id: 'h', estado: 'por_aprobar', monto: '2000' }),
    fondo({ fondo_id: 'i', estado: 'cerrado', reintegro: '150' }), fondo({ fondo_id: 'j', estado: 'en_revision', moneda: 'USD', monto: '100' }),
  ]));
  assert.deepEqual(r.enManos, [{ moneda: 'BOB', monto: 6200, fondos: 2 }, { moneda: 'USD', monto: 100, fondos: 1 }]);
  assert.equal(r.atrasados, 1);
  assert.equal(r.porAprobar, 1);
  assert.equal(r.enRevision, 1);
  assert.equal(r.reintegros, 1);
});

test('caja chica: efectivo + gastado sin reponer = fondo fijo', () => {
  const [c] = leerCajas([{ caja_id: 'c', caja: 'Monteagudo', moneda: 'BOB', fondo_fijo: '3000', efectivo_previsto: '850', gastado: '2000',
    observados: '150', rendicion_total: null, saldo_confirmado: '3000', gastos: 5, n_observados: 1, dias_atraso: null, tope_gasto: '500', dias_rendicion: 7 }]);
  assert.equal(c!.tope_gasto, 500);
  assert.equal(cuadreCaja(c!), 0);
});
