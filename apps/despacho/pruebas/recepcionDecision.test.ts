import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decisionVigente, faltaParaDescargar } from '../src/lib/recepciones.ts';

test('sin decisión ni silo: falta todo para descargar', () => {
  assert.deepEqual(faltaParaDescargar({ decision: '', autoriza: '', motivo: '', silo: false }), ['decisión', 'silo']);
});

test('aceptar con silo: listo para autorizar la descarga', () => {
  assert.deepEqual(faltaParaDescargar({ decision: 'aceptar', autoriza: '', motivo: '', silo: true }), []);
});

test('con condición: pide quién autoriza, motivo y silo', () => {
  assert.deepEqual(faltaParaDescargar({ decision: 'condicion', autoriza: '', motivo: 'no', silo: false }), ['quién autoriza', 'motivo', 'silo']);
  assert.deepEqual(faltaParaDescargar({ decision: 'condicion', autoriza: 'u1', motivo: 'Castigo pactado', silo: true }), []);
});

test('rechazar: no pide silo', () => {
  assert.deepEqual(faltaParaDescargar({ decision: 'rechazar', autoriza: 'u1', motivo: 'Gorgojo vivo', silo: false }), []);
  assert.deepEqual(faltaParaDescargar({ decision: 'rechazar', autoriza: '', motivo: '', silo: false }), ['quién autoriza', 'motivo']);
});

test('«Aceptar» deja de valer si la muestra tiene problemas', () => {
  assert.equal(decisionVigente('aceptar', ['insectos vivos']), '');
  assert.equal(decisionVigente('aceptar', []), 'aceptar');
  assert.equal(decisionVigente('condicion', ['insectos vivos']), 'condicion');
});
