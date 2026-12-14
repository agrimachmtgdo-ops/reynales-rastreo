import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  FIRMAS_INICIALES, leerNumero, leerOrdenes, leerSinFacturar, montoLinea, quienFirma, sinFacturarPorMoneda, totalOrden,
} from '../src/lib/compras.ts';

test('quién firma según el equivalente en Bs (gerencia desde 20.000, propietario desde 100.000)', () => {
  assert.equal(quienFirma(19999.99).firmas, 0);
  assert.equal(quienFirma(20000).firmas, 1);
  assert.equal(quienFirma(99999.99).firmas, 1);
  assert.equal(quienFirma(100000).firmas, 2);
  assert.equal(quienFirma(5000, { ...FIRMAS_INICIALES, gerente: 1000 }).firmas, 1);
});

test('montos por línea redondeados a centavos y total sin líneas vacías', () => {
  assert.equal(montoLinea(3, 1.335), 4.01);
  assert.equal(totalOrden([{ cantidad: 1000, precio: 5.5 }, { cantidad: 2, precio: 0 }, { cantidad: 0.5, precio: 3 }]), 5501.5);
});

test('leerNumero acepta coma o punto decimal', () => {
  assert.equal(leerNumero('1.234,5'), 1234.5);
  assert.equal(leerNumero('1,234.5'), 1234.5);
  assert.equal(leerNumero('1,5'), 1.5);
  assert.equal(leerNumero(' 12 000 '), 12000);
  assert.equal(leerNumero(''), null);
  assert.equal(leerNumero('abc'), null);
});

test('órdenes y recibido sin facturar se leen como números', () => {
  const o = leerOrdenes([{ id: 'x', total: '1500.50', recibido_monto: '100', facturado_monto: null, firmas_requeridas: 1, firmas: '0' }]);
  assert.equal(o[0].total, 1500.5);
  assert.equal(o[0].facturado_monto, 0);
  const s = leerSinFacturar([
    { moneda: 'USD', monto: '10.10', recibido: '2', facturado: '1', pendiente: '1', precio: '10.1' },
    { moneda: 'BOB', monto: '300', recibido: '60', facturado: '0', pendiente: '60', precio: '5' },
    { moneda: 'BOB', monto: '0.2', recibido: '1', facturado: '0', pendiente: '1', precio: '0.2' },
  ]);
  assert.deepEqual(sinFacturarPorMoneda(s), [{ moneda: 'BOB', monto: 300.2 }, { moneda: 'USD', monto: 10.1 }]);
});
