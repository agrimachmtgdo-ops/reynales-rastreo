import { test } from 'node:test';
import assert from 'node:assert/strict';
import { huellaCorta, nombreArchivoContrato } from '../src/lib/contratoArchivo.ts';

test('nombre del PDF del contrato: número con barra cambiada por guion', () => {
  assert.equal(nombreArchivoContrato('140/2026'), 'Contrato 140-2026.pdf');
});

test('huella abreviada en grupos de 4 en mayúsculas', () => {
  const h = '8f3a21c97b04aa55'.padEnd(64, '0');
  assert.equal(huellaCorta(h), '8F3A 21C9 7B04');
  assert.equal(huellaCorta(h, 4), '8F3A 21C9 7B04 AA55');
});
