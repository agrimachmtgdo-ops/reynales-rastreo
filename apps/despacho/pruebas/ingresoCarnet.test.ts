import { test } from 'node:test';
import assert from 'node:assert/strict';
import { correoDeCarnet, correoDeIngreso, mostrarCuenta } from '../src/lib/ingresoCarnet.ts';

test('Ingreso: un correo pasa tal cual, en minúsculas', () => {
  assert.equal(correoDeIngreso('  Edwin@Empresa.com '), 'edwin@empresa.com');
});

test('Ingreso: el carnet se convierte en el correo interno', () => {
  assert.equal(correoDeIngreso('10308711'), '10308711@planta.reynales.bo');
  assert.equal(correoDeIngreso(' 10 308 711 '), '10308711@planta.reynales.bo');
  assert.equal(correoDeIngreso('10.308.711'), '10308711@planta.reynales.bo');
  assert.equal(correoDeIngreso('1234567-1A'), '1234567-1a@planta.reynales.bo');
  assert.equal(correoDeCarnet('7117086'), '7117086@planta.reynales.bo');
});

test('Ingreso: texto que no es correo ni carnet', () => {
  assert.equal(correoDeIngreso(''), null);
  assert.equal(correoDeIngreso('123'), null);
  assert.equal(correoDeIngreso('juan perez'), null);
  assert.equal(correoDeIngreso('-1234567'), null);
});

test('Mostrar cuenta: carnet o correo', () => {
  assert.equal(mostrarCuenta('10308711@planta.reynales.bo'), 'Carnet 10308711');
  assert.equal(mostrarCuenta('edwin@empresa.com'), 'edwin@empresa.com');
  assert.equal(mostrarCuenta(null), '');
});
