import { test } from 'node:test';
import assert from 'node:assert/strict';
import { decisionVigente, esperaCalidad, faltaParaDescargar } from '../src/lib/recepciones.ts';
import { autorizaDecisionRecepcion, textoProblemasGuardados, textoRechazo } from '../src/lib/recepciones.ts';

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

test('cambiar la decisión: misma regla que la base (administración, gerencia o producción)', () => {
  assert.equal(autorizaDecisionRecepcion(['gerencia']), true);
  assert.equal(autorizaDecisionRecepcion(['produccion', 'almacen']), true);
  assert.equal(autorizaDecisionRecepcion(['almacen']), false);
});

test('ficha: el rechazo dice cuándo se decidió', () => {
  assert.equal(textoRechazo('entrada', false), 'Rechazado en la entrada, sin descargar');
  assert.equal(textoRechazo('cambio', true), 'Rechazado al cambiar la decisión, con el camión ya en el silo');
  assert.equal(textoRechazo('salida', true), 'Rechazado en la salida');
  assert.deepEqual(textoProblemasGuardados([{ tipo: 'insectos' }, { tipo: 'olor', olor: 'moho' }]), ['insectos vivos', 'olor a moho']);
});

test('una sola evaluación: si queda para Calidad, Báscula no decide y el camión espera', () => {
  assert.deepEqual(faltaParaDescargar({ decision: '', autoriza: '', motivo: '', silo: true, evaluaCalidad: true }), []);
  assert.deepEqual(faltaParaDescargar({ decision: '', autoriza: '', motivo: '', silo: false, evaluaCalidad: true }), ['silo']);
  assert.equal(esperaCalidad({ evalua_calidad: true, decision: null, estado: 'en_planta' }), true);
  assert.equal(esperaCalidad({ evalua_calidad: true, decision: 'aceptada', estado: 'en_planta' }), false);
  // Camiones de antes y los que evaluó Báscula: siguen su camino de siempre.
  assert.equal(esperaCalidad({ decision: null, estado: 'en_planta' }), false);
});
