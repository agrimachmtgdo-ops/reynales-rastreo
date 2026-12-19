import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mensajeError } from '../src/lib/errores.ts';
import { leerKg } from '../src/lib/pesos.ts';

test('los errores de permiso salen en español', () => {
  assert.match(mensajeError({ code: '42501', message: 'permission denied for function x' }), /No tiene permiso para esta acción/);
  // Los avisos de permiso que escriben nuestras funciones (raise … using errcode = '42501') ya están en español y salen tal cual.
  assert.equal(mensajeError({ code: '42501', message: 'Solo el administrador anula un anticipo de estiba.' }),
    'Solo el administrador anula un anticipo de estiba.');
  assert.match(mensajeError({ message: 'new row violates row-level security policy for table "misiones"' }), /No tiene permiso/);
  assert.match(mensajeError({ message: 'permission denied for table misiones' }), /No tiene permiso/);
});

test('duplicados y misión repetida de un envío', () => {
  assert.equal(mensajeError({ code: '23505', message: 'duplicate key value violates unique constraint "misiones_envio_vivo"' }),
    'Este envío ya tiene otra misión activa.');
  assert.match(mensajeError({ code: '23505', message: 'duplicate key value violates unique constraint "x"' }), /ya está registrado/);
});

test('los mensajes del sistema en español se conservan', () => {
  assert.equal(mensajeError({ code: '22023', message: 'La misión ya fue entregada: no se le agregan camiones.' }),
    'La misión ya fue entregada: no se le agregan camiones.');
  assert.equal(mensajeError(null, 'Sin datos.'), 'Sin datos.');
});

test('la prueba de entrega lee «29.400» kg como 29.400 kg (QA-4)', () => {
  assert.equal(leerKg('29.400'), 29400);
  assert.equal(leerKg('29400'), 29400);
  assert.equal(leerKg('28.950,5'), 28950.5);
});
