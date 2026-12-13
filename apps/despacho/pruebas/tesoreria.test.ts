import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  fechaCorta, leerMonto, monto, textoCuentas, textoFaltan, totalEnBs, totalesPorMoneda, vistaValida,
} from '../src/lib/tesoreria.ts';

test('vista: por defecto Cuentas y cajas', () => {
  assert.equal(vistaValida(undefined), 'cuentas');
  assert.equal(vistaValida('terceros'), 'terceros');
  assert.equal(vistaValida('otra'), 'cuentas');
  assert.equal(vistaValida('empresas'), 'cuentas');
});

test('totales por moneda: nunca suma monedas; una cuenta sin saldo no cuenta como cero', () => {
  const t = totalesPorMoneda([
    { moneda: 'USD', clase: 'banco', saldo: 78910 },
    { moneda: 'USD', clase: 'banco', saldo: 7500 },
    { moneda: 'BOB', clase: 'banco', saldo: 131020.5 },
    { moneda: 'BOB', clase: 'caja', saldo: 11360 },
    { moneda: 'BOB', clase: 'caja', saldo: null },
  ]);
  assert.deepEqual(t, [
    { moneda: 'USD', total: 86410, bancos: 2, cajas: 0, faltan: 0 },
    { moneda: 'BOB', total: 142380.5, bancos: 1, cajas: 2, faltan: 1 },
  ]);
  assert.equal(totalEnBs(t, 12.07), 1185349.2);
  assert.equal(totalEnBs(t, null), null);
  assert.equal(totalEnBs([t[1]], null), 142380.5);
  assert.deepEqual(totalesPorMoneda([]), []);
});

test('textos', () => {
  assert.equal(textoFaltan(0), 'Completos');
  assert.equal(textoFaltan(1), 'Falta 1');
  assert.equal(textoFaltan(3), 'Faltan 3');
  assert.equal(textoCuentas(1, 2), '1 cuenta bancaria y 2 cajas');
  assert.equal(textoCuentas(2, 0), '2 cuentas bancarias');
  assert.equal(textoCuentas(0, 0), 'Sin cuentas');
  assert.equal(fechaCorta('2026-12-31'), '31-dic-2026');
  assert.equal(fechaCorta(null), '—');
  assert.match(monto(1234.5, 'BOB'), /^Bs 1.234,50$/);
  assert.match(monto(86410, 'USD'), /^\$us 86.410,00$/);
});

test('leer montos escritos a mano', () => {
  assert.equal(leerMonto('6.400,50'), 6400.5);
  assert.equal(leerMonto('6400.50'), 6400.5);
  assert.equal(leerMonto('6,400.50'), 6400.5);
  assert.equal(leerMonto('45.650'), 45650);
  assert.equal(leerMonto('118240'), 118240);
  assert.equal(leerMonto('Bs 1.185.349,20'), 1185349.2);
  assert.equal(leerMonto('12,5'), 12.5);
  assert.equal(leerMonto('-150,00'), -150);
  assert.equal(leerMonto(''), null);
  assert.equal(leerMonto('abc'), null);
});
