// F6 (T12): una falla pasajera no descarta la entrega guardada sin señal ni sus fotos.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { entregaSeReintenta, esperaAlChofer } from '../src/reintento.ts';

test('sin señal o con una falla pasajera del servidor, la entrega se conserva y se reintenta', () => {
  for (const e of [{ message: 'Network request failed' }, {}, null, { code: '57014', message: 'canceling statement due to statement timeout' },
    { code: '40P01', message: 'deadlock detected' }, { code: 'PGRST301', message: 'JWT expired' }, { code: '53300', message: 'too many connections' }]) {
    assert.equal(entregaSeReintenta(e), true, JSON.stringify(e));
  }
});

test('lo que el servidor revisó y rechazó no se reintenta', () => {
  for (const e of [{ code: 'P0001', message: 'La entrega de este camión ya está registrada.' }, { code: '42501', message: 'Sin acceso a este viaje' }, { code: '22P02' }, { code: '23514' }]) {
    assert.equal(entregaSeReintenta(e), false, JSON.stringify(e));
  }
});

test('si falta aceptar la política, la entrega espera al chofer', () => {
  assert.equal(esperaAlChofer({ code: 'P0001', message: 'Debe aceptar la política de rastreo primero' }), true);
  assert.equal(esperaAlChofer({ code: 'P0001', message: 'La entrega de este camión ya está registrada.' }), false);
});
