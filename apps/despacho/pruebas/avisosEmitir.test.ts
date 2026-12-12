import { test } from 'node:test';
import assert from 'node:assert/strict';
import { avisosCotizacion, direccionSinCiudad } from '../src/lib/cotizaciones.ts';

test('D1 · dirección del cliente sin ciudad', () => {
  assert.equal(direccionSinCiudad('Calle 1 # 2-3, Cali'), false);
  assert.equal(direccionSinCiudad('Av. Siempre Viva 123'), true, 'una sola parte: falta la ciudad');
  assert.equal(direccionSinCiudad(''), true);
  assert.equal(direccionSinCiudad(null), true);
  assert.equal(direccionSinCiudad('Calle 1, '), true, 'la coma sola no cuenta');
});

test('D1 · la ficha avisa la dirección sin ciudad (y no cuando no se pasa la dirección)', () => {
  const lineas = [{ producto_id: 'p', nombre: 'Harina', tolerancia_pct: 5, tieneFicha: true }];
  assert.ok(avisosCotizacion({ comercial_id: 'c', direccionCliente: 'Av. 123' }, lineas).some((a) => a.id === 'cliente-ciudad'));
  assert.ok(!avisosCotizacion({ comercial_id: 'c', direccionCliente: 'Av. 123, Lima' }, lineas).some((a) => a.id === 'cliente-ciudad'));
  assert.ok(!avisosCotizacion({ comercial_id: 'c' }, lineas).some((a) => a.id === 'cliente-ciudad'));
});
