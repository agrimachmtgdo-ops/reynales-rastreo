import { test } from 'node:test';
import assert from 'node:assert/strict';
import { documentoConNumero, documentoTributario, nombrePais, PAISES, PAISES_FRECUENTES, prefijoTelefonoPais } from '../src/lib/paises.ts';

test('nombre del país en español, con o sin mayúsculas', () => {
  assert.equal(nombrePais('CO'), 'Colombia');
  assert.equal(nombrePais('pe'), 'Perú');
  assert.equal(nombrePais('BO'), 'Bolivia');
  assert.equal(nombrePais('ZZ'), 'ZZ');
  assert.equal(nombrePais(null), '');
});

test('documento tributario y código de teléfono según el país', () => {
  assert.equal(documentoTributario('CO'), 'NIT');
  assert.equal(documentoTributario('PE'), 'RUC');
  assert.equal(documentoTributario('CL'), 'RUT');
  assert.equal(documentoTributario('AR'), 'CUIT');
  assert.equal(documentoTributario('KE'), 'N.º tributario');
  assert.equal(documentoConNumero('CO', '900055494-6'), 'NIT 900055494-6');
  assert.equal(documentoConNumero('CO', null), '');
  assert.equal(prefijoTelefonoPais('CO'), '+57');
  assert.equal(prefijoTelefonoPais('BO'), '+591');
  assert.equal(prefijoTelefonoPais('ZZ'), '');
});

test('la lista no repite códigos, todos son de 2 letras y los frecuentes están en ella', () => {
  const codigos = PAISES.map((p) => p.codigo);
  assert.equal(new Set(codigos).size, codigos.length);
  assert.ok(codigos.every((c) => /^[A-Z]{2}$/.test(c)));
  assert.ok(PAISES_FRECUENTES.every((c) => codigos.includes(c)));
  assert.ok(PAISES.length > 190);
});

test('otros países en lugares, pedidos y despachos (destino final del barco)', async () => {
  const { nombrePais: deNuevoPedido } = await import('../src/lib/nuevoPedido.ts');
  const { nombrePais: deDespachos } = await import('../src/lib/despachos.ts');
  const { etiquetaLugar } = await import('../src/lib/precios.ts');
  assert.equal(deNuevoPedido('CO'), 'Colombia');
  assert.equal(deDespachos('CO'), 'Colombia');
  assert.equal(deDespachos(null), 'Sin país');
  assert.equal(etiquetaLugar({ nombre: 'Paso X', pais: 'CO', tipo: 'frontera' }), 'Paso X (Colombia)');
});
