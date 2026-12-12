import { test } from 'node:test';
import assert from 'node:assert/strict';
import { direccionConCiudad, direccionSinCiudad } from '../src/lib/cotizaciones.ts';

test('Ciudad · se agrega a la dirección para la proforma', () => {
  assert.equal(direccionConCiudad('Calle 19 # 8-34 Of. 501', 'Pereira, Risaralda'), 'Calle 19 # 8-34 Of. 501, Pereira, Risaralda');
  assert.equal(direccionSinCiudad(direccionConCiudad('Calle 19 # 8-34', 'Pereira')), false);
});

test('Ciudad · lo ya cargado se ve igual', () => {
  assert.equal(direccionConCiudad('Calle 1 # 2-3, Cali', null), 'Calle 1 # 2-3, Cali', 'sin ciudad: igual que hoy');
  assert.equal(direccionConCiudad('Calle 1 # 2-3, Cali', 'Cali'), 'Calle 1 # 2-3, Cali', 'no repite la ciudad');
  assert.equal(direccionConCiudad(null, null), null);
  assert.equal(direccionConCiudad('  ', '  '), null);
  assert.equal(direccionConCiudad('', 'Lima'), 'Lima');
});
