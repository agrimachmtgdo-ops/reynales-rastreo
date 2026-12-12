import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DOCUMENTOS_MODO, pideDocumentosModo, textoDocumentosModo } from '../src/lib/comercial.ts';

test('F2 · texto del encargo (144/26): copias electrónicas de los documentos de embarque', () => {
  assert.equal(textoDocumentosModo('copias_electronicas'), 'contra entrega de copias electrónicas de los documentos de embarque');
  assert.equal(textoDocumentosModo('originales_banco'), 'contra entrega de los documentos originales por vía bancaria');
  assert.equal(textoDocumentosModo('originales_courier'), 'contra entrega de los documentos originales por courier');
});

test('F2 · sin indicar no agrega texto (los datos anteriores se ven igual)', () => {
  assert.equal(textoDocumentosModo(null), '');
  assert.equal(textoDocumentosModo('fax'), '');
});

test('F2 · los valores coinciden con el CHECK de la base', () => {
  assert.deepEqual(DOCUMENTOS_MODO.map((m) => m.id), ['copias_electronicas', 'originales_banco', 'originales_courier']);
});

test('F2 · se pregunta cuando hay saldo o pago contra documentos', () => {
  assert.equal(pideDocumentosModo('contra_documentos'), true);
  assert.equal(pideDocumentosModo('anticipo_y_saldo'), true);
  assert.equal(pideDocumentosModo('credito'), true);
  assert.equal(pideDocumentosModo('anticipado'), false);
});
